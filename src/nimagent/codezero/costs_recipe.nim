## Code Zero ↔ Chiasme recipe-costs bridge
## =======================================
## Attaches a `CostsEmitter` to the OpenAI-compatible provider, binds `step_id`
## from each policy decision, and at recipe end posts one batch per `run_id`
## (Markdown report + attempt usage/prompt/response). Interrupted runs send
## recorded attempts with status=incomplete. Layout is owned by Chiasme.

import std/[os, strutils]
import ../providers/base
import ../providers/openai_compatible
import ../runtime/chiasme_costs
import ../core/procedure
import ../core/task_runtime
import ./types

export chiasme_costs

proc attachCodeZeroCostsEmitter*(
  provider: LLMProvider,
  cfg: CodeZeroTaskConfig,
  runId: string,
  scenario: string = "",
  transport: CostsTransport = nil
): CostsEmitter =
  ## Creates a disk-backed emitter under the mandate runDir and binds it to an
  ## OpenAI-compatible provider when applicable.
  if provider == nil or runId.strip().len == 0:
    return nil
  if not (provider of OpenAIProvider):
    return nil
  let oai = OpenAIProvider(provider)
  let queueDir = defaultCostsQueueDir(cfg.mandate.runDir)
  let emitter = newCostsEmitter(
    runId = runId,
    queueDir = queueDir,
    project = DefaultCostsProject,
    runnerId = DefaultRunnerId,
    scenario = scenario,
    transport = transport
  )
  oai.costs = emitter
  return emitter

proc costsEmitterFromProvider*(provider: LLMProvider): CostsEmitter =
  if provider != nil and provider of OpenAIProvider:
    return OpenAIProvider(provider).costs
  return nil

proc costsAfterPolicyDecision*(emitter: CostsEmitter): proc(decision: PolicyDecision) {.closure.} =
  ## Hook for `TaskExecutionOptions.afterPolicyDecision` — binds step_id/role before generate.
  result = proc(decision: PolicyDecision) =
    if emitter == nil:
      return
    bindCostsStep(
      emitter,
      stepId = decision.stepName,
      role = roleForStepId(decision.stepName),
      customId = decision.policyId & ":" & decision.stepName
    )

proc recipeIncomplete*(status: TaskOutcomeStatus): bool =
  status != tosCompleted

proc finalizeCodeZeroCosts*(
  emitter: CostsEmitter,
  cfg: CodeZeroTaskConfig,
  taskResult: TaskRunResult,
  checkpointPath: string = "",
  businessVerdict: string = "",
  sendNow: bool = true
): CostsRecipeBatch =
  if emitter == nil:
    return CostsRecipeBatch()
  var verified: seq[string] = @[]
  if taskResult.state != nil:
    verified = taskResult.state.verifiedSteps
  let incomplete = recipeIncomplete(taskResult.status)
  let md = buildScrubbedRecipeMarkdown(
    runId = emitter.runId,
    status = $taskResult.status,
    businessStatus = $taskResult.businessStatus,
    businessVerdict = businessVerdict,
    verifiedSteps = verified,
    attempts = emitter.attempts,
    incomplete = incomplete,
    extraNotes =
      "checkpoint=" & checkpointPath &
      " runDir=" & cfg.mandate.runDir
  )
  result = finalizeRecipeBatch(
    emitter,
    reportMarkdown = md,
    incomplete = incomplete,
    sendNow = sendNow
  )
