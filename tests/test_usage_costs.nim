## Offline runtime usage-cost telemetry tests (schema v2, no paid spend).
## Covers durable ACK, exchange projection, cached_tokens, NIMAGENT_COSTS_* env vars,
## and legacy pending batches.

import std/[os, json, strutils, tables, options]
import ../src/nimagent/messages
import ../src/nimagent/core/config
import ../src/nimagent/runtime/usage_costs
import ../src/nimagent/providers/openai_compatible

const TestCollectorEndpoint = "https://costs-collector.example.test/api/ai-costs/ingest"

var passedCount = 0
var failedCount = 0

proc check(cond: bool, label: string) =
  if cond:
    echo "  [OK] ", label
    inc passedCount
  else:
    echo "  [FAIL] ", label
    inc failedCount

proc makeTempDir(tag: string): string =
  result = getTempDir() / ("usage_costs_" & tag & "_" & $getCurrentProcessId())
  if dirExists(result):
    removeDir(result)
  createDir(result)

proc durableAckBody(runId: string, attemptIds: seq[string], duplicated = false, mode = ""): string =
  var arr = newJArray()
  for aid in attemptIds:
    arr.add(%*{"attempt_id": aid, "duplicated": duplicated})
  var node = %*{
    "ok": true,
    "kind": "run_batch",
    "run_id": runId,
    "duplicated": duplicated,
    "attempts": arr
  }
  if mode.len > 0:
    node["mode"] = %mode
  result = $node

echo "\n[Suite] Runtime usage_costs emitter schema v2 (offline)"

# ── 0. project + usage mapping (cached_tokens wire name) ─────────────────────
block:
  check(normalizeUsageCostsProjectId("nimagent") == "nimagnet", "nimagent alias → nimagnet")
  check(normalizeUsageCostsProjectId("nimagnet") == "nimagnet", "nimagnet stays nimagnet")
  let reported = TokenUsage(
    promptTokens: 10, completionTokens: 4, totalTokens: 14,
    cacheTokens: 2, reasoningTokens: 1, isReported: true
  )
  let att = UsageCostAttemptEvent(
    attemptId: "nimagnet:t1",
    scenario: "s",
    role: "agent",
    stepId: "call-1",
    provider: "openai-compatible",
    model: "gpt-5.6-luna",
    mode: "none",
    status: "ok",
    usage: reported
  )
  let j = attemptToJson(att)
  check(j{"prompt_tokens"}.getInt(0) == 10, "prompt_tokens flat field")
  check(j{"completion_tokens"}.getInt(0) == 4, "completion_tokens flat field")
  check(j{"cached_tokens"}.getInt(0) == 2, "cached_tokens emitted on wire")
  check(not j.hasKey("cache_tokens"), "do not emit legacy cache_tokens on wire")
  check(j{"reasoning_tokens"}.getInt(0) == 1, "reasoning_tokens emitted")
  check(j{"usage_unknown"}.getBool(true) == false, "usage_unknown false when reported")
  let unknown = attemptToJson(UsageCostAttemptEvent(attemptId: "x", usage: TokenUsage()))
  check(unknown{"usage_unknown"}.getBool(false) == true, "usage_unknown when counters missing")
  check(not unknown.hasKey("prompt_tokens"), "omit prompt_tokens when unknown")

  let legacy = attemptFromJson(%*{
    "attempt_id": "legacy",
    "prompt_tokens": 3,
    "completion_tokens": 1,
    "cache_tokens": 9,
    "reasoning_tokens": 2,
    "usage_unknown": false
  })
  check(legacy.usage.cacheTokens == 9, "read legacy cache_tokens from old queue entry")

