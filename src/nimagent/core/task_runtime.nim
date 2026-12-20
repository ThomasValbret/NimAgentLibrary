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
import ../validation/strict_json
import ../normalization/normalizer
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


include ./private/task_llm_decision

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

include ./private/task_inference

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

      for original in indetList:
        var act = original
        if act.effectContractId.len > 0:
          discard agent.probePendingEffect(act.actionId, sessionOwner)
          act = agent.journal.actions[act.actionId]
          if not act.effectConfirmed:
            unresolvedIndet.add(act)
            continue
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
      let infMut = InferenceLoopMut(fallbackTriggered: fallbackTriggered, activePolicy: activePolicy)
      let earlyInf = await handleRequestInference(
        agent, procedure, activeState, decision, runId, runStartMs,
        infMut, options, providerResolver, effectiveFallback)
      fallbackTriggered = infMut.fallbackTriggered
      activePolicy = infMut.activePolicy
      if earlyInf.isSome:
        return earlyInf.get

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


include ./private/task_checkpoints
