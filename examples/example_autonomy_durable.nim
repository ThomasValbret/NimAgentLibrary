## Durable goal with FileStorageBackend — start, interrupt, resume in a new process view.
import std/[os, options, strutils]
import nimagent

proc onceProcedure(root: string): Procedure =
  newProcedure("durable-once", "Write receipt once", @[
    newProcedureStep("write", "Persist receipt", referencedTools = @["writeReceipt"],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("write"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "writeReceipt", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "written":
          passOutcome("receipt present", proofRef = root / "receipt.txt")
        else: failCheckOutcome("missing receipt"))
  ], globalVerify = proc(v: TaskStateView): StepCheckOutcome =
    if v.isStepVerified("write"):
      passOutcome("goal met", businessPassed = some(true))
    else: failCheckOutcome("incomplete"))

proc makeAgent(root: string, storage: StorageBackend): Agent =
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = root
  let tool = Tool(
    name: "writeReceipt",
    description: "Write a durable receipt once",
    schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard,
    permissions: {tpSafe},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let path = root / "receipt.txt"
      let countPath = root / "count.txt"
      let n = if fileExists(countPath): parseInt(readFile(countPath)) else: 0
      writeFile(countPath, $(n + 1))
      writeFile(path, "ok")
      return "written"
  )
  newAgent(offline = true, tools = [tool], storage = storage, config = cfg)

proc main() =
  let root = getTempDir() / ("nimagent_a1_durable_" & $getCurrentProcessId())
  createDir(root)
  defer: removeDir(root)
  let procEd = onceProcedure(root)

  let store1 = newFileStorageBackend(root / "store", "durable-demo", syncPolicy = sspFsync)
  let agent1 = makeAgent(root, store1)
  var start = defaultGoalStartOptions()
  start.procedure = procEd
  start.successCriteria = "receipt exists"
  let goal = agent1.startGoal("Persist a single receipt", start)
  echo "started goal=", goal.id
  let mid = waitFor agent1.advanceGoal(goal.id,
    GoalAdvanceOptions(procedure: procEd, stopAfterStep: "write"))
  echo "after first advance attainment=", mid.attainment, " phase=", mid.goal.phase
  doAssert readFile(root / "count.txt") == "1"
  store1.close()

  let store2 = newFileStorageBackend(root / "store", "durable-demo", syncPolicy = sspFsync)
  defer: store2.close()
  let agent2 = makeAgent(root, store2)
  let restored = agent2.getGoal(goal.id)
  doAssert restored.isSome
  doAssert restored.get.requested == "Persist a single receipt"
  let done = waitFor agent2.advanceGoal(goal.id, GoalAdvanceOptions(procedure: procEd))
  echo "after resume attainment=", done.attainment, " phase=", done.goal.phase
  doAssert readFile(root / "count.txt") == "1", "confirmed effect must not replay"
  doAssert done.goal.requested == "Persist a single receipt"

when isMainModule:
  main()