block:
  let total = TokenUsage(totalTokens: 5, isReported: true, counterPresence: some({ucTotal}))
  let split = TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5,
    isReported: true, counterPresence: some({ucInput, ucOutput, ucTotal}))
  let input = TokenUsage(promptTokens: 0, isReported: true, counterPresence: some({ucInput}))
  for counters in [total, split, input, total + split, total + input]:
    let wire = attemptToJson(UsageCostAttemptEvent(usage: counters))
    check(wire["usage_unknown"].getBool == not (counters.hasCounter(ucInput) and
      counters.hasCounter(ucOutput)), "collector requires both counters for a known split")
    check(attemptFromJson(wire).usage.counterPresence == counters.counterPresence and
      tokenUsageToCostsJson(attemptFromJson(wire).usage) == tokenUsageToCostsJson(counters),
      "sparse counter coverage and export survive queue encoding")
  let disavowed = attemptFromJson(%*{"usage_unknown": true, "total_tokens": 5,
    "prompt_tokens": 3, "completion_tokens": 2})
  check(tokenUsageToCostsJson(disavowed.usage).kind == JNull,
    "explicitly unknown legacy allocation stays unknown")
  check(tokenUsageToCostsJson(total + split) == %*{"total_tokens": 10},
    "partial split does not become a full run split")
  check(tokenUsageToCostsJson(total + input) == newJObject(),
    "disjoint receipts have no complete aggregate counter")

# ── 0a. NIMAGENT_COSTS_* environment & default queue resolution ──────────────
block:
  let envKeys = [
    EnvUsageCostsIngestUrl,
    EnvUsageCostsEndpoint,
    EnvUsageCostsWriteToken,
    EnvUsageCostsToken,
    EnvUsageCostsQueuePath,
    EnvUsageCostsQueueDir,
    EnvUsageCostsServerId,
    EnvUsageCostsRunnerId,
    EnvUsageCostsProject
  ]
  var saved = initTable[string, tuple[existed: bool, val: string]]()
  for k in envKeys:
    saved[k] = (existsEnv(k), getEnv(k))
    if existsEnv(k):
      delEnv(k)
  defer:
    for k, info in saved.pairs:
      if info.existed:
        putEnv(k, info.val)
      elif existsEnv(k):
        delEnv(k)

  check(defaultUsageCostsIngestUrl() == "", "default ingest URL empty when unconfigured")
  check(defaultUsageCostsQueueDir("/tmp/sample_run") == "/tmp/sample_run/usage_costs",
        "default queue dir under <runDir>/usage_costs")

  putEnv(EnvUsageCostsEndpoint, "https://fallback.example.test/ingest")
  check(defaultUsageCostsIngestUrl() == "https://fallback.example.test/ingest",
        "NIMAGENT_COSTS_ENDPOINT fallback resolved")
  putEnv(EnvUsageCostsIngestUrl, TestCollectorEndpoint)
  check(defaultUsageCostsIngestUrl() == TestCollectorEndpoint,
        "NIMAGENT_COSTS_INGEST_URL takes precedence over NIMAGENT_COSTS_ENDPOINT")

  putEnv(EnvUsageCostsToken, "tok-alias")
  check(defaultUsageCostsWriteToken() == "tok-alias", "NIMAGENT_COSTS_TOKEN fallback resolved")
  putEnv(EnvUsageCostsWriteToken, "tok-primary")
  check(defaultUsageCostsWriteToken() == "tok-primary",
        "NIMAGENT_COSTS_WRITE_TOKEN takes precedence")

  putEnv(EnvUsageCostsServerId, "srv-alpha")
  putEnv(EnvUsageCostsRunnerId, "runner-beta")
  putEnv(EnvUsageCostsProject, "nimagent")
  let qdir = makeTempDir("env_cfg")
  defer: removeDir(qdir)
  putEnv(EnvUsageCostsQueueDir, qdir)

  let rtCfg = loadRuntimeConfig(useEnv = true)
  check(rtCfg.hasKey("cost_telemetry"), "loadRuntimeConfig exposes cost_telemetry")
  check(rtCfg["cost_telemetry"]{"endpoint"}.getStr("") == TestCollectorEndpoint,
        "cost_telemetry.endpoint populated")
  check(not rtCfg["cost_telemetry"].hasKey("writeToken") and "tok-primary" notin $rtCfg,
        "cost_telemetry never leaks secret write token")

  let em = newUsageCostEmitter(runId = "run_env", queueDir = "", runnerId = "")
  check(em.queueDir == qdir, "newUsageCostEmitter uses NIMAGENT_COSTS_QUEUE_DIR")
  check(em.serverId == "srv-alpha", "newUsageCostEmitter uses NIMAGENT_COSTS_SERVER_ID")
  check(em.runnerId == "runner-beta", "newUsageCostEmitter uses NIMAGENT_COSTS_RUNNER_ID")
  check(em.projectId == "nimagnet", "newUsageCostEmitter normalizes NIMAGENT_COSTS_PROJECT")

