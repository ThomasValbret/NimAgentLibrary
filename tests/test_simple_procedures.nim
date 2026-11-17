## Focused public-API recipe: existing procedure, policies, checkpoints and journal.
import std/[os, osproc, strutils, unittest]
import nimagent
import ../examples/example_procedure_resume

type
  DiagnosisProvider = ref object of LLMProvider
    calls: int
  DiagnosisThenDeterministic = ref object of TaskPolicy
    model: LLMProcedurePolicy
    deterministic: DeterministicPolicy

method generate(p: DiagnosisProvider, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  return assistantMsg("", @[ToolCall(id: "diagnose-fixture", name: "diagnose", arguments: "{}")],
    TokenUsage(promptTokens: 11, completionTokens: 3, totalTokens: 14, isReported: true))

method decide(p: DiagnosisThenDeterministic, procedure: Procedure, view: TaskStateView): PolicyDecision =
  if not view.isStepVerified("diagnose") and view.latestUnverifiedAttempt("diagnose").isNone:
    p.model.decide(procedure, view)
  else:
    p.deterministic.decide(procedure, view)

proc fixtureTool(name, output: string): Tool =
  Tool(name: name, description: "deterministic observation fixture", schema: %*{
    "type": "object", "properties": {"suspected": {"type": "string"}}},
    securityLevel: secStandard, permissions: {tpSafe, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} = return output)

proc diagnosticAgent(observed = "backend", provider: LLMProvider = nil): Agent =
  newAgent(offline = provider == nil, provider = provider,
    config = AgentConfig(enableTracing: false), tools = [
      fixtureTool("diagnose", "cache"), fixtureTool("verifyDiagnosis", observed),
      fixtureTool("checkBackend", "confirmed")])

proc tempRoot(tag: string): string =
  result = getTempDir() / ("nimagent_f3_" & tag & "_" & $getCurrentProcessId())
  createDir(result)

proc effectProcedure(reconcileReceipt: bool, root: string): Procedure =
  var reconcile: proc(v: TaskStateView, a: ActionRecord): Option[StepCheckOutcome] {.closure.} = nil
  if reconcileReceipt:
    reconcile = proc(v: TaskStateView, a: ActionRecord): Option[StepCheckOutcome] =
      if fileExists(root / "effect.receipt") and readFile(root / "effect.receipt") == "committed-v1":
        some(passOutcome("durable receipt confirms effect", criterion = "receipt_matches",
          proofRef = "effect.receipt", proofVersion = "committed-v1"))
      else: none(StepCheckOutcome)
  newProcedure("receipt-procedure", "Confirm one effect before completion", @[
    newProcedureStep("effect", "Commit once", referencedTools = @["commitEffect"],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("effect"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "commitEffect", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "committed": passOutcome("effect confirmed")
        else: failCheckOutcome("effect not confirmed"),
      reconcile = reconcile)])

proc effectAgent(root: string, crash: bool, storage: StorageBackend): Agent =
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = root
  let tool = Tool(name: "commitEffect", description: "fixture: append one durable effect",
    schema: %*{"type": "object", "properties": {}}, securityLevel: secStandard,
    permissions: {tpSafe}, action: proc(args: JsonNode): Future[string] {.async.} =
      let count = if fileExists(root / "effect.count"): parseInt(readFile(root / "effect.count")) else: 0
      writeFile(root / "effect.count", $(count + 1))
      writeFile(root / "effect.receipt", "committed-v1")
      if crash:
        proc c_exit(code: cint) {.importc: "_exit", header: "<unistd.h>", noreturn.}
        c_exit(41)
      return "committed")
  newAgent(offline = true, tools = [tool], storage = storage, config = cfg)

# A real child process exits after its effect, before dispatch records completion.
if paramCount() == 2 and paramStr(1) == "--crash-dir":
  let root = paramStr(2)
  let storage = newFileStorageBackend(root / "store", "F3-indeterminate", syncPolicy = sspFsync)
  discard waitFor effectAgent(root, true, storage).runProcedure(effectProcedure(false, root))
  quit(42)

suite "Simple revisable procedures through the public facade":
  test "simple path uses two observations without a model or an imposed planning step":
    resetProviderInstantiationCount()
    let agent = diagnosticAgent("cache")
    let result = waitFor agent.runProcedure(newDiagnosticProcedure())
    check result.status == tosCompleted
    check result.businessStatus == bcsPassed
    check result.state.verifiedSteps == @["diagnose", "verify"]
    check result.state.budget.toolCallsUsed == 2
    check result.state.budget.inferenceAttempts == 0
    check providerInstantiationCount() == 0

  test "contradiction changes the next admissible action before accepting the diagnosis":
    let result = waitFor diagnosticAgent().runProcedure(newDiagnosticProcedure())
    check result.status == tosCompleted
    check result.businessStatus == bcsPassed
    check result.state.toView().getObservationBool("contradiction")
    check result.state.verifiedSteps == @["diagnose", "verify", "check_backend"]
    check result.state.budget.toolCallsUsed == 3

  test "only the uncertain diagnosis requests a model; deterministic verification retains the budget":
    let provider = DiagnosisProvider(options: defaultGenerationOptions())
    let agent = diagnosticAgent(provider = provider)
    let procedure = newDiagnosticProcedure()
    let state = newTaskState(procedure, budget = initTaskBudget(maxSteps = 12,
      maxToolCalls = 3, maxInferences = 1, maxTotalTokens = 20))
    let policy = DiagnosisThenDeterministic(id: "diagnosis-only-model", source: dsDeterministic,
      model: newLLMProcedurePolicy(), deterministic: newDeterministicPolicy())
    let result = waitFor agent.runTask(procedure, policy = policy, state = state)
    check result.status == tosCompleted
    check provider.calls == 1
    check result.state.budget.inferenceAttempts == 1
    check result.state.budget.tokensUsed.totalTokens == 14
    check result.state.budget.toolCallsUsed == 3
    check result.state.verifiedSteps == @["diagnose", "verify", "check_backend"]

  test "confirmed effect is not repeated after controlled stop and portable checkpoint resume":
    let root = tempRoot("confirmed")
    defer: removeDir(root)
    let firstStore = newFileStorageBackend(root / "store", "F3-confirmed", syncPolicy = sspFsync)
    let firstAgent = effectAgent(root, false, firstStore)
    let procedure = effectProcedure(false, root)
    let result = waitFor firstAgent.runProcedure(procedure, stopAfterStep = "effect")
    check result.status == tosSuspended
    check result.state.verifiedSteps == @["effect"]
    firstAgent.exportTaskCheckpoint(result.state, root / "checkpoint.json")
    firstStore.close()
    let secondStore = newFileStorageBackend(root / "store", "F3-confirmed", syncPolicy = sspFsync)
    defer: secondStore.close()
    let secondAgent = effectAgent(root, false, secondStore)
    let resumed = waitFor secondAgent.resumeFromCheckpoint(root / "checkpoint.json",
      newProcedureRegistry([procedure]), root)
    check resumed.status == tosCompleted
    check resumed.state.budget.toolCallsUsed == result.state.budget.toolCallsUsed
    check readFile(root / "effect.count") == "1"

  test "crashed effect remains indeterminate until a passive receipt reconciliation confirms it":
    let root = tempRoot("indeterminate")
    defer: removeDir(root)
    let (_, code) = execCmdEx(quoteShell(getAppFilename()) & " --crash-dir " & quoteShell(root))
    check code == 41
    let storage = newFileStorageBackend(root / "store", "F3-indeterminate", syncPolicy = sspFsync)
    defer: storage.close()
    let agent = effectAgent(root, false, storage)
    let unresolved = waitFor agent.runProcedure(effectProcedure(false, root))
    check unresolved.status == tosNeedsReconciliation
    check unresolved.pendingReconciliationActions.len == 1
    check unresolved.state.verifiedSteps.len == 0
    check readFile(root / "effect.count") == "1"
    let stillUnresolved = waitFor agent.runProcedure(effectProcedure(false, root))
    check stillUnresolved.status == tosNeedsReconciliation
    check readFile(root / "effect.count") == "1"
    let reconciled = waitFor agent.runProcedure(effectProcedure(true, root))
    check reconciled.status == tosCompleted
    check reconciled.state.verifiedSteps == @["effect"]
    check agent.journal.indeterminateActions().len == 0
    check readFile(root / "effect.count") == "1"
