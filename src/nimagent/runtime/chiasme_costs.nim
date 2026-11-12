## nimagent - Chiasme AI-cost emitter (schema lot 2, persist-before-send)
## =====================================================================
## Opt-in module. Records provider attempts, then posts one versioned run batch
## per `run_id` to `CHIASME_AI_COST_INGEST_URL` with `CHIASME_AI_COST_WRITE_TOKEN`.
##
## Contract: docs/eloise_autonomy/ai_costs_registry_lot2.md
##   POST https://api.chiasme.art/api/ai-costs/ingest
##   project_id = nimagnet (alias nimagent accepted by server)
##
## Includes recipe prompts/responses (Chiasme layouts them). Redacts API keys.
## Excludes Codex/Cursor consumption. OpenAI key never leaves the VPS.

import std/[os, json, strutils, times, random]

import ../messages

const
  CostsSchemaVersion* = "2"
  DefaultIngestUrl* = "https://api.chiasme.art/api/ai-costs/ingest"
  EnvCostsIngestUrl* = "CHIASME_AI_COST_INGEST_URL"
  EnvCostsWriteToken* = "CHIASME_AI_COST_WRITE_TOKEN"
  EnvCostsQueuePath* = "CHIASME_AI_COST_QUEUE_PATH"
  EnvCostsQueueDir* = "CHIASME_AI_COST_QUEUE_DIR" ## optional dir override (legacy)
  EnvCostsServerId* = "CHIASME_AI_COST_SERVER_ID"
  EnvCostsRunnerId* = "CHIASME_AI_COST_RUNNER_ID"
  EnvCostsProject* = "CHIASME_AI_COST_PROJECT"
  ## Legacy aliases from early Nim emitter draft
  EnvLegacyEndpoint* = "CHIASME_COSTS_ENDPOINT"
  EnvLegacyToken* = "CHIASME_COSTS_WRITE_TOKEN"
  EnvLegacyQueueDir* = "CHIASME_COSTS_QUEUE_DIR"
  DefaultCostsProject* = "nimagnet"
  DefaultRunnerId* = "code_zero"

type
  CostsTransport* = proc(
    url: string,
    headers: seq[(string, string)],
    body: string,
    timeoutMs: int
  ): tuple[code: int, body: string] {.closure.}

  CostsAttemptEvent* = object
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

  CostsRecipeBatch* = object
    schemaVersion*: string
    projectId*: string
    runId*: string
    runner*: string
    server*: string
    status*: string          ## complete | incomplete
    reportMarkdown*: string
    isolationMarker*: string
    attempts*: seq[CostsAttemptEvent]
    batchId*: string         ## local persistence key (= run_id typically)

  CostsEmitter* = ref object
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
    transport*: CostsTransport
    currentStepId*: string
    currentRole*: string
    currentCustomId*: string
    attempts*: seq[CostsAttemptEvent]
    finalized*: bool
    lastSendCode*: int
    lastSendBody*: string
    lastAcked*: bool

proc isoUtcNow*(): string =
  let t = now().utc()
  result = t.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

var costsIdSeeded {.threadvar.}: bool

proc ensureCostsRng() =
  if not costsIdSeeded:
    randomize()
    costsIdSeeded = true

proc newCostsAttemptId*(): string =
  ensureCostsRng()
  let ms = toUnix(getTime()) * 1000
  result = (
    "nimagnet:" &
    toHex(ms, 16) &
    toHex(rand(high(int)), 16) &
    toHex(getCurrentProcessId(), 8)
  ).toLowerAscii()

proc newCostsBatchId*(runId: string): string =
  ## Local file key; wire `run_id` is the idempotency key for Chiasme.
  if runId.strip().len > 0:
    return runId.strip()
  ensureCostsRng()
  result = "batch_" & toHex(toUnix(getTime()) * 1000, 16) & toHex(rand(high(int)), 8)

proc envOrLegacy(primary, legacy: string): string =
  let a = getEnv(primary).strip()
  if a.len > 0: return a
  return getEnv(legacy).strip()

proc defaultCostsServerId*(): string =
  let fromEnv = getEnv(EnvCostsServerId).strip()
  if fromEnv.len > 0: return fromEnv
  let host = getEnv("HOSTNAME").strip()
  if host.len > 0: return host
  return "local"