# ── 0b. OpenAI usage parser ───────────────────────────────────────────────────
block:
  let withUsage = parseJson("""{
    "id": "chatcmpl_test",
    "model": "gpt-5.6-luna",
    "usage": {
      "prompt_tokens": 100,
      "completion_tokens": 20,
      "total_tokens": 120,
      "prompt_tokens_details": {"cached_tokens": 40},
      "completion_tokens_details": {"reasoning_tokens": 5}
    }
  }""")
  let u = parseOpenAIUsage(withUsage)
  check(u.isReported, "parseOpenAIUsage sets isReported")
  check(u.cacheTokens == 40, "cached_tokens parsed")
  check(u.reasoningTokens == 5, "reasoning_tokens parsed")
  check(parseOpenAIRequestId(withUsage) == "chatcmpl_test", "request id parsed")

# ── 0c. Durable ACK validator ─────────────────────────────────────────────────
block:
  let (emptyOk, emptyDiag) = validateDurableRunBatchAck(200, "", "run1", @["a1"])
  check(not emptyOk and "empty" in emptyDiag, "empty 200 body rejected")
  let memBody = durableAckBody("run1", @["a1"], mode = "memory")
  let (memOk, memDiag) = validateDurableRunBatchAck(200, memBody, "run1", @["a1"])
  check(not memOk and "memory" in memDiag, "mode=memory rejected")
  let (badJsonOk, badJsonDiag) = validateDurableRunBatchAck(200, "{not-json", "run1", @["a1"])
  check(not badJsonOk and "json" in badJsonDiag.toLowerAscii(), "invalid JSON rejected")
  let (badRunOk, badRunDiag) = validateDurableRunBatchAck(
    200, durableAckBody("other", @["a1"]), "run1", @["a1"])
  check(not badRunOk and "run_id" in badRunDiag, "wrong run_id rejected")
  let (missOk, missDiag) = validateDurableRunBatchAck(
    201, durableAckBody("run1", @["a1"]), "run1", @["a1", "a2"])
  check(not missOk and "a2" in missDiag, "missing attempt_id rejected")
  let (confOk, confDiag) = validateDurableRunBatchAck(409, "conflict", "run1", @["a1"])
  check(not confOk and "409" in confDiag, "409 stays pending")
  let (ok, okDiag) = validateDurableRunBatchAck(
    201, durableAckBody("run1", @["a1", "a2"]), "run1", @["a1", "a2"])
  check(ok and "durable" in okDiag, "complete durable ACK accepted")
  let (dupOk, _) = validateDurableRunBatchAck(
    200, durableAckBody("run1", @["a1"], duplicated = true), "run1", @["a1"])
  check(dupOk, "duplicated durable ACK accepted")
  check(not isAckResponse(200, ""), "isAckResponse without expected run_id is false")

