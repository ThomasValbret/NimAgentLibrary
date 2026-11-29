## nimagent - Procedural, Hybrid Fallback & Cross-Process Resumable Task Runtime
## ==============================================================================
## Executes `Procedure`s driven by any `TaskPolicy` (`DeterministicPolicy`,
## `LLMProcedurePolicy`, `HybridFallbackPolicy`, or custom/classifier policies):
## - Routes all tool executions (`dsDeterministic`, `dsLLM`, `dsClassifier`) through
##   the shared `dispatchToolCall` pipeline in `core/execution.nim` (enforcing the
##   exact same permissions, security levels, JSON Schema checks, hooks, and journal).
## - Switches seamlessly from LLM inference to `DeterministicPolicy` on identified
##   provider unavailability without resetting `TaskBudget`, `verifiedSteps`, or
##   `observations`.
## - Inspects `ExecutionJournal` for `asStartedIndeterminate` actions on startup/resume:
##   reconciles passively when a step provides `reconcile`, or returns
##   `tosNeedsReconciliation` to prevent blind repetition.
## - Exports and imports versioned explicit-allowlist checkpoints across OS processes.

import std/[json, options, strutils, tables, sets]
import ../utils/async_compat
import ../messages
import ../providers/base
import ../storage/backend
import ../memory/session
import ../context/builder
import ../context/task_assembler
import ../runtime/errors
import ../runtime/[journal, preparation]
import ./config
import ./runtime
import ./security
import ./execution
import ./procedure

export procedure, preparation

type
  TaskPreparation* = proc(agent: Agent, taskId: string): Option[SuspensionInfo] {.closure.}

  PreparationStep* = object
    capability*: string
    prepare*: TaskPreparation
    receipt*: proc(): Option[PreparationReceipt] {.closure.}

  TaskExecutionOptions* = object
    prepare*: TaskPreparation ## Optional host capability, after reconciliation and before the first policy turn.
    allowAdaptiveDenialRecovery*: bool ## Default false: non-OK tool call fails task; true: pre-execution security/mandate refusal (`asDenied`, `ekSecurity`) continues to next policy turn
    maxDecisionFormatRetries*: int ## Default 0: no format retry; 1 in Code Zero: allow at most 1 structured-action reformulation per decision turn
    relaunchUnresolvedFormatRetry*: bool ## Default false: ordinary resume ALWAYS suspends when a reformulation reservation (or its received-but-undecoded response) cannot be resolved; true = distinct, explicit operator action that consumes the right and lets the decision proceed as an ordinary call under ordinary budgets
    afterPolicyDecision*: proc(decision: PolicyDecision) {.closure.} ## Optional hook invoked strictly after `policy.decide` and before tool dispatch

  LlmDecisionDecodeKind* = enum
    lddkValid = "valid_decision"
    lddkEmptyResponse = "empty_response"
    lddkProseOnly = "prose_only_response"
    lddkBareDiff = "bare_diff_or_code_fence"
    lddkTruncatedOutput = "truncated_output"
    lddkInvalidJson = "invalid_or_truncated_json"
    lddkAmbiguousDecision = "ambiguous_decision_payload"
    lddkInvalidToolArguments = "invalid_tool_arguments"

  LlmDecisionDecodeResult* = object
    kind*: LlmDecisionDecodeKind
    recoverableFormatError*: bool
    shortReason*: string
    decision*: PolicyDecision

  TaskRunResult* = object
    taskId*: string
    runId*: string
    status*: TaskOutcomeStatus
    businessStatus*: BusinessCheckStatus
    businessDetail*: string
    summary*: string
    primaryArtifactRef*: string
    errorKind*: ErrorKind
    errorMessage*: string
    fallbackTriggered*: bool
    state*: TaskState
    pendingReconciliationActions*: seq[ActionRecord]

proc composePreparations*(steps: openArray[PreparationStep],
    observe: proc(capability: string, receipt: PreparationReceipt) = nil): TaskPreparation =
  ## Use as TaskExecutionOptions.prepare. Each step owns its preparation limits.
  let ordered = @steps
  var ids: HashSet[string]
  for step in ordered:
    if step.capability.len == 0 or step.prepare == nil or ids.containsOrIncl(step.capability):
      raise newException(ValueError, "Expected uniquely named preparation steps")
  return proc(agent: Agent, taskId: string): Option[SuspensionInfo] =
    for step in ordered:
      let stop = step.prepare(agent, taskId)
      if observe != nil and step.receipt != nil:
        let receipt = step.receipt()
        if receipt.isSome and receipt.get.taskId == taskId: observe(step.capability, receipt.get)
      if stop.isSome: return stop
    none(SuspensionInfo)

proc syncTaskStateToSession(agent: Agent, state: TaskState) =
  if agent == nil or agent.session == nil or state == nil:
    return
  if state.goal.len > 0 and agent.session.workingMemory.goal != state.goal:
    agent.session.workingMemory.goal = state.goal
  agent.session.workingMemory.structuredFacts["task_id"] = state.taskId
  agent.session.workingMemory.structuredFacts["procedure_id"] = state.procedureId
  agent.session.workingMemory.structuredFacts["task_status"] = $state.status
  agent.session.workingMemory.structuredFacts["business_status"] = $state.businessStatus
  agent.session.workingMemory.structuredFacts["verified_steps"] = state.verifiedSteps.join(",")
  if state.primaryArtifactRef.len > 0:
    agent.session.workingMemory.structuredFacts["primary_artifact"] = state.primaryArtifactRef
  let key = if state.goalCheckpointId.len == 0: "task_state_json"
            else: "_nimagent.goalTask." & state.goalCheckpointId
  agent.session.workingMemory.structuredFacts[key] =
    $taskStateToCheckpointJson(state, (if agent != nil: agent.journal else: nil))
  agent.session.persistWorkingMemory()

proc recoverTaskState*(
  agent: Agent,
  procedure: Procedure,
  baseDir: string = "",
  goalCheckpointId: string = ""
): Option[TaskState] =
  ## Recovers the last durably persisted `TaskState` snapshot from `agent.session.workingMemory`
  ## (e.g. after an abrupt OS crash on `FileStorageBackend`), preserving `taskId`,
  ## `verifiedSteps`, `observations` (including input fingerprints), and `TaskBudget`.
  if agent == nil or agent.session == nil or procedure == nil:
    return none(TaskState)
  let key = if goalCheckpointId.len == 0: "task_state_json"
            else: "_nimagent.goalTask." & goalCheckpointId
  let raw = agent.session.getFact(key)
  if raw.strip().len == 0:
    return none(TaskState)
  try:
    let node = parseJson(raw)
    if node{"procedureId"}.getStr("") != procedure.id:
      return none(TaskState)
    let reg = newProcedureRegistry([procedure])
    let (_, restoredState, _) = validateAndLoadCheckpoint(
      node = node,
      procedures = reg,
      tools = agent.tools,
      resumeBaseDir = baseDir,
      storage = agent.storage
    )
    return some(restoredState)
  except CatchableError:
    return none(TaskState)

proc applyStepCheckOutcome(
  agent: Agent,
  state: TaskState,
  stepName: string,
  outcome: StepCheckOutcome,
  producerActionId: string = ""
) =
  if outcome.observations != nil and outcome.observations.kind == JObject:
    state.mergeObservations(outcome.observations)
  for fRef in outcome.fileRefs:
    state.registerFileArtifact(fRef, producerActionId = producerActionId, required = true)
  for aId in outcome.artifactIds:
    state.registerStorageArtifact(aId, producerActionId = producerActionId, required = true)
    if agent != nil and agent.session != nil:
      agent.session.registerArtifact(aId)
  if outcome.businessPassed.isSome:
    state.businessStatus = if outcome.businessPassed.get(): bcsPassed else: bcsFailed
    state.businessDetail = outcome.detail

proc markStepVerifiedInState(state: TaskState, stepName: string) =
  if stepName.len == 0:
    return
  for i in 0 ..< state.stepAttempts.len:
    if state.stepAttempts[i].stepName == stepName and
       not state.stepAttempts[i].superseded and
       state.stepAttempts[i].state in {asCompleted, asReconciled}:
      state.stepAttempts[i].verified = true
  if stepName notin state.verifiedSteps:
    state.verifiedSteps.add(stepName)

proc invalidateStepsInState(state: TaskState, stepNames: openArray[string]) =
  for target in stepNames:
    if target.len == 0:
      continue
    var kept: seq[string] = @[]
    for s in state.verifiedSteps:
      if s != target:
        kept.add(s)
    state.verifiedSteps = kept
    for i in 0 ..< state.stepAttempts.len:
      if state.stepAttempts[i].stepName == target:
        state.stepAttempts[i].verified = false
        state.stepAttempts[i].superseded = true

proc matchIndeterminateStep(
  procedure: Procedure,
  state: TaskState,
  act: ActionRecord
): Option[ProcedureStep] =
  # 1. Match by explicit actionId recorded in `state.stepAttempts`
  for att in state.stepAttempts:
    if att.actionId == act.actionId and att.stepName.len > 0:
      return procedure.findStep(att.stepName)
  # 2. Match by unverified step whose `referencedTools` includes `act.toolName`
  for step in procedure.steps:
    if step.name notin state.verifiedSteps and act.toolName in step.referencedTools:
      return some(step)
  return none(ProcedureStep)

proc isKnownProcedureTool(procedure: Procedure, toolName: string): bool =
  if procedure == nil or toolName.strip().len == 0:
    return false
  for step in procedure.steps:
    if toolName in step.referencedTools:
      return true
  return false

proc resolveApplicableStepForTool(
  procedure: Procedure,
  view: TaskStateView,
  toolName: string,
  defaultStepName: string
): string =
  result = defaultStepName
  if procedure == nil:
    return
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and toolName in step.referencedTools:
      if step.isApplicable == nil or step.isApplicable(view):
        return step.name

proc looksLikeBareDiffOrCodeBlock(raw: string): bool =
  if raw.contains("diff --git ") or
     (raw.contains("--- a/") and raw.contains("+++ b/")) or
     raw.startsWith("@@ ") or raw.contains("\n@@ ") or
     raw.contains("```diff") or raw.contains("```patch") or raw.contains("```nim"):
    return true
  return false

proc makeBoundedFormatSuspend(
  kind: LlmDecisionDecodeKind,
  shortReason: string,
  resp: Message,
  defaultStepName: string,
  policyId: string
): PolicyDecision =
  var preview = resp.content.strip().replace("\n", " ")
  if preview.len > 160:
    preview = preview[0 ..< 160] & "..."
  let reasonMsg =
    "LLM response did not contain a valid tool call or structured decision [" &
    $kind & ": " & shortReason & "]" &
    (if preview.len > 0: " (preview: " & preview & ")" else: "")
  let dataNode = %*{
    "decisionDecodeKind": $kind,
    "decisionDecodeReason": shortReason,
    "finishReason": resp.finishReason,
    "stepName": defaultStepName
  }
  decideSuspend(
    code = "uninterpretable_llm_decision",
    reason = reasonMsg,
    stepName = defaultStepName,
    data = dataNode,
    policyId = policyId,
    source = dsLLM
  )

