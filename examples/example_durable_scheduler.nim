## Durable scheduler demo: start → interrupt → resume → deadline.
## Offline only; no paid model calls.
import std/[os, options, strutils]
import nimagent
import nimagent/scheduler

proc onceProcedure(root: string): Procedure =
  newProcedure("sched-demo", "Write receipt once", @[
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
  let store = newFileStorageBackend(root / "store", "sched-demo", syncPolicy = sspFsync)
  defer: store.close()
  let agent = makeAgent(root, store)
  let goal = agent.startGoal("Persist a single receipt via scheduler")
  var defOpts = defaultScheduleDefineOptions()
  defOpts.intervalMs = 1_000
  defOpts.nextDueAtMs = 1
  defOpts.maxAdvances = 2
  defOpts.costPerExecution = 1
  defOpts.costCeiling = 10
  let entry = agent.defineSchedule(goal.id, defOpts)
  # Interrupt: suspend before the first wake.
  var board = loadScheduleBoard(agent.session)
  board.entries[entry.id].state = seSuspended
  board.entries[entry.id].resumeCondition = "host_resume"
  saveScheduleBoard(agent.session, board)
  echo entry.id, " suspended"

proc resume(root: string) =
  let store = newFileStorageBackend(root / "store", "sched-demo", syncPolicy = sspFsync)
  defer: store.close()
  let agent = makeAgent(root, store)
  let entries = agent.listSchedules()
  doAssert entries.len == 1
  discard agent.resumeSchedule(entries[0].id, nextDueAtMs = 1)
  var runOpts = defaultRunConfig()
  runOpts.advance = ScheduleAdvanceBundle(procedure: onceProcedure(root))
  let pass = agent.runScheduledSync(runOpts)
  doAssert pass.steps.len == 1
  doAssert pass.steps[0].outcome in {ssoAdvanced, ssoDone}
  doAssert readFile(root / "count.txt") == "1"
  echo entries[0].id, " ", pass.steps[0].outcome

proc deadline(root: string) =
  let store = newFileStorageBackend(root / "store", "sched-demo", syncPolicy = sspFsync)
  defer: store.close()
  let agent = makeAgent(root, store)
  let goal = agent.startGoal("Past deadline mission")
  var defOpts = defaultScheduleDefineOptions()
  defOpts.nextDueAtMs = 1
  defOpts.deadlineMs = 1
  defOpts.costPerExecution = 1
  defOpts.costCeiling = 10
  let entry = agent.defineSchedule(goal.id, defOpts)
  let pass = agent.runScheduledSync(defaultRunConfig())
  doAssert pass.steps.len == 1
  doAssert pass.steps[0].message == "deadline_exceeded"
  doAssert agent.getSchedule(entry.id).get.state == seDone
  echo entry.id, " deadline_exceeded"

when isMainModule:
  if paramCount() == 0:
    let root = getTempDir() / ("nimagent_l5_demo_" & $getCurrentProcessId())
    if dirExists(root): quit("Temporary directory already exists", 1)
    createDir(root)
    try:
      start(root)
      resume(root)
      deadline(root)
    finally: removeDir(root)
  elif paramCount() == 2 and paramStr(1) == "start": start(paramStr(2))
  elif paramCount() == 2 and paramStr(1) == "resume": resume(paramStr(2))
  elif paramCount() == 2 and paramStr(1) == "deadline": deadline(paramStr(2))
  else: quit("Usage: example_durable_scheduler [start|resume|deadline DIRECTORY]", 1)