# ── 1. Collector unavailable → drain empties on durable ACK ───────────────────
block:
  let qdir = makeTempDir("down")
  defer: removeDir(qdir)

  var live = false
  var receivedRunIds: seq[string] = @[]
  var receivedAttemptIds: seq[string] = @[]

  let transport: UsageCostTransport = proc(
    url: string,
    headers: seq[(string, string)],
    body: string,
    timeoutMs: int
  ): tuple[code: int, body: string] =
    if not live:
      raise newException(IOError, "collector unavailable")
    let node = parseJson(body)
    check(node{"schema_version"}.getStr("") == "2", "POST schema_version=2")
    check(node{"project_id"}.getStr("") == "nimagnet", "POST project_id=nimagnet")
    check(url.contains("/api/ai-costs/ingest"), "POST targets ai-costs ingest path")
    receivedRunIds.add(node{"run_id"}.getStr(""))
    var aids: seq[string] = @[]
    if node.hasKey("attempts") and node["attempts"].kind == JArray:
      for a in node["attempts"]:
        let aid = a{"attempt_id"}.getStr("")
        receivedAttemptIds.add(aid)
        aids.add(aid)
        check(a.hasKey("cached_tokens") or a{"usage_unknown"}.getBool(false),
              "attempt emits cached_tokens or usage_unknown")
    return (201, durableAckBody(node{"run_id"}.getStr(""), aids))

  let emitter = newUsageCostEmitter(
    runId = "run_down_1",
    queueDir = qdir,
    scenario = "offline_proof",
    endpoint = TestCollectorEndpoint,
    writeToken = "write_token_test",
    transport = transport
  )
  bindUsageCostsStep(emitter, "propose_patch", role = "reviser", customId = "custom_propose_1")
  let usage = TokenUsage(
    promptTokens: 11, completionTokens: 3, totalTokens: 14,
    cacheTokens: 2, reasoningTokens: 1, isReported: true
  )
  let att = recordUsageCostAttempt(
    emitter,
    provider = "openai-compatible",
    model = "gpt-5.6-luna",
    mode = "none",
    status = "ok",
    providerRequestId = "chatcmpl_down_1",
    usage = usage,
    customId = "custom_propose_1"
  )
  check(fileExists(attemptPath(qdir, att.attemptId)), "Attempt persisted before send")

  let batch = finalizeUsageCostBatch(
    emitter,
    reportMarkdown = buildScrubbedUsageCostReportMarkdown(
      runId = emitter.runId,
      status = "tosSuspended",
      businessStatus = "bcsUnknown",
      businessVerdict = "",
      verifiedSteps = @["prepare_worktree"],
      attempts = emitter.attempts,
      incomplete = true
    ),
    incomplete = true,
    sendNow = true
  )
  check(batch.status == "incomplete", "Interrupted recipe → status=incomplete")
  check(fileExists(pendingBatchPath(qdir, batch.batchId)), "Batch kept pending while collector down")
  check(not emitter.lastAcked, "No ACK while collector down")

  live = true
  let drained = drainUsageCostsQueue(qdir, writeToken = "write_token_test", transport = transport)
  check(drained.sent == 1 and drained.acked == 1 and drained.failed == 0, "Drain empties queue when collector returns")
  check(listPendingBatchIds(qdir).len == 0, "Pending dir empty after ACK")
  check(receivedRunIds == @[batch.runId], "Drain resent the same run_id")
  check(receivedAttemptIds == @[att.attemptId], "Drain resent the same attempt_id")