proc defaultCostsQueueDir*(runDir: string = ""): string =
  let queueFile = envOrLegacy(EnvCostsQueuePath, "")
  if queueFile.len > 0:
    return parentDir(queueFile)
  let fromEnv = envOrLegacy(EnvCostsQueueDir, EnvLegacyQueueDir)
  if fromEnv.len > 0:
    return fromEnv
  if runDir.strip().len > 0:
    return runDir.strip() / "chiasme_costs"
  let home = getEnv("HOME").strip()
  if home.len > 0:
    return home / ".local" / "share" / "nimagent" / "chiasme_costs"
  return getTempDir() / "nimagent_chiasme_costs"

proc defaultCostsIngestUrl*(): string =
  let fromEnv = envOrLegacy(EnvCostsIngestUrl, EnvLegacyEndpoint)
  if fromEnv.len > 0: return fromEnv
  return DefaultIngestUrl

proc defaultCostsWriteToken*(): string =
  envOrLegacy(EnvCostsWriteToken, EnvLegacyToken)

proc normalizeProjectId*(raw: string): string =
  let p = raw.strip().toLowerAscii()
  if p in ["nimagent", "nimagnet"]:
    return "nimagnet"
  if p.len > 0: return p
  return DefaultCostsProject

proc jsonNodeToText*(node: JsonNode): string =
  if node.isNil or node.kind == JNull:
    return ""
  if node.kind == JString:
    return node.getStr()
  return $node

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

proc redactSecretsInJson*(node: JsonNode): JsonNode =
  if node.isNil:
    return newJNull()
  case node.kind
  of JString:
    result = %redactSecretsInText(node.getStr())
  of JArray:
    result = newJArray()
    for item in node:
      result.add(redactSecretsInJson(item))
  of JObject:
    result = newJObject()
    for key, val in node.pairs:
      let lower = key.toLowerAscii()
      if lower in ["api_key", "apikey", "authorization", "openai_api_key", "write_token"]:
        result[key] = %"<redacted>"
      else:
        result[key] = redactSecretsInJson(val)
  else:
    result = node

proc scrubSecretLines*(text: string): string =
  redactSecretsInText(text)

proc attemptToJson*(ev: CostsAttemptEvent): JsonNode =
  ## Lot-2 attempt fields expected by Chiasme ingest.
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
  if ev.usage.isReported:
    result["prompt_tokens"] = %ev.usage.promptTokens
    result["completion_tokens"] = %ev.usage.completionTokens
    result["usage_unknown"] = %false
    if ev.usage.cacheTokens > 0:
      result["cache_tokens"] = %ev.usage.cacheTokens
    if ev.usage.reasoningTokens > 0:
      result["reasoning_tokens"] = %ev.usage.reasoningTokens
  else:
    result["usage_unknown"] = %true
  let promptText = redactSecretsInText(jsonNodeToText(ev.prompt))
  let responseText = redactSecretsInText(jsonNodeToText(ev.response))
  if promptText.len > 0:
    result["prompt"] = %promptText
  if responseText.len > 0:
    result["response"] = %responseText

