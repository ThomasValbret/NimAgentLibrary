## nimagent - Chiasme recipe-costs emitter (persist-before-send)
## ============================================================
## Opt-in module (`import nimagent/runtime/chiasme_costs`). Records one JSON
## attempt event per provider call, then at recipe end posts a single batch per
## `run_id` (scrubbed Markdown report + attempts) to `CHIASME_COSTS_ENDPOINT`
## with `CHIASME_COSTS_WRITE_TOKEN`. Batches stay on disk until ACK; resends
## reuse the same `batch_id` / `attempt_id` so the collector can dedupe.
##
## Includes recipe prompts and model responses (layout is handled by Chiasme).
## Still excludes API keys, standalone source documents, and developer-assistant
## (Codex/Cursor) consumption.

import std/[os, json, strutils, times, random]

import ../messages

const
  CostsSchemaVersion* = 1
  EnvCostsEndpoint* = "CHIASME_COSTS_ENDPOINT"
  EnvCostsWriteToken* = "CHIASME_COSTS_WRITE_TOKEN"
  EnvCostsQueueDir* = "CHIASME_COSTS_QUEUE_DIR"
  EnvCostsProject* = "CHIASME_COSTS_PROJECT"
  DefaultCostsProject* = "nimagent"
  DefaultRunnerId* = "code_zero"

type
  CostsTransport* = proc(
    url: string,
    headers: seq[(string, string)],
    body: string,
    timeoutMs: int
  ): tuple[code: int, body: string] {.closure.}

  CostsAttemptEvent* = object
    schemaVersion*: int
    project*: string
    runnerId*: string
    runId*: string
    attemptId*: string
    occurredAt*: string
    scenario*: string
    role*: string
    stepId*: string
    provider*: string
    model*: string
    mode*: string
    status*: string
    providerRequestId*: string
    usage*: TokenUsage       ## when `usage.isReported` is false, JSON emits null
    customId*: string        ## Batch API custom_id when applicable
    prompt*: JsonNode        ## Request messages / prompt payload (secrets redacted)
    response*: JsonNode      ## Model response payload (secrets redacted)

  CostsRecipeBatch* = object
    schemaVersion*: int
    kind*: string
    project*: string
    runnerId*: string
    runId*: string
    batchId*: string
    occurredAt*: string
    incomplete*: bool
    reportMarkdown*: string
    attempts*: seq[CostsAttemptEvent]

  CostsEmitter* = ref object
    project*: string
    runnerId*: string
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
  ## Opaque id unique per provider attempt (not reused across new attempts).
  ensureCostsRng()
  let ms = toUnix(getTime()) * 1000
  result = (
    toHex(ms, 16) &
    toHex(rand(high(int)), 16) &
    toHex(getCurrentProcessId(), 8)
  ).toLowerAscii()

proc newCostsBatchId*(runId: string): string =
  ensureCostsRng()
  let stamp = toHex(toUnix(getTime()) * 1000, 16)
  let salt = toHex(rand(high(int)), 8)
  let prefix = if runId.len > 0: runId else: "run"
  result = ("batch_" & prefix & "_" & stamp & salt).toLowerAscii()

proc defaultCostsQueueDir*(runDir: string = ""): string =
  let fromEnv = getEnv(EnvCostsQueueDir).strip()
  if fromEnv.len > 0:
    return fromEnv
  if runDir.strip().len > 0:
    return runDir.strip() / "chiasme_costs"
  let home = getEnv("HOME").strip()
  if home.len > 0:
    return home / ".local" / "share" / "nimagent" / "chiasme_costs"
  return getTempDir() / "nimagent_chiasme_costs"

proc usageToCostsJson*(usage: TokenUsage): JsonNode =
  ## Emits Chiasme usage counters, or JSON null when the provider omitted usage.
  if not usage.isReported:
    return newJNull()
  result = %*{
    "input_tokens": usage.promptTokens,
    "cache_tokens": usage.cacheTokens,
    "output_tokens": usage.completionTokens,
    "reasoning_tokens": usage.reasoningTokens
  }