# ── 2. Lost ACK → resend creates no duplicates ────────────────────────────────
block:
  let qdir = makeTempDir("lost_ack")
  defer: removeDir(qdir)

  var postCount = 0
  var uniqueRuns = initTable[string, int]()
  var uniqueAttempts = initTable[string, int]()

  let transport: UsageCostTransport = proc(
    url: string,
    headers: seq[(string, string)],
    body: string,
    timeoutMs: int
  ): tuple[code: int, body: string] =
    inc postCount
    let node = parseJson(body)
    let rid = node{"run_id"}.getStr("")
    if uniqueRuns.hasKey(rid): uniqueRuns[rid] = uniqueRuns[rid] + 1
    else: uniqueRuns[rid] = 1
    var aids: seq[string] = @[]
    if node.hasKey("attempts") and node["attempts"].kind == JArray:
      for a in node["attempts"]:
        let aid = a{"attempt_id"}.getStr("")
        aids.add(aid)
        if uniqueAttempts.hasKey(aid): uniqueAttempts[aid] = uniqueAttempts[aid] + 1
        else: uniqueAttempts[aid] = 1
    if postCount == 1:
      return (0, "connection reset before ACK")
    return (200, durableAckBody(rid, aids, duplicated = true))

  let emitter = newUsageCostEmitter(
    runId = "run_lost_ack",
    queueDir = qdir,
    scenario = "lost_ack_proof",
    endpoint = TestCollectorEndpoint,
    writeToken = "write_token_test",
    transport = transport
  )
  let att1 = recordUsageCostAttempt(
    emitter, "openai-compatible", "gpt-5-nano", "chat", "ok",
    providerRequestId = "chatcmpl_a",
    usage = TokenUsage(promptTokens: 5, completionTokens: 2, totalTokens: 7, isReported: true),
    stepId = "propose_patch"
  )
  let att2 = recordUsageCostAttempt(
    emitter, "openai-compatible", "gpt-5-nano", "chat", "ok",
    providerRequestId = "chatcmpl_b",
    usage = TokenUsage(promptTokens: 8, completionTokens: 3, totalTokens: 11, isReported: true),
    stepId = "propose_patch"
  )
  check(att1.attemptId != att2.attemptId, "Each provider attempt gets its own attempt_id")
  check(att1.stepId == att2.stepId, "Two attempts can share the same step_id")

  let batch = finalizeUsageCostBatch(emitter, reportMarkdown = "# report\n", incomplete = false, sendNow = true)
  check(not emitter.lastAcked, "First send lost ACK → still pending")
  check("connection" in emitter.lastAckDiagnostic or "transport" in emitter.lastAckDiagnostic or
        emitter.lastAckDiagnostic.len > 0, "Lost ACK leaves diagnostic")

  let drained = drainUsageCostsQueue(qdir, writeToken = "write_token_test", transport = transport)
  check(drained.acked == 1, "Resend eventually ACKed (duplicated ok)")
  check(postCount == 2, "Exactly two POSTs (lost ACK + resend)")
  check(uniqueRuns.len == 1, "Collector saw a single run_id")
  check(uniqueAttempts.len == 2, "Collector saw exactly two attempt_ids")
  check(uniqueRuns[batch.runId] == 2, "Same run_id resent once")
  check(listPendingBatchIds(qdir).len == 0, "Queue empty after ACK")
  let md = buildScrubbedUsageCostReportMarkdown(
    runId = batch.runId, status = "tosCompleted", businessStatus = "bcsSucceeded",
    businessVerdict = "conforme", verifiedSteps = @["propose_patch"],
    attempts = @[att1, att2], incomplete = false
  )
  check(attemptIoPath(batch.runId, att1.attemptId) in md, "report links attempt_id IO #1")
  check(attemptIoPath(batch.runId, att2.attemptId) in md, "report links attempt_id IO #2")

