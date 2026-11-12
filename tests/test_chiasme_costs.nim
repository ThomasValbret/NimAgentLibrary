## Offline Chiasme recipe-costs tests (no paid spend).
## 1) Collector down → events persist → drain empties queue when collector returns.
## 2) Lost ACK → resend reuses attempt_id/batch_id → collector sees no duplicates.

import std/[os, json, strutils, tables]
import ../src/nimagent/messages
import ../src/nimagent/runtime/chiasme_costs
import ../src/nimagent/providers/base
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

echo "\n[Suite] Chiasme recipe-costs emitter (offline)"

# ── 0. usage JSON: reported counters vs null ──────────────────────────────────
block:
  let reported = TokenUsage(
    promptTokens: 10,
    completionTokens: 4,
    totalTokens: 14,
    cacheTokens: 2,
    reasoningTokens: 1,
    isReported: true
  )
  let u = usageToCostsJson(reported)
  check(u.kind == JObject, "Reported usage is a JSON object")
  check(u{"input_tokens"}.getInt(0) == 10, "input_tokens mapped from promptTokens")
  check(u{"cache_tokens"}.getInt(0) == 2, "cache_tokens mapped")
  check(u{"output_tokens"}.getInt(0) == 4, "output_tokens mapped from completionTokens")
  check(u{"reasoning_tokens"}.getInt(0) == 1, "reasoning_tokens mapped")
  check(usageToCostsJson(TokenUsage()).kind == JNull, "Missing counters emit usage=null")

# ── 0b. OpenAI usage parser: cache + reasoning + isReported ───────────────────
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
  check(parseOpenAIRequestId(withUsage) == "chatcmpl_test", "provider request id parsed")
  check(parseOpenAIEffectiveModel(withUsage, "fallback") == "gpt-5.6-luna", "effective model parsed")
  check(not parseOpenAIUsage(parseJson("""{"id":"x"}""")).isReported, "missing usage → not reported")

