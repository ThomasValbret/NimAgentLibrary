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
    if v.isStepVerified("write") and fileExists(root / "receipt.txt") and
        readFile(root / "receipt.txt") == "ok":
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

proc start(root: string) =
  createDir(root)
  let store = newFileStorageBackend(root / "store", "durable-demo", syncPolicy = sspFsync)
  defer: store.close()
  let agent = makeAgent(root, store)
  doAssert agent.listGoals.len == 0, "Use resume for an existing objective"
  let goal = agent.startGoal("Persist a single receipt")
  let progress = agent.advanceGoalSync(goal.id,
    GoalAdvanceOptions(procedure: onceProcedure(root), stopAfterStep: "write"))
  doAssert progress.attainment == gaSuspended
  doAssert readFile(root / "count.txt") == "1"
  echo goal.id, " ", progress.attainment

proc resume(root: string) =
  let store = newFileStorageBackend(root / "store", "durable-demo", syncPolicy = sspFsync)
  defer: store.close()
  let agent = makeAgent(root, store)
  let goals = agent.listGoals()
  doAssert goals.len == 1
  let progress = agent.advanceGoalSync(goals[0].id, GoalAdvanceOptions(procedure: onceProcedure(root)))
  doAssert progress.attainment == gaVerifiedSuccess
  doAssert readFile(root / "count.txt") == "1"
  echo goals[0].id, " ", progress.attainment

when isMainModule:
  if paramCount() == 0:
    let root = getTempDir() / ("nimagent_a1_demo_" & $getCurrentProcessId())
    if dirExists(root): quit("Temporary directory already exists", 1)
    createDir(root)
    try:
      start(root)
      resume(root)
    finally: removeDir(root)
  elif paramCount() == 2 and paramStr(1) == "start": start(paramStr(2))
  elif paramCount() == 2 and paramStr(1) == "resume": resume(paramStr(2))
  else: quit("Usage: example_autonomy_durable [start|resume DIRECTORY]", 1)