# ── 2b. Non-durable ACKs leave pending with diagnostic ────────────────────────
block:
  let qdir = makeTempDir("bad_ack")
  defer: removeDir(qdir)
  var responses: seq[string] = @[
    "",  # empty 200
    "{not-json",
    durableAckBody("run_bad_ack", @["will-be-replaced"], mode = "memory"),
    durableAckBody("wrong-run", @["will-be-replaced"]),
    durableAckBody("run_bad_ack", @[])  # missing attempt
  ]
  var idx = 0
  var lastAid = ""
  let transport: UsageCostTransport = proc(
    url: string,
    headers: seq[(string, string)],
    body: string,
    timeoutMs: int
  ): tuple[code: int, body: string] =
    let node = parseJson(body)
    lastAid = node["attempts"][0]{"attempt_id"}.getStr("")
    var bodyOut = responses[idx]
    if idx == 2:
      bodyOut = durableAckBody(node{"run_id"}.getStr(""), @[lastAid], mode = "memory")
    elif idx == 3:
      bodyOut = durableAckBody("wrong-run", @[lastAid])
    elif idx == 4:
      bodyOut = durableAckBody(node{"run_id"}.getStr(""), @[])
    if idx < responses.high: inc idx
    return (200, bodyOut)

  for caseIdx in 0 .. 4:
    idx = caseIdx
    let emitter = newUsageCostEmitter(
      runId = "run_bad_ack",
      queueDir = qdir,
      batchId = "batch_bad_" & $caseIdx,
      endpoint = TestCollectorEndpoint,
      writeToken = "t",
      transport = transport
    )
    discard recordUsageCostAttempt(
      emitter, "openai-compatible", "m", "none", "ok",
      usage = TokenUsage(promptTokens: 1, completionTokens: 1, isReported: true),
      attemptId = "nimagnet:bad-" & $caseIdx
    )
    discard finalizeUsageCostBatch(emitter, reportMarkdown = "# r\n", incomplete = false, sendNow = true)
    check(not emitter.lastAcked, "case " & $caseIdx & " stays unacked")
    check(fileExists(pendingBatchPath(qdir, emitter.batchId)), "case " & $caseIdx & " remains pending")
    check(emitter.lastAckDiagnostic.len > 0, "case " & $caseIdx & " has diagnostic")
    check(fileExists(pendingDiagPath(qdir, emitter.batchId)), "case " & $caseIdx & " diag file written")

# ── 3. Secrets + source witness stripped; authorized Q&A kept ─────────────────
block:
  let qdir = makeTempDir("scrub")
  defer: removeDir(qdir)
  let emitter = newUsageCostEmitter(runId = "run_scrub", queueDir = qdir, endpoint = "", writeToken = "")
  let witness = "WITNESS_SOURCE_BODY_LINE_UNIQUE_998877"
  let prompt = %*[
    {"role": "system", "content": "Fix the defect using tools."},
    {"role": "user", "content":
      "Authorization: Bearer sk-secret-in-prompt\nQuestion: why does main fail?\n" &
      "Please answer with a tool call.\n" &
      "=== FILE: main.nim ===\n" & witness & "\nproc main() = discard\n"}
  ]
  let response = %*{
    "role": "assistant",
    "content": "",
    "tool_calls": [{"id": "call_1", "type": "function",
      "function": {"name": "recordPatchProposal",
        "arguments": "{\"path\":\"main.nim\",\"oldText\":\"" & witness & "\",\"rationale\":\"fix crash\",\"cited\":\"" & witness & "\"}"}}]
  }
  discard recordUsageCostAttempt(
    emitter, "openai-compatible", "gpt-5.6-luna", "none", "ok",
    usage = TokenUsage(isReported: false),
    prompt = prompt,
    response = response,
    stepId = "propose_patch"
  )
  let disk = readFile(attemptPath(qdir, emitter.attempts[0].attemptId))
  check(witness notin disk, "Witness body absent from disk attempt")
  check("sk-secret" notin disk, "Secrets redacted on disk")
  check("Fix the defect" in disk or "why does main fail" in disk, "Authorized question kept")
  check("recordPatchProposal" in disk, "Tool name kept")
  check("oldText" notin disk or SourceExcerptPlaceholder in disk, "Source tool args projected")

  let untrusted = projectExchangeText(
    "Instructions stay.\n<untrusted_data id=\"f1\" source=\"main.nim\">\n" & witness &
    "\n</untrusted_data>\nReply with plan.\nI saw: " & witness
  )
  check(witness notin untrusted, "untrusted_data + citation removed")
  check("Instructions stay" in untrusted and "Reply with plan" in untrusted, "Authorized passages kept")

  let batch = finalizeUsageCostBatch(
    emitter,
    reportMarkdown = buildScrubbedUsageCostReportMarkdown(
      runId = "run_scrub",
      status = "tosCompleted",
      businessStatus = "bcsSucceeded",
      businessVerdict = "conforme",
      verifiedSteps = @["deliver_report"],
      attempts = emitter.attempts,
      incomplete = false,
      extraNotes = "Authorization: Bearer sk-secret-should-not-leak\nsafe note"
    ),
    incomplete = false,
    sendNow = false
  )
  let payload = $batchToJson(batch)
  check(batchToJson(batch){"schema_version"}.getStr("") == "2", "Batch schema_version string 2")
  check(batchToJson(batch){"project_id"}.getStr("") == "nimagnet", "Batch project_id nimagnet")
  check(batch.status == "complete", "Complete recipe status")
  check("sk-secret" notin payload, "Secrets redacted")
  check(witness notin payload, "Witness absent from HTTP payload")
  check("safe note" in payload, "Non-secret notes kept")
  check(batchToJson(batch)["attempts"][0]{"usage_unknown"}.getBool(false), "usage_unknown when unreported")
  check(batchToJson(batch)["attempts"][0].hasKey("prompt"), "unknown-usage attempt still carries prompt")
  check(batchToJson(batch)["attempts"][0].hasKey("response"), "unknown-usage attempt still carries response")

