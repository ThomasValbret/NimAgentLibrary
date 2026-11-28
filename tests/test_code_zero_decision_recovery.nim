## Deterministic Regression Suite for Code Zero Decision Recovery, Revision Context & Ollama Wire Contract
## ======================================================================================================
## Covers Sections 2, 3, and 4:
##   1. Valid response on 1st call -> normal flow, 0 repair calls.
##   2. Replay of sanitized real observed failure shape (`case1_direct_diagnostic` prose) -> 1 format
##      reformulation retry, 2 model calls counted in budget, 0 echo of invalid prose into repair prompt,
##      1 proposal recorded, patch verified & independently reconstructible on clean base checkout.
##   3. Two consecutive uninterpretable responses (bare diff + truncated/invalid JSON, plus empty,
##      ambiguous multi-tool/envelope-less JSON, and non-object tool arguments) -> explicit suspension,
##      deterministic `decisionDecodeKind` classification, bounded journal telemetry, 0 patch applications.
##   4. Exhausted inference/token budget before repair OR cross-process checkpoint resume after repair ->
##      0 calls beyond ceiling; persistent retry counters, proofs, and budget remain coherent.
##   5. Tool outside decision scope (`applyTrackedPatch` during `propose_patch`) and expired mandate
##      (`expiresAtMs` exceeded before tool dispatch) -> 0 side effects, 0 format retries, refusal remains
##      strictly distinct from format failure.
##   6. Prior red patch + restored worktree -> revision context & `ContextManifest` carry:
##      (a) red validation diagnostic linked to `testedSourceFingerprint`,
##      (b) rejected patch as pinned historical fragment (`patch:rejected_attempt_1`) with `-` and `+` lines,
##      (c) current restored `baseCommit` modifiable file (`current_source_fingerprint`);
##      plus offline loopback wire verification of `OllamaProvider` `/api/chat` `num_ctx=8192` & `finishReason`.

import std/[asyncdispatch, asynchttpserver, json, net, options, os, strutils]
import nimagent
import ../examples/codezero/application
import nimagent/providers/[ollama, openai_compatible]
import nimagent/core/task_runtime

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
  result = getTempDir() / ("cz_decrec_" & tag & "_" & $getCurrentProcessId() & "_" & $nowUnixMs())
  createDir(result)

const
  ## Sanitized real prose response observed on Call #3 of `case1_direct_diagnostic` (`qwen2.5-coder:7b` at `ef53b48`).
  SanitizedObservedCase1Prose =
    "The error message indicates that the execution of an external program failed due to an assertion defect in the Nim code. " &
    "Specifically, the assertion `allowBurstRequest(10, 10) == (true, 0)` failed, which means that the function `allowBurstRequest` " &
    "did not return the expected result.\n\n" &
    "In this case, the function is being called with `tokensAvailable = 10` and `cost = 10`, which should result in `(true, 0)`. " &
    "However, the assertion is failing, which means that the function is returning `(false, 10)` instead.\n\n" &
    "Once you have identified the problem, you can fix it and re-run the test to see if the issue has been resolved."

type
  RawReplySpec = object
    content*: string
    toolCalls*: seq[ToolCall]
    finishReason*: string
    usage*: TokenUsage

  ReplayDecisionProvider = ref object of LLMProvider
    callCount*: int
    replies*: seq[RawReplySpec]
    capturedMessages*: seq[seq[Message]]
    capturedSchemas*: seq[JsonNode]
    onBeforeReply*: proc(callIdx: int) {.closure.}

proc makeRawReply(
  content: string = "",
  toolCalls: seq[ToolCall] = @[],
  finishReason: string = "stop",
  promptTokens: int = 400,
  completionTokens: int = 80
): RawReplySpec =
  RawReplySpec(
    content: content,
    toolCalls: toolCalls,
    finishReason: finishReason,
    usage: TokenUsage(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      totalTokens: promptTokens + completionTokens
    )
  )

proc newReplayProvider(
  replies: openArray[RawReplySpec],
  onBeforeReply: proc(callIdx: int) {.closure.} = nil
): ReplayDecisionProvider =
  noteProviderInstantiated()
  ReplayDecisionProvider(
    options: defaultGenerationOptions(),
    callCount: 0,
    replies: @replies,
    capturedMessages: @[],
    capturedSchemas: @[],
    onBeforeReply: onBeforeReply
  )