proc redactSecretsInText*(text: string): string =
  ## Redacts credential material in place; keeps prompt/response wording intact.
  result = text
  # Strip Authorization bearer headers if pasted into notes/prompts.
  var lower = result.toLowerAscii()
  var idx = lower.find("authorization: bearer ")
  while idx >= 0:
    var endIdx = idx + "authorization: bearer ".len
    while endIdx < result.len and result[endIdx] notin {'\n', '\r', ' ', '\t', '"', '\'', ','}:
      inc endIdx
    result = result[0 ..< idx] & "Authorization: Bearer <redacted>" & result[endIdx .. ^1]
    lower = result.toLowerAscii()
    idx = lower.find("authorization: bearer ", idx + 1)
  # Conservative OpenAI-style secret prefixes (sk-... / sk-proj-...).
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

proc attemptToJson*(ev: CostsAttemptEvent): JsonNode =
  result = %*{
    "schema_version": ev.schemaVersion,
    "project": ev.project,
    "runner_id": ev.runnerId,
    "run_id": ev.runId,
    "attempt_id": ev.attemptId,
    "occurred_at": ev.occurredAt,
    "scenario": ev.scenario,
    "role": ev.role,
    "step_id": ev.stepId,
    "provider": ev.provider,
    "model": ev.model,
    "mode": ev.mode,
    "status": ev.status,
    "provider_request_id": ev.providerRequestId,
    "usage": usageToCostsJson(ev.usage),
    "prompt": (if ev.prompt.isNil: newJNull() else: ev.prompt),
    "response": (if ev.response.isNil: newJNull() else: ev.response)
  }
  if ev.customId.len > 0:
    result["custom_id"] = %ev.customId

proc attemptFromJson*(node: JsonNode): CostsAttemptEvent =
  var usage = TokenUsage()
  if node.hasKey("usage") and node["usage"].kind == JObject:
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
    if node.hasKey("prompt"): node["prompt"]
    else: newJNull()
  let responseNode =
    if node.hasKey("response"): node["response"]
    else: newJNull()
  result = CostsAttemptEvent(
    schemaVersion: node{"schema_version"}.getInt(CostsSchemaVersion),
    project: node{"project"}.getStr(""),
    runnerId: node{"runner_id"}.getStr(""),
    runId: node{"run_id"}.getStr(""),
    attemptId: node{"attempt_id"}.getStr(""),
    occurredAt: node{"occurred_at"}.getStr(""),
    scenario: node{"scenario"}.getStr(""),
    role: node{"role"}.getStr(""),
    stepId: node{"step_id"}.getStr(""),
    provider: node{"provider"}.getStr(""),
    model: node{"model"}.getStr(""),
    mode: node{"mode"}.getStr(""),
    status: node{"status"}.getStr(""),
    providerRequestId: node{"provider_request_id"}.getStr(""),
    usage: usage,
    customId: node{"custom_id"}.getStr(""),
    prompt: promptNode,
    response: responseNode
  )

proc batchToJson*(batch: CostsRecipeBatch): JsonNode =
  var arr = newJArray()
  for a in batch.attempts:
    arr.add(attemptToJson(a))
  result = %*{
    "schema_version": batch.schemaVersion,
    "kind": batch.kind,
    "project": batch.project,
    "runner_id": batch.runnerId,
    "run_id": batch.runId,
    "batch_id": batch.batchId,
    "occurred_at": batch.occurredAt,
    "incomplete": batch.incomplete,
    "report_markdown": batch.reportMarkdown,
    "attempts": arr
  }