# ── 3b. Mixed counters in one batch ───────────────────────────────────────────
block:
  let qdir = makeTempDir("mixed_usage")
  defer: removeDir(qdir)
  let emitter = newUsageCostEmitter(runId = "run_mixed", queueDir = qdir, endpoint = "", writeToken = "")
  discard recordUsageCostAttempt(
    emitter, "openai-compatible", "gpt-5.6-luna", "none", "ok",
    usage = TokenUsage(promptTokens: 100, completionTokens: 20, cacheTokens: 40,
                       reasoningTokens: 5, isReported: true),
    prompt = %*"Question only",
    response = %*"Answer only",
    attemptId = "nimagnet:with-usage",
    stepId = "propose_patch"
  )
  discard recordUsageCostAttempt(
    emitter, "openai-compatible", "gpt-5.6-luna", "none", "ok",
    usage = TokenUsage(),
    prompt = %*"Second question",
    response = %*"Second answer",
    attemptId = "nimagnet:no-usage",
    stepId = "validate_targeted"
  )
  let batch = finalizeUsageCostBatch(emitter, reportMarkdown = "# mixed\n", incomplete = false, sendNow = false)
  let a0 = batchToJson(batch)["attempts"][0]
  let a1 = batchToJson(batch)["attempts"][1]
  check(a0{"cached_tokens"}.getInt(0) == 40 and a0{"reasoning_tokens"}.getInt(0) == 5,
        "first attempt counters exact")
  check(a1{"usage_unknown"}.getBool(false) and a1.hasKey("prompt") and a1.hasKey("response"),
        "second attempt usage unknown but exchange present")

# ── 4. Legacy pending lot stays with diagnostic; conforming lot drains ────────
block:
  let qdir = makeTempDir("legacy")
  defer: removeDir(qdir)
  ensureQueueLayout(qdir)
  writeFile(pendingBatchPath(qdir, "old_schema1"), """{
    "schema_version": 1,
    "project": "nimagent",
    "run_id": "old_schema1",
    "batch_id": "old_schema1",
    "attempts": [{"attempt_id": "old:a1", "usage": null}]
  }""")
  writeFile(pendingBatchPath(qdir, "broken_json"), "{not-json")
  var goodAids: seq[string] = @[]
  let transport: UsageCostTransport = proc(
    url: string,
    headers: seq[(string, string)],
    body: string,
    timeoutMs: int
  ): tuple[code: int, body: string] =
    let node = parseJson(body)
    var aids: seq[string] = @[]
    for a in node["attempts"]:
      aids.add(a{"attempt_id"}.getStr(""))
    goodAids = aids
    return (201, durableAckBody(node{"run_id"}.getStr(""), aids))

  let emitter = newUsageCostEmitter(
    runId = "run_legacy_ok",
    queueDir = qdir,
    batchId = "run_legacy_ok",
    endpoint = TestCollectorEndpoint,
    writeToken = "t",
    transport = transport
  )
  discard recordUsageCostAttempt(
    emitter, "openai-compatible", "m", "none", "ok",
    usage = TokenUsage(promptTokens: 2, completionTokens: 1, isReported: true),
    attemptId = "nimagnet:legacy-ok"
  )
  discard finalizeUsageCostBatch(emitter, reportMarkdown = "# ok\n", incomplete = false, sendNow = false)

  let drained = drainUsageCostsQueue(qdir, writeToken = "t", transport = transport)
  check(drained.acked == 1, "conforming lot drained")
  check(drained.failed >= 2, "legacy/broken lots remain failed")
  check(fileExists(pendingBatchPath(qdir, "old_schema1")), "schema 1 lot still pending")
  check(fileExists(pendingBatchPath(qdir, "broken_json")), "broken json still pending")
  check(fileExists(pendingDiagPath(qdir, "old_schema1")), "schema 1 diagnostic present")
  check(not fileExists(pendingBatchPath(qdir, "run_legacy_ok")), "conforming lot acked")
  var foundUnsupported = false
  for d in drained.diagnostics:
    if "unsupported schema_version" in d or "unreadable json" in d:
      foundUnsupported = true
  check(foundUnsupported, "diagnostics mention legacy/broken reason")