proc decodeLlmDecisionPayload*(
  procedure: Procedure,
  view: TaskStateView,
  resp: Message,
  defaultStepName: string,
  policyId: string
): LlmDecisionDecodeResult =
  let isTruncatedByLength = resp.finishReason.toLowerAscii() == "length"

  # 1. Native tool-calling response from provider
  if resp.toolCalls.len > 0:
    if resp.toolCalls.len > 1:
      let sr = "Multiple native tool calls (" & $resp.toolCalls.len & ") returned for a single-action decision"
      return LlmDecisionDecodeResult(
        kind: lddkAmbiguousDecision,
        recoverableFormatError: true,
        shortReason: sr,
        decision: makeBoundedFormatSuspend(lddkAmbiguousDecision, sr, resp, defaultStepName, policyId)
      )

    let tc = resp.toolCalls[0]
    let cleanToolName = tc.name.strip()
    if cleanToolName.len == 0:
      let fk = if isTruncatedByLength: lddkTruncatedOutput else: lddkInvalidToolArguments
      let sr =
        if isTruncatedByLength: "Native tool call truncated before tool name completed"
        else: "Native tool call missing non-empty tool name"
      return LlmDecisionDecodeResult(
        kind: fk,
        recoverableFormatError: true,
        shortReason: sr,
        decision: makeBoundedFormatSuspend(fk, sr, resp, defaultStepName, policyId)
      )

    var argsNode = newJObject()
    if tc.arguments.strip().len > 0:
      try:
        argsNode = parseJson(tc.arguments)
      except CatchableError as e:
        if isTruncatedByLength:
          let sr = "Native tool call arguments truncated at output token limit (finish_reason=length)"
          return LlmDecisionDecodeResult(
            kind: lddkTruncatedOutput,
            recoverableFormatError: true,
            shortReason: sr,
            decision: makeBoundedFormatSuspend(lddkTruncatedOutput, sr, resp, defaultStepName, policyId)
          )
        let sr = "Invalid JSON arguments in LLM tool call '" & cleanToolName & "'"
        return LlmDecisionDecodeResult(
          kind: lddkInvalidToolArguments,
          recoverableFormatError: true,
          shortReason: sr,
          decision: decideFail(
            ekValidation,
            sr & ": " & e.msg,
            stepName = defaultStepName,
            policyId = policyId,
            source = dsLLM
          )
        )
      if argsNode == nil or argsNode.kind != JObject:
        let sr = "Arguments for native tool call '" & cleanToolName & "' must be a JSON object"
        return LlmDecisionDecodeResult(
          kind: lddkInvalidToolArguments,
          recoverableFormatError: true,
          shortReason: sr,
          decision: makeBoundedFormatSuspend(lddkInvalidToolArguments, sr, resp, defaultStepName, policyId)
        )

    let matchedStep = resolveApplicableStepForTool(procedure, view, cleanToolName, defaultStepName)
    return LlmDecisionDecodeResult(
      kind: lddkValid,
      recoverableFormatError: false,
      shortReason: "",
      decision: decideExecuteTool(
        ProposedToolAction(
          stepName: matchedStep,
          toolName: cleanToolName,
          arguments: argsNode,
          rationale: resp.content
        ),
        policyId = policyId,
        source = dsLLM
      )
    )

  # 2. Text / JSON / `<tool_call>` payload in `resp.content`
  let rawTrimmed = resp.content.strip()
  if rawTrimmed.len == 0:
    let fk = if isTruncatedByLength: lddkTruncatedOutput else: lddkEmptyResponse
    let sr =
      if isTruncatedByLength: "Assistant output truncated with empty content (finish_reason=length)"
      else: "Assistant returned an empty response"
    return LlmDecisionDecodeResult(
      kind: fk,
      recoverableFormatError: true,
      shortReason: sr,
      decision: makeBoundedFormatSuspend(fk, sr, resp, defaultStepName, policyId)
    )

  let tagOpen = rawTrimmed.find("<tool_call>")
  let tagClose = if tagOpen >= 0: rawTrimmed.find("</tool_call>", tagOpen + 11) else: -1
  if tagOpen >= 0 and tagClose < 0:
    let fk = if isTruncatedByLength: lddkTruncatedOutput else: lddkInvalidJson
    let sr =
      if isTruncatedByLength: "Unclosed <tool_call> block truncated at output token limit"
      else: "Unclosed <tool_call> tag without matching </tool_call>"
    return LlmDecisionDecodeResult(
      kind: fk,
      recoverableFormatError: true,
      shortReason: sr,
      decision: makeBoundedFormatSuspend(fk, sr, resp, defaultStepName, policyId)
    )
  if tagClose > tagOpen and rawTrimmed.find("<tool_call>", tagClose + 12) >= 0:
    let sr = "Multiple <tool_call> blocks returned for a single-action decision"
    return LlmDecisionDecodeResult(
      kind: lddkAmbiguousDecision,
      recoverableFormatError: true,
      shortReason: sr,
      decision: makeBoundedFormatSuspend(lddkAmbiguousDecision, sr, resp, defaultStepName, policyId)
    )

  var candidatePayloads: seq[string] = @[]
  if tagOpen >= 0 and tagClose > tagOpen:
    candidatePayloads.add(stripJsonCodeFence(rawTrimmed[tagOpen + 11 ..< tagClose]))
  let cleaned = stripJsonCodeFence(rawTrimmed)
  if cleaned.startsWith("["):
    try:
      let arrNode = parseJson(cleaned)
      if arrNode.kind == JArray:
        if arrNode.len > 1:
          let sr = "Multiple actions (" & $arrNode.len & ") in JSON array for a single-action decision"
          return LlmDecisionDecodeResult(
            kind: lddkAmbiguousDecision,
            recoverableFormatError: true,
            shortReason: sr,
            decision: makeBoundedFormatSuspend(lddkAmbiguousDecision, sr, resp, defaultStepName, policyId)
          )
        elif arrNode.len == 1 and arrNode[0].kind == JObject:
          candidatePayloads.add($arrNode[0])
        else:
          let sr = "JSON array does not contain a valid single tool-call object"
          return LlmDecisionDecodeResult(
            kind: lddkAmbiguousDecision,
            recoverableFormatError: true,
            shortReason: sr,
            decision: makeBoundedFormatSuspend(lddkAmbiguousDecision, sr, resp, defaultStepName, policyId)
          )
    except CatchableError:
      let fk = if isTruncatedByLength: lddkTruncatedOutput else: lddkInvalidJson
      let sr =
        if isTruncatedByLength: "JSON array truncated at output token limit"
        else: "Malformed JSON array in assistant decision"
      return LlmDecisionDecodeResult(
        kind: fk,
        recoverableFormatError: true,
        shortReason: sr,
        decision: makeBoundedFormatSuspend(fk, sr, resp, defaultStepName, policyId)
      )

  if cleaned.len > 0:
    candidatePayloads.add(cleaned)
  if not cleaned.startsWith("{") and not looksLikeBareDiffOrCodeBlock(rawTrimmed):
    let firstBrace = rawTrimmed.find('{')
    let lastBrace = rawTrimmed.rfind('}')
    if firstBrace >= 0 and lastBrace > firstBrace:
      candidatePayloads.add(rawTrimmed[firstBrace .. lastBrace])

  var sawJsonCandidate = false
  var specificKind = lddkProseOnly
  var specificReason = ""

  proc parseArgsObject(rawField: JsonNode, tName: string): tuple[ok: bool, node: JsonNode, reason: string] =
    if rawField == nil or rawField.kind == JNull:
      return (true, newJObject(), "")
    elif rawField.kind == JObject:
      return (true, rawField, "")
    elif rawField.kind == JString:
      let s = rawField.getStr().strip()
      if s.len == 0:
        return (true, newJObject(), "")
      try:
        let p = parseJson(s)
        if p != nil and p.kind == JObject:
          return (true, p, "")
        return (false, nil, "Field 'arguments' for tool '" & tName & "' must decode to a JSON object")
      except CatchableError:
        return (false, nil, "Malformed JSON string in 'arguments' for tool '" & tName & "'")
    else:
      return (false, nil, "Field 'arguments' for tool '" & tName & "' must be a JSON object, got " & $rawField.kind)

  for cand in candidatePayloads:
    if not cand.startsWith("{"):
      continue
    sawJsonCandidate = true
    try:
      let node = parseJson(cand)
      if node.kind != JObject:
        continue

      # 2a. Explicit task-runtime decision envelope (`{"decision": "execute_tool", ...}`)
      if node.hasKey("decision"):
        let decStr = node{"decision"}.getStr("").strip().toLowerAscii()
        let stepStr = node{"step"}.getStr(defaultStepName)
        case decStr
        of "execute_tool", "tool":
          let tName = node{"tool"}.getStr(node{"name"}.getStr("")).strip()
          if tName.len == 0:
            specificKind = lddkInvalidToolArguments
            specificReason = "Missing non-empty 'tool' name in execute_tool decision"
            continue
          var tArgs = newJObject()
          if node.hasKey("arguments"):
            let argChk = parseArgsObject(node["arguments"], tName)
            if not argChk.ok:
              specificKind = lddkInvalidToolArguments
              specificReason = argChk.reason
              continue
            tArgs = argChk.node
          return LlmDecisionDecodeResult(
            kind: lddkValid,
            recoverableFormatError: false,
            shortReason: "",
            decision: decideExecuteTool(
              ProposedToolAction(
                stepName: stepStr,
                toolName: tName,
                arguments: tArgs,
                rationale: node{"reason"}.getStr("")
              ),
              policyId = policyId,
              source = dsLLM
            )
          )
        of "verify", "verify_result":
          return LlmDecisionDecodeResult(
            kind: lddkValid,
            recoverableFormatError: false,
            shortReason: "",
            decision: decideVerifyResult(stepStr, policyId = policyId, source = dsLLM)
          )
        of "complete", "propose_complete":
          return LlmDecisionDecodeResult(
            kind: lddkValid,
            recoverableFormatError: false,
            shortReason: "",
            decision: decideProposeComplete(
              summary = node{"reason"}.getStr("Completed via LLM policy"),
              primaryArtifactRef = view.getObservationStr("report_ref", ""),
              policyId = policyId,
              source = dsLLM
            )
          )
        of "suspend":
          return LlmDecisionDecodeResult(
            kind: lddkValid,
            recoverableFormatError: false,
            shortReason: "",
            decision: decideSuspend(
              code = node{"code"}.getStr("llm_suspended"),
              reason = node{"reason"}.getStr("Suspended by LLM policy"),
              stepName = stepStr,
              policyId = policyId,
              source = dsLLM
            )
          )
        else:
          specificKind = lddkAmbiguousDecision
          specificReason = "Unrecognized 'decision' value '" & decStr & "'"
          continue

      # 2b. Hermes / Qwen / Ollama inline JSON tool call (`{"name": "tool", "arguments": {...}}` or `{"tool_calls": [...]}`)
      var inlineNode = node
      if node.hasKey("tool_calls"):
        if node["tool_calls"].kind != JArray or node["tool_calls"].len == 0:
          specificKind = lddkAmbiguousDecision
          specificReason = "Field 'tool_calls' does not contain a valid tool call entry"
          continue
        if node["tool_calls"].len > 1:
          specificKind = lddkAmbiguousDecision
          specificReason = "Multiple tool_calls entries (" & $node["tool_calls"].len & ") returned for a single-action decision"
          continue
        let firstTc = node["tool_calls"][0]
        if firstTc.kind == JObject:
          inlineNode = if firstTc.hasKey("function") and firstTc["function"].kind == JObject: firstTc["function"] else: firstTc
      elif node.hasKey("function") and node["function"].kind == JObject and not node.hasKey("name"):
        inlineNode = node["function"]

      let inlineToolName = inlineNode{"name"}.getStr(inlineNode{"tool"}.getStr("")).strip()
      let hasArgsKey = inlineNode.hasKey("arguments") or inlineNode.hasKey("parameters")
      if inlineToolName.len > 0 and (hasArgsKey or isKnownProcedureTool(procedure, inlineToolName)):
        var parsedArgs = newJObject()
        if hasArgsKey:
          let rawArgsField =
            if inlineNode.hasKey("arguments"): inlineNode["arguments"]
            else: inlineNode["parameters"]
          let argChk = parseArgsObject(rawArgsField, inlineToolName)
          if not argChk.ok:
            specificKind = lddkInvalidToolArguments
            specificReason = argChk.reason
            continue
          parsedArgs = argChk.node

        let matchedStep = resolveApplicableStepForTool(procedure, view, inlineToolName, defaultStepName)
        return LlmDecisionDecodeResult(
          kind: lddkValid,
          recoverableFormatError: false,
          shortReason: "",
          decision: decideExecuteTool(
            ProposedToolAction(
              stepName: matchedStep,
              toolName: inlineToolName,
              arguments: parsedArgs,
              rationale: ""
            ),
            policyId = policyId,
            source = dsLLM
          )
        )

      specificKind = lddkAmbiguousDecision
      specificReason = "JSON object lacks a valid structured tool call ('name' + 'arguments') or decision envelope"
    except CatchableError:
      if isTruncatedByLength:
        specificKind = lddkTruncatedOutput
        specificReason = "JSON decision truncated at output token limit (finish_reason=length)"
      elif specificKind == lddkProseOnly:
        specificKind = lddkInvalidJson
        specificReason = "Malformed or incomplete JSON decision payload"

  var finalKind = specificKind
  var finalReason = specificReason
  if finalKind in {lddkAmbiguousDecision, lddkInvalidToolArguments, lddkTruncatedOutput}:
    discard
  elif isTruncatedByLength:
    finalKind = lddkTruncatedOutput
    finalReason = "Assistant output truncated at token limit before structured decision completed"
  elif looksLikeBareDiffOrCodeBlock(rawTrimmed) and not rawTrimmed.startsWith("{") and tagOpen < 0:
    finalKind = lddkBareDiff
    finalReason = "Assistant returned a bare diff or fenced code block instead of a structured tool call"
  elif sawJsonCandidate or rawTrimmed.startsWith("{") or tagOpen >= 0:
    finalKind = lddkInvalidJson
    if finalReason.len == 0:
      finalReason = "Malformed or incomplete JSON decision payload"
  else:
    finalKind = lddkProseOnly
    finalReason = "Assistant returned natural-language prose without any structured tool call"

  return LlmDecisionDecodeResult(
    kind: finalKind,
    recoverableFormatError: true,
    shortReason: finalReason,
    decision: makeBoundedFormatSuspend(finalKind, finalReason, resp, defaultStepName, policyId)
  )

proc parseLlmDecisionPayload*(
  procedure: Procedure,
  view: TaskStateView,
  resp: Message,
  defaultStepName: string,
  policyId: string
): PolicyDecision =
  decodeLlmDecisionPayload(procedure, view, resp, defaultStepName, policyId).decision

const
  ## Durable lifecycle of the single decision-format reformulation (`decision_format_retry_state`):
  ##   planned  - scheduled after an invalid response; NO reservation established, nothing sent
  ##   reserved - reservation persisted together with the global inference reservation, BEFORE `generate`
  ##   answered - the provider returned and receipt was persisted; the decode outcome is NOT yet persisted
  ##              (the response body is never stored, so it cannot be recovered after a crash)
  ##   decoded  - the response was decoded in this process; its outcome is persisted by the branch taken
  ##   consumed - the operator explicitly relaunched after an unresolved reformulation (right consumed)
  FormatRetryStatePlanned* = "planned"
  FormatRetryStateReserved* = "reserved"
  FormatRetryStateAnswered* = "answered"
  FormatRetryStateDecoded* = "decoded"
  FormatRetryStateConsumed* = "consumed"
  FormatRetryUnresolvedCode* = "format_retry_reservation_unresolved"
  FormatRetryResponseUnrecoverableCode* = "format_retry_response_unrecoverable"

proc formatRetryDecisionKey*(stepName: string, toolCallsUsed: int): string =
  ## Stable logical identity of a decision across invalid responses, reformulations and resumes.
  ## Unlike the per-attempt manifest `decisionId`, it only changes once a tool action
  ## (executed or refused) has been recorded, i.e. for a later independent decision.
  stepName & "@tc" & $toolCallsUsed

proc formatRetryUnresolvedReason(view: TaskStateView, toolCallsUsed: int): string =
  ## Non-empty when a previous process may have sent the reformulation without its outcome being
  ## persisted, so that sending it again could duplicate it:
  ##   "reservation_without_response"  - durable reservation, no recorded response
  ##   "response_received_not_decoded" - response receipt persisted but its decode outcome was not
  ##                                     (the body is not stored: unrecoverable)
  ##   "legacy_active_retry"           - pre-reservation state with an active retry (sent or not: unknown)
  ## A stale reservation followed by later tool actions belongs to an older decision: not unresolved.
  let st = view.getObservationStr("decision_format_retry_state", "")
  if st == FormatRetryStateReserved or st == FormatRetryStateAnswered:
    let reservation = view.getObservation("decision_format_retry_reservation")
    let sameDecision =
      reservation.kind != JObject or not reservation.hasKey("toolCallsUsed") or
      reservation{"toolCallsUsed"}.getInt(-1) == toolCallsUsed
    if sameDecision:
      return (if st == FormatRetryStateAnswered: "response_received_not_decoded"
              else: "reservation_without_response")
    return ""
  if st.len == 0 and view.getObservationBool("decision_format_retry_active", false):
    return "legacy_active_retry"
  ""

proc taskHookReservation(agent: Agent, state: TaskState): proc(): bool {.closure.} =
  return proc(): bool =
    if state.budget.maxToolCalls > 0 and state.budget.toolCallsUsed >= state.budget.maxToolCalls:
      return false
    inc state.budget.toolCallsUsed
    syncTaskStateToSession(agent, state)
    true

