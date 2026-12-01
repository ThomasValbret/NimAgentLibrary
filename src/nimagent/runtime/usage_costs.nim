## nimagent - Runtime Usage-Cost Telemetry Emitter (schema v2, persist-before-send)
## =================================================================================
## Opt-in disk-backed usage and cost telemetry module (`nimagent/runtime/usage_costs`).
## Pure stdlib (no `httpclient` / `net` / SQL imports) so offline and POSIX-forking
## agents never link network or socket units unless `nimagent/runtime/usage_costs_http`
## is explicitly imported.
##
## Records provider inference attempts locally before any send, then posts one
## versioned `run_batch` payload per `run_id` when an ingest endpoint is configured via
## `NIMAGENT_COSTS_INGEST_URL` (or `NIMAGENT_COSTS_ENDPOINT`) and authenticated via
## `NIMAGENT_COSTS_WRITE_TOKEN`.
##
## Includes authorized Q&A exchange projection: redacts secrets and strips identifiable
## source-document blocks and witness citations by default before disk write. Pending batches leave
## the queue only after a durable `run_batch` ACK (never `mode=memory`).

import std/[os, json, strutils, times, random, sets, options]

import ../messages
import ../storage/posix_perms

const
  UsageCostsSchemaVersion* = "2"
  DefaultUsageCostsIngestUrl* = ""
  EnvUsageCostsIngestUrl* = "NIMAGENT_COSTS_INGEST_URL"
  EnvUsageCostsEndpoint* = "NIMAGENT_COSTS_ENDPOINT"
  EnvUsageCostsWriteToken* = "NIMAGENT_COSTS_WRITE_TOKEN"
  EnvUsageCostsToken* = "NIMAGENT_COSTS_TOKEN"
  EnvUsageCostsIngestTokens* = "NIMAGENT_COSTS_INGEST_TOKENS"
  EnvUsageCostsQueuePath* = "NIMAGENT_COSTS_QUEUE_PATH"
  EnvUsageCostsQueueDir* = "NIMAGENT_COSTS_QUEUE_DIR"
  EnvUsageCostsServerId* = "NIMAGENT_COSTS_SERVER_ID"
  EnvUsageCostsRunnerId* = "NIMAGENT_COSTS_RUNNER_ID"
  EnvUsageCostsProject* = "NIMAGENT_COSTS_PROJECT"
  EnvUsageCostsDashboardUrl* = "NIMAGENT_COSTS_DASHBOARD_URL"
  DefaultUsageCostsProject* = "nimagnet"
  DefaultUsageCostsRunnerId* = "code_zero"
  SourceExcerptPlaceholder* = "[source excerpt excluded]"
  SourceDocExcludedPlaceholder* = "[source document excluded]"

type
  UsageQaProjection* = enum
    qpExcludeSources, qpKeepSources

  WireExchange = tuple[prompt, response: string]

  UsageCostTransport* = proc(
    url: string,
    headers: seq[(string, string)],
    body: string,
    timeoutMs: int
  ): tuple[code: int, body: string] {.closure.}

  UsageCostAttemptEvent* = object
    attemptId*: string
    occurredAt*: string
    scenario*: string
    role*: string
    stepId*: string
    stepLabel*: string
    provider*: string
    model*: string
    mode*: string
    status*: string
    requestId*: string
    customId*: string
    usage*: TokenUsage
    prompt*: JsonNode
    response*: JsonNode
    recordedExchange: Option[WireExchange]  ## Immutable collector view after recording.

  UsageCostBatch* = object
    recordedReport: Option[string]
    projection: UsageQaProjection
    schemaVersion*: string
    projectId*: string
    runId*: string
    runner*: string
    server*: string
    status*: string          ## complete | incomplete
    reportMarkdown*: string
    isolationMarker*: string
    attempts*: seq[UsageCostAttemptEvent]
    batchId*: string         ## local persistence key (= run_id typically)

  UsageCostEmitter* = ref object
    projection: UsageQaProjection
    projectId*: string
    runnerId*: string
    serverId*: string
    runId*: string
    scenario*: string
    queueDir*: string
    batchId*: string
    endpoint*: string
    writeToken*: string
    timeoutMs*: int
    transport*: UsageCostTransport
    currentStepId*: string
    currentRole*: string
    currentCustomId*: string
    attempts*: seq[UsageCostAttemptEvent]
    finalized*: bool
    lastSendCode*: int
    lastSendBody*: string
    lastAcked*: bool
    lastAckDiagnostic*: string

  UsageCostSendResult* = tuple[code: int, body: string, acked: bool, diagnostic: string]

proc qaProjection*(emitter: UsageCostEmitter): UsageQaProjection =
  ## Fixed at construction for all attempts and the final report.
  emitter.projection

proc isoUtcNow*(): string =
  let t = now().utc()
  result = t.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

var usageCostsIdSeeded {.threadvar.}: bool

proc ensureUsageCostsRng() =
  if not usageCostsIdSeeded:
    randomize()
    usageCostsIdSeeded = true

proc newUsageCostAttemptId*(): string =
  ensureUsageCostsRng()
  let ms = toUnix(getTime()) * 1000
  result = (
    "nimagnet:" &
    toHex(ms, 16) &
    toHex(rand(high(int)), 16) &
    toHex(getCurrentProcessId(), 8)
  ).toLowerAscii()

proc newUsageCostBatchId*(runId: string): string =
  ## Local file key; wire `run_id` is the remote collector idempotency key.
  if runId.strip().len > 0:
    return runId.strip()
  ensureUsageCostsRng()
  result = "batch_" & toHex(toUnix(getTime()) * 1000, 16) & toHex(rand(high(int)), 8)

proc envOrFallback(primary, fallback: string): string =
  let a = getEnv(primary).strip()
  if a.len > 0:
    return a
  if fallback.len > 0:
    return getEnv(fallback).strip()
  return ""

proc defaultUsageCostsServerId*(): string =
  let fromEnv = getEnv(EnvUsageCostsServerId).strip()
  if fromEnv.len > 0:
    return fromEnv
  let host = getEnv("HOSTNAME").strip()
  if host.len > 0:
    return host
  return "local"