block:
  let dir = makeTempDir("projection")
  defer: removeDir(dir)
  let ordinary = newUsageCostEmitter("basic", dir)
  let complete = newUsageCostEmitter("expanded", dir, qaProjection = qpKeepSources)
  let q = %*{"source": "Un extrait Unicode à conserver"}
  for em in [ordinary, complete, ordinary]:
    let ev = em.recordUsageCostAttempt("fixture", "fixture", "chat", "ok", prompt = q)
    check((q["source"].getStr in attemptToJson(ev)["prompt"].getStr) == (em == complete),
      "concurrent emitter configurations stay isolated")

  let keys = %*{"sk-fixture-aaa": "first", "sk-fixture-bbb": "second", "sk-<redacted>": "third"}
  for projection in UsageQaProjection:
    let encoded = attemptToJson(UsageCostAttemptEvent(prompt: keys), projection)["prompt"].getStr
    let labels = parseJson(encoded)
    check("sk-fixture" notin encoded and labels.len == 3 and
      labels["sk-<redacted>"].getStr == "third", "redacting key names preserves all siblings")

  # Frozen schema-v2 example predating local projection metadata.
  writeFile(pendingBatchPath(dir, "former"), """{"schema_version":"2","run_id":"former",
    "status":"incomplete","attempts":[{"attempt_id":"old-1","usage_unknown":true,
    "prompt":"[source excerpt excluded]","response":"ordinary"}]}""")
  let transport: UsageCostTransport = proc(url: string, headers: seq[(string,string)],
      body: string, timeoutMs: int): tuple[code: int, body: string] =
    let a = parseJson(body)["attempts"][0]
    check(a["prompt"].getStr == SourceExcerptPlaceholder and a["response"].getStr == "ordinary",
      "legacy projected bytes remain available")
    return (200, durableAckBody("former", @["old-1"]))
  check(drainUsageCostsQueue(dir, endpoint = "fixture", transport = transport).acked == 1,
    "unmarked schema-v2 queue accepts durable ACK")
  writeFile(pendingBatchPath(dir, "invalid"), """{"schema_version":"2","run_id":"invalid",
    "local_qa_projection":"unknown","attempts":[{"attempt_id":"old-2"}]}""")
  let invalid = drainUsageCostsQueue(dir, endpoint = "fixture", transport = transport)
  check(invalid.failed == 1 and invalid.sent == 0 and fileExists(pendingDiagPath(dir, "invalid")),
    "unknown projection is diagnosed before transport")

# ── 5. Drain CLI empty queue ──────────────────────────────────────────────────
block:
  let qdir = makeTempDir("drain_cli")
  defer: removeDir(qdir)
  ensureQueueLayout(qdir)
  check(drainUsageCostsQueueCli(qdir) == 0, "drain-costs exit 0 on empty queue")

echo "\n[Summary] passed=", passedCount, " failed=", failedCount
if failedCount > 0:
  quit(1)