method getMaxContextTokens*(p: ReplayDecisionProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: ReplayDecisionProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.callCount
  p.capturedMessages.add(messages)
  p.capturedSchemas.add(if toolsSchema != nil: toolsSchema.copy() else: nil)
  if p.onBeforeReply != nil:
    p.onBeforeReply(p.callCount)
  let idx = min(p.callCount - 1, p.replies.high)
  let spec = p.replies[idx]
  var msg = assistantMsg(spec.content, spec.toolCalls, spec.usage)
  when compiles(msg.finishReason):
    msg.finishReason = spec.finishReason
  return msg

proc joinMessagesText(msgs: seq[Message]): string =
  var parts: seq[string] = @[]
  for m in msgs:
    parts.add(m.content)
  parts.join("\n")

proc validCase1ProposalJson(): string =
  let payload = %*{
    "name": "recordPatchProposal",
    "arguments": {
      "declaredFiles": ["src/rate_limiter.nim"],
      "rationale": "Allow exact-cost burst requests by changing > to >= in allowBurstRequest.",
      "edits": [
        {
          "filePath": "src/rate_limiter.nim",
          "oldText": "  if tokensAvailable > cost:\n    return (true, tokensAvailable - cost)",
          "newText": "  if tokensAvailable >= cost:\n    return (true, tokensAvailable - cost)"
        }
      ]
    }
  }
  $payload

proc verifyDeliveredDiffOnFreshClone(setup: CodeZeroCampaignCaseSetup, rep: CodeZeroDeliveryReport): bool =
  let verifyRoot = setup.runDir / "independent_verify_clone"
  if dirExists(verifyRoot):
    removeDir(verifyRoot)
  let wtAdd = runSubprocessArgv(
    executable = "git",
    args = @["-C", setup.repoPath, "worktree", "add", "--detach", verifyRoot, setup.baseCommit],
    workingDir = setup.repoPath,
    timeoutMs = 15_000
  )
  if wtAdd.exitCode != 0:
    return false
  defer:
    discard runSubprocessArgv(
      executable = "git",
      args = @["-C", setup.repoPath, "worktree", "remove", "--force", verifyRoot],
      workingDir = setup.repoPath,
      timeoutMs = 15_000
    )
  let patchAbs = setup.runDir / rep.deliveredDiffRelPath
  if not fileExists(patchAbs) or readFile(patchAbs).len == 0:
    return false
  let applyRes = runSubprocessArgv(
    executable = "git",
    args = @["-C", verifyRoot, "apply", "--whitespace=nowarn", patchAbs],
    workingDir = verifyRoot,
    timeoutMs = 15_000
  )
  if applyRes.exitCode != 0:
    return false
  var verifyMandate = setup.taskConfig.mandate
  verifyMandate.worktreePath = verifyRoot
  let rebuiltFp = computeWorktreeSnapshot(verifyMandate).sourceFingerprint
  return rebuiltFp == rep.testedSourceFingerprint and rebuiltFp == rep.deliveredSourceFingerprint

echo "\n[Suite] Code Zero — Decision Recovery, Revision Context & Provider Wire Contracts"

# ── Scenario 1: Valid response on 1st call -> normal flow, 0 repair calls ──
block scenario1ValidFirstCall:
  let dir = makeTempDir("scen1_valid_first")
  defer: removeDir(dir)

  let setup = createCodeZeroCampaignCase(
    rootDir = dir,
    kind = czcDirectDiagnostic,
    promptMode = czpmUnifiedContextV1,
    enableInvestigationLoop = true,
    enableRevisionLoop = true,
    maxPatchAttempts = 2,
    sessionId = "cz_scen1"
  )
  let prov = newReplayProvider([
    makeRawReply(content = validCase1ProposalJson(), promptTokens = 510, completionTokens = 90)
  ])
  let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
  defer: closeCodeZeroAgent(agent)

  let outcome = waitFor runCodeZero(agent, setup.taskConfig)
  let st = outcome.taskResult.state
  check(outcome.taskResult.status == tosCompleted, "Scenario 1: task completed on 1st valid call")
  check(outcome.taskResult.businessStatus == bcsPassed, "Scenario 1: businessStatus == bcsPassed")
  check(prov.callCount == 1, "Scenario 1: exactly 1 provider call (zero repair calls)")
  check(st.budget.inferenceAttempts == 1 and st.budget.inferencesUsed == 1, "Scenario 1: budget records 1 inference")
  check(st.toView().getObservationInt("decision_format_retries_total", 0) == 0, "Scenario 1: 0 format retries recorded")
  check(st.toView().getObservationInt("uninterpretable_responses_count", 0) == 0, "Scenario 1: 0 uninterpretable responses")
  check(outcome.deliveryReport.isSome and verifyDeliveredDiffOnFreshClone(setup, outcome.deliveryReport.get()),
    "Scenario 1: delivered diff independently reconstructs tested fingerprint on clean checkout")

# ── Scenario 2: Replaying sanitized real observed prose failure -> 1 repair call, 2 inferences counted, 1 proposal, no echo ──
block scenario2MalformedThenValidProposal:
  let dir = makeTempDir("scen2_prose_then_valid")
  defer: removeDir(dir)

  let setup = createCodeZeroCampaignCase(
    rootDir = dir,
    kind = czcDirectDiagnostic,
    promptMode = czpmUnifiedContextV1,
    enableInvestigationLoop = true,
    enableRevisionLoop = true,
    maxPatchAttempts = 2,
    sessionId = "cz_scen2"
  )
  let prov = newReplayProvider([
    makeRawReply(content = SanitizedObservedCase1Prose, promptTokens = 600, completionTokens = 140),
    makeRawReply(content = validCase1ProposalJson(), promptTokens = 650, completionTokens = 95)
  ])
  let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
  defer: closeCodeZeroAgent(agent)

  let outcome = waitFor runCodeZero(agent, setup.taskConfig)
  let st = outcome.taskResult.state
  check(outcome.taskResult.status == tosCompleted, "Scenario 2: recovered from observed prose response and completed")
  check(outcome.taskResult.businessStatus == bcsPassed, "Scenario 2: businessStatus == bcsPassed after format repair")
  check(prov.callCount == 2, "Scenario 2: exactly 2 provider calls (1 initial + 1 reformulation retry)")
  check(st.budget.inferenceAttempts == 2 and st.budget.inferencesUsed == 2,
    "Scenario 2: real inference budget charged for both calls (2/10)")
  check(st.budget.tokensUsed.totalTokens == (600 + 140 + 650 + 95),
    "Scenario 2: real token budget charged across initial malformed call + repair call")
  check(st.toView().getObservationInt("decision_format_retries_total", 0) == 1,
    "Scenario 2: persistent decision_format_retries_total == 1")
  check(st.toView().getObservationInt("uninterpretable_responses_count", 0) == 1,
    "Scenario 2: uninterpretable_responses_count == 1")
  check(st.toView().getObservationInt("patch_proposals_count", 0) == 1,
    "Scenario 2: only 1 patch proposal recorded")
  check(outcome.deliveryReport.isSome and verifyDeliveredDiffOnFreshClone(setup, outcome.deliveryReport.get()),
    "Scenario 2: delivered diff passes clean-checkout verification")

  if prov.capturedMessages.len >= 2:
    let retryPromptText = joinMessagesText(prov.capturedMessages[1])
    check("The error message indicates that the execution of an external program failed" notin retryPromptText,
      "Scenario 2: invalid prose response is NEVER echoed back into the repair prompt as instructions")
    check("prose_only_response" in retryPromptText and "recordPatchProposal" in retryPromptText,
      "Scenario 2: repair prompt states short failure reason and expected structured tool action")
    check("Fix allowBurstRequest in src/rate_limiter.nim" in retryPromptText and "allowBurstRequest*" in retryPromptText,
      "Scenario 2: repair prompt retains goal, current state, and versioned source evidence")
  else:
    check(false, "Scenario 2: expected 2 captured message sets for repair prompt inspection")

  var sawFormatFailureJournal = false
  var sawFormatResolvedJournal = false
  var allJournalBounded = true
  for rec in agent.storage.listRecords({srkJournalEvent}):
    let raw = $rec.payload
    if raw.len > 4096 or "Once you have identified the problem, you can fix it" in raw:
      allJournalBounded = false
    let attrs = rec.payload{"attributes"}
    if attrs != nil and attrs.kind == JObject:
      if attrs{"event"}.getStr("") == "decision_format_failure" and
         attrs{"failureKind"}.getStr("") == "prose_only_response" and
         attrs{"formatRetryScheduled"}.getBool(false) == true and
         attrs{"manifestId"}.getStr("").len > 0:
        sawFormatFailureJournal = true
      if attrs{"event"}.getStr("") == "decision_format_retry_resolved":
        sawFormatResolvedJournal = true
  check(sawFormatFailureJournal and sawFormatResolvedJournal,
    "Scenario 2: journal records failure kind, phase, manifestId, scheduled retry, and resolved outcome")
  check(allJournalBounded, "Scenario 2: journal stays bounded and excludes raw prose dumps")

# ── Scenario 3: Two uninterpretable responses -> explicit suspension & 0 patch applications + full failure taxonomy ──
block scenario3TwoUninterpretableAndTaxonomy:
  # 3a. Bare unified diff on Call #1, truncated JSON (`finish_reason="length"`) on Call #2 -> suspend, 0 patches
  block:
    let dir = makeTempDir("scen3_two_uninterpretable")
    defer: removeDir(dir)

    let setup = createCodeZeroCampaignCase(
      rootDir = dir,
      kind = czcDirectDiagnostic,
      promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true,
      enableRevisionLoop = true,
      maxPatchAttempts = 2,
      sessionId = "cz_scen3a"
    )
    let bareDiffText =
      "diff --git a/src/rate_limiter.nim b/src/rate_limiter.nim\n" &
      "--- a/src/rate_limiter.nim\n+++ b/src/rate_limiter.nim\n" &
      "@@ -5,2 +5,2 @@\n-  if tokensAvailable > cost:\n+  if tokensAvailable >= cost:\n"
    let truncatedJsonText =
      "{\"name\": \"recordPatchProposal\", \"arguments\": {\"declaredFiles\": [\"src/rate_limiter.nim\"], \"edits\": ["

    let prov = newReplayProvider([
      makeRawReply(content = bareDiffText, finishReason = "stop"),
      makeRawReply(content = truncatedJsonText, finishReason = "length")
    ])
    let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(agent)

    let outcome = waitFor runCodeZero(agent, setup.taskConfig)
    let st = outcome.taskResult.state
    check(outcome.taskResult.status == tosSuspended, "Scenario 3a: explicit suspension after 2 uninterpretable responses")
    check(prov.callCount == 2, "Scenario 3a: stopped at 2 calls (at most 1 retry per decision)")
    check(st.toView().getObservationBool("patch_applied", false) == false, "Scenario 3a: zero patch applications")
    check(st.toView().getObservationInt("patch_proposals_count", 0) == 0, "Scenario 3a: bare diff never recorded as proposal")
    check(readFile(setup.worktreePath / "src" / "rate_limiter.nim") == Case1BuggyRateLimiter,
      "Scenario 3a: worktree untouched by bare diff or truncated JSON")
    check(st.suspension.isSome and st.suspension.get().code == "uninterpretable_llm_decision",
      "Scenario 3a: suspension code == uninterpretable_llm_decision")
    let suspData = if st.suspension.isSome: st.suspension.get().data else: nil
    check(suspData != nil and suspData{"decisionDecodeKind"}.getStr("") == "truncated_output",
      "Scenario 3a: suspension classifies second failure as truncated_output (finish_reason=length)")

    var sawBareDiffKind = false
    for rec in agent.storage.listRecords({srkJournalEvent}):
      let attrs = rec.payload{"attributes"}
      if attrs != nil and attrs{"failureKind"}.getStr("") == "bare_diff_or_code_fence":
        sawBareDiffKind = true
    check(sawBareDiffKind, "Scenario 3a: journal classified first failure as bare_diff_or_code_fence")

  # 3b. Empty response, ambiguous multi-tool payload, and invalid (non-object) tool arguments
  block:
    let dir = makeTempDir("scen3_taxonomy_matrix")
    defer: removeDir(dir)

    let setup = createCodeZeroCampaignCase(
      rootDir = dir,
      kind = czcDirectDiagnostic,
      promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true,
      enableRevisionLoop = false,
      sessionId = "cz_scen3b"
    )
    let ambiguousTwoTools = @[
      ToolCall(id: "tc_1", name: "listAuthorizedFiles", arguments: "{}"),
      ToolCall(id: "tc_2", name: "readWorktreeFile", arguments: """{"path":"tests/test_targeted_burst.nim"}""")
    ]
    let invalidArgsJson = """{"name": "recordPatchProposal", "arguments": ["not_an_object"]}"""

    # Empty -> Ambiguous -> suspends with ambiguous_decision_payload
    let prov = newReplayProvider([
      makeRawReply(content = "   \n\t  "),
      makeRawReply(content = "", toolCalls = ambiguousTwoTools)
    ])
    let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
    let outcome = waitFor runCodeZero(agent, setup.taskConfig)
    let st = outcome.taskResult.state
    let suspData = if st.suspension.isSome: st.suspension.get().data else: nil
    check(outcome.taskResult.status == tosSuspended and
          suspData != nil and
          suspData{"decisionDecodeKind"}.getStr("") == "ambiguous_decision_payload",
      "Scenario 3b: distinguishes empty_response then ambiguous_decision_payload (multiple native tool calls)")
    var sawEmptyKind = false
    for rec in agent.storage.listRecords({srkJournalEvent}):
      let attrs = rec.payload{"attributes"}
      if attrs != nil and attrs{"failureKind"}.getStr("") == "empty_response":
        sawEmptyKind = true
    check(sawEmptyKind, "Scenario 3b: journal classified whitespace-only reply as empty_response")
    closeCodeZeroAgent(agent)

    # Invalid JSON -> Invalid tool arguments -> suspends with invalid_tool_arguments
    let dir2 = makeTempDir("scen3_invalid_args")
    defer: removeDir(dir2)
    let setup2 = createCodeZeroCampaignCase(
      rootDir = dir2,
      kind = czcDirectDiagnostic,
      promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true,
      enableRevisionLoop = false,
      sessionId = "cz_scen3c"
    )
    let prov2 = newReplayProvider([
      makeRawReply(content = "{\"name\": \"recordPatchProposal\", broken_json}"),
      makeRawReply(content = invalidArgsJson)
    ])
    let agent2 = newCodeZeroAgent(setup2.taskConfig, provider = prov2)
    let out2 = waitFor runCodeZero(agent2, setup2.taskConfig)
    let st2 = out2.taskResult.state
    let suspData2 = if st2.suspension.isSome: st2.suspension.get().data else: nil
    check(out2.taskResult.status == tosSuspended and
          suspData2 != nil and
          suspData2{"decisionDecodeKind"}.getStr("") == "invalid_tool_arguments",
      "Scenario 3b: distinguishes invalid_or_truncated_json then invalid_tool_arguments")
    closeCodeZeroAgent(agent2)

# ── Scenario 4: Exhausted budget before repair AND cross-process checkpoint resume after repair ──
block scenario4BudgetAndResumeCoherence:
  # 4a. Inference ceiling maxInferences=1 -> 0 repair calls beyond ceiling
  block:
    let dir = makeTempDir("scen4_inf_ceiling")
    defer: removeDir(dir)

    var setup = createCodeZeroCampaignCase(
      rootDir = dir,
      kind = czcDirectDiagnostic,
      promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true,
      enableRevisionLoop = true,
      sessionId = "cz_scen4a"
    )
    setup.taskConfig.budget.maxInferences = 1
    let prov = newReplayProvider([
      makeRawReply(content = SanitizedObservedCase1Prose),
      makeRawReply(content = validCase1ProposalJson())
    ])
    let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(agent)

    let outcome = waitFor runCodeZero(agent, setup.taskConfig)
    let st = outcome.taskResult.state
    check(outcome.taskResult.status == tosSuspended, "Scenario 4a: suspended cleanly at maxInferences=1")
    check(prov.callCount == 1, "Scenario 4a: ZERO calls beyond maxInferences=1 ceiling")
    check(st.budget.inferenceAttempts == 1 and st.budget.inferencesUsed == 1,
      "Scenario 4a: inference budget stays strictly at 1/1")
    check(st.toView().getObservationInt("decision_format_retries_total", 0) == 0,
      "Scenario 4a: 0 retries scheduled when inference ceiling reached")
    check(st.suspension.isSome and st.suspension.get().code == "inference_budget_exhausted",
      "Scenario 4a: explicit inference_budget_exhausted suspension code")

  # 4b. Token ceiling reached on Call #1 -> 0 repair calls beyond ceiling
  block:
    let dir = makeTempDir("scen4_tok_ceiling")
    defer: removeDir(dir)

    var setup = createCodeZeroCampaignCase(
      rootDir = dir,
      kind = czcDirectDiagnostic,
      promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true,
      enableRevisionLoop = true,
      sessionId = "cz_scen4b"
    )
    setup.taskConfig.budget.maxTotalTokens = 500
    let prov = newReplayProvider([
      makeRawReply(content = SanitizedObservedCase1Prose, promptTokens = 450, completionTokens = 80),
      makeRawReply(content = validCase1ProposalJson())
    ])
    let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(agent)

    let outcome = waitFor runCodeZero(agent, setup.taskConfig)
    check(outcome.taskResult.status == tosSuspended, "Scenario 4b: suspended cleanly when token ceiling reached")
    check(prov.callCount == 1, "Scenario 4b: ZERO calls beyond maxTotalTokens=500 ceiling")
    check(outcome.taskResult.state.suspension.isSome and
          outcome.taskResult.state.suspension.get().code == "token_budget_exhausted",
      "Scenario 4b: explicit token_budget_exhausted suspension code")

  # 4c. Cross-process resume after retry: persistent retry counter prevents extra retry & preserves budget/proofs
  block:
    let dir = makeTempDir("scen4_resume_after_retry")
    defer: removeDir(dir)

    var setup = createCodeZeroCampaignCase(
      rootDir = dir,
      kind = czcDirectDiagnostic,
      promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true,
      enableRevisionLoop = true,
      sessionId = "cz_scen4c"
    )
    # Process 1: Call #1 prose -> Call #2 prose (exhausts the 1 retry, suspends at inferences=2)
    let prov1 = newReplayProvider([
      makeRawReply(content = SanitizedObservedCase1Prose, promptTokens = 300, completionTokens = 50),
      makeRawReply(content = SanitizedObservedCase1Prose, promptTokens = 320, completionTokens = 55)
    ])
    let agent1 = newCodeZeroAgent(setup.taskConfig, provider = prov1)
    let out1 = waitFor runCodeZero(agent1, setup.taskConfig)
    check(out1.taskResult.status == tosSuspended and prov1.callCount == 2,
      "Scenario 4c: Process 1 suspended after 1 initial + 1 retry (2 calls)")
    let cpPath = out1.checkpointPath
    closeCodeZeroAgent(agent1)

    # Process 2: Resume from checkpoint with a provider; retry for this decision turn was ALREADY used -> 0 extra retries!
    let prov2 = newReplayProvider([
      makeRawReply(content = SanitizedObservedCase1Prose, promptTokens = 310, completionTokens = 50),
      makeRawReply(content = validCase1ProposalJson())
    ])
    let agent2 = newCodeZeroAgent(setup.taskConfig, provider = prov2)
    let out2 = waitFor resumeCodeZero(agent2, setup.taskConfig, checkpointPath = cpPath)
    let st2 = out2.taskResult.state
    check(out2.taskResult.status == tosSuspended,
      "Scenario 4c: Process 2 suspends immediately when resumed decision fails without granting a second retry")
    check(prov2.callCount <= 1,
      "Scenario 4c: Process 2 never grants an extra reformulation retry across checkpoint resume")
    check(st2.toView().getObservationInt("decision_format_retries_total", 0) == 1,
      "Scenario 4c: persistent decision_format_retries_total == 1 preserved across resume")
    check(st2.budget.inferenceAttempts == 2 + prov2.callCount,
      "Scenario 4c: cumulative inferenceAttempts remains coherent across checkpoint resume")
    closeCodeZeroAgent(agent2)

# ── Scenario 5: Out-of-scope tool or expired mandate -> 0 side effects, refusal stays distinct from format failure ──
block scenario5UnauthorizedToolAndExpiredMandate:
  # 5a. Model calls `applyTrackedPatch` during `propose_patch` (outside relevantToolNames)
  block:
    let dir = makeTempDir("scen5_out_of_scope_tool")
    defer: removeDir(dir)

    let setup = createCodeZeroCampaignCase(
      rootDir = dir,
      kind = czcDirectDiagnostic,
      promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true,
      enableRevisionLoop = true,
      sessionId = "cz_scen5a"
    )
    let singleForbidden = @[ToolCall(id: "forb_1", name: "applyTrackedPatch", arguments: "{}")]
    let prov = newReplayProvider([
      makeRawReply(toolCalls = singleForbidden),
      makeRawReply(toolCalls = singleForbidden)
    ])
    let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(agent)

    let outcome = waitFor runCodeZero(agent, setup.taskConfig)
    let st = outcome.taskResult.state
    check(st.toView().getObservationInt("decision_format_retries_total", 0) == 0,
      "Scenario 5a: out-of-scope tool triggers ZERO format retries")
    check(st.toView().getObservationBool("patch_applied", false) == false,
      "Scenario 5a: zero side effects when tool is outside decision scope")
    check(outcome.taskResult.status == tosSuspended and
          st.suspension.isSome and
          st.suspension.get().code != "uninterpretable_llm_decision",
      "Scenario 5a: refusal code (" & (if st.suspension.isSome: st.suspension.get().code else: "none") &
      ") stays distinct from uninterpretable_llm_decision")

  # 5b. Mandate expires right before `recordPatchProposal` executes -> 0 side effects, 0 format retries, mandate_expired
  block:
    let dir = makeTempDir("scen5_expired_mandate")
    defer: removeDir(dir)

    var setup = createCodeZeroCampaignCase(
      rootDir = dir,
      kind = czcDirectDiagnostic,
      promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true,
      enableRevisionLoop = true,
      sessionId = "cz_scen5b"
    )
    var nowClockMs: int64 = 1_000
    setup.taskConfig.mandate.expiresAtMs = 5_000
    let prov = newReplayProvider(
      [makeRawReply(content = validCase1ProposalJson())],
      onBeforeReply = proc(callIdx: int) =
        nowClockMs = 9_000 # Advance clock past expiresAtMs while model generates proposal
    )
    let agent = newCodeZeroAgent(
      setup.taskConfig,
      provider = prov,
      clock = proc(): int64 = nowClockMs
    )
    defer: closeCodeZeroAgent(agent)

    let outcome = waitFor runCodeZero(agent, setup.taskConfig)
    let st = outcome.taskResult.state
    check(prov.callCount == 1, "Scenario 5b: expired mandate stops immediately with 0 extra LLM calls")
    check(st.toView().getObservationInt("decision_format_retries_total", 0) == 0,
      "Scenario 5b: expired mandate triggers ZERO format retries")
    check(readFile(setup.worktreePath / "src" / "rate_limiter.nim") == Case1BuggyRateLimiter,
      "Scenario 5b: zero side effects on worktree after mandate expiration")
    check(outcome.taskResult.status == tosFailed and
          outcome.taskResult.errorKind == ekSecurity and
          "mandate_expired" in outcome.taskResult.errorMessage,
      "Scenario 5b: mandate_expired security refusal stays distinct from format failure")

# ── Scenario 6: Prior red patch & restored worktree context + OllamaProvider `/api/chat` num_ctx & finishReason ──
block scenario6RevisionContextAndOllamaWire:
  # 6a. Prior red patch + restored worktree -> new context includes diagnostic (`testedFp`), rejected patch (`patch:rejected_attempt_1`), and current restored modifiable file
  block:
    let dir = makeTempDir("scen6_revision_ctx")
    defer: removeDir(dir)

    let setup = createCodeZeroCampaignCase(
      rootDir = dir,
      kind = czcDirectDiagnostic,
      promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true,
      enableRevisionLoop = true,
      maxPatchAttempts = 2,
      sessionId = "cz_scen6a"
    )
    let badAttempt1Json = $(%*{
      "name": "recordPatchProposal",
      "arguments": {
        "declaredFiles": ["src/rate_limiter.nim"],
        "rationale": "Wrong attempt replacing fallback return.",
        "edits": [
          {
            "filePath": "src/rate_limiter.nim",
            "oldText": "  return (false, tokensAvailable)",
            "newText": "  return (true, tokensAvailable - cost)"
          }
        ]
      }
    })
    let prov = newReplayProvider([
      makeRawReply(content = badAttempt1Json),
      makeRawReply(content = validCase1ProposalJson())
    ])
    let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(agent)

    let outcome = waitFor runCodeZero(agent, setup.taskConfig)
    check(outcome.taskResult.status == tosCompleted and outcome.taskResult.businessStatus == bcsPassed,
      "Scenario 6a: revision succeeded on attempt #2 after red attempt #1")

    let baseFp = outcome.taskResult.state.toView().getObservationStr("initial_source_fingerprint", "")
    let testedFp = outcome.taskResult.state.toView().getObservationStr("last_failed_tested_fingerprint", "")
    check(testedFp.len == 64 and testedFp != baseFp,
      "Scenario 6a: recorded distinct testedSourceFingerprint for failed attempt #1")

    if prov.capturedMessages.len >= 2:
      let revPrompt = joinMessagesText(prov.capturedMessages[1])
      check("id=\"diag:validation_failure_1\"" in revPrompt and testedFp in revPrompt,
        "Scenario 6a: revision context links red validation diagnostic to exact testedSourceFingerprint")
      check("id=\"patch:rejected_attempt_1\"" in revPrompt and
            "-  return (false, tokensAvailable)" in revPrompt and
            "+  return (true, tokensAvailable - cost)" in revPrompt,
        "Scenario 6a: revision context includes pinned historical rejected patch with both '-' and '+' lines")
      check("id=\"file:src/rate_limiter.nim\"" in revPrompt and
            "7:   return (false, tokensAvailable)" in revPrompt and
            baseFp in revPrompt,
        "Scenario 6a: revision context shows restored baseCommit file lines and current_source_fingerprint")
    else:
      check(false, "Scenario 6a: expected 2 captured LLM calls")

    var sawRejectedPatchInManifest = false
    for rec in agent.storage.listRecords({srkContextManifest}):
      if rec.payload{"decisionPurpose"}.getStr("") == "revise_failed_patch":
        let incFrags = rec.payload{"includedFragments"}
        if incFrags != nil and incFrags.kind == JArray:
          for f in incFrags:
            if f{"fragmentId"}.getStr("") == "patch:rejected_attempt_1" and
               f{"selectionReason"}.getStr("") == "rejected_patch_historical":
              sawRejectedPatchInManifest = true
    check(sawRejectedPatchInManifest,
      "Scenario 6a: persisted ContextManifest records patch:rejected_attempt_1 with reason=rejected_patch_historical")

  # 6b. Loopback wire test for `OllamaProvider`: honors `num_ctx=8192` on `/api/chat`, preserves native `tool_calls` & `finishReason`
  block:
    var server = newAsyncHttpServer()
    server.listen(Port(0), "127.0.0.1")
    let portNum = int(server.getPort())
    var capturedPath = ""
    var capturedBody: JsonNode = nil
    var reqIndex = 0

    proc handleOne() {.async.} =
      await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
        {.cast(gcsafe).}:
          inc reqIndex
          capturedPath = req.url.path
          capturedBody = parseJson(req.body)
          if reqIndex == 1:
            let reply = %*{
              "model": "qwen2.5-coder:7b",
              "done": true,
              "done_reason": "stop",
              "prompt_eval_count": 3120,
              "eval_count": 48,
              "message": {
                "role": "assistant",
                "content": "",
                "tool_calls": [
                  {
                    "function": {
                      "name": "recordPatchProposal",
                      "arguments": {
                        "declaredFiles": ["src/rate_limiter.nim"],
                        "rationale": "ok"
                      }
                    }
                  }
                ]
              }
            }
            await req.respond(Http200, $reply, newHttpHeaders([("Content-Type", "application/json")]))
          else:
            let reply2 = %*{
              "model": "qwen2.5-coder:7b",
              "done": true,
              "done_reason": "length",
              "prompt_eval_count": 4096,
              "eval_count": 512,
              "message": {
                "role": "assistant",
                "content": "{\"name\": \"recordPatchProposal\", \"arguments\": {"
              }
            }
            await req.respond(Http200, $reply2, newHttpHeaders([("Content-Type", "application/json")]))
      )

    let ol = newOllamaProvider(
      baseUrl = "http://127.0.0.1:" & $portNum,
      model = "qwen2.5-coder:7b",
      temperature = 0.0
    )
    let schema = %*[{
      "type": "function",
      "function": {"name": "recordPatchProposal", "parameters": {"type": "object"}}
    }]

    var resp1 = Message(role: Role.Assistant, content: "")
    var resp1Ok = false
    let serveFut1 = handleOne()
    try:
      resp1 = waitFor ol.generate(@[systemMsg("sys"), userMsg("usr")], toolsSchema = schema)
      resp1Ok = true
    except CatchableError:
      discard
    waitFor serveFut1

    check(capturedPath == "/api/chat",
      "Scenario 6b: OllamaProvider routes chat generation to native /api/chat so options.num_ctx is honored")
    check(capturedBody != nil and capturedBody{"options"}{"num_ctx"}.getInt(0) == 8192,
      "Scenario 6b: OllamaProvider sends options.num_ctx == 8192 matching getMaxContextTokens()")
    check(capturedBody != nil and capturedBody.hasKey("stream") and not capturedBody{"stream"}.getBool(true),
      "Scenario 6b: /api/chat request is non-streaming (stream == false)")
    check(resp1Ok and resp1.toolCalls.len == 1 and resp1.toolCalls[0].name == "recordPatchProposal",
      "Scenario 6b: OllamaProvider decodes native tool_calls with JObject arguments without loss")
    check(resp1Ok and resp1.usage.promptTokens == 3120 and resp1.usage.completionTokens == 48,
      "Scenario 6b: OllamaProvider decodes prompt_eval_count and eval_count into TokenUsage")

    var resp2 = Message(role: Role.Assistant, content: "")
    var resp2Ok = false
    let serveFut2 = handleOne()
    try:
      resp2 = waitFor ol.generate(@[userMsg("usr2")], toolsSchema = schema)
      resp2Ok = true
    except CatchableError:
      discard
    waitFor serveFut2
    server.close()

    when compiles(resp2.finishReason):
      check(resp2Ok and resp2.finishReason == "length",
        "Scenario 6b: OllamaProvider preserves done_reason='length' truncation signal in Message.finishReason")
    else:
      check(false, "Scenario 6b: Message.finishReason missing before fix")

    let openAiTrunc = parseOpenAIChatResponse(parseJson("""{
      "choices": [{"message": {"role": "assistant", "content": "{"}, "finish_reason": "length"}],
      "usage": {"prompt_tokens": 100, "completion_tokens": 50, "total_tokens": 150}
    }"""))
    when compiles(openAiTrunc.finishReason):
      check(openAiTrunc.finishReason == "length",
        "Scenario 6b: parseOpenAIChatResponse preserves choices[0].finish_reason='length'")
    else:
      check(false, "Scenario 6b: parseOpenAIChatResponse finishReason missing before fix")

