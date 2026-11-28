## Delivery reporting for the example programming agent.
import nimagent/providers/base
import nimagent/runtime/provider_usage
import nimagent/core/[procedure, task_runtime]
import ./types
export provider_usage

proc attachCodeZeroUsageCostsEmitter*(
  provider: LLMProvider,
  cfg: CodeZeroTaskConfig,
  runId: string,
  scenario: string = "",
  transport: UsageCostTransport = nil,
  endpoint: string = "",
  queueDir: string = "",
  project: string = "",
  qaProjection = qpExcludeSources
): UsageCostEmitter =
  attachUsageCostsEmitter(provider, runId, scenario, transport, endpoint, queueDir, project,
    qaProjection, runDir = cfg.mandate.runDir)

proc usageCostsAfterPolicyDecision*(
  emitter: UsageCostEmitter
): proc(decision: PolicyDecision) {.closure.} =
  ## Hook for `TaskExecutionOptions.afterPolicyDecision` — binds `step_id`/`role` before generate.
  result = proc(decision: PolicyDecision) =
    if emitter == nil:
      return
    bindUsageCostsStep(
      emitter,
      stepId = decision.stepName,
      role = roleForStepId(decision.stepName),
      customId = decision.policyId & ":" & decision.stepName
    )

proc recipeIncomplete*(status: TaskOutcomeStatus): bool =
  status != tosCompleted

proc finalizeCodeZeroUsageCosts*(
  emitter: UsageCostEmitter,
  cfg: CodeZeroTaskConfig,
  taskResult: TaskRunResult,
  checkpointPath: string = "",
  businessVerdict: string = "",
  sendNow: bool = true
): UsageCostBatch =
  if emitter == nil:
    return UsageCostBatch()
  var verified: seq[string] = @[]
  if taskResult.state != nil:
    verified = taskResult.state.verifiedSteps
  let incomplete = recipeIncomplete(taskResult.status)
  let md = buildScrubbedUsageCostReportMarkdown(
    runId = emitter.runId,
    status = $taskResult.status,
    businessStatus = $taskResult.businessStatus,
    businessVerdict = businessVerdict,
    verifiedSteps = verified,
    attempts = emitter.attempts,
    incomplete = incomplete,
    qaProjection = emitter.qaProjection,
    extraNotes =
      "checkpoint=" & checkpointPath &
      " runDir=" & cfg.mandate.runDir
  )
  result = finalizeUsageCostBatch(
    emitter,
    reportMarkdown = md,
    incomplete = incomplete,
    sendNow = sendNow
  )