proc executeValidatedToolDecision(
  agent: Agent,
  procedure: Procedure,
  state: TaskState,
  decision: PolicyDecision,
  runId: string,
  parentActionId: string = ""
): Future[tuple[ok: bool, state: ActionState, errKind: ErrorKind, errMsg: string]] {.async.} =
  ## Enforces step preconditions, task tool budget, and delegates execution to the
  ## shared `dispatchToolCall` pipeline in `core/execution.nim`.
  let stepName = decision.toolAction.stepName
  if stepName.len > 0:
    let stepOpt = procedure.findStep(stepName)
    if stepOpt.isNone:
      let msg = "Unknown procedure step '" & stepName & "'."
      state.recordedErrors.add(TaskErrorRecord(
        stepName: stepName,
        kind: ekValidation,
        message: msg,
        policyId: decision.policyId,
        timestampMs: nowUnixMs()
      ))
      return (false, asDenied, ekValidation, msg)

    let step = stepOpt.get()
    let view = state.toView()
    if step.isApplicable != nil and not step.isApplicable(view):
      let msg = "Preconditions for step '" & stepName & "' are not satisfied."
      state.recordedErrors.add(TaskErrorRecord(
        stepName: stepName,
        kind: ekValidation,
        message: msg,
        policyId: decision.policyId,
        timestampMs: nowUnixMs()
      ))
      return (false, asDenied, ekValidation, msg)

  if state.budget.maxToolCalls > 0 and state.budget.toolCallsUsed >= state.budget.maxToolCalls:
    let msg = "Task tool-call budget exhausted (" & $state.budget.toolCallsUsed & "/" & $state.budget.maxToolCalls & ")."
    state.recordedErrors.add(TaskErrorRecord(
      stepName: stepName,
      kind: ekConfig,
      message: msg,
      policyId: decision.policyId,
      timestampMs: nowUnixMs()
    ))
    return (false, asDenied, ekConfig, msg)

  inc state.budget.toolCallsUsed
  let argsJson =
    if decision.toolAction.arguments != nil: $decision.toolAction.arguments
    else: "{}"
  let tc = ToolCall(
    id: "task_tc_" & $state.budget.toolCallsUsed,
    name: decision.toolAction.toolName,
    arguments: argsJson
  )
  let targetCrit =
    if decision.toolAction.targetCriterion.len > 0: decision.toolAction.targetCriterion
    else: decision.targetCriterion

  # Route through the EXACT shared validation / security / schema / hook / mandate / journal pipeline!
  var dispatched: ToolDispatchResult
  try:
    dispatched = await dispatchToolCall(
      agent = agent,
      tc = tc,
      userPrompt = state.goal,
      runId = runId,
      parentActionId = parentActionId,
      decisionSource = $decision.source,
      targetCriterion = targetCrit,
      taskId = state.taskId,
      reserveChild = taskHookReservation(agent, state)
    )
  except ToolOutcomeUnknownError as error:
    return (false, asStartedIndeterminate, ekTool, error.msg)

  if agent.session != nil:
    discard agent.session.appendMessage(
      toolMsg(dispatched.rawOutput, tc.id, tc.name),
      projectedContent = dispatched.projectedOutput,
      artifactId = dispatched.artifactId
    )

  if dispatched.artifactId.len > 0:
    state.registerStorageArtifact(dispatched.artifactId, producerActionId = dispatched.actionId, required = true)

  var relFile = ""
  if decision.toolAction.arguments != nil and
     decision.toolAction.arguments.kind == JObject and
     decision.toolAction.arguments.hasKey("filePath") and
     decision.toolAction.arguments["filePath"].kind == JString:
    relFile = decision.toolAction.arguments["filePath"].getStr("")

  state.stepAttempts.add(StepAttemptRecord(
    stepName: stepName,
    actionId: dispatched.actionId,
    toolCallId: tc.id,
    toolName: tc.name,
    arguments: argsJson,
    decisionSource: decision.source,
    state: dispatched.state,
    denial: (if dispatched.denial.denied: some(dispatched.denial) else: none(ToolDenialInfo)),
    rawOutput: dispatched.rawOutput,
    artifactId: dispatched.artifactId,
    relativePath: relFile,
    verified: false,
    superseded: false,
    timestampMs: nowUnixMs()
  ))

  if dispatched.state in {asDenied, asFailed}:
    let kind = if dispatched.errorKind != ekNone: dispatched.errorKind else: ekTool
    state.recordedErrors.add(TaskErrorRecord(
      stepName: stepName,
      kind: kind,
      message: dispatched.rawOutput,
      policyId: decision.policyId,
      timestampMs: nowUnixMs()
    ))
    return (false, dispatched.state, kind, dispatched.rawOutput)

  return (true, dispatched.state, ekNone, "")

proc unknownToolTaskResult(agent: Agent, state: TaskState, runId, message: string,
                           fallbackTriggered: bool): TaskRunResult =
  state.status = tosNeedsReconciliation
  state.suspension = some(SuspensionInfo(code: "tool_outcome_unknown", reason: message))
  syncTaskStateToSession(agent, state)
  if agent.journal != nil:
    discard agent.journal.saveCheckpoint(runId = runId, step = state.budget.stepsUsed,
      lastEntryId = "", lastManifestId = "", summaryVersion = 0)
    discard agent.journal.emitEvent(kind = jekTaskSuspended, runId = runId,
      message = message, attributes = %*{"code": "tool_outcome_unknown"})
  TaskRunResult(taskId: state.taskId, runId: runId, status: tosNeedsReconciliation,
    businessStatus: state.businessStatus, businessDetail: state.businessDetail,
    errorKind: ekTool, errorMessage: message, fallbackTriggered: fallbackTriggered,
    state: state, pendingReconciliationActions:
      (if agent.journal != nil: agent.journal.indeterminateActions() else: @[]))