# ── 1. Collector unavailable → queue fills → drain empties on return ──────────
block:
  let qdir = makeTempDir("down")
  defer: removeDir(qdir)

  var live = false
  var receivedBatchIds: seq[string] = @[]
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
    receivedBatchIds.add(node{"batch_id"}.getStr(""))
    if node.hasKey("attempts") and node["attempts"].kind == JArray:
      for a in node["attempts"]:
        receivedAttemptIds.add(a{"attempt_id"}.getStr(""))
    return (200, """{"ok":true,"acked":true}""")

  let emitter = newCostsEmitter(
    runId = "run_down_1",
    queueDir = qdir,
    scenario = "offline_proof",
    endpoint = "https://chiasme.test/costs",
    writeToken = "write_token_test",
    transport = transport
  )
  bindCostsStep(emitter, "propose_patch", role = "reviser", customId = "custom_propose_1")
  let usage = TokenUsage(
    promptTokens: 11, completionTokens: 3, totalTokens: 14,
    cacheTokens: 0, reasoningTokens: 0, isReported: true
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
  check(fileExists(pendingBatchPath(qdir, batch.batchId)), "Batch kept pending while collector down")
  check(not emitter.lastAcked, "No ACK while collector down")
  check(listPendingBatchIds(qdir).len == 1, "One pending batch after failed send")

  live = true
  let drained = drainCostsQueue(
    qdir,
    writeToken = "write_token_test",
    transport = transport
  )
  check(drained.sent == 1 and drained.acked == 1 and drained.failed == 0, "Drain empties queue when collector returns")
  check(listPendingBatchIds(qdir).len == 0, "Pending dir empty after ACK")
  check(fileExists(ackedBatchPath(qdir, batch.batchId)), "Batch moved to acked/")
  check(receivedBatchIds == @[batch.batchId], "Drain resent the same batch_id")
  check(receivedAttemptIds == @[att.attemptId], "Drain resent the same attempt_id")

# ── 2. Lost ACK → resend creates no duplicates at collector ───────────────────
block:
  let qdir = makeTempDir("lost_ack")
  defer: removeDir(qdir)

  var postCount = 0
  var uniqueBatches = initTable[string, int]()
  var uniqueAttempts = initTable[string, int]()

  let transport: CostsTransport = proc(
    url: string,
    headers: seq[(string, string)],
    body: string,
    timeoutMs: int
  ): tuple[code: int, body: string] =
    inc postCount
    let node = parseJson(body)
    let bid = node{"batch_id"}.getStr("")
    if uniqueBatches.hasKey(bid):
      uniqueBatches[bid] = uniqueBatches[bid] + 1
    else:
      uniqueBatches[bid] = 1
    if node.hasKey("attempts") and node["attempts"].kind == JArray:
      for a in node["attempts"]:
        let aid = a{"attempt_id"}.getStr("")
        if uniqueAttempts.hasKey(aid):
          uniqueAttempts[aid] = uniqueAttempts[aid] + 1
        else:
          uniqueAttempts[aid] = 1
    # First response: collector accepted but client never saw ACK (network loss → 000 / empty).
    if postCount == 1:
      return (0, "connection reset before ACK")
    # Second response: ACK; collector would dedupe by batch_id / attempt_id.
    return (200, """{"ok":true,"acked":true,"duplicate":false}""")

  let emitter = newCostsEmitter(
    runId = "run_lost_ack",
    queueDir = qdir,
    scenario = "lost_ack_proof",
    endpoint = "https://chiasme.test/costs",
    writeToken = "write_token_test",
    transport = transport
  )
  bindCostsStep(emitter, "investigate", role = "investigator")
  let att1 = recordProviderAttempt(
    emitter,
    provider = "openai-compatible",
    model = "gpt-5-nano",
    mode = "chat",
    status = "ok",
    providerRequestId = "chatcmpl_a",
    usage = TokenUsage(promptTokens: 5, completionTokens: 2, totalTokens: 7, isReported: true)
  )
  let att2 = recordProviderAttempt(
    emitter,
    provider = "openai-compatible",
    model = "gpt-5-nano",
    mode = "chat",
    status = "ok",
    providerRequestId = "chatcmpl_b",
    usage = TokenUsage(promptTokens: 8, completionTokens: 3, totalTokens: 11, isReported: true)
  )
  check(att1.attemptId != att2.attemptId, "Each provider attempt gets its own attempt_id")

  let batch = finalizeRecipeBatch(
    emitter,
    reportMarkdown = "# report\n",
    incomplete = false,
    sendNow = true
  )
  check(not emitter.lastAcked, "First send lost ACK → still pending")
  check(listPendingBatchIds(qdir).len == 1, "Batch remains pending after lost ACK")

  let drained = drainCostsQueue(
    qdir,
    writeToken = "write_token_test",
    transport = transport
  )
  check(drained.acked == 1, "Resend eventually ACKed")
  check(postCount == 2, "Exactly two POSTs (lost ACK + resend)")
  check(uniqueBatches.len == 1, "Collector saw a single batch_id")
  check(uniqueAttempts.len == 2, "Collector saw exactly two attempt_ids (no duplicate lines)")
  check(uniqueBatches[batch.batchId] == 2, "Same batch_id resent once")
  check(uniqueAttempts[att1.attemptId] == 2, "attempt_1 resent with same id")
  check(uniqueAttempts[att2.attemptId] == 2, "attempt_2 resent with same id")
  check(listPendingBatchIds(qdir).len == 0, "Queue empty after successful resend ACK")

# ── 3. Secrets redacted; prompts/responses kept for Chiasme layout ────────────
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
    "tool_calls": [{
      "id": "call_1",
      "type": "function",
      "function": {"name": "recordPatchProposal", "arguments": "{\"path\":\"main.nim\"}"}
    }]
  }
  discard recordProviderAttempt(
    emitter, "openai-compatible", "gpt-5.6-luna", "none", "ok",
    usage = TokenUsage(isReported: false),
    prompt = prompt,
    response = response
  )
  let dirty = """# notes
Authorization: Bearer sk-secret-should-not-leak
OPENAI_API_KEY=sk-abc
safe checkpoint note
"""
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
      extraNotes = dirty
    ),
    incomplete = false,
    sendNow = false
  )
  let payload = $batchToJson(batch)
  check("sk-secret" notin payload, "Secrets redacted from notes and prompts")
  check("sk-<redacted>" in payload, "Secret placeholders retained")
  check("Fix the defect" in payload, "Prompt content is sent")
  check("look at main.nim" in payload, "User prompt wording is sent")
  check("recordPatchProposal" in payload, "Model response/tool call is sent")
  check("safe checkpoint note" in payload, "Non-secret notes kept")
  check("report_markdown" in payload, "Batch carries markdown report")
  check(batch.attempts[0].usage.isReported == false, "Null usage preserved on attempt")
  check(batchToJson(batch)["attempts"][0]{"usage"}.kind == JNull, "JSON usage is null when unreported")
  check(batchToJson(batch)["attempts"][0].hasKey("prompt"), "Attempt includes prompt field")
  check(batchToJson(batch)["attempts"][0].hasKey("response"), "Attempt includes response field")

# ── 4. Drain CLI helper reports empty queue ───────────────────────────────────
block:
  let qdir = makeTempDir("drain_cli")
  defer: removeDir(qdir)
  ensureQueueLayout(qdir)
  check(drainCostsQueueCli(qdir) == 0, "drain-costs exit 0 on empty queue")

echo "\n[Summary] passed=", passedCount, " failed=", failedCount
if failedCount > 0:
  quit(1)
