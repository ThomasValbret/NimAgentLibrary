## Offline Chiasme AI-cost tests (schema lot 2, no paid spend).
## 1) Collector down → events persist → drain empties queue when collector returns.
## 2) Lost ACK → resend reuses attempt_id/run_id → collector sees no duplicates.

import std/[os, json, strutils, tables]
import ../src/nimagent/messages
import ../src/nimagent/runtime/chiasme_costs
import ../src/nimagent/providers/openai_compatible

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
  result = getTempDir() / ("chiasme_costs_" & tag & "_" & $getCurrentProcessId())
  if dirExists(result):
    removeDir(result)
  createDir(result)

echo "\n[Suite] Chiasme AI-cost emitter lot-2 (offline)"

# ── 0. project + usage mapping ────────────────────────────────────────────────
block:
  check(normalizeProjectId("nimagent") == "nimagnet", "nimagent alias → nimagnet")
  check(normalizeProjectId("nimagnet") == "nimagnet", "nimagnet stays nimagnet")
  let reported = TokenUsage(
    promptTokens: 10, completionTokens: 4, totalTokens: 14,
    cacheTokens: 2, reasoningTokens: 1, isReported: true
  )
  let att = CostsAttemptEvent(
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
  check(j{"usage_unknown"}.getBool(true) == false, "usage_unknown false when reported")
  let unknown = attemptToJson(CostsAttemptEvent(attemptId: "x", usage: TokenUsage()))
  check(unknown{"usage_unknown"}.getBool(false) == true, "usage_unknown when counters missing")
  check(not unknown.hasKey("prompt_tokens"), "omit prompt_tokens when unknown")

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

# ── 1. Collector unavailable → drain empties on return ────────────────────────
block:
  let qdir = makeTempDir("down")
  defer: removeDir(qdir)

  var live = false
  var receivedRunIds: seq[string] = @[]
  var receivedAttemptIds: seq[string] = @[]

  let transport: CostsTransport = proc(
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
    if node.hasKey("attempts") and node["attempts"].kind == JArray:
      for a in node["attempts"]:
        receivedAttemptIds.add(a{"attempt_id"}.getStr(""))
    return (201, """{"ok":true,"kind":"run_batch","duplicated":false}""")

  let emitter = newCostsEmitter(
    runId = "run_down_1",
    queueDir = qdir,
    scenario = "offline_proof",
    endpoint = "https://api.chiasme.art/api/ai-costs/ingest",
    writeToken = "write_token_test",
    transport = transport
  )
  bindCostsStep(emitter, "propose_patch", role = "reviser", customId = "custom_propose_1")
  let usage = TokenUsage(
    promptTokens: 11, completionTokens: 3, totalTokens: 14, isReported: true
  )
  let att = recordProviderAttempt(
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

  let batch = finalizeRecipeBatch(
    emitter,
    reportMarkdown = buildScrubbedRecipeMarkdown(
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
  let drained = drainCostsQueue(qdir, writeToken = "write_token_test", transport = transport)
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

  let transport: CostsTransport = proc(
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
    if node.hasKey("attempts") and node["attempts"].kind == JArray:
      for a in node["attempts"]:
        let aid = a{"attempt_id"}.getStr("")
        if uniqueAttempts.hasKey(aid): uniqueAttempts[aid] = uniqueAttempts[aid] + 1
        else: uniqueAttempts[aid] = 1
    if postCount == 1:
      return (0, "connection reset before ACK")
    return (200, """{"ok":true,"kind":"run_batch","duplicated":true}""")

  let emitter = newCostsEmitter(
    runId = "run_lost_ack",
    queueDir = qdir,
    scenario = "lost_ack_proof",
    endpoint = "https://api.chiasme.art/api/ai-costs/ingest",
    writeToken = "write_token_test",
    transport = transport
  )
  let att1 = recordProviderAttempt(
    emitter, "openai-compatible", "gpt-5-nano", "chat", "ok",
    providerRequestId = "chatcmpl_a",
    usage = TokenUsage(promptTokens: 5, completionTokens: 2, totalTokens: 7, isReported: true)
  )
  let att2 = recordProviderAttempt(
    emitter, "openai-compatible", "gpt-5-nano", "chat", "ok",
    providerRequestId = "chatcmpl_b",
    usage = TokenUsage(promptTokens: 8, completionTokens: 3, totalTokens: 11, isReported: true)
  )
  check(att1.attemptId != att2.attemptId, "Each provider attempt gets its own attempt_id")

  let batch = finalizeRecipeBatch(emitter, reportMarkdown = "# report\n", incomplete = false, sendNow = true)
  check(not emitter.lastAcked, "First send lost ACK → still pending")

  let drained = drainCostsQueue(qdir, writeToken = "write_token_test", transport = transport)
  check(drained.acked == 1, "Resend eventually ACKed (duplicated ok)")
  check(postCount == 2, "Exactly two POSTs (lost ACK + resend)")
  check(uniqueRuns.len == 1, "Collector saw a single run_id")
  check(uniqueAttempts.len == 2, "Collector saw exactly two attempt_ids")
  check(uniqueRuns[batch.runId] == 2, "Same run_id resent once")
  check(listPendingBatchIds(qdir).len == 0, "Queue empty after ACK")

# ── 3. Secrets redacted; prompts/responses kept ───────────────────────────────
block:
  let qdir = makeTempDir("scrub")
  defer: removeDir(qdir)
  let emitter = newCostsEmitter(runId = "run_scrub", queueDir = qdir, endpoint = "", writeToken = "")
  let prompt = %*[
    {"role": "system", "content": "Fix the defect"},
    {"role": "user", "content": "Authorization: Bearer sk-secret-in-prompt\nlook at main.nim"}
  ]
  let response = %*{
    "role": "assistant",
    "content": "",
    "tool_calls": [{"id": "call_1", "type": "function",
      "function": {"name": "recordPatchProposal", "arguments": "{\"path\":\"main.nim\"}"}}]
  }
  discard recordProviderAttempt(
    emitter, "openai-compatible", "gpt-5.6-luna", "none", "ok",
    usage = TokenUsage(isReported: false),
    prompt = prompt,
    response = response
  )
  let batch = finalizeRecipeBatch(
    emitter,
    reportMarkdown = buildScrubbedRecipeMarkdown(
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
  check("Fix the defect" in payload, "Prompt content is sent")
  check("recordPatchProposal" in payload, "Model response is sent")
  check("safe note" in payload, "Non-secret notes kept")
  check(batchToJson(batch)["attempts"][0]{"usage_unknown"}.getBool(false), "usage_unknown when unreported")

# ── 4. Drain CLI empty queue ──────────────────────────────────────────────────
block:
  let qdir = makeTempDir("drain_cli")
  defer: removeDir(qdir)
  ensureQueueLayout(qdir)
  check(drainCostsQueueCli(qdir) == 0, "drain-costs exit 0 on empty queue")

echo "\n[Summary] passed=", passedCount, " failed=", failedCount
if failedCount > 0:
  quit(1)