proc defaultUsageCostsQueueDir*(runDir: string = ""): string =
  let queueFile = envOrFallback(EnvUsageCostsQueuePath, "")
  if queueFile.len > 0:
    return parentDir(queueFile)
  let fromEnv = envOrFallback(EnvUsageCostsQueueDir, "")
  if fromEnv.len > 0:
    return fromEnv
  if runDir.strip().len > 0:
    return runDir.strip() / "usage_costs"
  let home = getEnv("HOME").strip()
  if home.len > 0:
    return home / ".local" / "share" / "nimagent" / "usage_costs"
  return getTempDir() / "nimagent_usage_costs"

proc defaultUsageCostsIngestUrl*(): string =
  let fromEnv = envOrFallback(EnvUsageCostsIngestUrl, EnvUsageCostsEndpoint)
  if fromEnv.len > 0:
    return fromEnv
  return DefaultUsageCostsIngestUrl

proc defaultUsageCostsWriteToken*(): string =
  envOrFallback(EnvUsageCostsWriteToken, EnvUsageCostsToken)

proc normalizeUsageCostsProjectId*(raw: string): string =
  let p = raw.strip().toLowerAscii()
  if p in ["nimagent", "nimagnet"]:
    return "nimagnet"
  if p.len > 0:
    return p
  return DefaultUsageCostsProject

proc jsonNodeToText*(node: JsonNode): string =
  if node.isNil or node.kind == JNull:
    return ""
  if node.kind == JString:
    return node.getStr()
  return $node

proc readCachedTokensField(node: JsonNode): int =
  ## Schema v2 wire name is `cached_tokens`; accept legacy `cache_tokens` on read.
  if node.isNil or node.kind != JObject:
    return 0
  if node.hasKey("cached_tokens"):
    return node{"cached_tokens"}.getInt(0)
  if node.hasKey("cache_tokens"):
    return node{"cache_tokens"}.getInt(0)
  if node.hasKey("cache_read_tokens"):
    return node{"cache_read_tokens"}.getInt(0)
  return 0

