## Code Zero <-> Runtime Usage-Costs Telemetry Bridge
## ==================================================
## Attaches a `UsageCostEmitter` to the OpenAI-compatible provider, binds `step_id`
## from each policy decision, and at recipe end persists/posts one `run_batch` per
## `run_id` (Markdown report + attempt usage/prompt/response). Interrupted runs
## record attempts with `status=incomplete`.

import std/[os, strutils]
import ../core/features
import ../providers/base
import ../providers/openai_compatible
import ../runtime/usage_costs
import ../core/procedure
import ../core/task_runtime
import ./types

export usage_costs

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
  ## Creates a disk-backed usage-cost emitter under the mandate `runDir` (or custom
  ## `queueDir`) and binds it to an OpenAI-compatible provider when applicable.
  ## Returns nil without creating a queue when the compile-time profile disables telemetry.
  when not NimAgentWithUsageCosts:
    return nil
  else:
    if provider == nil or runId.strip().len == 0:
      return nil
    if not (provider of OpenAIProvider):
      return nil
    let oai = OpenAIProvider(provider)
    let effQueueDir =
      if queueDir.strip().len > 0: queueDir.strip()
      else: defaultUsageCostsQueueDir(cfg.mandate.runDir)
    let effProject =
      if project.strip().len > 0: project.strip()
      else: DefaultUsageCostsProject
    let emitter = newUsageCostEmitter(
      runId = runId,
      queueDir = effQueueDir,
      project = effProject,
      runnerId = DefaultUsageCostsRunnerId,
      scenario = scenario,
      endpoint = endpoint,
      qaProjection = qaProjection,
      transport = transport
    )
    oai.usageCosts = emitter
    return emitter

proc usageCostsEmitterFromProvider*(provider: LLMProvider): UsageCostEmitter =
  when NimAgentWithUsageCosts:
    if provider != nil and provider of OpenAIProvider:
      return OpenAIProvider(provider).usageCosts
  return nil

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