type
  OutageOnReformulationProvider = ref object of LLMProvider
    calls*: int
    failFrom*: int
    firstReply*: string

method getMaxContextTokens*(p: OutageOnReformulationProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: OutageOnReformulationProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  if p.calls >= p.failFrom:
    raiseProviderUnavailable("Simulated outage during reformulation", providerName = "sim", statusCode = 503)
  return assistantMsg(p.firstReply, @[], TokenUsage(promptTokens: 600, completionTokens: 140, totalTokens: 740))

# ── Scenario 7: reservation contract of the single reformulation (in-process) ──
proc countJournalEvent(agent: Agent, name: string): int =
  for ev in agent.journal.events:
    if ev.attributes != nil and ev.attributes.kind == JObject and
       ev.attributes{"event"}.getStr("") == name:
      inc result

proc journalEventsNamed(agent: Agent, name: string): seq[JournalEvent] =
  for ev in agent.journal.events:
    if ev.attributes != nil and ev.attributes.kind == JObject and
       ev.attributes{"event"}.getStr("") == name:
      result.add(ev)

block scenario7ReservationContract:
  # 7a. Replay of the captured invalid response then a deterministic corrected one:
  #     2 provider calls, 1 reservation (distinct from the receipt), 1 reformulation.
  block:
    let dir = makeTempDir("scen7a_replay")
    defer: removeDir(dir)
    let setup = createCodeZeroCampaignCase(
      rootDir = dir, kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 2,
      sessionId = "cz_scen7a"
    )
    let prov = newReplayProvider([
      makeRawReply(content = SanitizedObservedCase1Prose, promptTokens = 600, completionTokens = 140),
      makeRawReply(content = validCase1ProposalJson(), promptTokens = 650, completionTokens = 95)
    ])
    let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(agent)
    let outcome = waitFor runCodeZero(agent, setup.taskConfig)
    let st = outcome.taskResult.state
    check(prov.callCount == 2 and st.budget.inferenceAttempts == 2,
      "Scenario 7a: exactly 2 provider calls / 2 inference attempts")
    check(st.toView().getObservationInt("decision_format_retries_total", 0) == 1,
      "Scenario 7a: exactly 1 reformulation")
    check(countJournalEvent(agent, "decision_format_retry_planned") == 1 and
          countJournalEvent(agent, "decision_format_retry_reserved") == 1 and
          countJournalEvent(agent, "decision_format_retry_response_received") == 1,
      "Scenario 7a: journal distinguishes planned / reserved / response received (1 each)")
    let reserved = journalEventsNamed(agent, "decision_format_retry_reserved")
    var startedIds: seq[string] = @[]
    for ev in agent.journal.events:
      if ev.kind == jekInferenceStarted: startedIds.add(ev.actionId)
    check(reserved.len == 1 and startedIds.len == 2 and reserved[0].actionId == startedIds[1],
      "Scenario 7a: reservation is correlated with the 2nd inference action id")
    check(st.toView().getObservationStr("decision_format_retry_state", "x") == "",
      "Scenario 7a: reformulation lifecycle cleared after the valid answer")
    check(outcome.taskResult.status == tosCompleted and
          outcome.deliveryReport.isSome and
          verifyDeliveredDiffOnFreshClone(setup, outcome.deliveryReport.get()),
      "Scenario 7a: delivered patch re-applied on a fresh checkout of baseCommit passes (runtime validation on these inputs)")

  # 7b. Persistence failure at reservation time: NO provider call; planned state survives and is sendable.
  block:
    let dir = makeTempDir("scen7b_persist_fail")
    defer: removeDir(dir)
    let setup = createCodeZeroCampaignCase(
      rootDir = dir, kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 2,
      sessionId = "cz_scen7b"
    )
    let prov1 = newReplayProvider([
      makeRawReply(content = SanitizedObservedCase1Prose),
      makeRawReply(content = validCase1ProposalJson())
    ])
    let agent1 = newCodeZeroAgent(setup.taskConfig, provider = prov1)
    let recordsPath = FileStorageBackend(agent1.storage).recordsPath
    var sabotaged = false
    agent1.journal.addListener(proc(ev: JournalEvent) =
      if not sabotaged and ev.attributes != nil and ev.attributes.kind == JObject and
         ev.attributes{"event"}.getStr("") == "decision_format_retry_planned":
        sabotaged = true
        moveFile(recordsPath, recordsPath & ".bak")
        createDir(recordsPath)  # any further durable append now fails
    )
    var persistenceFailed = false
    try:
      discard waitFor runCodeZero(agent1, setup.taskConfig)
    except CatchableError:
      persistenceFailed = true
    check(sabotaged and persistenceFailed,
      "Scenario 7b: durable persistence failure at reservation aborts the run")
    check(prov1.callCount == 1,
      "Scenario 7b: no provider call leaves when the reservation cannot be persisted (calls=" & $prov1.callCount & ")")
    if dirExists(recordsPath): removeDir(recordsPath)
    moveFile(recordsPath & ".bak", recordsPath)
    try: closeCodeZeroAgent(agent1) except CatchableError: discard

    let prov2 = newReplayProvider([makeRawReply(content = validCase1ProposalJson())])
    let agent2 = newCodeZeroAgent(setup.taskConfig, provider = prov2)
    defer: closeCodeZeroAgent(agent2)
    let out2 = waitFor resumeCodeZero(agent2, setup.taskConfig)
    let st2 = out2.taskResult.state
    check(prov2.callCount == 1 and out2.taskResult.status == tosCompleted,
      "Scenario 7b: the merely planned reformulation (no durable reservation) is sent once on resume")
    check(st2.budget.inferenceAttempts == 2 and
          st2.toView().getObservationInt("decision_format_retries_total", 0) == 1,
      "Scenario 7b: 2 attempts / 1 reformulation in total")

  # 7c. A later independent decision gets its own reformulation right.
  block:
    let dir = makeTempDir("scen7c_independent")
    defer: removeDir(dir)
    let setup = createCodeZeroCampaignCase(
      rootDir = dir, kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 2,
      sessionId = "cz_scen7c"
    )
    let badAttemptJson = $(%*{
      "name": "recordPatchProposal",
      "arguments": {
        "declaredFiles": ["src/rate_limiter.nim"],
        "rationale": "Wrong attempt replacing fallback return.",
        "edits": [{
          "filePath": "src/rate_limiter.nim",
          "oldText": "  return (false, tokensAvailable)",
          "newText": "  return (true, tokensAvailable - cost)"
        }]
      }
    })
    let prov = newReplayProvider([
      makeRawReply(content = SanitizedObservedCase1Prose),   # decision A: invalid
      makeRawReply(content = badAttemptJson),                # decision A: its own reformulation -> red patch
      makeRawReply(content = SanitizedObservedCase1Prose),   # decision B (revision): invalid
      makeRawReply(content = validCase1ProposalJson())       # decision B: its own reformulation
    ])
    let agent = newCodeZeroAgent(setup.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(agent)
    let outcome = waitFor runCodeZero(agent, setup.taskConfig)
    let st = outcome.taskResult.state
    check(prov.callCount == 4 and st.budget.inferenceAttempts == 4,
      "Scenario 7c: 4 provider calls (each independent decision has its own reformulation)")
    check(st.toView().getObservationInt("decision_format_retries_total", 0) == 2,
      "Scenario 7c: 2 reformulations in total, 1 per decision")
    let reservedEvs = journalEventsNamed(agent, "decision_format_retry_reserved")
    check(reservedEvs.len == 2 and
          reservedEvs[0].attributes{"decisionKey"}.getStr("") != reservedEvs[1].attributes{"decisionKey"}.getStr(""),
      "Scenario 7c: the two reservations carry distinct stable decision keys")
    check(outcome.taskResult.status == tosCompleted and outcome.taskResult.businessStatus == bcsPassed,
      "Scenario 7c: revision completes after the second decision's reformulation")

  # 7d. Provider outage AFTER the reservation (known in-process failure): the right stays consumed;
  #     resume never re-sends the reformulation, outage keeps its own code.
  block:
    let dir = makeTempDir("scen7d_outage")
    defer: removeDir(dir)
    let setup = createCodeZeroCampaignCase(
      rootDir = dir, kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 2,
      sessionId = "cz_scen7d"
    )
    let prov1 = OutageOnReformulationProvider(
      options: defaultGenerationOptions(), failFrom: 2, firstReply: SanitizedObservedCase1Prose)
    let agent1 = newCodeZeroAgent(setup.taskConfig, provider = prov1)
    let out1 = waitFor runCodeZero(agent1, setup.taskConfig)
    let st1 = out1.taskResult.state
    check(out1.taskResult.status == tosSuspended and
          st1.suspension.isSome and st1.suspension.get().code == "provider_unavailable_before_patch",
      "Scenario 7d: the outage keeps its own distinct suspension code (not a format failure)")
    check(st1.toView().getObservationStr("decision_format_retry_state", "") == "reserved",
      "Scenario 7d: durable reservation stays recorded without a response")
    check(prov1.calls == 2, "Scenario 7d: exactly 2 provider invocations before the outage (1 initial + 1 reformulation)")
    check(countJournalEvent(agent1, "decision_format_retry_reserved") == 1 and
          countJournalEvent(agent1, "decision_format_retry_response_received") == 0,
      "Scenario 7d: reservation journaled, NO response received")
    try: closeCodeZeroAgent(agent1) except CatchableError: discard

    let prov2 = newReplayProvider([makeRawReply(content = validCase1ProposalJson())])
    let agent2 = newCodeZeroAgent(setup.taskConfig, provider = prov2)
    defer: closeCodeZeroAgent(agent2)
    let out2 = waitFor resumeCodeZero(agent2, setup.taskConfig)
    let st2 = out2.taskResult.state
    check(prov2.callCount == 0 and out2.taskResult.status == tosSuspended and
          st2.suspension.isSome and st2.suspension.get().code == "format_retry_reservation_unresolved",
      "Scenario 7d: resume never re-sends the reformulation (0 calls, explicit unresolved suspension)")
    check(st2.budget.inferenceAttempts == 2, "Scenario 7d: attempts stay at 2 (no hidden call)")
    check(st2.toView().getObservationInt("decision_format_retries_total", 0) == 1,
      "Scenario 7d: still exactly 1 reformulation counted after resume")

echo "\n  Passed: ", passedCount, ", Failed: ", failedCount
doAssert failedCount == 0, "Code Zero decision-recovery suite had " & $failedCount & " failure(s)!"