proc runTask*(
  agent: Agent,
  procedure: Procedure,
  policy: TaskPolicy = nil,
  state: TaskState = nil,
  fallbackPolicy: TaskPolicy = nil,
  providerResolver: ProviderResolver = nil,
  stopAfterStep: string = "",
  options: TaskExecutionOptions = TaskExecutionOptions()
): Future[TaskRunResult] {.async.} =
  ## Executes or resumes `procedure` using `policy` (defaulting to `DeterministicPolicy`).
  ## Preserves budget, verified steps, observations, and journal correlation across
  ## policy fallbacks and controlled stops.
  agent.syncTracerConfig()
  let runStartMs = nowUnixMs()
  let runId = if agent.journal != nil: agent.journal.newRunId() else: "run_task_1"
  let sessionOwner = "task:" & runId
  if not tryAcquireSessionRun(agent.session, sessionOwner):
    var busyState = state
    if busyState == nil:
      busyState = newTaskState(procedure = procedure, goalOverride = procedure.id)
    busyState.status = tosSuspended
    busyState.suspension = some(SuspensionInfo(
      code: "session_busy",
      reason: "Session is busy with another run.",
      stepName: "",
      inputRef: "",
      artifactId: "",
      data: newJObject()
    ))
    return TaskRunResult(
      taskId: busyState.taskId,
      runId: runId,
      status: tosSuspended,
      summary: "session_busy",
      errorMessage: "Session is busy with another run.",
      state: busyState
    )
  defer: releaseSessionRun(agent.session, sessionOwner)

  var activePolicy: TaskPolicy =
    if policy != nil: policy
    else: newDeterministicPolicy()

  var effectiveFallback: TaskPolicy = fallbackPolicy
  if activePolicy of HybridFallbackPolicy:
    let hp = HybridFallbackPolicy(activePolicy)
    if effectiveFallback == nil:
      effectiveFallback = hp.fallback

  let defaultMaxSteps = if agent.config.maxSteps > 0: max(12, agent.config.maxSteps) else: 24
  var recoveredOpt = none(TaskState)
  if state == nil and agent.journal != nil and agent.journal.indeterminateActions().len > 0:
    recoveredOpt = recoverTaskState(agent, procedure, agent.config.workspaceRoot)
  let activeState =
    if state != nil: state
    elif recoveredOpt.isSome: recoveredOpt.get()
    else: newTaskState(
      procedure = procedure,
      policyId = activePolicy.id,
      budget = initTaskBudget(maxSteps = defaultMaxSteps)
    )

  activeState.policyId = activePolicy.id
  activeState.activeSource = activePolicy.source
  var fallbackTriggered =
    (activePolicy of HybridFallbackPolicy) and HybridFallbackPolicy(activePolicy).switchedToFallback

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekRunStarted,
      runId = runId,
      message = "Task '" & activeState.taskId & "' (" & procedure.id & ")",
      attributes = %*{
        "taskId": activeState.taskId,
        "procedureId": procedure.id,
        "policyId": activePolicy.id,
        "offline": agent.offline
      }
    )

  # ── Phase 0: Inspect journal for interrupted `asStartedIndeterminate` external actions ──
  if agent.journal != nil:
    if activeState.goalCheckpointId.len > 0:
      let runs = activeState.taskRunIds(agent.journal)
      var savedActions = initHashSet[string]()
      for attempt in activeState.stepAttempts:
        if attempt.state in {asCompleted, asReconciled, asFailed}:
          savedActions.incl(attempt.actionId)
      for act in agent.journal.actions.values:
        var reason: string
        if act.runId notin runs and act.state == asStartedIndeterminate:
          reason = "Session contains an unresolved action outside this goal"
        elif act.runId in runs and act.state in {asCompleted, asReconciled, asFailed} and
            act.actionId notin savedActions:
          reason = "Journaled action missing from the goal checkpoint: " & act.actionId
        if reason.len > 0:
          activeState.status = tosNeedsReconciliation
          activeState.suspension = some(SuspensionInfo(code: "goal_action_requires_reconciliation", reason: reason))
          syncTaskStateToSession(agent, activeState)
          discard agent.journal.emitEvent(jekTaskSuspended, runId = runId, message = reason)
          return TaskRunResult(taskId: activeState.taskId, runId: runId,
            status: tosNeedsReconciliation, state: activeState, summary: reason)
    let indetList = agent.journal.indeterminateActions()
    if indetList.len > 0:
      var unresolvedIndet: seq[ActionRecord] = @[]
      var stoppedAfterReconcile = false
      var reconciledStepName = ""

      for act in indetList:
        let stepOpt = matchIndeterminateStep(procedure, activeState, act)
        if stepOpt.isSome and stepOpt.get().reconcile != nil:
          let step = stepOpt.get()
          let recOutcomeOpt = step.reconcile(activeState.toView(), act)
          if recOutcomeOpt.isSome and recOutcomeOpt.get().passed:
            let outcome = recOutcomeOpt.get()
            applyStepCheckOutcome(agent, activeState, step.name, outcome, producerActionId = act.actionId)
            var foundAttempt = false
            for i in 0 ..< activeState.stepAttempts.len:
              if activeState.stepAttempts[i].actionId == act.actionId:
                activeState.stepAttempts[i].state = asReconciled
                activeState.stepAttempts[i].verified = true
                foundAttempt = true
            if not foundAttempt:
              let recRelPath =
                if outcome.fileRefs.len > 0: outcome.fileRefs[0]
                else: ""
              activeState.stepAttempts.add(StepAttemptRecord(
                stepName: step.name,
                actionId: act.actionId,
                toolCallId: act.toolCallId,
                toolName: act.toolName,
                arguments: act.arguments,
                decisionSource: activeState.activeSource,
                state: asReconciled,
                rawOutput: outcome.detail,
                relativePath: recRelPath,
                verified: true,
                timestampMs: nowUnixMs()
              ))
            if activeState.budget.stepsUsed < activeState.budget.maxSteps:
              inc activeState.budget.stepsUsed
            markStepVerifiedInState(activeState, step.name)
            agent.journal.markActionReconciled(act.actionId, outcome.detail, runId = runId)
            var recVerAttrs = %*{
              "stepName": step.name,
              "reconciled": true,
              "businessStatus": $activeState.businessStatus
            }
            if outcome.criterion.len > 0:
              recVerAttrs["criterion"] = %outcome.criterion
            if outcome.proofRef.len > 0:
              recVerAttrs["proofRef"] = %outcome.proofRef
            if outcome.proofVersion.len > 0:
              recVerAttrs["proofVersion"] = %outcome.proofVersion
            discard agent.journal.emitEvent(
              kind = jekStepVerified,
              runId = runId,
              actionId = act.actionId,
              message = "Step '" & step.name & "' verified via indeterminate action reconciliation: " & outcome.detail,
              attributes = recVerAttrs
            )
            if stopAfterStep.len > 0 and step.name == stopAfterStep:
              stoppedAfterReconcile = true
              reconciledStepName = step.name
          else:
            unresolvedIndet.add(act)
        else:
          unresolvedIndet.add(act)

      if unresolvedIndet.len > 0:
        activeState.status = tosNeedsReconciliation
        let msg =
          "Cannot blindly retry indeterminate external action '" &
          unresolvedIndet[0].actionId & "' (" & unresolvedIndet[0].toolName &
          "); explicit reconciliation is required."
        activeState.suspension = some(SuspensionInfo(
          code: "indeterminate_action_requires_reconciliation",
          reason: msg,
          inputRef: unresolvedIndet[0].actionId,
          data: %*{"actionId": unresolvedIndet[0].actionId, "toolName": unresolvedIndet[0].toolName}
        ))
        syncTaskStateToSession(agent, activeState)
        discard agent.journal.emitEvent(
          kind = jekTaskSuspended,
          runId = runId,
          actionId = unresolvedIndet[0].actionId,
          message = msg
        )
        return TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosNeedsReconciliation,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          summary: msg,
          primaryArtifactRef: activeState.primaryArtifactRef,
          errorKind: ekNone,
          errorMessage: msg,
          fallbackTriggered: fallbackTriggered,
          state: activeState,
          pendingReconciliationActions: unresolvedIndet
        )

      if stoppedAfterReconcile:
        activeState.status = tosSuspended
        activeState.suspension = some(SuspensionInfo(
          code: "controlled_stop",
          reason: "Controlled stop after reconciled step '" & reconciledStepName & "'.",
          stepName: reconciledStepName
        ))
        syncTaskStateToSession(agent, activeState)
        return TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosSuspended,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          summary: "Controlled stop after '" & reconciledStepName & "'.",
          primaryArtifactRef: activeState.primaryArtifactRef,
          fallbackTriggered: fallbackTriggered,
          state: activeState
        )

  try:
    await agent.ensureSessionStarted(sessionOwner, activeState.taskId, taskHookReservation(agent, activeState))
  except ToolOutcomeUnknownError as error:
    return unknownToolTaskResult(agent, activeState, runId, error.msg, fallbackTriggered)
  except SessionHookError as error:
    activeState.status = tosSuspended
    activeState.suspension = some(SuspensionInfo(code: "session_hook_failed", reason: error.msg))
    syncTaskStateToSession(agent, activeState)
    discard agent.journal.emitEvent(jekTaskSuspended, runId = runId,
      message = error.msg, attributes = %*{"code":"session_hook_failed"})
    return TaskRunResult(taskId: activeState.taskId, runId: runId, status: tosSuspended,
      state: activeState, errorKind: ekTool, summary: error.msg)

  if options.prepare != nil:
    let stop = options.prepare(agent, activeState.taskId)
    if stop.isSome:
      activeState.status = tosSuspended
      activeState.suspension = stop
      syncTaskStateToSession(agent, activeState)
      if agent.journal != nil:
        discard agent.journal.emitEvent(jekTaskSuspended, runId = runId,
          message = stop.get.reason, attributes = %*{"code": stop.get.code})
      return TaskRunResult(taskId: activeState.taskId, runId: runId, status: tosSuspended,
        state: activeState, summary: stop.get.reason)

  # ── Phase 1: Main Policy -> Runtime Verification & Execution Loop ──
  while true:
    if activeState.budget.stepsUsed >= activeState.budget.maxSteps:
      let msg = "Task step budget exhausted (" & $activeState.budget.stepsUsed & "/" & $activeState.budget.maxSteps & ")."
      activeState.status = tosFailed
      activeState.recordedErrors.add(TaskErrorRecord(
        stepName: "",
        kind: ekConfig,
        message: msg,
        policyId: activePolicy.id,
        timestampMs: nowUnixMs()
      ))
      syncTaskStateToSession(agent, activeState)
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekRunFailed,
          runId = runId,
          durationMs = max(0'i64, nowUnixMs() - runStartMs),
          message = msg
        )
      return TaskRunResult(
        taskId: activeState.taskId,
        runId: runId,
        status: tosFailed,
        businessStatus: activeState.businessStatus,
        businessDetail: activeState.businessDetail,
        errorKind: ekConfig,
        errorMessage: msg,
        fallbackTriggered: fallbackTriggered,
        state: activeState
      )

    let view = activeState.toView()
    let decision = activePolicy.decide(procedure, view)
    activeState.policyId = decision.policyId
    activeState.activeSource = decision.source
    if decision.invalidatedSteps.len > 0:
      invalidateStepsInState(activeState, decision.invalidatedSteps)
    if decision.observations != nil and decision.observations.kind == JObject:
      activeState.mergeObservations(decision.observations)

    if agent.journal != nil:
      var decAttrs = %*{
        "taskId": activeState.taskId,
        "policyId": decision.policyId,
        "source": $decision.source,
        "decisionKind": $decision.kind,
        "stepName": decision.stepName
      }
      let decCriterion =
        if decision.targetCriterion.len > 0: decision.targetCriterion
        else: decision.toolAction.targetCriterion
      if decCriterion.len > 0:
        decAttrs["targetCriterion"] = %decCriterion
      if decision.kind == pdkExecuteTool and decision.toolAction.toolName.len > 0:
        decAttrs["proposedTool"] = %decision.toolAction.toolName
      if decision.toolAction.rationale.len > 0:
        decAttrs["rationale"] = %decision.toolAction.rationale
      if decision.invalidatedSteps.len > 0:
        decAttrs["invalidatedSteps"] = %decision.invalidatedSteps
      discard agent.journal.emitEvent(
        kind = jekPolicyDecision,
        runId = runId,
        message = $decision.kind & " (step=" & decision.stepName & ", source=" & $decision.source & ")",
        attributes = decAttrs
      )

    if options.afterPolicyDecision != nil:
      options.afterPolicyDecision(decision)

    case decision.kind
    of pdkExecuteTool:
      inc activeState.budget.stepsUsed
      let execRes = await executeValidatedToolDecision(agent, procedure, activeState, decision, runId)
      syncTaskStateToSession(agent, activeState)
      if not execRes.ok:
        if execRes.state == asStartedIndeterminate:
          return unknownToolTaskResult(agent, activeState, runId, execRes.errMsg, fallbackTriggered)
        if options.allowAdaptiveDenialRecovery and
           execRes.state == asDenied and
           execRes.errKind == ekSecurity:
          continue
        activeState.status = tosFailed
        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekRunFailed,
            runId = runId,
            durationMs = max(0'i64, nowUnixMs() - runStartMs),
            message = execRes.errMsg
          )
        return TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosFailed,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          errorKind: execRes.errKind,
          errorMessage: execRes.errMsg,
          fallbackTriggered: fallbackTriggered,
          state: activeState
        )

    of pdkVerifyResult:
      inc activeState.budget.stepsUsed
      let stepOpt = procedure.findStep(decision.stepName)
      if stepOpt.isNone or stepOpt.get().verify == nil:
        let msg = "Cannot verify step '" & decision.stepName & "': step or verify check missing."
        activeState.status = tosFailed
        activeState.recordedErrors.add(TaskErrorRecord(
          stepName: decision.stepName,
          kind: ekConfig,
          message: msg,
          policyId: decision.policyId,
          timestampMs: nowUnixMs()
        ))
        syncTaskStateToSession(agent, activeState)
        if agent.journal != nil:
          discard agent.journal.emitEvent(kind = jekRunFailed, runId = runId, message = msg)
        return TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosFailed,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          errorKind: ekConfig,
          errorMessage: msg,
          fallbackTriggered: fallbackTriggered,
          state: activeState
        )

      let step = stepOpt.get()
      let lastAtt = view.latestUnverifiedAttempt(step.name)
      let prodActId = if lastAtt.isSome: lastAtt.get().actionId else: ""
      let outcome = step.verify(view, lastAtt)
      applyStepCheckOutcome(agent, activeState, step.name, outcome, producerActionId = prodActId)

      # Observation outside deterministic competence -> suspend cleanly with structured reason & reference!
      if outcome.suspendReason.len > 0:
        let susp = SuspensionInfo(
          code: (if outcome.suspendCode.len > 0: outcome.suspendCode else: "observation_out_of_scope"),
          reason: outcome.suspendReason,
          stepName: step.name,
          inputRef: outcome.suspendInputRef,
          artifactId: (if lastAtt.isSome: lastAtt.get().artifactId else: ""),
          data: (if outcome.suspendData != nil: outcome.suspendData else: activeState.observations)
        )
        activeState.status = tosSuspended
        activeState.suspension = some(susp)
        syncTaskStateToSession(agent, activeState)
        if agent.journal != nil:
          discard agent.journal.saveCheckpoint(
            runId = runId,
            step = activeState.budget.stepsUsed,
            lastEntryId = (if agent.session != nil and agent.session.entries.len > 0: agent.session.entries[^1].messageId else: ""),
            lastManifestId = "",
            summaryVersion = 0
          )
          discard agent.journal.emitEvent(
            kind = jekTaskSuspended,
            runId = runId,
            message = susp.reason,
            attributes = %*{
              "code": susp.code,
              "stepName": susp.stepName,
              "inputRef": susp.inputRef
            }
          )
        return TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosSuspended,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          summary: susp.reason,
          primaryArtifactRef: susp.inputRef,
          fallbackTriggered: fallbackTriggered,
          state: activeState
        )

      if not outcome.passed:
        activeState.status = tosFailed
        activeState.recordedErrors.add(TaskErrorRecord(
          stepName: step.name,
          kind: ekValidation,
          message: outcome.detail,
          policyId: decision.policyId,
          timestampMs: nowUnixMs()
        ))
        syncTaskStateToSession(agent, activeState)
        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekRunFailed,
            runId = runId,
            durationMs = max(0'i64, nowUnixMs() - runStartMs),
            message = outcome.detail
          )
        return TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosFailed,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          errorKind: ekValidation,
          errorMessage: outcome.detail,
          fallbackTriggered: fallbackTriggered,
          state: activeState
        )

      markStepVerifiedInState(activeState, step.name)
      syncTaskStateToSession(agent, activeState)

      if agent.journal != nil:
        var verAttrs = %*{
          "stepName": step.name,
          "businessStatus": $activeState.businessStatus
        }
        if outcome.criterion.len > 0:
          verAttrs["criterion"] = %outcome.criterion
        if outcome.proofRef.len > 0:
          verAttrs["proofRef"] = %outcome.proofRef
        if outcome.proofVersion.len > 0:
          verAttrs["proofVersion"] = %outcome.proofVersion
        discard agent.journal.emitEvent(
          kind = jekStepVerified,
          runId = runId,
          actionId = prodActId,
          message = "Step '" & step.name & "' verified: " & outcome.detail,
          attributes = verAttrs
        )
        discard agent.journal.saveCheckpoint(
          runId = runId,
          step = activeState.budget.stepsUsed,
          lastEntryId = (if agent.session != nil and agent.session.entries.len > 0: agent.session.entries[^1].messageId else: ""),
          lastManifestId = "",
          summaryVersion = 0
        )

      # Optional controlled stop right after a verified step (e.g. "write_report" before "verify_report")
      if stopAfterStep.len > 0 and step.name == stopAfterStep:
        let fallbackRef = activeState.toView().getObservationStr(
          "report_ref",
          activeState.toView().getObservationStr("config_ref", "")
        )
        let susp = SuspensionInfo(
          code: "controlled_stop",
          reason: "Controlled stop after verified step '" & step.name & "'.",
          stepName: step.name,
          inputRef: fallbackRef,
          data: activeState.observations
        )
        activeState.status = tosSuspended
        activeState.suspension = some(susp)
        syncTaskStateToSession(agent, activeState)
        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekTaskSuspended,
            runId = runId,
            message = susp.reason,
            attributes = %*{"code": susp.code, "stepName": step.name}
          )
        return TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosSuspended,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          summary: susp.reason,
          primaryArtifactRef: activeState.primaryArtifactRef,
          fallbackTriggered: fallbackTriggered,
          state: activeState
        )

    of pdkRequestInference:
      # A durable reformulation reservation WITHOUT a recorded response consumes the single
      # reformulation right of this decision: the provider may already have received the request,
      # so it is never sent again. Suspend explicitly BEFORE any context assembly, budget
      # reservation or provider invocation. A merely *planned* reformulation falls through and
      # stays subject to the ordinary budgets and permissions below.
      block unresolvedReformulationGuard:
        let guardView = activeState.toView()
        let guardKey = formatRetryDecisionKey(decision.stepName, activeState.budget.toolCallsUsed)
        let unresolvedReason = formatRetryUnresolvedReason(guardView, activeState.budget.toolCallsUsed)
        if unresolvedReason.len > 0:
          let reservation = guardView.getObservation("decision_format_retry_reservation")
          let reservedActionId =
            if reservation.kind == JObject: reservation{"actionId"}.getStr("") else: ""
          let reservedAttempt =
            if reservation.kind == JObject: reservation{"inferenceAttempt"}.getInt(0) else: 0
          let reservedManifestId =
            if reservation.kind == JObject: reservation{"manifestId"}.getStr("") else: ""
          let suspCode =
            if unresolvedReason == "response_received_not_decoded": FormatRetryResponseUnrecoverableCode
            else: FormatRetryUnresolvedCode

          if options.relaunchUnresolvedFormatRetry:
            # Distinct, explicit operator action: consume the right and proceed as an ORDINARY
            # decision (ordinary budgets, permissions and mandate); no further reformulation.
            activeState.mergeObservations(%*{
              "decision_format_retry_state": FormatRetryStateConsumed,
              "decision_format_retry_active": false,
              "decision_format_retry_decision_key": guardKey,
              "decision_format_retry_unresolved_total":
                guardView.getObservationInt("decision_format_retry_unresolved_total", 0) + 1
            })
            syncTaskStateToSession(agent, activeState)
            if agent.journal != nil:
              discard agent.journal.emitEvent(
                kind = jekPolicyDecision,
                runId = runId,
                actionId = reservedActionId,
                manifestId = reservedManifestId,
                message =
                  "Operator relaunch acknowledged for step '" & decision.stepName &
                  "' (" & unresolvedReason & "): reformulation right consumed, continuing as an ordinary decision.",
                attributes = %*{
                  "event": "decision_format_retry_relaunch_acknowledged",
                  "decisionKey": guardKey,
                  "stepName": decision.stepName,
                  "reason": unresolvedReason,
                  "reservedActionId": reservedActionId,
                  "reservedInferenceAttempt": reservedAttempt
                }
              )
          else:
            let suspReason =
              case unresolvedReason
              of "response_received_not_decoded":
                "The reformulation response for step '" & decision.stepName & "' (inference attempt " &
                $reservedAttempt & ") was received but its decode outcome was never persisted; the " &
                "response body is not stored and cannot be recovered, so the reformulation is NOT re-sent. " &
                "An explicit relaunch is a distinct action from ordinary resume."
              of "legacy_active_retry":
                "Single decision-format reformulation for step '" & decision.stepName &
                "' was active in a legacy state; whether it was sent cannot be established, so no new call is made. " &
                "An explicit relaunch is a distinct action from ordinary resume."
              else:
                "Single decision-format reformulation for step '" & decision.stepName &
                "' was durably reserved (inference attempt " & $reservedAttempt & ") but no response was recorded; " &
                "whether the request reached the provider cannot be established, so no new call is made. " &
                "An explicit relaunch is a distinct action from ordinary resume."
            var suspData =
              if activeState.observations != nil and activeState.observations.kind == JObject:
                activeState.observations.copy()
              else:
                newJObject()
            suspData["decision_format_retry_reservation"] = reservation
            suspData["formatRetryOutcome"] = %unresolvedReason
            let susp = SuspensionInfo(
              code: suspCode,
              reason: suspReason,
              stepName: decision.stepName,
              data: suspData
            )
            activeState.recordedErrors.add(TaskErrorRecord(
              stepName: decision.stepName,
              kind: ekValidation,
              message: suspReason,
              policyId: decision.policyId,
              timestampMs: nowUnixMs()
            ))
            activeState.status = tosSuspended
            activeState.suspension = some(susp)
            syncTaskStateToSession(agent, activeState)
            if agent.journal != nil:
              discard agent.journal.emitEvent(
                kind = jekPolicyDecision,
                runId = runId,
                actionId = reservedActionId,
                manifestId = reservedManifestId,
                message = suspReason,
                attributes = %*{
                  "event": "decision_format_retry_unresolved",
                  "decisionKey": guardKey,
                  "stepName": decision.stepName,
                  "reason": unresolvedReason,
                  "reservedActionId": reservedActionId,
                  "reservedInferenceAttempt": reservedAttempt,
                  "legacyState": unresolvedReason == "legacy_active_retry",
                  "providerInvoked": false
                }
              )
              discard agent.journal.emitEvent(
                kind = jekTaskSuspended,
                runId = runId,
                actionId = reservedActionId,
                manifestId = reservedManifestId,
                message = suspReason,
                attributes = %*{
                  "code": suspCode,
                  "formatRetryOutcome": unresolvedReason,
                  "stepName": decision.stepName,
                  "decisionKey": guardKey
                }
              )
            return TaskRunResult(
              taskId: activeState.taskId,
              runId: runId,
              status: tosSuspended,
              businessStatus: activeState.businessStatus,
              businessDetail: activeState.businessDetail,
              summary: suspReason,
              fallbackTriggered: fallbackTriggered,
              state: activeState
            )

      # Check inference ceiling against `generate` attempts (never reset across policy switches!)
      if activeState.budget.maxInferences > 0 and activeState.budget.inferenceAttempts >= activeState.budget.maxInferences:
        let msg =
          "Task inference budget exhausted (" & $activeState.budget.inferenceAttempts &
          "/" & $activeState.budget.maxInferences & " generate attempts)."
        activeState.status = tosFailed
        activeState.recordedErrors.add(TaskErrorRecord(
          stepName: decision.stepName,
          kind: ekConfig,
          message: msg,
          policyId: decision.policyId,
          timestampMs: nowUnixMs()
        ))
        syncTaskStateToSession(agent, activeState)
        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekRunFailed,
            runId = runId,
            durationMs = max(0'i64, nowUnixMs() - runStartMs),
            message = msg
          )
        return TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosFailed,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          errorKind: ekConfig,
          errorMessage: msg,
          fallbackTriggered: fallbackTriggered,
          state: activeState
        )

      var activeProv = agent.provider
      if activeProv == nil and providerResolver != nil:
        let req =
          if activePolicy of LLMProcedurePolicy: LLMProcedurePolicy(activePolicy).capabilityReq
          elif (activePolicy of HybridFallbackPolicy) and (HybridFallbackPolicy(activePolicy).primary of LLMProcedurePolicy):
            LLMProcedurePolicy(HybridFallbackPolicy(activePolicy).primary).capabilityReq
          else:
            CapabilityRequirement(needsTools: true)
        let resolved = providerResolver.selectProvider(req)
        if resolved.isSome:
          activeProv = resolved.get().provider

      let infActId = if agent.journal != nil: agent.journal.newActionId("inf") else: "inf_1"
      let infStartMs = nowUnixMs()
      let hasDecisionContext = decision.decisionContext.isSome or agent.hasContributors
      var assembledOutcome: DecisionContextOutcome
      var activeManifestId = ""

      if hasDecisionContext:
        var dcReq = if decision.decisionContext.isSome: decision.decisionContext.get()
                    else: DecisionContextRequest(
                      stepName: decision.stepName, decisionDirective: decision.inferencePrompt,
                      relevantToolNames: decision.relevantToolNames,
                      systemRoleInstruction: agent.session.systemPrompt & "\nSelect the next admissible action for procedure " & procedure.id)
        if agent.hasContributors:
          agent.collectContributions(dcReq)
          if agent.config.maxContextTokens > 0 and (dcReq.maxContextTokens <= 0 or
              dcReq.maxContextTokens > agent.config.maxContextTokens):
            dcReq.maxContextTokens = agent.config.maxContextTokens
        if dcReq.maxContextTokens <= 0 and activeProv != nil:
          dcReq.maxContextTokens = await activeProv.getMaxContextTokens()
        assembledOutcome = assembleDecisionContext(
          req = dcReq,
          session = agent.session,
          provider = activeProv,
          fullToolsSchema = getEffectiveToolsSchema(agent),
          budgetCfg = agent.config.contextBudget,
          runId = runId,
          step = activeState.budget.stepsUsed + 1,
          policyId = decision.policyId,
          inferenceActionId = infActId,
          modelName = agent.config.model
        )
        activeManifestId = assembledOutcome.manifest.manifestId
        agent.lastContextManifest = some(assembledOutcome.manifest)

        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekContextBuilt,
            runId = runId,
            actionId = infActId,
            manifestId = activeManifestId,
            message =
              "Decision context built for '" & assembledOutcome.manifest.decisionPurpose &
              "' (" & $assembledOutcome.manifest.estimatedPromptTokens & "/" &
              $assembledOutcome.manifest.usableInputBudget & " tokens)",
            attributes = buildManifestJournalAttributes(assembledOutcome.manifest, decision.stepName)
          )

        if not assembledOutcome.ok:
          let susp = SuspensionInfo(
            code: assembledOutcome.failureCode,
            reason: assembledOutcome.failureReason,
            stepName: decision.stepName,
            data: buildManifestJournalAttributes(assembledOutcome.manifest, decision.stepName)
          )
          activeState.recordedErrors.add(TaskErrorRecord(
            stepName: decision.stepName,
            kind: ekConfig,
            message: assembledOutcome.failureReason,
            policyId: decision.policyId,
            timestampMs: nowUnixMs()
          ))
          activeState.status = tosSuspended
          activeState.suspension = some(susp)
          syncTaskStateToSession(agent, activeState)
          if agent.journal != nil:
            discard agent.journal.emitEvent(
              kind = jekTaskSuspended,
              runId = runId,
              actionId = infActId,
              manifestId = activeManifestId,
              message = susp.reason,
              attributes = %*{
                "code": susp.code,
                "stepName": decision.stepName,
                "decisionPurpose": assembledOutcome.manifest.decisionPurpose
              }
            )
          return TaskRunResult(
            taskId: activeState.taskId,
            runId: runId,
            status: tosSuspended,
            businessStatus: activeState.businessStatus,
            businessDetail: activeState.businessDetail,
            summary: susp.reason,
            errorKind: ekConfig,
            errorMessage: assembledOutcome.failureReason,
            fallbackTriggered: fallbackTriggered,
            state: activeState
          )

      var resp: Message
      var inferenceSucceeded = false
      var generateInvoked = false
      try:
        # When no model/provider is resolved, `generate` is never invoked -> consume 0 attempts!
        if activeProv == nil:
          raiseProviderUnavailable(NoActiveProviderErrorMsg, providerName = "none", statusCode = 503)

        # Reserve attempt in TaskState and persist reservation BEFORE calling `generate`.
        # With a durable backend, any persistence failure (`StorageError`) aborts before sending!
        # A planned decision-format reformulation is reserved in the SAME persisted write as the
        # global inference attempt, so the two can never disagree after a crash.
        let reformView = activeState.toView()
        let reformulationReserved =
          reformView.getObservationStr("decision_format_retry_state", "") == FormatRetryStatePlanned and
          reformView.getObservationBool("decision_format_retry_active", false)
        let reformulationKey =
          if reformulationReserved:
            let stored = reformView.getObservationStr("decision_format_retry_decision_key", "")
            if stored.len > 0: stored
            else: formatRetryDecisionKey(decision.stepName, activeState.budget.toolCallsUsed)
          else:
            ""
        let attemptsBeforeReservation = activeState.budget.inferenceAttempts
        let observationsBeforeReservation =
          if activeState.observations != nil: activeState.observations.copy() else: nil
        inc activeState.budget.inferenceAttempts
        if reformulationReserved:
          activeState.mergeObservations(%*{
            "decision_format_retry_state": FormatRetryStateReserved,
            "decision_format_retry_response_received": false,
            "decision_format_retry_decision_key": reformulationKey,
            "decision_format_retry_reservation": {
              "decisionKey": reformulationKey,
              "inferenceAttempt": activeState.budget.inferenceAttempts,
              "actionId": infActId,
              "manifestId": activeManifestId,
              "decisionId": (if hasDecisionContext: assembledOutcome.manifest.decisionId else: ""),
              "stepName": decision.stepName,
              "toolCallsUsed": activeState.budget.toolCallsUsed,
              "reservedAtMs": nowUnixMs()
            }
          })
        try:
          syncTaskStateToSession(agent, activeState)
        except StorageError:
          # Nothing was persisted: restore the in-memory reservation, no provider call is made.
          activeState.budget.inferenceAttempts = attemptsBeforeReservation
          activeState.observations = observationsBeforeReservation
          raise
        if agent.journal != nil:
          if reformulationReserved:
            discard agent.journal.emitEvent(
              kind = jekPolicyDecision,
              runId = runId,
              actionId = infActId,
              manifestId = activeManifestId,
              message =
                "Decision-format reformulation reserved for step '" & decision.stepName &
                "' (inference attempt " & $activeState.budget.inferenceAttempts & ") before provider invocation.",
              attributes = %*{
                "event": "decision_format_retry_reserved",
                "decisionKey": reformulationKey,
                "stepName": decision.stepName,
                "inferenceAttempt": activeState.budget.inferenceAttempts,
                "maxInferences": activeState.budget.maxInferences,
                "decisionId": (if hasDecisionContext: assembledOutcome.manifest.decisionId else: "")
              }
            )
          var startAttrs = %*{
            "taskId": activeState.taskId,
            "procedureId": procedure.id,
            "stepName": decision.stepName,
            "inferenceAttempt": activeState.budget.inferenceAttempts,
            "maxInferences": activeState.budget.maxInferences
          }
          if hasDecisionContext:
            startAttrs["decisionId"] = %assembledOutcome.manifest.decisionId
            startAttrs["decisionPurpose"] = %assembledOutcome.manifest.decisionPurpose
            startAttrs["decisionMode"] = %assembledOutcome.manifest.decisionMode
          discard agent.journal.emitEvent(
            kind = jekInferenceStarted,
            runId = runId,
            actionId = infActId,
            manifestId = activeManifestId,
            message = "Policy inference for step '" & decision.stepName & "'",
            attributes = startAttrs
          )

        generateInvoked = true
        agent.reserveInference(runId, infActId, "procedure", activeProv)
        var taskReqOpts = snapshotGenerationOptions(activeProv.options)
        taskReqOpts.sendRegistry = agent.session.providerPosts
        taskReqOpts = agent.observedOptions(taskReqOpts, runId, infActId, "procedure", activeProv)
        agent.session.providerPosts.parent = activeProv.sendRegistry
        if hasDecisionContext:
          resp = await activeProv.generate(
            assembledOutcome.messages,
            toolsSchema = assembledOutcome.toolsSchema,
            forceJson = false,
            requestOptions = taskReqOpts
          )
        else:
          let fullSchema = getEffectiveToolsSchema(agent)
          let effToolsSchema =
            if decision.relevantToolNames.len > 0:
              filterToolsSchemaForDecision(fullSchema, decision.relevantToolNames).filteredSchema
            else:
              fullSchema
          resp = await activeProv.generate(
            @[
              systemMsg("You are driving structured procedure '" & procedure.id & "'. Select the next admissible tool or structured action."),
              userMsg(decision.inferencePrompt)
            ],
            toolsSchema = effToolsSchema,
            forceJson = false,
            requestOptions = taskReqOpts
          )
        inferenceSucceeded = true
      except StorageError:
        raise
      except Exception as e:
        let infDur = max(0'i64, nowUnixMs() - infStartMs)
        let unavailable = isProviderUnavailable(e)
        let errKind = if unavailable: ekProviderUnavailable else: ekLLM

        # 1. Record inference error with full task context (`taskId`, `procedureId`, `stepName`)
        activeState.recordedErrors.add(TaskErrorRecord(
          stepName: decision.stepName,
          kind: errKind,
          message: e.msg,
          policyId: decision.policyId,
          timestampMs: nowUnixMs()
        ))
        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekInferenceFailed,
            runId = runId,
            actionId = infActId,
            durationMs = infDur,
            message = "Inference failed on task '" & activeState.taskId & "' step '" & decision.stepName & "': " & e.msg,
            attributes = %*{
              "taskId": activeState.taskId,
              "procedureId": procedure.id,
              "stepName": decision.stepName,
              "providerUnavailable": unavailable,
              "generateInvoked": generateInvoked,
              "inferenceAttempts": activeState.budget.inferenceAttempts,
              "inferencesUsed": activeState.budget.inferencesUsed
            }
          )

        # 2. Switch to deterministic fallback ONLY on identified provider unavailability!
        #    Verified steps, observations, and consumed budget remain 100% intact.
        if unavailable and effectiveFallback != nil:
          fallbackTriggered = true
          if activePolicy of HybridFallbackPolicy:
            let hp = HybridFallbackPolicy(activePolicy)
            hp.switchedToFallback = true
            hp.fallbackReason = e.msg
          else:
            activePolicy = effectiveFallback

          activeState.policyId = effectiveFallback.id
          activeState.activeSource = effectiveFallback.source
          syncTaskStateToSession(agent, activeState)

          if agent.journal != nil:
            discard agent.journal.emitEvent(
              kind = jekPolicyFallback,
              runId = runId,
              message = "Provider unavailable (" & e.msg & "); switching to fallback policy '" & effectiveFallback.id & "' with preserved budget & verified steps.",
              attributes = %*{
                "taskId": activeState.taskId,
                "fallbackPolicyId": effectiveFallback.id,
                "verifiedSteps": activeState.verifiedSteps,
                "stepsUsed": activeState.budget.stepsUsed,
                "inferenceAttempts": activeState.budget.inferenceAttempts,
                "inferencesUsed": activeState.budget.inferencesUsed,
                "tokensUsed": activeState.budget.tokensUsed.totalTokens
              }
            )
          continue

        if unavailable:
          let susp = SuspensionInfo(
            code: "provider_unavailable",
            reason: "LLM provider unavailable and no fallback policy configured: " & e.msg,
            stepName: decision.stepName,
            data: activeState.observations
          )
          activeState.status = tosSuspended
          activeState.suspension = some(susp)
          syncTaskStateToSession(agent, activeState)
          if agent.journal != nil:
            discard agent.journal.emitEvent(kind = jekTaskSuspended, runId = runId, message = susp.reason)
          return TaskRunResult(
            taskId: activeState.taskId,
            runId: runId,
            status: tosSuspended,
            businessStatus: activeState.businessStatus,
            businessDetail: activeState.businessDetail,
            summary: susp.reason,
            errorKind: ekProviderUnavailable,
            errorMessage: e.msg,
            fallbackTriggered: fallbackTriggered,
            state: activeState
          )

        activeState.status = tosFailed
        syncTaskStateToSession(agent, activeState)
        if agent.journal != nil:
          discard agent.journal.emitEvent(kind = jekRunFailed, runId = runId, message = e.msg)
        return TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosFailed,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          errorKind: ekLLM,
          errorMessage: e.msg,
          fallbackTriggered: fallbackTriggered,
          state: activeState
        )

      if inferenceSucceeded:
        let infDur = max(0'i64, nowUnixMs() - infStartMs)
        inc activeState.budget.inferencesUsed
        inc activeState.budget.stepsUsed
        activeState.budget.tokensUsed += resp.usage
        agent.totalUsage += resp.usage
        # The provider returned: record effective receipt for a reserved reformulation in the
        # same persisted write as the usage accounting (reservation != receipt).
        let respondedToReservation =
          activeState.toView().getObservationStr("decision_format_retry_state", "") == FormatRetryStateReserved
        if respondedToReservation:
          activeState.mergeObservations(%*{
            "decision_format_retry_state": FormatRetryStateAnswered,
            "decision_format_retry_response_received": true
          })
        syncTaskStateToSession(agent, activeState)

        if hasDecisionContext:
          assembledOutcome.manifest.reportedUsage = resp.usage
          agent.lastContextManifest = some(assembledOutcome.manifest)
          if agent.session != nil and agent.session.storage != nil:
            discard agent.session.storage.appendRecord(
              srkContextManifest,
              activeManifestId,
              manifestToJson(assembledOutcome.manifest),
              nowUnixMs()
            )
          if agent.journal != nil:
            var tcNames: seq[string] = @[]
            for tc in resp.toolCalls:
              tcNames.add(tc.name)
            discard agent.journal.emitEvent(
              kind = jekInferenceCompleted,
              runId = runId,
              actionId = infActId,
              durationMs = infDur,
              usage = resp.usage,
              manifestId = activeManifestId,
              message =
                "Decision inference completed for '" & assembledOutcome.manifest.decisionPurpose &
                "' (toolCalls=" & $resp.toolCalls.len & ")",
              attributes = %*{
                "decisionId": assembledOutcome.manifest.decisionId,
                "decisionPurpose": assembledOutcome.manifest.decisionPurpose,
                "decisionMode": assembledOutcome.manifest.decisionMode,
                "policyId": decision.policyId,
                "toolCalls": tcNames,
                "reportedUsage": {
                  "promptTokens": resp.usage.promptTokens,
                  "completionTokens": resp.usage.completionTokens,
                  "totalTokens": resp.usage.totalTokens
                }
              }
            )
        else:
          if agent.journal != nil:
            var boundedInfMsg = resp.content.strip()
            if boundedInfMsg.len > 240:
              boundedInfMsg = boundedInfMsg[0 ..< 240] & "..."
            discard agent.journal.emitEvent(
              kind = jekInferenceCompleted,
              runId = runId,
              actionId = infActId,
              durationMs = infDur,
              usage = resp.usage,
              message = boundedInfMsg
            )

        let phaseStr =
          if hasDecisionContext and assembledOutcome.manifest.decisionPurpose.len > 0:
            assembledOutcome.manifest.decisionPurpose
          else:
            decision.stepName

        let decodeRes = decodeLlmDecisionPayload(
          procedure = procedure,
          view = activeState.toView(),
          resp = resp,
          defaultStepName = decision.stepName,
          policyId = decision.policyId
        )

        let currentDecisionKey = formatRetryDecisionKey(decision.stepName, activeState.budget.toolCallsUsed)
        if respondedToReservation:
          # Decoded in this process: from here on the outcome is persisted by the branch taken
          # (exhausted suspension, valid-decision reset, or non-recoverable suspension).
          activeState.mergeObservations(%*{"decision_format_retry_state": FormatRetryStateDecoded})
        if respondedToReservation and agent.journal != nil:
          # Effective receipt of the reserved reformulation's response (bounded: no raw content).
          discard agent.journal.emitEvent(
            kind = jekPolicyDecision,
            runId = runId,
            actionId = infActId,
            manifestId = activeManifestId,
            message =
              "Decision-format reformulation response received for step '" & decision.stepName &
              "' (" & $decodeRes.kind & ").",
            attributes = %*{
              "event": "decision_format_retry_response_received",
              "decisionKey": activeState.toView().getObservationStr("decision_format_retry_decision_key", currentDecisionKey),
              "stepName": decision.stepName,
              "decodeKind": $decodeRes.kind,
              "finishReason": resp.finishReason
            }
          )

        if decodeRes.kind != lddkValid:
          let curView = activeState.toView()
          let uninterpCount = curView.getObservationInt("uninterpretable_responses_count", 0) + 1
          let storedDecisionKey = curView.getObservationStr("decision_format_retry_decision_key", "")
          var retriesInTurn = curView.getObservationInt("decision_format_retry_attempts_in_turn", 0)
          # A response to a reserved reformulation belongs to the same decision. Otherwise, a
          # different logical decision key means a later independent decision with its own
          # reformulation right. A missing key (legacy state) keeps the exhaustion (conservative).
          if not respondedToReservation and storedDecisionKey.len > 0 and
             storedDecisionKey != currentDecisionKey:
            retriesInTurn = 0
          let decisionKeyForState =
            if respondedToReservation and storedDecisionKey.len > 0: storedDecisionKey
            else: currentDecisionKey
          let infCeilingHit =
            activeState.budget.maxInferences > 0 and
            activeState.budget.inferenceAttempts >= activeState.budget.maxInferences
          let tokCeilingHit =
            activeState.budget.maxTotalTokens > 0 and
            activeState.budget.tokensUsed.totalTokens >= activeState.budget.maxTotalTokens
          let stepCeilingHit =
            activeState.budget.maxSteps > 0 and
            activeState.budget.stepsUsed >= activeState.budget.maxSteps
          let budgetCeilingHit = infCeilingHit or tokCeilingHit or stepCeilingHit

          if options.maxDecisionFormatRetries > 0 and decodeRes.recoverableFormatError:
            if retriesInTurn < options.maxDecisionFormatRetries and not budgetCeilingHit:
              let retriesTotal = curView.getObservationInt("decision_format_retries_total", 0) + 1
              let allowedList =
                if decision.decisionContext.isSome: decision.decisionContext.get().relevantToolNames
                else: decision.relevantToolNames
              var allowedArr = newJArray()
              for tn in allowedList:
                allowedArr.add(%tn)
              activeState.mergeObservations(%*{
                "uninterpretable_responses_count": uninterpCount,
                "decision_format_retries_total": retriesTotal,
                "decision_format_retry_active": true,
                "decision_format_retry_state": FormatRetryStatePlanned,
                "decision_format_retry_decision_key": decisionKeyForState,
                "decision_format_retry_response_received": false,
                "decision_format_retry_reservation": newJNull(),
                "decision_format_retry_attempts_in_turn": retriesInTurn + 1,
                "decision_format_retry_step": decision.stepName,
                "decision_format_retry_phase": phaseStr,
                "decision_format_retry_failure_kind": $decodeRes.kind,
                "decision_format_retry_reason": decodeRes.shortReason,
                "decision_format_retry_allowed_tools": allowedArr,
                "last_decision_format_failure_kind": $decodeRes.kind,
                "last_decision_format_failure_reason": decodeRes.shortReason
              })
              activeState.recordedErrors.add(TaskErrorRecord(
                stepName: decision.stepName,
                kind: ekValidation,
                message: "[format:" & $decodeRes.kind & "] " & decodeRes.shortReason,
                policyId: decision.policyId,
                timestampMs: nowUnixMs()
              ))
              syncTaskStateToSession(agent, activeState)
              if agent.journal != nil:
                discard agent.journal.emitEvent(
                  kind = jekPolicyDecision,
                  runId = runId,
                  actionId = infActId,
                  manifestId = activeManifestId,
                  message = "Recoverable LLM decision format error (" & $decodeRes.kind & "); scheduling single reformulation retry.",
                  attributes = %*{
                    "event": "decision_format_failure",
                    "failureKind": $decodeRes.kind,
                    "shortReason": decodeRes.shortReason,
                    "phase": phaseStr,
                    "stepName": decision.stepName,
                    "manifestId": activeManifestId,
                    "finishReason": resp.finishReason,
                    "formatRetryScheduled": true,
                    "retryAttempt": retriesInTurn + 1,
                    "maxRetries": options.maxDecisionFormatRetries
                  }
                )
                discard agent.journal.emitEvent(
                  kind = jekPolicyDecision,
                  runId = runId,
                  actionId = infActId,
                  manifestId = activeManifestId,
                  message = "Decision-format reformulation planned (not reserved, nothing sent yet).",
                  attributes = %*{
                    "event": "decision_format_retry_planned",
                    "decisionKey": decisionKeyForState,
                    "stepName": decision.stepName,
                    "failureKind": $decodeRes.kind,
                    "retryAttempt": retriesInTurn + 1,
                    "maxRetries": options.maxDecisionFormatRetries
                  }
                )
              continue

            # Retry cannot proceed: either retry quota for this decision was already consumed or budget ceiling was reached
            let outcomeLabel =
              if retriesInTurn >= options.maxDecisionFormatRetries: "retry_exhausted"
              else: "blocked_by_budget"
            let suspCode =
              if retriesInTurn < options.maxDecisionFormatRetries and budgetCeilingHit:
                if infCeilingHit: "inference_budget_exhausted"
                elif tokCeilingHit: "token_budget_exhausted"
                else: "step_budget_exhausted"
              else:
                "uninterpretable_llm_decision"
            let suspReason =
              if suspCode != "uninterpretable_llm_decision":
                "Cannot retry uninterpretable LLM decision (" & $decodeRes.kind & ": " & decodeRes.shortReason &
                ") because " & suspCode & "."
              else:
                "Uninterpretable LLM decision after format retry (" & $decodeRes.kind & "): " & decodeRes.shortReason

            activeState.mergeObservations(%*{
              "uninterpretable_responses_count": uninterpCount,
              "decision_format_retry_active": false,
              "decision_format_retry_decision_key": decisionKeyForState,
              "decision_format_retry_attempts_in_turn": retriesInTurn,
              "last_decision_format_failure_kind": $decodeRes.kind,
              "last_decision_format_failure_reason": decodeRes.shortReason
            })
            var suspData =
              if activeState.observations != nil and activeState.observations.kind == JObject:
                activeState.observations.copy()
              else:
                newJObject()
            suspData["decisionDecodeKind"] = %($decodeRes.kind)
            suspData["decisionDecodeReason"] = %decodeRes.shortReason
            suspData["finishReason"] = %resp.finishReason
            suspData["formatRetryOutcome"] = %outcomeLabel

            let susp = SuspensionInfo(
              code: suspCode,
              reason: suspReason,
              stepName: decision.stepName,
              data: suspData
            )
            activeState.recordedErrors.add(TaskErrorRecord(
              stepName: decision.stepName,
              kind: ekValidation,
              message: suspReason,
              policyId: decision.policyId,
              timestampMs: nowUnixMs()
            ))
            activeState.status = tosSuspended
            activeState.suspension = some(susp)
            syncTaskStateToSession(agent, activeState)
            if agent.journal != nil:
              discard agent.journal.emitEvent(
                kind = jekPolicyDecision,
                runId = runId,
                actionId = infActId,
                manifestId = activeManifestId,
                message = suspReason,
                attributes = %*{
                  "event": "decision_format_failure",
                  "failureKind": $decodeRes.kind,
                  "shortReason": decodeRes.shortReason,
                  "phase": phaseStr,
                  "stepName": decision.stepName,
                  "manifestId": activeManifestId,
                  "finishReason": resp.finishReason,
                  "formatRetryScheduled": false,
                  "formatRetryOutcome": outcomeLabel
                }
              )
              discard agent.journal.emitEvent(
                kind = jekTaskSuspended,
                runId = runId,
                actionId = infActId,
                manifestId = activeManifestId,
                message = suspReason,
                attributes = %*{
                  "code": suspCode,
                  "decisionDecodeKind": $decodeRes.kind,
                  "formatRetryOutcome": outcomeLabel,
                  "stepName": decision.stepName
                }
              )
            return TaskRunResult(
              taskId: activeState.taskId,
              runId: runId,
              status: tosSuspended,
              businessStatus: activeState.businessStatus,
              businessDetail: activeState.businessDetail,
              summary: suspReason,
              fallbackTriggered: fallbackTriggered,
              state: activeState
            )
          else:
            activeState.mergeObservations(%*{
              "uninterpretable_responses_count": uninterpCount,
              "last_decision_format_failure_kind": $decodeRes.kind,
              "last_decision_format_failure_reason": decodeRes.shortReason
            })
            syncTaskStateToSession(agent, activeState)

        let parsedDecision = decodeRes.decision
        if decodeRes.kind == lddkValid:
          let curView = activeState.toView()
          if curView.getObservationInt("decision_format_retry_attempts_in_turn", 0) > 0 or
             curView.getObservationBool("decision_format_retry_active", false) or
             curView.getObservationStr("decision_format_retry_state", "").len > 0:
            let prevKind = curView.getObservationStr("decision_format_retry_failure_kind", "")
            let resolvedTool =
              if parsedDecision.kind == pdkExecuteTool: parsedDecision.toolAction.toolName
              else: $parsedDecision.kind
            activeState.mergeObservations(%*{
              "decision_format_retry_active": false,
              "decision_format_retry_attempts_in_turn": 0,
              "decision_format_retry_reason": "",
              "decision_format_retry_allowed_tools": newJArray(),
              "decision_format_retry_state": "",
              "decision_format_retry_decision_key": "",
              "decision_format_retry_response_received": false,
              "decision_format_retry_reservation": newJNull()
            })
            # NO immediate durable write here: the reset stays in memory and is made durable by the
            # existing write that records this decision's outcome (tool execution/denial, completion
            # or suspension). Until then a crash must still find the consumed reservation durably
            # recorded, so resume suspends instead of asking the provider again.
            if agent.journal != nil:
              discard agent.journal.emitEvent(
                kind = jekPolicyDecision,
                runId = runId,
                actionId = infActId,
                manifestId = activeManifestId,
                message = "Format reformulation retry produced valid structured decision (" & resolvedTool & ").",
                attributes = %*{
                  "event": "decision_format_retry_resolved",
                  "previousFailureKind": prevKind,
                  "phase": phaseStr,
                  "stepName": decision.stepName,
                  "manifestId": activeManifestId,
                  "resolvedAction": resolvedTool,
                  "outcome": "recovered_structured_decision"
                }
              )

        if parsedDecision.kind == pdkExecuteTool:
          if hasDecisionContext:
            let allowedForDecision = if decision.decisionContext.isSome: decision.decisionContext.get().relevantToolNames
                                     else: decision.relevantToolNames
            if allowedForDecision.len > 0 and parsedDecision.toolAction.toolName notin allowedForDecision:
              let argsNode =
                if parsedDecision.toolAction.arguments != nil: parsedDecision.toolAction.arguments
                else: newJObject()
              var denialInfo = ToolDenialInfo(
                denied: true,
                scope: msTool,
                code: "tool_outside_decision_scope",
                subject: parsedDecision.toolAction.toolName,
                reason:
                  "Tool '" & parsedDecision.toolAction.toolName &
                  "' is not permitted for decision '" & assembledOutcome.manifest.decisionPurpose &
                  "' (allowed: " & allowedForDecision.join(", ") & ").",
                evaluatedAtMs: nowUnixMs()
              )
              if agent.mandateCheck != nil:
                let mcRes = agent.mandateCheck(
                  agent,
                  parsedDecision.toolAction.toolName,
                  argsNode
                )
                if not mcRes.allowed:
                  denialInfo = mcRes.toDenialInfo()
                  denialInfo.reason = "[Mandate denied: " & mcRes.code & "] " & mcRes.reason
              let denyMsg = denialInfo.reason
              inc activeState.budget.toolCallsUsed
              let denyActId =
                if agent.journal != nil: agent.journal.newActionId("act")
                else: "act_denied_" & $activeState.budget.toolCallsUsed
              if agent.journal != nil:
                discard agent.journal.emitEvent(
                  kind = jekToolRequested,
                  runId = runId,
                  actionId = denyActId,
                  parentActionId = infActId,
                  manifestId = activeManifestId,
                  message = "Tool requested by LLM outside decision scope",
                  attributes = %*{
                    "toolCallId": "decision_guard",
                    "toolName": parsedDecision.toolAction.toolName,
                    "arguments": $argsNode
                  }
                )
                discard agent.journal.emitEvent(
                  kind = jekToolDenied,
                  runId = runId,
                  actionId = denyActId,
                  parentActionId = infActId,
                  manifestId = activeManifestId,
                  message = denyMsg,
                  attributes = %*{
                    "toolName": parsedDecision.toolAction.toolName,
                    "denial": denialInfoToJson(denialInfo)
                  }
                )
              activeState.recordedErrors.add(TaskErrorRecord(
                stepName: decision.stepName,
                kind: ekSecurity,
                message: denyMsg,
                policyId: decision.policyId,
                timestampMs: nowUnixMs()
              ))
              activeState.stepAttempts.add(StepAttemptRecord(
                stepName: decision.stepName,
                actionId: denyActId,
                toolCallId: "decision_guard",
                toolName: parsedDecision.toolAction.toolName,
                arguments: $argsNode,
                decisionSource: dsLLM,
                state: asDenied,
                denial: some(denialInfo),
                rawOutput: denyMsg,
                verified: false,
                timestampMs: nowUnixMs()
              ))
              syncTaskStateToSession(agent, activeState)
              if options.allowAdaptiveDenialRecovery and denialInfo.scope != msMandateExpired:
                continue
              activeState.status = tosFailed
              if agent.journal != nil:
                discard agent.journal.emitEvent(kind = jekRunFailed, runId = runId, message = denyMsg)
              return TaskRunResult(
                taskId: activeState.taskId,
                runId: runId,
                status: tosFailed,
                businessStatus: activeState.businessStatus,
                businessDetail: activeState.businessDetail,
                errorKind: ekSecurity,
                errorMessage: denyMsg,
                fallbackTriggered: fallbackTriggered,
                state: activeState
              )
          let execRes = await executeValidatedToolDecision(
            agent = agent,
            procedure = procedure,
            state = activeState,
            decision = parsedDecision,
            runId = runId,
            parentActionId = infActId
          )
          syncTaskStateToSession(agent, activeState)
          if not execRes.ok:
            if execRes.state == asStartedIndeterminate:
              return unknownToolTaskResult(agent, activeState, runId, execRes.errMsg, fallbackTriggered)
            var mandateExpiredDenied = false
            if activeState.stepAttempts.len > 0:
              let lastAtt = activeState.stepAttempts[^1]
              if lastAtt.denial.isSome and lastAtt.denial.get().scope == msMandateExpired:
                mandateExpiredDenied = true
            if options.allowAdaptiveDenialRecovery and
               execRes.state == asDenied and
               execRes.errKind == ekSecurity and
               not mandateExpiredDenied:
              continue
            activeState.status = tosFailed
            if agent.journal != nil:
              discard agent.journal.emitEvent(kind = jekRunFailed, runId = runId, message = execRes.errMsg)
            return TaskRunResult(
              taskId: activeState.taskId,
              runId: runId,
              status: tosFailed,
              businessStatus: activeState.businessStatus,
              businessDetail: activeState.businessDetail,
              errorKind: execRes.errKind,
              errorMessage: execRes.errMsg,
              fallbackTriggered: fallbackTriggered,
              state: activeState
            )
        elif parsedDecision.kind == pdkVerifyResult:
          let vStepOpt = procedure.findStep(parsedDecision.stepName)
          if vStepOpt.isNone or vStepOpt.get().verify == nil:
            let msg = "Cannot verify step '" & parsedDecision.stepName & "': step or verify check missing."
            activeState.status = tosFailed
            syncTaskStateToSession(agent, activeState)
            return TaskRunResult(
              taskId: activeState.taskId,
              runId: runId,
              status: tosFailed,
              businessStatus: activeState.businessStatus,
              businessDetail: activeState.businessDetail,
              errorKind: ekConfig,
              errorMessage: msg,
              fallbackTriggered: fallbackTriggered,
              state: activeState
            )
          let vStep = vStepOpt.get()
          let vView = activeState.toView()
          if vStep.isApplicable != nil and not vStep.isApplicable(vView):
            let msg = "Preconditions for step '" & vStep.name & "' are not satisfied."
            activeState.status = tosFailed
            syncTaskStateToSession(agent, activeState)
            return TaskRunResult(
              taskId: activeState.taskId,
              runId: runId,
              status: tosFailed,
              businessStatus: activeState.businessStatus,
              businessDetail: activeState.businessDetail,
              errorKind: ekValidation,
              errorMessage: msg,
              fallbackTriggered: fallbackTriggered,
              state: activeState
            )
          let vLastAtt = vView.latestUnverifiedAttempt(vStep.name)
          let vProdActId = if vLastAtt.isSome: vLastAtt.get().actionId else: ""
          let vOutcome = vStep.verify(vView, vLastAtt)
          applyStepCheckOutcome(agent, activeState, vStep.name, vOutcome, producerActionId = vProdActId)
          if vOutcome.suspendReason.len > 0:
            let susp = SuspensionInfo(
              code: (if vOutcome.suspendCode.len > 0: vOutcome.suspendCode else: "observation_out_of_scope"),
              reason: vOutcome.suspendReason,
              stepName: vStep.name,
              inputRef: vOutcome.suspendInputRef,
              data: (if vOutcome.suspendData != nil: vOutcome.suspendData else: activeState.observations)
            )
            activeState.status = tosSuspended
            activeState.suspension = some(susp)
            syncTaskStateToSession(agent, activeState)
            return TaskRunResult(
              taskId: activeState.taskId,
              runId: runId,
              status: tosSuspended,
              businessStatus: activeState.businessStatus,
              businessDetail: activeState.businessDetail,
              summary: susp.reason,
              primaryArtifactRef: susp.inputRef,
              fallbackTriggered: fallbackTriggered,
              state: activeState
            )
          if not vOutcome.passed:
            activeState.status = tosFailed
            syncTaskStateToSession(agent, activeState)
            return TaskRunResult(
              taskId: activeState.taskId,
              runId: runId,
              status: tosFailed,
              businessStatus: activeState.businessStatus,
              businessDetail: activeState.businessDetail,
              errorKind: ekValidation,
              errorMessage: vOutcome.detail,
              fallbackTriggered: fallbackTriggered,
              state: activeState
            )
          markStepVerifiedInState(activeState, vStep.name)
          syncTaskStateToSession(agent, activeState)
        elif parsedDecision.kind == pdkSuspend:
          activeState.status = tosSuspended
          activeState.suspension = some(parsedDecision.suspension)
          syncTaskStateToSession(agent, activeState)
          if agent.journal != nil:
            discard agent.journal.emitEvent(kind = jekTaskSuspended, runId = runId, message = parsedDecision.suspension.reason)
          return TaskRunResult(
            taskId: activeState.taskId,
            runId: runId,
            status: tosSuspended,
            businessStatus: activeState.businessStatus,
            businessDetail: activeState.businessDetail,
            summary: parsedDecision.suspension.reason,
            fallbackTriggered: fallbackTriggered,
            state: activeState
          )
        elif parsedDecision.kind == pdkFail:
          activeState.status = tosFailed
          syncTaskStateToSession(agent, activeState)
          if agent.journal != nil:
            discard agent.journal.emitEvent(kind = jekRunFailed, runId = runId, message = parsedDecision.failReason)
          return TaskRunResult(
            taskId: activeState.taskId,
            runId: runId,
            status: tosFailed,
            businessStatus: activeState.businessStatus,
            businessDetail: activeState.businessDetail,
            errorKind: parsedDecision.failErrorKind,
            errorMessage: parsedDecision.failReason,
            fallbackTriggered: fallbackTriggered,
            state: activeState
          )

    of pdkProposeComplete:
      # Always run global verification criterion BEFORE accepting completion!
      if procedure.globalVerify != nil:
        let gv = procedure.globalVerify(activeState.toView())
        applyStepCheckOutcome(agent, activeState, "", gv)
        if not gv.passed:
          let msg = "Global completion check failed: " & gv.detail
          activeState.status = tosFailed
          activeState.recordedErrors.add(TaskErrorRecord(
            stepName: "",
            kind: ekValidation,
            message: msg,
            policyId: decision.policyId,
            timestampMs: nowUnixMs()
          ))
          syncTaskStateToSession(agent, activeState)
          if agent.journal != nil:
            discard agent.journal.emitEvent(
              kind = jekRunFailed,
              runId = runId,
              durationMs = max(0'i64, nowUnixMs() - runStartMs),
              message = msg
            )
          return TaskRunResult(
            taskId: activeState.taskId,
            runId: runId,
            status: tosFailed,
            businessStatus: activeState.businessStatus,
            businessDetail: activeState.businessDetail,
            errorKind: ekValidation,
            errorMessage: msg,
            fallbackTriggered: fallbackTriggered,
            state: activeState
          )

      activeState.status = tosCompleted
      activeState.suspension = none(SuspensionInfo)
      if decision.primaryArtifactRef.len > 0:
        activeState.primaryArtifactRef = decision.primaryArtifactRef
      elif activeState.primaryArtifactRef.len == 0:
        activeState.primaryArtifactRef = activeState.toView().getObservationStr("report_ref", "")

      syncTaskStateToSession(agent, activeState)
      if agent.journal != nil:
        discard agent.journal.saveCheckpoint(
          runId = runId,
          step = activeState.budget.stepsUsed,
          lastEntryId = (if agent.session != nil and agent.session.entries.len > 0: agent.session.entries[^1].messageId else: ""),
          lastManifestId = "",
          summaryVersion = 0
        )
        discard agent.journal.emitEvent(
          kind = jekRunCompleted,
          runId = runId,
          durationMs = max(0'i64, nowUnixMs() - runStartMs),
          message = decision.summary,
          attributes = %*{
            "taskId": activeState.taskId,
            "businessStatus": $activeState.businessStatus,
            "primaryArtifactRef": activeState.primaryArtifactRef,
            "fallbackTriggered": fallbackTriggered
          }
        )

      return TaskRunResult(
        taskId: activeState.taskId,
        runId: runId,
        status: tosCompleted,
        businessStatus: activeState.businessStatus,
        businessDetail: activeState.businessDetail,
        summary: decision.summary,
        primaryArtifactRef: activeState.primaryArtifactRef,
        fallbackTriggered: fallbackTriggered,
        state: activeState
      )

    of pdkSuspend:
      activeState.status = tosSuspended
      activeState.suspension = some(decision.suspension)
      syncTaskStateToSession(agent, activeState)
      if agent.journal != nil:
        discard agent.journal.saveCheckpoint(
          runId = runId,
          step = activeState.budget.stepsUsed,
          lastEntryId = (if agent.session != nil and agent.session.entries.len > 0: agent.session.entries[^1].messageId else: ""),
          lastManifestId = "",
          summaryVersion = 0
        )
        discard agent.journal.emitEvent(
          kind = jekTaskSuspended,
          runId = runId,
          message = decision.suspension.reason,
          attributes = %*{
            "code": decision.suspension.code,
            "stepName": decision.suspension.stepName,
            "inputRef": decision.suspension.inputRef
          }
        )
      return TaskRunResult(
        taskId: activeState.taskId,
        runId: runId,
        status: tosSuspended,
        businessStatus: activeState.businessStatus,
        businessDetail: activeState.businessDetail,
        summary: decision.suspension.reason,
        primaryArtifactRef: decision.suspension.inputRef,
        fallbackTriggered: fallbackTriggered,
        state: activeState
      )

    of pdkFail:
      activeState.status = tosFailed
      activeState.recordedErrors.add(TaskErrorRecord(
        stepName: decision.stepName,
        kind: decision.failErrorKind,
        message: decision.failReason,
        policyId: decision.policyId,
        timestampMs: nowUnixMs()
      ))
      syncTaskStateToSession(agent, activeState)
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekRunFailed,
          runId = runId,
          durationMs = max(0'i64, nowUnixMs() - runStartMs),
          message = decision.failReason
        )
      return TaskRunResult(
        taskId: activeState.taskId,
        runId: runId,
        status: tosFailed,
        businessStatus: activeState.businessStatus,
        businessDetail: activeState.businessDetail,
        errorKind: decision.failErrorKind,
        errorMessage: decision.failReason,
        fallbackTriggered: fallbackTriggered,
        state: activeState
      )

# ── High-Level Public Entrypoints: `runProcedure`, `exportTaskCheckpoint`, `resumeFromCheckpoint` ──

proc runProcedure*(
  agent: Agent,
  procedure: Procedure,
  policy: TaskPolicy = nil,
  fallbackPolicy: TaskPolicy = nil,
  stopAfterStep: string = "",
  options: TaskExecutionOptions = TaskExecutionOptions()
): Future[TaskRunResult] {.async.} =
  ## Convenience entrypoint for running an executable `Procedure` on `agent`
  ## (defaults to `DeterministicPolicy` and works 100% offline with `newOfflineAgent`).
  return await agent.runTask(
    procedure = procedure,
    policy = policy,
    fallbackPolicy = fallbackPolicy,
    stopAfterStep = stopAfterStep,
    options = options
  )

proc exportTaskCheckpoint*(
  agent: Agent,
  state: TaskState,
  checkpointPath: string
) =
  ## Exports a versioned explicit-allowlist checkpoint JSON file for cross-process resumption.
  if agent != nil and agent.session != nil and
      ((agent.session.providerPosts != nil and agent.session.providerPosts.maxPosts > 0) or
       (agent.session.providerSends != nil and agent.session.providerSends.maxPosts > 0)):
    raise newException(ValueError, "Portable task checkpoints do not include the session provider ledger; reopen the original FileStorageBackend to preserve capped session allowances. No checkpoint was exported.")
  exportTaskCheckpointFile(state, (if agent != nil: agent.journal else: nil), checkpointPath)
  if agent != nil and agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekCheckpointExported,
      message = "Exported task checkpoint '" & state.taskId & "' to " & checkpointPath,
      attributes = %*{
        "taskId": state.taskId,
        "procedureId": state.procedureId,
        "checkpointPath": checkpointPath,
        "verifiedSteps": state.verifiedSteps
      }
    )

proc validateCheckpointSessionCompatibility(
  agent: Agent,
  rawJson: JsonNode,
  restoredState: TaskState,
  importedActions: seq[ActionRecord]
): string =
  ## Read-only pre-flight check verifying session compatibility and same-session
  ## action/state monotonicity BEFORE any mutation of `agent.session`, `agent.journal`,
  ## or `agent.storage`. Returns the validated `sessionId` to bind on `agent`.
  let cpSessionId =
    if rawJson != nil and rawJson.hasKey("sessionId") and rawJson["sessionId"].kind == JString:
      rawJson["sessionId"].getStr().strip()
    else:
      ""

  if agent == nil:
    return cpSessionId

  if restoredState.budget.inferenceAttempts > 0 and
      (agent.config.maxProviderPosts > 0 or agent.config.maxProviderSends > 0) and
      (agent.session == nil or agent.session.providerSends == nil or
       agent.session.providerSends.reservedCount == 0):
    raiseCheckpointError(ckSessionMismatch,
      "Portable checkpoint lacks the session provider reservation ledger; remaining allowance is unknown. Reopen the original FileStorageBackend before enforcing session ceilings.")

  var clueSessionId = ""
  for act in importedActions:
    let aSid = act.sessionId.strip()
    if aSid.len > 0:
      if cpSessionId.len > 0 and aSid != cpSessionId:
        raiseCheckpointError(
          ckSessionMismatch,
          "Checkpoint action '" & act.actionId & "' carries sessionId '" & aSid &
          "' incompatible with checkpoint sessionId '" & cpSessionId & "'."
        )
      if clueSessionId.len > 0 and clueSessionId != aSid:
        raiseCheckpointError(
          ckSessionMismatch,
          "Checkpoint contains conflicting action sessionIds '" & clueSessionId & "' and '" & aSid & "'."
        )
      clueSessionId = aSid

  if agent.storage != nil:
    for _, art in restoredState.artifacts.pairs:
      if art.kind == "storage_artifact" and agent.storage.hasArtifact(art.artifactId):
        let metaOpt = agent.storage.getArtifactMeta(art.artifactId)
        if metaOpt.isSome:
          let mSid = metaOpt.get().sessionId.strip()
          if mSid.len > 0:
            if cpSessionId.len > 0 and mSid != cpSessionId:
              raiseCheckpointError(
                ckSessionMismatch,
                "Checkpoint storage artifact '" & art.artifactId & "' belongs to session '" &
                mSid & "', incompatible with checkpoint sessionId '" & cpSessionId & "'."
              )
            if clueSessionId.len > 0 and clueSessionId != mSid:
              raiseCheckpointError(
                ckSessionMismatch,
                "Checkpoint storage artifact '" & art.artifactId & "' sessionId '" &
                mSid & "' conflicts with '" & clueSessionId & "'."
              )
            clueSessionId = mSid

  let storageFixedSid = if agent.storage != nil: agent.storage.fixedSessionId() else: ""
  let storageHasState = agent.storage != nil and agent.storage.hasStoredState()
  let sessHasState = agent.session != nil and agent.session.hasSessionState()
  let sessPinned = agent.session != nil and agent.session.hasPinnedSessionId()
  let sessSid = if agent.session != nil: agent.session.sessionId.strip() else: ""
  let journalHasState = agent.journal != nil and agent.journal.hasJournalState()
  let journalPinned = agent.journal != nil and agent.journal.hasPinnedSessionId()
  let journalSid =
    if agent.journal != nil and agent.journal.sessionId != "default":
      agent.journal.sessionId.strip()
    else:
      ""

  if storageFixedSid.len > 0:
    if sessSid.len > 0 and (sessPinned or sessHasState) and sessSid != storageFixedSid:
      raiseCheckpointError(
        ckSessionMismatch,
        "Destination session '" & sessSid &
        "' conflicts with durable storage session '" & storageFixedSid & "'."
      )
    if journalSid.len > 0 and (journalPinned or journalHasState) and journalSid != storageFixedSid:
      raiseCheckpointError(
        ckSessionMismatch,
        "Destination journal '" & journalSid &
        "' conflicts with durable storage session '" & storageFixedSid & "'."
      )

  if sessSid.len > 0 and journalSid.len > 0 and sessSid != journalSid:
    if (sessPinned or sessHasState) and (journalPinned or journalHasState):
      raiseCheckpointError(
        ckSessionMismatch,
        "Destination session '" & sessSid & "' and journal '" & journalSid &
        "' have conflicting session identities."
      )

  let destHasState = journalHasState or sessHasState or storageHasState
  let destIdentityFixed = destHasState or storageFixedSid.len > 0 or sessPinned or journalPinned
  let destEffectiveSid =
    if storageFixedSid.len > 0: storageFixedSid
    elif sessPinned or sessHasState: sessSid
    elif journalPinned or journalHasState: journalSid
    elif sessSid.len > 0: sessSid
    else: journalSid

  # Historical v1 checkpoint without top-level `sessionId`:
  # Allowed ONLY onto an unused destination (`destHasState == false`), and never allowed
  # to mix into or overwrite any already-used destination whose session identity may differ.
  if cpSessionId.len == 0:
    if clueSessionId.len > 0 and destIdentityFixed and destEffectiveSid.len > 0 and
       clueSessionId != destEffectiveSid:
      raiseCheckpointError(
        ckSessionMismatch,
        "Historical checkpoint indirect session clue '" & clueSessionId &
        "' conflicts with destination session '" & destEffectiveSid & "'."
      )
    if destHasState:
      raiseCheckpointError(
        ckSessionMismatch,
        "Cannot import historical checkpoint without 'sessionId' into already-used session '" &
        destEffectiveSid & "'."
      )
    if clueSessionId.len > 0 and not destIdentityFixed:
      return clueSessionId
    return destEffectiveSid

  # Checkpoint with explicit `sessionId`:
  if destIdentityFixed and destEffectiveSid.len > 0 and destEffectiveSid != cpSessionId:
    raiseCheckpointError(
      ckSessionMismatch,
      "Checkpoint session '" & cpSessionId &
      "' is incompatible with destination session '" & destEffectiveSid & "'."
    )

  if destHasState:
    if agent.journal != nil:
      for ev in agent.journal.events:
        let evSid = ev.sessionId.strip()
        if evSid.len > 0 and evSid != cpSessionId:
          raiseCheckpointError(
            ckSessionMismatch,
            "Destination journal contains event '" & ev.eventId & "' from session '" &
            evSid & "', incompatible with checkpoint session '" & cpSessionId & "'."
          )
      for _, existing in agent.journal.actions.pairs:
        let exSid = existing.sessionId.strip()
        if exSid.len > 0 and exSid != cpSessionId:
          raiseCheckpointError(
            ckSessionMismatch,
            "Destination journal contains action '" & existing.actionId & "' from session '" &
            exSid & "', incompatible with checkpoint session '" & cpSessionId & "'."
          )

      var importedActionIds = initTable[string, bool]()
      for act in importedActions:
        importedActionIds[act.actionId] = true
        if agent.journal.actions.hasKey(act.actionId):
          var boundAct = act
          boundAct.sessionId = cpSessionId
          let existing = agent.journal.actions[act.actionId]
          if not sameActionRecord(existing, boundAct):
            raiseCheckpointError(
              ckInconsistentState,
              "Checkpoint action '" & act.actionId &
              "' conflicts with existing ActionRecord in session '" & cpSessionId & "'."
            )

      for localActId, _ in agent.journal.actions.pairs:
        if not importedActionIds.hasKey(localActId):
          raiseCheckpointError(
            ckInconsistentState,
            "Checkpoint for session '" & cpSessionId &
            "' is older than local journal state (missing local action '" & localActId & "')."
          )

    if agent.session != nil and agent.session.workingMemory.structuredFacts.hasKey("task_state_json"):
      let rawLocalTask = agent.session.workingMemory.structuredFacts["task_state_json"]
      if rawLocalTask.strip().len > 0:
        var localTaskJson: JsonNode = nil
        try:
          localTaskJson = parseJson(rawLocalTask)
        except CatchableError:
          localTaskJson = nil
        if localTaskJson != nil and localTaskJson.kind == JObject:
          let localTaskId = localTaskJson{"taskId"}.getStr("").strip()
          if localTaskId.len > 0 and localTaskId != restoredState.taskId:
            raiseCheckpointError(
              ckInconsistentState,
              "Destination session '" & cpSessionId & "' already holds state for task '" &
              localTaskId & "' (cannot overwrite with checkpoint task '" & restoredState.taskId & "')."
            )
          if localTaskJson.hasKey("budget") and localTaskJson["budget"].kind == JObject:
            let lb = localTaskJson["budget"]
            let localStepsUsed = lb{"stepsUsed"}.getInt(0)
            let localToolCallsUsed = lb{"toolCallsUsed"}.getInt(0)
            let localInfAttempts = lb{"inferenceAttempts"}.getInt(0)
            let localInfUsed = lb{"inferencesUsed"}.getInt(0)
            let localTotalTok =
              if lb.hasKey("tokensUsed") and lb["tokensUsed"].kind == JObject:
                lb["tokensUsed"]{"totalTokens"}.getInt(0)
              else:
                0
            if localStepsUsed > restoredState.budget.stepsUsed or
               localToolCallsUsed > restoredState.budget.toolCallsUsed or
               localInfAttempts > restoredState.budget.inferenceAttempts or
               localInfUsed > restoredState.budget.inferencesUsed or
               localTotalTok > restoredState.budget.tokensUsed.totalTokens:
              raiseCheckpointError(
                ckInconsistentState,
                "Checkpoint for task '" & restoredState.taskId &
                "' is older than local state in session '" & cpSessionId & "'."
              )
          if localTaskJson.hasKey("stepAttempts") and localTaskJson["stepAttempts"].kind == JArray and
             localTaskJson["stepAttempts"].len > restoredState.stepAttempts.len:
            raiseCheckpointError(
              ckInconsistentState,
              "Checkpoint for task '" & restoredState.taskId &
              "' has fewer stepAttempts than local state in session '" & cpSessionId & "'."
            )
          if localTaskJson.hasKey("recordedErrors") and localTaskJson["recordedErrors"].kind == JArray and
             localTaskJson["recordedErrors"].len > restoredState.recordedErrors.len:
            raiseCheckpointError(
              ckInconsistentState,
              "Checkpoint for task '" & restoredState.taskId &
              "' has fewer recordedErrors than local state in session '" & cpSessionId & "'."
            )
          let localStatus = localTaskJson{"status"}.getStr("")
          if localStatus in ["tosCompleted", "tosFailed"] and
             restoredState.status notin {tosCompleted, tosFailed}:
            raiseCheckpointError(
              ckInconsistentState,
              "Checkpoint for task '" & restoredState.taskId &
              "' is older than already-terminated local state ('" & localStatus &
              "') in session '" & cpSessionId & "'."
            )

  return cpSessionId

proc importTaskCheckpoint*(
  agent: Agent,
  checkpointPath: string,
  procedures: ProcedureRegistry,
  resumeBaseDir: string
): tuple[procedure: Procedure, state: TaskState] =
  ## Validates and imports a checkpoint file into `agent` BEFORE executing any tool.
  ## Raises `CheckpointCompatibilityError` on unsupported version, malformed payload,
  ## missing procedure/version, missing registered tool, session incompatibility,
  ## conflicting/stale action state, or inaccessible artifact.
  var rawJson: JsonNode
  try:
    rawJson = parseFile(checkpointPath)
  except CatchableError as e:
    raiseCheckpointError(
      ckMalformedPackage,
      "Failed to read or parse checkpoint JSON '" & checkpointPath & "': " & e.msg
    )

  let (procDef, restoredState, importedActions) = validateAndLoadCheckpoint(
    node = rawJson,
    procedures = procedures,
    tools = (if agent != nil: agent.tools else: nil),
    resumeBaseDir = resumeBaseDir,
    storage = (if agent != nil: agent.storage else: nil)
  )

  let targetSessionId = validateCheckpointSessionCompatibility(
    agent = agent,
    rawJson = rawJson,
    restoredState = restoredState,
    importedActions = importedActions
  )

  if agent != nil:
    if targetSessionId.len > 0:
      if agent.session != nil:
        agent.session.bindImportedSessionId(targetSessionId)
      if agent.journal != nil:
        agent.journal.bindImportedSessionId(targetSessionId)

    if agent.journal != nil:
      let effectiveSid =
        if targetSessionId.len > 0: targetSessionId
        else: agent.journal.sessionId
      for act in importedActions:
        var boundAct = act
        boundAct.sessionId = effectiveSid
        agent.journal.restoreImportedAction(boundAct)

      discard agent.journal.emitEvent(
        kind = jekCheckpointImported,
        message = "Imported task checkpoint '" & restoredState.taskId & "' from " & checkpointPath,
        attributes = %*{
          "taskId": restoredState.taskId,
          "procedureId": procDef.id,
          "verifiedSteps": restoredState.verifiedSteps,
          "importedActionsCount": importedActions.len
        }
      )

  syncTaskStateToSession(agent, restoredState)
  return (procDef, restoredState)

proc resumeFromCheckpoint*(
  agent: Agent,
  checkpointPath: string,
  procedures: ProcedureRegistry,
  resumeBaseDir: string,
  policy: TaskPolicy = nil,
  fallbackPolicy: TaskPolicy = nil,
  stopAfterStep: string = "",
  options: TaskExecutionOptions = TaskExecutionOptions()
): Future[TaskRunResult] {.async.} =
  ## Imports and validates `checkpointPath` against `procedures`, `agent.tools`,
  ## and `resumeBaseDir` BEFORE executing any tool, then resumes the task to completion.
  let (procDef, restoredState) = importTaskCheckpoint(
    agent = agent,
    checkpointPath = checkpointPath,
    procedures = procedures,
    resumeBaseDir = resumeBaseDir
  )
  let resumePolicy: TaskPolicy =
    if policy != nil: policy
    else: newDeterministicPolicy(id = restoredState.policyId)

  return await agent.runTask(
    procedure = procDef,
    policy = resumePolicy,
    state = restoredState,
    fallbackPolicy = fallbackPolicy,
    stopAfterStep = stopAfterStep,
    options = options
  )