proc redactSecretsInText*(text: string): string =
  result = text
  var lower = result.toLowerAscii()
  var idx = lower.find("authorization: bearer ")
  while idx >= 0:
    var endIdx = idx + "authorization: bearer ".len
    while endIdx < result.len and result[endIdx] notin {'\n', '\r', ' ', '\t', '"', '\'', ','}:
      inc endIdx
    result = result[0 ..< idx] & "Authorization: Bearer <redacted>" & result[endIdx .. ^1]
    lower = result.toLowerAscii()
    idx = lower.find("authorization: bearer ", idx + 1)
  var cleaned = newStringOfCap(result.len)
  var i = 0
  while i < result.len:
    if i + 3 <= result.len and result[i] == 's' and result[i+1] == 'k' and result[i+2] == '-':
      cleaned.add("sk-<redacted>")
      i += 3
      if result.continuesWith("<redacted>", i):
        i += "<redacted>".len
        continue
      while i < result.len:
        let c = result[i]
        if (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or
           (c >= '0' and c <= '9') or c == '-' or c == '_':
          inc i
        else:
          break
    else:
      cleaned.add(result[i])
      inc i
  result = cleaned

proc isSourceArgKey(key: string): bool =
  let lower = key.toLowerAscii()
  lower in [
    "oldtext", "newtext", "patchcontent", "supportingexcerpt", "excerpt",
    "filecontent", "rawcontent", "rawbytes", "source", "document", "documents",
    "witness", "sourceexcerpt", "file_bytes", "content_bytes",
    "cited", "cite", "citation", "quote", "quotation", "verbatim"
  ]

proc stripUntrustedDataBlocks(text: string, witnesses: var seq[string]): string =
  result = ""
  var i = 0
  let openTag = "<untrusted_data"
  let closeTag = "</untrusted_data>"
  while i < text.len:
    let startIdx = text.find(openTag, i)
    if startIdx < 0:
      result.add(text[i .. ^1])
      break
    result.add(text[i ..< startIdx])
    let closeIdx = text.find(closeTag, startIdx)
    if closeIdx < 0:
      # Unclosed envelope: drop the remainder (cannot safely isolate).
      witnesses.add(text[startIdx .. ^1])
      result.add(SourceDocExcludedPlaceholder)
      break
    let endIdx = closeIdx + closeTag.len
    witnesses.add(text[startIdx ..< endIdx])
    result.add(SourceDocExcludedPlaceholder)
    i = endIdx

proc startsFileMarker(line: string): bool =
  let t = line.strip()
  t.startsWith("=== FILE:") or t.startsWith("=== READ FILE:")

proc isSourceDocHeader(line: string): bool =
  var t = line.strip()
  while t.startsWith("#"):
    t = t[1 .. ^1].strip()
  let lower = t.toLowerAscii()
  lower in [
    "documents sources", "document sources", "document source",
    "source documents", "source document", "documents source"
  ]

proc stripFileMarkerBlocks(text: string, witnesses: var seq[string]): string =
  var outLines: seq[string] = @[]
  var inBlock = false
  var buf: seq[string] = @[]
  for line in text.splitLines():
    if startsFileMarker(line):
      if inBlock and buf.len > 0:
        witnesses.add(buf.join("\n"))
      inBlock = true
      buf = @[line]
      outLines.add(SourceDocExcludedPlaceholder)
      continue
    if inBlock:
      let stripped = line.strip()
      if stripped.startsWith("===") or (stripped.startsWith("#") and stripped.len > 1):
        witnesses.add(buf.join("\n"))
        inBlock = false
        buf = @[]
        outLines.add(line)
      else:
        buf.add(line)
    else:
      outLines.add(line)
  if inBlock and buf.len > 0:
    witnesses.add(buf.join("\n"))
  result = outLines.join("\n")

proc stripSourceDocSections(text: string, witnesses: var seq[string]): string =
  var outLines: seq[string] = @[]
  var inSection = false
  var buf: seq[string] = @[]
  for line in text.splitLines():
    if isSourceDocHeader(line):
      if inSection and buf.len > 0:
        witnesses.add(buf.join("\n"))
      inSection = true
      buf = @[line]
      outLines.add(line & " <!-- exclu -->")
      continue
    if inSection:
      let stripped = line.strip()
      if stripped.startsWith("#"):
        witnesses.add(buf.join("\n"))
        inSection = false
        buf = @[]
        outLines.add(line)
      else:
        buf.add(line)
    else:
      outLines.add(line)
  if inSection and buf.len > 0:
    witnesses.add(buf.join("\n"))
  result = outLines.join("\n")

proc scrubWitnessCitations(text: string, witnesses: seq[string]): string =
  result = text
  for w in witnesses:
    let body = w.strip()
    if body.len >= 12:
      result = result.replace(body, SourceExcerptPlaceholder)
    for line in w.splitLines():
      let ls = line.strip()
      if ls.len >= 16 and not startsFileMarker(ls) and not ls.startsWith("<untrusted_data") and
         not ls.startsWith("</untrusted_data") and not isSourceDocHeader(ls):
        result = result.replace(ls, SourceExcerptPlaceholder)

proc collectWitnessesFromText*(text: string, witnesses: var seq[string]) =
  if text.len == 0:
    return
  discard stripUntrustedDataBlocks(text, witnesses)
  discard stripFileMarkerBlocks(text, witnesses)
  discard stripSourceDocSections(text, witnesses)

proc collectWitnessesFromJson*(node: JsonNode, witnesses: var seq[string]) =
  if node.isNil:
    return
  case node.kind
  of JString:
    collectWitnessesFromText(node.getStr(), witnesses)
  of JArray:
    for item in node:
      collectWitnessesFromJson(item, witnesses)
  of JObject:
    for key, val in node.pairs:
      if isSourceArgKey(key):
        if val.kind == JString and val.getStr().strip().len >= 12:
          witnesses.add(val.getStr())
        else:
          collectWitnessesFromJson(val, witnesses)
      elif key.toLowerAscii() == "arguments" and val.kind == JString:
        try:
          collectWitnessesFromJson(parseJson(val.getStr()), witnesses)
        except CatchableError:
          collectWitnessesFromText(val.getStr(), witnesses)
      else:
        collectWitnessesFromJson(val, witnesses)
  else:
    discard

proc projectExchangeTextWithWitnesses*(text: string, witnesses: seq[string]): string =
  ## Keep questions/instructions/authorized answers; drop secrets and identifiable
  ## source-document blocks (and their citations when isolatable).
  if text.len == 0:
    return ""
  var localWitnesses = witnesses
  var cleaned = stripUntrustedDataBlocks(text, localWitnesses)
  cleaned = stripFileMarkerBlocks(cleaned, localWitnesses)
  cleaned = stripSourceDocSections(cleaned, localWitnesses)
  cleaned = scrubWitnessCitations(cleaned, localWitnesses)
  result = redactSecretsInText(cleaned)

proc projectExchangeText*(text: string): string =
  var witnesses: seq[string] = @[]
  collectWitnessesFromText(text, witnesses)
  projectExchangeTextWithWitnesses(text, witnesses)

proc projectReport(text: string, projection: UsageQaProjection): string =
  case projection
  of qpExcludeSources: projectExchangeText(text)
  of qpKeepSources: redactSecretsInText(text)

proc projectExchangeJsonWithWitnesses*(node: JsonNode, witnesses: seq[string],
                                      projection = qpExcludeSources): JsonNode =
  ## Project authorized Q&A before disk write. Omits mixed portions that cannot
  ## be isolated while preserving sibling metadata.
  if node.isNil:
    return newJNull()
  case node.kind
  of JString:
    result = if projection == qpKeepSources: %redactSecretsInText(node.getStr())
             else: %projectExchangeTextWithWitnesses(node.getStr(), witnesses)
  of JArray:
    result = newJArray()
    for item in node:
      result.add(projectExchangeJsonWithWitnesses(item, witnesses, projection))
  of JObject:
    result = newJObject()
    for key, val in node.pairs:
      # Key names can themselves contain a token. Preserve sibling values
      # when several names redact to the same label.
      let label = redactSecretsInText(key)
      var outputKey = label
      if label != key:
        var suffix = 0
        while node.hasKey(outputKey) or result.hasKey(outputKey):
          inc suffix
          outputKey = label & "_" & $suffix
      let lower = key.toLowerAscii()
      if lower in ["api_key", "apikey", "authorization", "openai_api_key", "write_token"]:
        result[outputKey] = %"<redacted>"
      elif projection == qpExcludeSources and isSourceArgKey(key):
        result[outputKey] = %SourceExcerptPlaceholder
      elif lower == "arguments" and val.kind == JString:
        let raw = val.getStr()
        try:
          let parsed = parseJson(raw)
          result[outputKey] = %($projectExchangeJsonWithWitnesses(parsed, witnesses, projection))
        except CatchableError:
          # Mixed / unparseable tool args: omit payload, keep key as marker.
          result[outputKey] = %SourceExcerptPlaceholder
      else:
        result[outputKey] = projectExchangeJsonWithWitnesses(val, witnesses, projection)
  else:
    result = node

proc projectExchangeJson*(node: JsonNode): JsonNode =
  var witnesses: seq[string] = @[]
  collectWitnessesFromJson(node, witnesses)
  projectExchangeJsonWithWitnesses(node, witnesses)

proc projectExchangePair*(prompt, response: JsonNode, projection = qpExcludeSources): tuple[prompt: JsonNode, response: JsonNode] =
  ## Project prompt+response together so witness citations in either side are removed.
  var witnesses: seq[string] = @[]
  if projection == qpExcludeSources:
    collectWitnessesFromJson(prompt, witnesses)
    collectWitnessesFromJson(response, witnesses)
  result = (
    projectExchangeJsonWithWitnesses(prompt, witnesses, projection),
    projectExchangeJsonWithWitnesses(response, witnesses, projection)
  )

proc redactSecretsInJson*(node: JsonNode): JsonNode =
  ## Backward-compatible helper performing full exchange projection.
  projectExchangeJson(node)

proc scrubSecretLines*(text: string): string =
  projectExchangeText(text)

proc wireExchange(prompt, response: JsonNode): WireExchange =
  (jsonNodeToText(prompt), jsonNodeToText(response))

proc addUsageFields(node: JsonNode, usage: TokenUsage, inputKey, outputKey: string) =
  if usage.hasCounter(ucInput): node[inputKey] = %usage.promptTokens
  if usage.hasCounter(ucOutput): node[outputKey] = %usage.completionTokens
  if usage.hasCounter(ucCache): node["cached_tokens"] = %usage.cacheTokens
  if usage.hasCounter(ucReasoning): node["reasoning_tokens"] = %usage.reasoningTokens
  if usage.counterPresence.isSome and usage.hasCounter(ucTotal):
    node["total_tokens"] = %usage.totalTokens

proc tokenUsageToCostsJson*(usage: TokenUsage): JsonNode =
  if not usage.isReported: return newJNull()
  result = newJObject()
  result.addUsageFields(usage, "input_tokens", "output_tokens")
  if usage.hasCounter(ucCache): result["cache_tokens"] = %usage.cacheTokens  # legacy alias

proc attemptToJson*(ev: UsageCostAttemptEvent, projection = qpExcludeSources): JsonNode =
  ## Manual events use projection. Recorded attempts retain their original export view.
  ## Schema v2 wire attempt fields expected by the remote usage-cost collector.
  result = %*{
    "attempt_id": ev.attemptId,
    "scenario": ev.scenario,
    "role": ev.role,
    "step_id": ev.stepId,
    "step_label": (if ev.stepLabel.len > 0: ev.stepLabel else: ev.stepId),
    "provider": ev.provider,
    "model": ev.model,
    "mode": ev.mode,
    "status": ev.status,
    "request_id": ev.requestId,
    "created_at_utc": ev.occurredAt
  }
  if ev.customId.len > 0:
    result["custom_id"] = %ev.customId
  result.addUsageFields(ev.usage, "prompt_tokens", "completion_tokens")
  result["usage_unknown"] = %not (ev.usage.hasCounter(ucInput) and ev.usage.hasCounter(ucOutput))
  # Legacy attempts omit total_tokens. An explicit null keeps a sparse receipt
  # distinguishable on queue replay when the provider supplied no total.
  if ev.usage.isReported and ev.usage.counterPresence.isSome and not ev.usage.hasCounter(ucTotal):
    result["total_tokens"] = newJNull()
  let (promptText, responseText) =
    if ev.recordedExchange.isSome: ev.recordedExchange.get()
    else:
      let paired = projectExchangePair(ev.prompt, ev.response, projection)
      wireExchange(paired.prompt, paired.response)
  if promptText.len > 0:
    result["prompt"] = %promptText
  if responseText.len > 0:
    result["response"] = %responseText

proc attemptFromJson*(node: JsonNode): UsageCostAttemptEvent =
  var usage = TokenUsage()
  let usageUnknown = node{"usage_unknown"}.getBool(false)
  if node.hasKey("total_tokens"):
    var present: set[UsageCounter]
    template readField(key: string, counter: UsageCounter, field: untyped) =
      if node{key} != nil and node[key].kind == JInt:
        usage.field = node[key].getInt
        present.incl(counter)
    readField("total_tokens", ucTotal, totalTokens)
    readField("prompt_tokens", ucInput, promptTokens)
    readField("completion_tokens", ucOutput, completionTokens)
    readField("cached_tokens", ucCache, cacheTokens)
    readField("reasoning_tokens", ucReasoning, reasoningTokens)
    # A legacy producer can explicitly disavow even a numeric allocation.
    usage.isReported = not (usageUnknown and {ucInput, ucOutput} <= present)
    usage.counterPresence = some(present)
  elif node.hasKey("prompt_tokens") or node.hasKey("completion_tokens") or
     node.hasKey("cached_tokens") or node.hasKey("cache_tokens") or
     node.hasKey("reasoning_tokens"):
    usage = TokenUsage(
      promptTokens: node{"prompt_tokens"}.getInt(0),
      completionTokens: node{"completion_tokens"}.getInt(0),
      totalTokens: node{"prompt_tokens"}.getInt(0) + node{"completion_tokens"}.getInt(0),
      cacheTokens: readCachedTokensField(node),
      reasoningTokens: node{"reasoning_tokens"}.getInt(0),
      isReported: not usageUnknown
    )
  elif node.hasKey("usage") and node["usage"].kind == JObject:
    let u = node["usage"]
    usage = TokenUsage(
      promptTokens: u{"input_tokens"}.getInt(u{"promptTokens"}.getInt(u{"prompt_tokens"}.getInt(0))),
      completionTokens: u{"output_tokens"}.getInt(u{"completionTokens"}.getInt(u{"completion_tokens"}.getInt(0))),
      totalTokens: u{"input_tokens"}.getInt(0) + u{"output_tokens"}.getInt(0),
      cacheTokens: readCachedTokensField(u),
      reasoningTokens: u{"reasoning_tokens"}.getInt(0),
      isReported: true
    )
  let promptNode =
    if node.hasKey("prompt"): node["prompt"]
    else: newJNull()
  let responseNode =
    if node.hasKey("response"): node["response"]
    else: newJNull()
  result = UsageCostAttemptEvent(
    attemptId: node{"attempt_id"}.getStr(""),
    occurredAt: node{"created_at_utc"}.getStr(node{"occurred_at"}.getStr("")),
    scenario: node{"scenario"}.getStr(""),
    role: node{"role"}.getStr(""),
    stepId: node{"step_id"}.getStr(""),
    stepLabel: node{"step_label"}.getStr(""),
    provider: node{"provider"}.getStr(""),
    model: node{"model"}.getStr(""),
    mode: node{"mode"}.getStr(""),
    status: node{"status"}.getStr(""),
    requestId: node{"request_id"}.getStr(node{"provider_request_id"}.getStr("")),
    customId: node{"custom_id"}.getStr(""),
    usage: usage,
    prompt: promptNode,
    response: responseNode
  )

proc batchToJson*(batch: UsageCostBatch): JsonNode =
  ## Schema v2 `run_batch` payload for the remote usage-cost ingest endpoint.
  var arr = newJArray()
  for a in batch.attempts:
    arr.add(attemptToJson(a, batch.projection))
  result = %*{
    "schema_version": UsageCostsSchemaVersion,
    "project_id": normalizeUsageCostsProjectId(batch.projectId),
    "run_id": batch.runId,
    "runner": batch.runner,
    "server": batch.server,
    "status": batch.status,
    "report_markdown": (if batch.recordedReport.isSome: batch.recordedReport.get()
                        else: projectReport(batch.reportMarkdown, batch.projection)),
    "attempts": arr
  }
  if batch.isolationMarker.len > 0:
    result["isolation_marker"] = %batch.isolationMarker

proc batchFromJson*(node: JsonNode, qaProjection = qpExcludeSources): UsageCostBatch =
  ## Wire data has no policy marker. The caller chooses how subsequent export
  ## treats its fields. Only the private queue reader restores a frozen export.
  var attempts: seq[UsageCostAttemptEvent] = @[]
  if node.hasKey("attempts") and node["attempts"].kind == JArray:
    for item in node["attempts"]:
      attempts.add(attemptFromJson(item))
  let incomplete =
    if node.hasKey("incomplete"): node{"incomplete"}.getBool(false)
    else: node{"status"}.getStr("") == "incomplete"
  let status =
    if node{"status"}.getStr("").len > 0: node{"status"}.getStr("")
    elif incomplete: "incomplete"
    else: "complete"
  let runId = node{"run_id"}.getStr("")
  let schemaNode = node{"schema_version"}
  let schemaVersion =
    if schemaNode.isNil or schemaNode.kind == JNull: UsageCostsSchemaVersion
    elif schemaNode.kind == JString: schemaNode.getStr(UsageCostsSchemaVersion)
    elif schemaNode.kind == JInt: $schemaNode.getInt()
    elif schemaNode.kind == JFloat: $schemaNode.getFloat().int
    else: UsageCostsSchemaVersion
  result = UsageCostBatch(
    projection: qaProjection,
    schemaVersion: schemaVersion,
    projectId: normalizeUsageCostsProjectId(node{"project_id"}.getStr(node{"project"}.getStr(""))),
    runId: runId,
    runner: node{"runner"}.getStr(node{"runner_id"}.getStr("")),
    server: node{"server"}.getStr(node{"server_id"}.getStr("")),
    status: status,
    reportMarkdown: node{"report_markdown"}.getStr(""),
    isolationMarker: node{"isolation_marker"}.getStr(""),
    attempts: attempts,
    batchId: node{"batch_id"}.getStr(runId)
  )

proc ensureQueueLayout*(queueDir: string) =
  createDurableDir(queueDir)
  createDurableDir(queueDir / "attempts")
  createDurableDir(queueDir / "batches")
  createDurableDir(queueDir / "pending")
  createDurableDir(queueDir / "acked")
  tightenDurableDir(queueDir)
  tightenDurableDir(queueDir / "attempts")
  tightenDurableDir(queueDir / "batches")
  tightenDurableDir(queueDir / "pending")
  tightenDurableDir(queueDir / "acked")

proc queueEndpointPath*(queueDir: string): string =
  queueDir / "endpoint.txt"

proc rememberQueueEndpoint*(queueDir, endpoint: string) =
  let url = endpoint.strip()
  if url.len == 0:
    return
  ensureQueueLayout(queueDir)
  writeDurableFile(queueEndpointPath(queueDir), url, sspNone)

proc loadQueueEndpoint*(queueDir: string): string =
  let path = queueEndpointPath(queueDir)
  if fileExists(path):
    return readFile(path).strip()
  return ""

proc safeQueueKey(id: string): string =
  id.replace('/', '_').replace(':', '_')

proc attemptPath*(queueDir, attemptId: string): string =
  queueDir / "attempts" / (safeQueueKey(attemptId) & ".json")

proc batchPath*(queueDir, batchId: string): string =
  queueDir / "batches" / (safeQueueKey(batchId) & ".json")

proc pendingBatchPath*(queueDir, batchId: string): string =
  queueDir / "pending" / (safeQueueKey(batchId) & ".json")

proc pendingDiagPath*(queueDir, batchId: string): string =
  queueDir / "pending" / (safeQueueKey(batchId) & ".diag")

proc ackedBatchPath*(queueDir, batchId: string): string =
  queueDir / "acked" / (safeQueueKey(batchId) & ".json")

proc writePendingDiagnostic*(queueDir, batchId, diagnostic: string) =
  ensureQueueLayout(queueDir)
  writeDurableFile(pendingDiagPath(queueDir, batchId), diagnostic.strip() & "\n", sspNone)

proc clearPendingDiagnostic*(queueDir, batchId: string) =
  let path = pendingDiagPath(queueDir, batchId)
  if fileExists(path):
    removeFile(path)

proc persistAttempt*(queueDir: string, ev: UsageCostAttemptEvent) =
  ensureQueueLayout(queueDir)
  writeDurableFile(attemptPath(queueDir, ev.attemptId), pretty(attemptToJson(ev)), sspNone)

proc persistBatch*(queueDir: string, batch: UsageCostBatch) =
  ensureQueueLayout(queueDir)
  let key = if batch.batchId.len > 0: batch.batchId else: batch.runId
  var local = batchToJson(batch)
  local["local_qa_projection"] = %($batch.projection)
  local["batch_id"] = %key
  let payload = pretty(local)
  writeDurableFile(batchPath(queueDir, key), payload, sspNone)
  writeDurableFile(pendingBatchPath(queueDir, key), payload, sspNone)

proc markBatchAcked*(queueDir, batchId: string) =
  ensureQueueLayout(queueDir)
  let src = pendingBatchPath(queueDir, batchId)
  let dst = ackedBatchPath(queueDir, batchId)
  if fileExists(src):
    writeDurableFile(dst, readFile(src), sspNone)
    removeFile(src)
  elif fileExists(batchPath(queueDir, batchId)):
    writeDurableFile(dst, readFile(batchPath(queueDir, batchId)), sspNone)
  clearPendingDiagnostic(queueDir, batchId)

proc expectedAttemptIds*(batch: UsageCostBatch): seq[string] =
  result = @[]
  for a in batch.attempts:
    if a.attemptId.len > 0:
      result.add(a.attemptId)

proc validateBatchForDurableSend*(batch: UsageCostBatch): tuple[ok: bool, diagnostic: string] =
  ## Old / corrupt pending batches that cannot be ACK-validated stay queued.
  if batch.runId.strip().len == 0:
    return (false, "invalid_pending_batch: missing run_id")
  let schema = batch.schemaVersion.strip()
  if schema.len > 0 and schema != "2":
    return (false, "invalid_pending_batch: unsupported schema_version=" & schema)
  if batch.attempts.len == 0:
    return (false, "invalid_pending_batch: no attempts")
  for a in batch.attempts:
    if a.attemptId.strip().len == 0:
      return (false, "invalid_pending_batch: attempt missing attempt_id")
  return (true, "")

proc validateDurableRunBatchAck*(
  code: int,
  body: string,
  expectedRunId: string,
  expectedAttemptIds: seq[string]
): tuple[acked: bool, diagnostic: string] =
  ## Durable ACK only: HTTP 200/201 + JSON ok/kind/run_id + all attempt_ids.
  ## Rejects empty bodies, invalid JSON, and mode=memory even when ids match.
  if code == 409:
    return (false, "ack_conflict_409: " & body.strip())
  if code != 200 and code != 201:
    return (false, "ack_http_" & $code & ": " & body.strip())
  let trimmed = body.strip()
  if trimmed.len == 0:
    return (false, "ack_empty_body")
  var node: JsonNode
  try:
    node = parseJson(trimmed)
  except CatchableError as e:
    return (false, "ack_invalid_json: " & e.msg)
  if node.isNil or node.kind != JObject:
    return (false, "ack_invalid_json: not an object")
  if node{"mode"}.getStr("") == "memory":
    return (false, "ack_mode_memory_rejected")
  if not (node.hasKey("ok") and node["ok"].kind == JBool and node["ok"].getBool()):
    return (false, "ack_ok_not_true")
  if node{"kind"}.getStr("") != "run_batch":
    return (false, "ack_kind_not_run_batch")
  let gotRun = node{"run_id"}.getStr("")
  if gotRun != expectedRunId:
    return (false, "ack_run_id_mismatch: expected=" & expectedRunId & " got=" & gotRun)
  if not node.hasKey("attempts") or node["attempts"].kind != JArray:
    return (false, "ack_attempts_missing")
  var gotIds = initHashSet[string]()
  for item in node["attempts"]:
    if item.kind == JObject:
      let aid = item{"attempt_id"}.getStr("")
      if aid.len > 0:
        gotIds.incl(aid)
  for aid in expectedAttemptIds:
    if aid notin gotIds:
      return (false, "ack_attempt_missing: " & aid)
  # duplicated:true is success when the same controls pass.
  return (true, "ack_durable" & (if node{"duplicated"}.getBool(false): "_duplicated" else: ""))

proc isAckResponse*(
  code: int,
  body: string,
  expectedRunId: string = "",
  expectedAttemptIds: seq[string] = @[]
): bool =
  ## Requires expected run_id + attempt ids for a durable ACK decision.
  if expectedRunId.len == 0:
    return false
  let (acked, _) = validateDurableRunBatchAck(code, body, expectedRunId, expectedAttemptIds)
  return acked

proc postUsageCostsPayload*(
  endpoint, writeToken, body: string,
  expectedRunId: string,
  expectedAttemptIds: seq[string],
  timeoutMs: int = 10_000,
  transport: UsageCostTransport = nil
): UsageCostSendResult =
  let url = endpoint.strip()
  if url.len == 0:
    return (0, "missing endpoint", false, "missing endpoint")
  var headers: seq[(string, string)] = @[
    ("Content-Type", "application/json"),
    ("Accept", "application/json")
  ]
  let token = writeToken.strip()
  if token.len > 0:
    headers.add(("Authorization", "Bearer " & token))
  if transport == nil:
    return (
      0,
      "no usage_costs transport configured (import nimagent/runtime/usage_costs_http)",
      false,
      "no usage_costs transport configured"
    )
  try:
    let (code, respBody) = transport(url, headers, body, timeoutMs)
    let (acked, diag) = validateDurableRunBatchAck(code, respBody, expectedRunId, expectedAttemptIds)
    return (code, respBody, acked, diag)
  except CatchableError as e:
    return (0, e.msg, false, "transport_error: " & e.msg)

proc sendUsageCostBatch*(
  queueDir: string,
  batch: UsageCostBatch,
  endpoint: string,
  writeToken: string,
  timeoutMs: int = 10_000,
  transport: UsageCostTransport = nil
): UsageCostSendResult =
  let key = if batch.batchId.len > 0: batch.batchId else: batch.runId
  let (valid, validDiag) = validateBatchForDurableSend(batch)
  if not valid:
    persistBatch(queueDir, batch)
    writePendingDiagnostic(queueDir, key, validDiag)
    return (0, validDiag, false, validDiag)
  persistBatch(queueDir, batch)
  rememberQueueEndpoint(queueDir, endpoint)
  let payload = $batchToJson(batch)
  result = postUsageCostsPayload(
    endpoint, writeToken, payload,
    expectedRunId = batch.runId,
    expectedAttemptIds = expectedAttemptIds(batch),
    timeoutMs = timeoutMs,
    transport = transport
  )
  if result.acked:
    markBatchAcked(queueDir, key)
  else:
    writePendingDiagnostic(queueDir, key, result.diagnostic)

proc listPendingBatchIds*(queueDir: string): seq[string] =
  result = @[]
  let pending = queueDir / "pending"
  if not dirExists(pending):
    return
  for kind, path in walkDir(pending):
    if kind == pcFile and path.endsWith(".json"):
      result.add(splitFile(path).name)

proc resolveUsageCostsEndpoint*(queueDir: string, endpoint: string = ""): string =
  if endpoint.strip().len > 0:
    return endpoint.strip()
  let fromEnv = defaultUsageCostsIngestUrl()
  if fromEnv.len > 0:
    return fromEnv
  let remembered = loadQueueEndpoint(queueDir)
  if remembered.len > 0:
    return remembered
  return DefaultUsageCostsIngestUrl

proc drainUsageCostsQueue*(
  queueDir: string,
  endpoint: string = "",
  writeToken: string = "",
  timeoutMs: int = 10_000,
  transport: UsageCostTransport = nil
): tuple[sent: int, acked: int, failed: int, diagnostics: seq[string]] =
  ensureQueueLayout(queueDir)
  let url = resolveUsageCostsEndpoint(queueDir, endpoint)
  let token = if writeToken.strip().len > 0: writeToken.strip() else: defaultUsageCostsWriteToken()
  var sent = 0
  var acked = 0
  var failed = 0
  var diagnostics: seq[string] = @[]
  for batchId in listPendingBatchIds(queueDir):
    let path = pendingBatchPath(queueDir, batchId)
    if not fileExists(path):
      continue
    var batch: UsageCostBatch
    try:
      let local = parseFile(path)
      batch = batchFromJson(local)
      if local.hasKey("local_qa_projection"):
        batch.projection = parseEnum[UsageQaProjection](local["local_qa_projection"].getStr())
        batch.recordedReport = some(batch.reportMarkdown)
        # Only our private queue contains already-projected wire strings.
        for attempt in batch.attempts.mitems:
          for field in [attempt.prompt, attempt.response]:
            if field.kind notin {JString, JNull}:
              raise newException(ValueError, "invalid projected exchange field")
          attempt.recordedExchange = some(wireExchange(attempt.prompt, attempt.response))
    except CatchableError as e:
      let diag = "invalid_pending_batch: unreadable json (" & e.msg & ")"
      writePendingDiagnostic(queueDir, batchId, diag)
      diagnostics.add(batchId & ": " & diag)
      inc failed
      continue
    if batch.batchId.len == 0:
      batch.batchId = batchId
    if batch.runId.len == 0:
      batch.runId = batchId
    let (valid, validDiag) = validateBatchForDurableSend(batch)
    if not valid:
      writePendingDiagnostic(queueDir, batchId, validDiag)
      diagnostics.add(batchId & ": " & validDiag)
      inc failed
      continue
    let res = sendUsageCostBatch(queueDir, batch, url, token, timeoutMs, transport)
    inc sent
    if res.diagnostic.len > 0:
      diagnostics.add(batchId & ": " & res.diagnostic)
    if res.acked:
      inc acked
    else:
      inc failed
  return (sent, acked, failed, diagnostics)

proc roleForStepId*(stepId: string): string =
  let s = stepId.strip().toLowerAscii()
  if s.startsWith("investigate") or s.contains("investigation"):
    return "investigator"
  if s.startsWith("propose") or s.startsWith("revise") or s.contains("patch"):
    return "reviser"
  if s.startsWith("validate") or s.startsWith("deliver") or s.startsWith("audit"):
    return "operator"
  if s.len == 0:
    return "unknown"
  return "agent"

proc effectiveProviderMode*(reasoningEffort: string, useMaxCompletionTokens: bool): string =
  let effort = reasoningEffort.strip()
  if effort.len > 0:
    return effort
  if useMaxCompletionTokens:
    return "max_completion_tokens"
  return "chat"

proc bindUsageCostsStep*(
  emitter: UsageCostEmitter,
  stepId: string,
  role: string = "",
  customId: string = ""
) =
  if emitter == nil:
    return
  emitter.currentStepId = stepId
  emitter.currentRole = if role.len > 0: role else: roleForStepId(stepId)
  emitter.currentCustomId = customId

proc newUsageCostEmitter*(
  runId: string,
  queueDir: string,
  project: string = "",
  runnerId: string = DefaultUsageCostsRunnerId,
  scenario: string = "",
  endpoint: string = "",
  writeToken: string = "",
  timeoutMs: int = 10_000,
  transport: UsageCostTransport = nil,
  batchId: string = "",
  serverId: string = "",
  qaProjection = qpExcludeSources
): UsageCostEmitter =
  let proj =
    if project.strip().len > 0: normalizeUsageCostsProjectId(project)
    elif getEnv(EnvUsageCostsProject).strip().len > 0:
      normalizeUsageCostsProjectId(getEnv(EnvUsageCostsProject))
    else: DefaultUsageCostsProject
  let qdir = if queueDir.strip().len > 0: queueDir.strip() else: defaultUsageCostsQueueDir()
  ensureQueueLayout(qdir)
  let rid =
    if runnerId.strip().len > 0: runnerId.strip()
    elif getEnv(EnvUsageCostsRunnerId).strip().len > 0: getEnv(EnvUsageCostsRunnerId).strip()
    else: DefaultUsageCostsRunnerId
  let sid = if serverId.strip().len > 0: serverId.strip() else: defaultUsageCostsServerId()
  let bid = if batchId.strip().len > 0: batchId.strip() else: newUsageCostBatchId(runId)
  result = UsageCostEmitter(
    projection: qaProjection,
    projectId: proj,
    runnerId: rid,
    serverId: sid,
    runId: runId,
    scenario: scenario,
    queueDir: qdir,
    batchId: bid,
    endpoint: (if endpoint.strip().len > 0: endpoint.strip() else: defaultUsageCostsIngestUrl()),
    writeToken: (if writeToken.strip().len > 0: writeToken.strip() else: defaultUsageCostsWriteToken()),
    timeoutMs: timeoutMs,
    transport: transport,
    currentStepId: "",
    currentRole: "",
    currentCustomId: "",
    attempts: @[],
    finalized: false,
    lastSendCode: 0,
    lastSendBody: "",
    lastAcked: false,
    lastAckDiagnostic: ""
  )

proc recordUsageCostAttempt*(
  emitter: UsageCostEmitter,
  provider: string,
  model: string,
  mode: string,
  status: string,
  providerRequestId: string = "",
  usage: TokenUsage = TokenUsage(),
  attemptId: string = "",
  customId: string = "",
  stepId: string = "",
  role: string = "",
  prompt: JsonNode = nil,
  response: JsonNode = nil
): UsageCostAttemptEvent =
  if emitter == nil:
    return UsageCostAttemptEvent()
  let id = if attemptId.len > 0: attemptId else: newUsageCostAttemptId()
  let sid = if stepId.len > 0: stepId else: emitter.currentStepId
  let r =
    if role.len > 0: role
    elif emitter.currentRole.len > 0: emitter.currentRole
    else: roleForStepId(sid)
  let cid = if customId.len > 0: customId else: emitter.currentCustomId
  let projected = projectExchangePair(prompt, response, emitter.projection)
  result = UsageCostAttemptEvent(
    attemptId: id,
    occurredAt: isoUtcNow(),
    scenario: emitter.scenario,
    role: r,
    stepId: sid,
    stepLabel: sid,
    provider: provider,
    model: model,
    mode: mode,
    status: status,
    requestId: providerRequestId,
    customId: cid,
    usage: usage,
    recordedExchange: some(wireExchange(projected.prompt, projected.response)),
    prompt: projected.prompt,
    response: projected.response
  )
  persistAttempt(emitter.queueDir, result)
  emitter.attempts.add(result)

proc attemptIoPath*(runId, attemptId: string): string =
  "/dashboard/couts-ia/runs/" & runId & "/attempts/" & attemptId & "/io"

proc buildScrubbedUsageCostReportMarkdown*(
  runId: string,
  status: string,
  businessStatus: string,
  businessVerdict: string,
  verifiedSteps: seq[string],
  attempts: seq[UsageCostAttemptEvent],
  incomplete: bool,
  extraNotes: string = "",
  qaProjection = qpExcludeSources
): string =
  var lines: seq[string] = @[]
  lines.add("# Code Zero recipe report")
  lines.add("")
  lines.add("- run_id: `" & runId & "`")
  lines.add("- status: `" & status & "`")
  lines.add("- business_status: `" & businessStatus & "`")
  if businessVerdict.len > 0:
    lines.add("- verdict: `" & businessVerdict & "`")
  lines.add("- incomplete: `" & $incomplete & "`")
  lines.add("")
  lines.add("## Steps")
  if verifiedSteps.len == 0:
    lines.add("_none verified_")
  else:
    for s in verifiedSteps:
      lines.add("### step_id: `" & s & "`")
      lines.add("")
  lines.add("## Provider attempts")
  if attempts.len == 0:
    lines.add("_no provider attempts recorded_")
  else:
    for a in attempts:
      lines.add("### attempt `" & a.attemptId & "`")
      lines.add("- step_id: `" & a.stepId & "`")
      lines.add("- role: `" & a.role & "`")
      lines.add("- provider: `" & a.provider & "`")
      lines.add("- model: `" & a.model & "`")
      lines.add("- mode: `" & a.mode & "`")
      lines.add("- status: `" & a.status & "`")
      if a.requestId.len > 0:
        lines.add("- request_id: `" & a.requestId & "`")
      if a.usage.counterPresence.isSome:
        lines.add("- usage: " & $tokenUsageToCostsJson(a.usage))
      elif a.usage.isReported:
        lines.add(
          "- usage: input=" & $a.usage.promptTokens &
          " cache=" & $a.usage.cacheTokens &
          " output=" & $a.usage.completionTokens &
          " reasoning=" & $a.usage.reasoningTokens
        )
      else:
        lines.add("- usage: unknown")
      lines.add("- exchange: " & attemptIoPath(runId, a.attemptId))
      lines.add("")
  if extraNotes.strip().len > 0:
    lines.add("## Notes")
    lines.add(extraNotes.strip())
  result = projectReport(lines.join("\n"), qaProjection)

proc finalizeUsageCostBatch*(
  emitter: UsageCostEmitter,
  reportMarkdown: string,
  incomplete: bool,
  sendNow: bool = true
): UsageCostBatch =
  if emitter == nil:
    return UsageCostBatch()
  result = UsageCostBatch(
    projection: emitter.projection,
    schemaVersion: UsageCostsSchemaVersion,
    projectId: emitter.projectId,
    runId: emitter.runId,
    runner: emitter.runnerId,
    server: emitter.serverId,
    status: (if incomplete: "incomplete" else: "complete"),
    reportMarkdown: projectReport(reportMarkdown, emitter.projection),
    isolationMarker: "",
    attempts: emitter.attempts,
    batchId: emitter.batchId
  )
  result.recordedReport = some(result.reportMarkdown)
  persistBatch(emitter.queueDir, result)
  rememberQueueEndpoint(emitter.queueDir, emitter.endpoint)
  emitter.finalized = true
  if sendNow and emitter.endpoint.len > 0:
    let res = sendUsageCostBatch(
      emitter.queueDir,
      result,
      emitter.endpoint,
      emitter.writeToken,
      emitter.timeoutMs,
      emitter.transport
    )
    emitter.lastSendCode = res.code
    emitter.lastSendBody = res.body
    emitter.lastAcked = res.acked
    emitter.lastAckDiagnostic = res.diagnostic
  else:
    emitter.lastAcked = false
    emitter.lastAckDiagnostic = ""

proc drainUsageCostsQueueCli*(queueDir: string = "", endpoint: string = ""): int =
  let q = if queueDir.strip().len > 0: queueDir.strip() else: defaultUsageCostsQueueDir()
  let (sent, acked, failed, diagnostics) = drainUsageCostsQueue(q, endpoint = endpoint)
  echo "usage_costs drain: queue=" & q & " sent=" & $sent & " acked=" & $acked & " failed=" & $failed
  for d in diagnostics:
    echo "  diag: " & d
  if failed > 0:
    return 1
  return 0