proc batchFromJson*(node: JsonNode): CostsRecipeBatch =
  var attempts: seq[CostsAttemptEvent] = @[]
  if node.hasKey("attempts") and node["attempts"].kind == JArray:
    for item in node["attempts"]:
      attempts.add(attemptFromJson(item))
  result = CostsRecipeBatch(
    schemaVersion: node{"schema_version"}.getInt(CostsSchemaVersion),
    kind: node{"kind"}.getStr("recipe_batch"),
    project: node{"project"}.getStr(""),
    runnerId: node{"runner_id"}.getStr(""),
    runId: node{"run_id"}.getStr(""),
    batchId: node{"batch_id"}.getStr(""),
    occurredAt: node{"occurred_at"}.getStr(""),
    incomplete: node{"incomplete"}.getBool(false),
    reportMarkdown: node{"report_markdown"}.getStr(""),
    attempts: attempts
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
  ## Persist the collector URL next to the queue (never the write token).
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
  queueDir / "attempts" / (attemptId & ".json")

proc batchPath*(queueDir, batchId: string): string =
  queueDir / "batches" / (batchId & ".json")

proc pendingBatchPath*(queueDir, batchId: string): string =
  queueDir / "pending" / (batchId & ".json")

proc ackedBatchPath*(queueDir, batchId: string): string =
  queueDir / "acked" / (batchId & ".json")

proc persistAttempt*(queueDir: string, ev: CostsAttemptEvent) =
  ## Disk-first: write the attempt event before any HTTPS post.
  ensureQueueLayout(queueDir)
  let path = attemptPath(queueDir, ev.attemptId)
  writeFile(path, pretty(attemptToJson(ev)))

proc persistBatch*(queueDir: string, batch: CostsRecipeBatch) =
  ## Disk-first: keep the full recipe batch until ACK.
  ensureQueueLayout(queueDir)
  let payload = pretty(batchToJson(batch))
  writeFile(batchPath(queueDir, batch.batchId), payload)
  writeFile(pendingBatchPath(queueDir, batch.batchId), payload)

proc markBatchAcked*(queueDir, batchId: string) =
  ensureQueueLayout(queueDir)
  let src = pendingBatchPath(queueDir, batchId)
  let dst = ackedBatchPath(queueDir, batchId)
  if fileExists(src):
    let body = readFile(src)
    writeFile(dst, body)
    removeFile(src)
  elif fileExists(batchPath(queueDir, batchId)):
    writeFile(dst, readFile(batchPath(queueDir, batchId)))

proc isAckResponse*(code: int, body: string): bool =
  if code < 200 or code >= 300:
    return false
  let trimmed = body.strip()
  if trimmed.len == 0:
    return true
  try:
    let node = parseJson(trimmed)
    if node.kind == JObject:
      if node.hasKey("acked") and node["acked"].kind == JBool:
        return node["acked"].getBool()
      if node.hasKey("ok") and node["ok"].kind == JBool:
        return node["ok"].getBool()
      if node.hasKey("duplicate") and node["duplicate"].getBool(false):
        return true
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
  ## Persist then POST. On ACK, move pending → acked. Resend keeps the same ids.
  persistBatch(queueDir, batch)
  rememberQueueEndpoint(queueDir, endpoint)
  let payload = $batchToJson(batch)
  result = postCostsPayload(endpoint, writeToken, payload, timeoutMs, transport)
  if result.acked:
    markBatchAcked(queueDir, batch.batchId)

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
  let fromEnv = getEnv(EnvCostsEndpoint).strip()
  if fromEnv.len > 0:
    return fromEnv
  return loadQueueEndpoint(queueDir)

proc drainCostsQueue*(
  queueDir: string,
  endpoint: string = "",
  writeToken: string = "",
  timeoutMs: int = 10_000,
  transport: CostsTransport = nil
): tuple[sent: int, acked: int, failed: int] =
  ## Resend every pending batch. Same `batch_id` / `attempt_id` → collector dedupe.
  ensureQueueLayout(queueDir)
  let url = resolveCostsEndpoint(queueDir, endpoint)
  let token = if writeToken.strip().len > 0: writeToken.strip() else: getEnv(EnvCostsWriteToken).strip()
  var sent = 0
  var acked = 0
  var failed = 0
  for batchId in listPendingBatchIds(queueDir):
    let path = pendingBatchPath(queueDir, batchId)
    if not fileExists(path):
      continue
    let batch = batchFromJson(parseFile(path))
    let res = sendBatch(queueDir, batch, url, token, timeoutMs, transport)
    inc sent
    if res.acked:
      inc acked
    else:
      inc failed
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
  batchId: string = ""
): CostsEmitter =
  let proj =
    if project.strip().len > 0: project.strip()
    elif getEnv(EnvCostsProject).strip().len > 0: getEnv(EnvCostsProject).strip()
    else: DefaultCostsProject
  let qdir = if queueDir.strip().len > 0: queueDir.strip() else: defaultCostsQueueDir()
  ensureQueueLayout(qdir)
  let bid = if batchId.strip().len > 0: batchId.strip() else: newCostsBatchId(runId)
  result = CostsEmitter(
    project: proj,
    runnerId: (if runnerId.strip().len > 0: runnerId.strip() else: DefaultRunnerId),
    runId: runId,
    scenario: scenario,
    queueDir: qdir,
    batchId: bid,
    endpoint: (if endpoint.strip().len > 0: endpoint.strip() else: getEnv(EnvCostsEndpoint).strip()),
    writeToken: (if writeToken.strip().len > 0: writeToken.strip() else: getEnv(EnvCostsWriteToken).strip()),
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
  ## Persist one attempt event immediately (before any batch HTTPS send).
  ## Prompt/response are kept (Chiasme layouts them); only secrets are redacted.
  if emitter == nil:
    return CostsAttemptEvent()
  let id = if attemptId.len > 0: attemptId else: newCostsAttemptId()
  let sid = if stepId.len > 0: stepId else: emitter.currentStepId
  let r = if role.len > 0: role elif emitter.currentRole.len > 0: emitter.currentRole else: roleForStepId(sid)
  let cid = if customId.len > 0: customId else: emitter.currentCustomId
  result = CostsAttemptEvent(
    schemaVersion: CostsSchemaVersion,
    project: emitter.project,
    runnerId: emitter.runnerId,
    runId: emitter.runId,
    attemptId: id,
    occurredAt: isoUtcNow(),
    scenario: emitter.scenario,
    role: r,
    stepId: sid,
    provider: provider,
    model: model,
    mode: mode,
    status: status,
    providerRequestId: providerRequestId,
    usage: usage,
    customId: cid,
    prompt: redactSecretsInJson(prompt),
    response: redactSecretsInJson(response)
  )
  persistAttempt(emitter.queueDir, result)
  emitter.attempts.add(result)

proc scrubSecretLines*(text: string): string =
  ## Redact credential lines/tokens; keep recipe narrative including prompts.
  redactSecretsInText(text)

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
      if a.providerRequestId.len > 0:
        lines.add("- provider_request_id: `" & a.providerRequestId & "`")
      if a.usage.isReported:
        lines.add(
          "- usage: input=" & $a.usage.promptTokens &
          " cache=" & $a.usage.cacheTokens &
          " output=" & $a.usage.completionTokens &
          " reasoning=" & $a.usage.reasoningTokens
        )
      else:
        lines.add("- usage: `null`")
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
  ## Build the single lot for this `run_id`, persist it, optionally POST.
  if emitter == nil:
    return CostsRecipeBatch()
  result = CostsRecipeBatch(
    schemaVersion: CostsSchemaVersion,
    kind: "recipe_batch",
    project: emitter.project,
    runnerId: emitter.runnerId,
    runId: emitter.runId,
    batchId: emitter.batchId,
    occurredAt: isoUtcNow(),
    incomplete: incomplete,
    reportMarkdown: scrubSecretLines(reportMarkdown),
    attempts: emitter.attempts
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
  ## Returns process exit code: 0 if all pending batches acked (or none), 1 on failures.
  let q = if queueDir.strip().len > 0: queueDir.strip() else: defaultCostsQueueDir()
  let (sent, acked, failed) = drainCostsQueue(q)
  echo "chiasme_costs drain: queue=" & q & " sent=" & $sent & " acked=" & $acked & " failed=" & $failed
  if failed > 0:
    return 1
  return 0