proc attemptFromJson*(node: JsonNode): CostsAttemptEvent =
  var usage = TokenUsage()
  let usageUnknown = node{"usage_unknown"}.getBool(false)
  if node.hasKey("prompt_tokens") or node.hasKey("completion_tokens"):
    usage = TokenUsage(
      promptTokens: node{"prompt_tokens"}.getInt(0),
      completionTokens: node{"completion_tokens"}.getInt(0),
      totalTokens: node{"prompt_tokens"}.getInt(0) + node{"completion_tokens"}.getInt(0),
      cacheTokens: node{"cache_tokens"}.getInt(0),
      reasoningTokens: node{"reasoning_tokens"}.getInt(0),
      isReported: not usageUnknown
    )
  elif node.hasKey("usage") and node["usage"].kind == JObject:
    let u = node["usage"]
    usage = TokenUsage(
      promptTokens: u{"input_tokens"}.getInt(u{"promptTokens"}.getInt(0)),
      completionTokens: u{"output_tokens"}.getInt(u{"completionTokens"}.getInt(0)),
      totalTokens: u{"input_tokens"}.getInt(0) + u{"output_tokens"}.getInt(0),
      cacheTokens: u{"cache_tokens"}.getInt(0),
      reasoningTokens: u{"reasoning_tokens"}.getInt(0),
      isReported: true
    )
  let promptNode =
    if node.hasKey("prompt"):
      if node["prompt"].kind == JString: node["prompt"]
      else: node["prompt"]
    else: newJNull()
  let responseNode =
    if node.hasKey("response"): node["response"]
    else: newJNull()
  result = CostsAttemptEvent(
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

proc batchToJson*(batch: CostsRecipeBatch): JsonNode =
  ## Lot-2 run_batch payload for POST /api/ai-costs/ingest.
  var arr = newJArray()
  for a in batch.attempts:
    arr.add(attemptToJson(a))
  result = %*{
    "schema_version": CostsSchemaVersion,
    "project_id": normalizeProjectId(batch.projectId),
    "run_id": batch.runId,
    "runner": batch.runner,
    "server": batch.server,
    "status": batch.status,
    "report_markdown": batch.reportMarkdown,
    "attempts": arr
  }
  if batch.isolationMarker.len > 0:
    result["isolation_marker"] = %batch.isolationMarker

proc batchFromJson*(node: JsonNode): CostsRecipeBatch =
  var attempts: seq[CostsAttemptEvent] = @[]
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
  result = CostsRecipeBatch(
    schemaVersion: node{"schema_version"}.getStr(CostsSchemaVersion),
    projectId: normalizeProjectId(node{"project_id"}.getStr(node{"project"}.getStr(""))),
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
  createDir(queueDir)
  createDir(queueDir / "attempts")
  createDir(queueDir / "batches")
  createDir(queueDir / "pending")
  createDir(queueDir / "acked")

proc queueEndpointPath*(queueDir: string): string =
  queueDir / "endpoint.txt"

proc rememberQueueEndpoint*(queueDir, endpoint: string) =
  let url = endpoint.strip()
  if url.len == 0:
    return
  ensureQueueLayout(queueDir)
  writeFile(queueEndpointPath(queueDir), url)

proc loadQueueEndpoint*(queueDir: string): string =
  let path = queueEndpointPath(queueDir)
  if fileExists(path):
    return readFile(path).strip()
  return ""

proc attemptPath*(queueDir, attemptId: string): string =
  let safe = attemptId.replace('/', '_').replace(':', '_')
  queueDir / "attempts" / (safe & ".json")

proc batchPath*(queueDir, batchId: string): string =
  let safe = batchId.replace('/', '_').replace(':', '_')
  queueDir / "batches" / (safe & ".json")

proc pendingBatchPath*(queueDir, batchId: string): string =
  let safe = batchId.replace('/', '_').replace(':', '_')
  queueDir / "pending" / (safe & ".json")

proc ackedBatchPath*(queueDir, batchId: string): string =
  let safe = batchId.replace('/', '_').replace(':', '_')
  queueDir / "acked" / (safe & ".json")

proc persistAttempt*(queueDir: string, ev: CostsAttemptEvent) =
  ensureQueueLayout(queueDir)
  writeFile(attemptPath(queueDir, ev.attemptId), pretty(attemptToJson(ev)))

proc persistBatch*(queueDir: string, batch: CostsRecipeBatch) =
  ensureQueueLayout(queueDir)
  let key = if batch.batchId.len > 0: batch.batchId else: batch.runId
  let payload = pretty(batchToJson(batch))
  writeFile(batchPath(queueDir, key), payload)
  writeFile(pendingBatchPath(queueDir, key), payload)

proc markBatchAcked*(queueDir, batchId: string) =
  ensureQueueLayout(queueDir)
  let src = pendingBatchPath(queueDir, batchId)
  let dst = ackedBatchPath(queueDir, batchId)
  if fileExists(src):
    writeFile(dst, readFile(src))
    removeFile(src)
  elif fileExists(batchPath(queueDir, batchId)):
    writeFile(dst, readFile(batchPath(queueDir, batchId)))

proc isAckResponse*(code: int, body: string): bool =
  ## 200/201 with ok, or duplicated replay, counts as ACK (lot stays until then).
  if code != 200 and code != 201:
    return false
  let trimmed = body.strip()
  if trimmed.len == 0:
    return true
  try:
    let node = parseJson(trimmed)
    if node.kind == JObject:
      if node.hasKey("duplicated") and node["duplicated"].getBool(false):
        return true
      if node.hasKey("ok") and node["ok"].kind == JBool:
        return node["ok"].getBool()
      if node.hasKey("acked") and node["acked"].kind == JBool:
        return node["acked"].getBool()
  except CatchableError:
    discard
  return true

proc postCostsPayload*(
  endpoint, writeToken, body: string,
  timeoutMs: int = 10_000,
  transport: CostsTransport = nil
): tuple[code: int, body: string, acked: bool] =
  let url = endpoint.strip()
  if url.len == 0:
    return (0, "missing endpoint", false)
  var headers: seq[(string, string)] = @[
    ("Content-Type", "application/json"),
    ("Accept", "application/json")
  ]
  let token = writeToken.strip()
  if token.len > 0:
    headers.add(("Authorization", "Bearer " & token))
  if transport == nil:
    return (0, "no costs transport configured (import nimagent/runtime/chiasme_costs_http)", false)
  try:
    let (code, respBody) = transport(url, headers, body, timeoutMs)
    return (code, respBody, isAckResponse(code, respBody))
  except CatchableError as e:
    return (0, e.msg, false)

proc sendBatch*(
  queueDir: string,
  batch: CostsRecipeBatch,
  endpoint: string,
  writeToken: string,
  timeoutMs: int = 10_000,
  transport: CostsTransport = nil
): tuple[code: int, body: string, acked: bool] =
  persistBatch(queueDir, batch)
  rememberQueueEndpoint(queueDir, endpoint)
  let payload = $batchToJson(batch)
  result = postCostsPayload(endpoint, writeToken, payload, timeoutMs, transport)
  let key = if batch.batchId.len > 0: batch.batchId else: batch.runId
  if result.acked:
    markBatchAcked(queueDir, key)

proc listPendingBatchIds*(queueDir: string): seq[string] =
  result = @[]
  let pending = queueDir / "pending"
  if not dirExists(pending):
    return
  for kind, path in walkDir(pending):
    if kind == pcFile and path.endsWith(".json"):
      result.add(splitFile(path).name)

proc resolveCostsEndpoint*(queueDir: string, endpoint: string = ""): string =
  if endpoint.strip().len > 0:
    return endpoint.strip()
  let fromEnv = defaultCostsIngestUrl()
  if fromEnv.len > 0 and fromEnv != DefaultIngestUrl:
    return fromEnv
  let remembered = loadQueueEndpoint(queueDir)
  if remembered.len > 0:
    return remembered
  return DefaultIngestUrl

proc drainCostsQueue*(
  queueDir: string,
  endpoint: string = "",
  writeToken: string = "",
  timeoutMs: int = 10_000,
  transport: CostsTransport = nil
): tuple[sent: int, acked: int, failed: int] =
  ensureQueueLayout(queueDir)
  let url = resolveCostsEndpoint(queueDir, endpoint)
  let token = if writeToken.strip().len > 0: writeToken.strip() else: defaultCostsWriteToken()
  var sent = 0
  var acked = 0
  var failed = 0
  for batchId in listPendingBatchIds(queueDir):
    let path = pendingBatchPath(queueDir, batchId)
    if not fileExists(path):
      continue
    var batch = batchFromJson(parseFile(path))
    if batch.batchId.len == 0:
      batch.batchId = batchId
    let res = sendBatch(queueDir, batch, url, token, timeoutMs, transport)
    inc sent
    if res.acked: inc acked
    else: inc failed
  return (sent, acked, failed)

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

proc bindCostsStep*(emitter: CostsEmitter, stepId: string, role: string = "", customId: string = "") =
  if emitter == nil:
    return
  emitter.currentStepId = stepId
  emitter.currentRole = if role.len > 0: role else: roleForStepId(stepId)
  emitter.currentCustomId = customId

proc newCostsEmitter*(
  runId: string,
  queueDir: string,
  project: string = "",
  runnerId: string = DefaultRunnerId,
  scenario: string = "",
  endpoint: string = "",
  writeToken: string = "",
  timeoutMs: int = 10_000,
  transport: CostsTransport = nil,
  batchId: string = "",
  serverId: string = ""
): CostsEmitter =
  let proj =
    if project.strip().len > 0: normalizeProjectId(project)
    elif getEnv(EnvCostsProject).strip().len > 0: normalizeProjectId(getEnv(EnvCostsProject))
    else: DefaultCostsProject
  let qdir = if queueDir.strip().len > 0: queueDir.strip() else: defaultCostsQueueDir()
  ensureQueueLayout(qdir)
  let rid = if runnerId.strip().len > 0: runnerId.strip()
            elif getEnv(EnvCostsRunnerId).strip().len > 0: getEnv(EnvCostsRunnerId).strip()
            else: DefaultRunnerId
  let sid = if serverId.strip().len > 0: serverId.strip() else: defaultCostsServerId()
  let bid = if batchId.strip().len > 0: batchId.strip() else: newCostsBatchId(runId)
  result = CostsEmitter(
    projectId: proj,
    runnerId: rid,
    serverId: sid,
    runId: runId,
    scenario: scenario,
    queueDir: qdir,
    batchId: bid,
    endpoint: (if endpoint.strip().len > 0: endpoint.strip() else: defaultCostsIngestUrl()),
    writeToken: (if writeToken.strip().len > 0: writeToken.strip() else: defaultCostsWriteToken()),
    timeoutMs: timeoutMs,
    transport: transport,
    currentStepId: "",
    currentRole: "",
    currentCustomId: "",
    attempts: @[],
    finalized: false,
    lastSendCode: 0,
    lastSendBody: "",
    lastAcked: false
  )

proc recordProviderAttempt*(
  emitter: CostsEmitter,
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
): CostsAttemptEvent =
  if emitter == nil:
    return CostsAttemptEvent()
  let id = if attemptId.len > 0: attemptId else: newCostsAttemptId()
  let sid = if stepId.len > 0: stepId else: emitter.currentStepId
  let r = if role.len > 0: role elif emitter.currentRole.len > 0: emitter.currentRole else: roleForStepId(sid)
  let cid = if customId.len > 0: customId else: emitter.currentCustomId
  result = CostsAttemptEvent(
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
    prompt: redactSecretsInJson(prompt),
    response: redactSecretsInJson(response)
  )
  persistAttempt(emitter.queueDir, result)
  emitter.attempts.add(result)

proc buildScrubbedRecipeMarkdown*(
  runId: string,
  status: string,
  businessStatus: string,
  businessVerdict: string,
  verifiedSteps: seq[string],
  attempts: seq[CostsAttemptEvent],
  incomplete: bool,
  extraNotes: string = ""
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
      if a.usage.isReported:
        lines.add(
          "- usage: input=" & $a.usage.promptTokens &
          " cache=" & $a.usage.cacheTokens &
          " output=" & $a.usage.completionTokens &
          " reasoning=" & $a.usage.reasoningTokens
        )
      else:
        lines.add("- usage: unknown")
      lines.add("")
  if extraNotes.strip().len > 0:
    lines.add("## Notes")
    lines.add(scrubSecretLines(extraNotes.strip()))
  result = scrubSecretLines(lines.join("\n"))

proc finalizeRecipeBatch*(
  emitter: CostsEmitter,
  reportMarkdown: string,
  incomplete: bool,
  sendNow: bool = true
): CostsRecipeBatch =
  if emitter == nil:
    return CostsRecipeBatch()
  result = CostsRecipeBatch(
    schemaVersion: CostsSchemaVersion,
    projectId: emitter.projectId,
    runId: emitter.runId,
    runner: emitter.runnerId,
    server: emitter.serverId,
    status: (if incomplete: "incomplete" else: "complete"),
    reportMarkdown: scrubSecretLines(reportMarkdown),
    isolationMarker: "",
    attempts: emitter.attempts,
    batchId: emitter.batchId
  )
  persistBatch(emitter.queueDir, result)
  rememberQueueEndpoint(emitter.queueDir, emitter.endpoint)
  emitter.finalized = true
  if sendNow and emitter.endpoint.len > 0:
    let res = sendBatch(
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
  else:
    emitter.lastAcked = false

proc drainCostsQueueCli*(queueDir: string = ""): int =
  let q = if queueDir.strip().len > 0: queueDir.strip() else: defaultCostsQueueDir()
  let (sent, acked, failed) = drainCostsQueue(q)
  echo "chiasme_costs drain: queue=" & q & " sent=" & $sent & " acked=" & $acked & " failed=" & $failed
  if failed > 0:
    return 1
  return 0

# Back-compat aliases used by earlier draft wiring
proc usageToCostsJson*(usage: TokenUsage): JsonNode =
  if not usage.isReported:
    return newJNull()
  result = %*{
    "input_tokens": usage.promptTokens,
    "cache_tokens": usage.cacheTokens,
    "output_tokens": usage.completionTokens,
    "reasoning_tokens": usage.reasoningTokens
  }
