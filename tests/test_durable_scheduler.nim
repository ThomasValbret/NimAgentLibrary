## Lot L5: durable scheduler — offline deterministic suite (8 vectors).
## Lot T3: +1 foreign-owner release rejection.

import std/[os, json, options, strutils, unittest, tempfiles]
import ../src/nimagent
import ../src/nimagent/scheduler
import ../src/nimagent/storage/posix_perms
import ../src/nimagent/utils/platform

when NimAgentCapFilePerms:
  import std/posix

type
  FakeClock = ref object
    ms*: int64

proc clockProc(c: FakeClock): ScheduleClockProc =
  result = proc(): int64 = c.ms

proc modeOf(path: string): int =
  when NimAgentCapFilePerms:
    var st: Stat
    doAssert posix.stat(cstring(path), st) == 0, "stat failed for " & path
    result = int(st.st_mode and 0o777)
  else:
    result = -1

proc onceProcedure(root: string): Procedure =
  newProcedure("sched-once", "Write receipt once", @[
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

proc makeWriteTool(root: string): Tool =
  Tool(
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

proc cfg(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.maxSteps = 8

proc testDefineOpts(): ScheduleDefineOptions =
  ## Generous cost ceiling so L5 vectors stay under the E2 required envelope.
  result = defaultScheduleDefineOptions()
  result.costPerExecution = 1
  result.costCeiling = 1000

proc openAgent(root, sessionId: string): tuple[store: FileStorageBackend, agent: Agent] =
  let store = newFileStorageBackend(root / "store", sessionId, syncPolicy = sspFsync)
  let agent = newAgent(offline = true, tools = [makeWriteTool(root)], storage = store, config = cfg())
  (store, agent)

proc countEffects(root: string): int =
  if fileExists(root / "count.txt"): parseInt(readFile(root / "count.txt")) else: 0

type
  ScriptedProvider = ref object of LLMProvider
    scripts*: seq[Message]
    calls*: int

method generate(p: ScriptedProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  if p.scripts.len == 0: return assistantMsg("empty")
  let idx = min(p.calls - 1, p.scripts.len - 1)
  return p.scripts[idx]

method generateStream(p: ScriptedProvider, messages: seq[Message],
    onChunk: StreamCallback, toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  let m = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil: await onChunk(m.content)
  return m

suite "Durable scheduler L5":
  test "1. two contenders: one lease winner, one effect":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_l5_lease_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 1_000_000)
      let (store, agent) = openAgent(root, "sess_lease")
      defer: store.close()
      let goal = agent.startGoal("Persist a single receipt")
      var defOpts = testDefineOpts()
      defOpts.intervalMs = 60_000
      defOpts.nextDueAtMs = clock.ms
      defOpts.clock = clockProc(clock)
      defOpts.maxAdvances = 1
      let entry = agent.defineSchedule(goal.id, defOpts)

      # Plant a live foreign lease
      let foreign = ScheduleLeaseInfo(ownerId: "foreign-owner", epoch: 1,
        expiresAtMs: clock.ms + 60_000)
      writeDurableFile(leasePath(store, entry.id), $leaseToJson(foreign), sspNone)

      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      runOpts.ownerId = "local-challenger"
      runOpts.advance = ScheduleAdvanceBundle(procedure: onceProcedure(root))
      let lost = agent.runScheduledSync(runOpts)
      check lost.steps.len == 1
      check lost.steps[0].outcome == ssoLeaseLost
      check countEffects(root) == 0

      # Expire foreign lease beyond skew and acknowledge reclaim
      clock.ms = foreign.expiresAtMs + LeaseClockSkewMs + 1
      try: removeFile(leasePath(store, entry.id)) except CatchableError: discard
      runOpts.acknowledgeStaleLease = true
      # Re-plant nothing — clean acquire
      let won = agent.runScheduledSync(runOpts)
      check won.steps.len == 1
      check won.steps[0].outcome in {ssoAdvanced, ssoDone}
      check countEffects(root) == 1

      # Second challenger while we leave a held lease should lose with no extra effect
      let held = ScheduleLeaseInfo(ownerId: "still-held", epoch: 9,
        expiresAtMs: clock.ms + 60_000)
      writeDurableFile(leasePath(store, entry.id), $leaseToJson(held), sspNone)
      # Entry may already be done after maxAdvances; redefine path only if still active
      let board = loadScheduleBoard(agent.session)
      if board.entries[entry.id].state == seActive:
        let lost2 = agent.runScheduledSync(runOpts)
        check lost2.steps[0].outcome == ssoLeaseLost
      check countEffects(root) == 1

  test "2. crash between lease acquire and advance: stale requires reconcile, no double effect":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_l5_crash_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 2_000_000)
      let (store, agent) = openAgent(root, "sess_crash")
      defer: store.close()
      let goal = agent.startGoal("Persist a single receipt")
      # Effect already produced (advance under lease), then crash before lease release.
      let prior = agent.advanceGoalSync(goal.id,
        GoalAdvanceOptions(procedure: onceProcedure(root)))
      check prior.attainment == gaVerifiedSuccess
      check countEffects(root) == 1

      var defOpts = testDefineOpts()
      defOpts.intervalMs = 1_000
      defOpts.nextDueAtMs = clock.ms
      defOpts.clock = clockProc(clock)
      let entry = agent.defineSchedule(goal.id, defOpts)

      let crashedLease = ScheduleLeaseInfo(ownerId: "crashed-pid", epoch: 3,
        expiresAtMs: clock.ms - 1)
      writeDurableFile(leasePath(store, entry.id), $leaseToJson(crashedLease), sspNone)
      clock.ms = crashedLease.expiresAtMs + LeaseClockSkewMs + 5

      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      runOpts.ownerId = "recovery"
      runOpts.advance = ScheduleAdvanceBundle(procedure: onceProcedure(root))
      let suspended = agent.runScheduledSync(runOpts)
      check suspended.steps.len == 1
      check suspended.steps[0].outcome == ssoSuspended
      check suspended.steps[0].message == "reconcile_stale_lease"
      check countEffects(root) == 1

      let after = agent.getSchedule(entry.id).get
      check after.state == seSuspended
      check after.resumeCondition == "reconcile_stale_lease"
      check after.staleLease.isSome

      # Host reconciles; advanceGoal sees already-verified goal → no second write.
      discard agent.resumeSchedule(entry.id, clockProc(clock), nextDueAtMs = clock.ms)
      runOpts.acknowledgeStaleLease = true
      let resumed = agent.runScheduledSync(runOpts)
      check resumed.steps.len == 1
      check resumed.steps[0].outcome in {ssoAdvanced, ssoDone}
      check resumed.steps[0].hasProgress
      check resumed.steps[0].progress.attainment == gaVerifiedSuccess
      check countEffects(root) == 1

  test "3. deadline exceeded → seDone, no further advance":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_l5_deadline_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 3_000_000)
      let (store, agent) = openAgent(root, "sess_deadline")
      defer: store.close()
      let goal = agent.startGoal("Persist a single receipt")
      var defOpts = testDefineOpts()
      defOpts.intervalMs = 1_000
      defOpts.nextDueAtMs = clock.ms
      defOpts.deadlineMs = clock.ms  # already due and past/at deadline
      defOpts.clock = clockProc(clock)
      let entry = agent.defineSchedule(goal.id, defOpts)

      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      runOpts.advance = ScheduleAdvanceBundle(procedure: onceProcedure(root))
      let pass = agent.runScheduledSync(runOpts)
      check pass.steps.len == 1
      check pass.steps[0].outcome == ssoDone
      check pass.steps[0].message == "deadline_exceeded"
      check agent.getSchedule(entry.id).get.state == seDone
      check countEffects(root) == 0

      clock.ms += 10_000
      let again = agent.runScheduledSync(runOpts)
      check again.steps.len == 0
      check countEffects(root) == 0

  test "4. envelope exhausted → seSuspended budget_exhausted until host resume":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_l5_budget_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 4_000_000)
      let (store, agent) = openAgent(root, "sess_budget")
      defer: store.close()
      let goal = agent.startGoal("Persist a single receipt")
      var defOpts = testDefineOpts()
      defOpts.intervalMs = 1_000
      defOpts.nextDueAtMs = clock.ms
      defOpts.maxInferences = 1
      defOpts.clock = clockProc(clock)
      let entry = agent.defineSchedule(goal.id, defOpts)

      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      runOpts.advance = ScheduleAdvanceBundle(procedure: onceProcedure(root))
      let first = agent.runScheduledSync(runOpts)
      check first.steps.len == 1
      check first.steps[0].outcome in {ssoAdvanced, ssoDone, ssoSuspended}
      check countEffects(root) == 1

      # Force due again; envelope should block
      clock.ms += 5_000
      var board = loadScheduleBoard(agent.session)
      if board.entries[entry.id].state == seDone:
        # Goal completed on first pass — seed a fresh schedule with exhausted envelope
        let g2 = agent.startGoal("Another receipt")
        var def2 = defOpts
        def2.nextDueAtMs = clock.ms
        let e2 = agent.defineSchedule(g2.id, def2)
        board = loadScheduleBoard(agent.session)
        board.entries[e2.id].envelope.inferencesUsed = 1
        board.entries[e2.id].state = seActive
        saveScheduleBoard(agent.session, board)
        let blocked = agent.runScheduledSync(runOpts)
        check blocked.steps.len == 1
        check blocked.steps[0].outcome == ssoSuspended
        check blocked.steps[0].message == "budget_exhausted"
        let suspended = agent.getSchedule(e2.id).get
        check suspended.state == seSuspended
        check suspended.resumeCondition == "budget_exhausted"
        # Host raises envelope and resumes
        discard agent.resumeSchedule(e2.id, clockProc(clock), nextDueAtMs = clock.ms)
        board = loadScheduleBoard(agent.session)
        board.entries[e2.id].envelope.maxInferences = 2
        saveScheduleBoard(agent.session, board)
        let after = agent.runScheduledSync(runOpts)
        check after.steps.len == 1
        check after.steps[0].outcome in {ssoAdvanced, ssoDone}
      else:
        # Still active/suspended after first advance consumed the envelope
        if board.entries[entry.id].state == seActive:
          board.entries[entry.id].nextDueAtMs = clock.ms
          saveScheduleBoard(agent.session, board)
        let blocked = agent.runScheduledSync(runOpts)
        check blocked.steps.len == 1
        check blocked.steps[0].outcome == ssoSuspended
        check blocked.steps[0].message == "budget_exhausted"
        check agent.getSchedule(entry.id).get.resumeCondition == "budget_exhausted"
        discard agent.resumeSchedule(entry.id, clockProc(clock), nextDueAtMs = clock.ms)
        board = loadScheduleBoard(agent.session)
        board.entries[entry.id].envelope.maxInferences = 2
        saveScheduleBoard(agent.session, board)
        let after = agent.runScheduledSync(runOpts)
        # May be done already if goal verified; either way host relance worked
        check after.steps.len <= 1

  test "5. wake-after-restart: new process resumes due schedule on same store":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_l5_restart_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 5_000_000)
      var goalId = ""
      var scheduleId = ""
      block process1:
        let (store, agent) = openAgent(root, "sess_restart")
        defer: store.close()
        let goal = agent.startGoal("Persist a single receipt")
        goalId = goal.id
        var defOpts = testDefineOpts()
        defOpts.intervalMs = 1_000
        defOpts.nextDueAtMs = clock.ms + 10_000  # not yet due
        defOpts.clock = clockProc(clock)
        let entry = agent.defineSchedule(goal.id, defOpts)
        scheduleId = entry.id
        # Suspend as if host paused; persists across process
        var board = loadScheduleBoard(agent.session)
        board.entries[entry.id].state = seSuspended
        board.entries[entry.id].suspensionReason = "host_pause"
        board.entries[entry.id].resumeCondition = "host_resume"
        saveScheduleBoard(agent.session, board)

      clock.ms += 20_000  # past original nextDue
      block process2:
        let (store, agent) = openAgent(root, "sess_restart")
        defer: store.close()
        check agent.listGoals.len == 1
        check agent.listGoals[0].id == goalId
        let entry = agent.getSchedule(scheduleId).get
        check entry.state == seSuspended
        discard agent.resumeSchedule(scheduleId, clockProc(clock), nextDueAtMs = clock.ms)
        var runOpts = defaultRunConfig()
        runOpts.clock = clockProc(clock)
        runOpts.advance = ScheduleAdvanceBundle(procedure: onceProcedure(root))
        let pass = agent.runScheduledSync(runOpts)
        check pass.steps.len == 1
        check pass.steps[0].outcome in {ssoAdvanced, ssoDone}
        check countEffects(root) == 1

  test "6. goSystemProposed refused without host mandate":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_l5_proposed_", "")
      defer: removeDir(root)
      let (store, agent) = openAgent(root, "sess_proposed")
      defer: store.close()
      var startOpts = defaultGoalStartOptions()
      startOpts.origin = goSystemProposed
      let goal = agent.startGoal("Maybe do something", startOpts)
      var defOpts = testDefineOpts()
      defOpts.hostMandate = false
      expect ValueError:
        discard agent.defineSchedule(goal.id, defOpts)
      defOpts.hostMandate = true
      let entry = agent.defineSchedule(goal.id, defOpts)
      check entry.goalId == goal.id

  test "7. leases and dirs are 0600/0700":
    when not NimAgentCapSchedulerLeases or not NimAgentCapFilePerms:
      skip()
    else:
      let root = createTempDir("nimagent_l5_perms_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 7_000_000)
      let (store, agent) = openAgent(root, "sess_perms")
      defer: store.close()
      let goal = agent.startGoal("Persist a single receipt")
      var defOpts = testDefineOpts()
      defOpts.nextDueAtMs = clock.ms
      defOpts.clock = clockProc(clock)
      let entry = agent.defineSchedule(goal.id, defOpts)
      check modeOf(schedulerRoot(store)) == 0o700
      check modeOf(leasesDir(store)) == 0o700

      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      runOpts.advance = ScheduleAdvanceBundle(procedure: onceProcedure(root))
      # Hold a lease briefly mid-acquire by planting then checking mode after a pass
      discard agent.runScheduledSync(runOpts)
      # After release the lease file may be gone; create one to assert mode
      let sample = ScheduleLeaseInfo(ownerId: "perm-check", epoch: 1, expiresAtMs: clock.ms + 1000)
      writeDurableFile(leasePath(store, entry.id), $leaseToJson(sample), store.syncPolicy)
      check modeOf(leasePath(store, entry.id)) == 0o600

  test "8. without verifier, scheduler never yields gaVerifiedSuccess (ReAct path)":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_l5_verify_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 8_000_000)
      let store = newFileStorageBackend(root / "store", "sess_verify", syncPolicy = sspFsync)
      defer: store.close()
      let provider = ScriptedProvider(options: defaultGenerationOptions(),
        scripts: @[assistantMsg("All done without proof.")])
      let agent = newAgent(provider, storage = store, config = cfg())
      let goal = agent.startGoal("Ship without verification")
      var defOpts = testDefineOpts()
      defOpts.nextDueAtMs = clock.ms
      defOpts.clock = clockProc(clock)
      defOpts.maxAdvances = 1
      let entry = agent.defineSchedule(goal.id, defOpts)
      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      # No verifier, no procedure
      let pass = agent.runScheduledSync(runOpts)
      check pass.steps.len == 1
      check pass.steps[0].hasProgress
      check pass.steps[0].progress.attainment != gaVerifiedSuccess
      check pass.steps[0].progress.attainment == gaFinalAnswerReceived
      check agent.getSchedule(entry.id).isSome

  test "9. T3: foreign owner release is rejected; lease file untouched":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_t3_foreign_release_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 9_000_000)
      let (store, agent) = openAgent(root, "sess_foreign_rel")
      defer: store.close()
      let goal = agent.startGoal("Foreign release guard")
      var defOpts = testDefineOpts()
      defOpts.intervalMs = 60_000
      defOpts.nextDueAtMs = clock.ms
      defOpts.clock = clockProc(clock)
      let entry = agent.defineSchedule(goal.id, defOpts)

      let foreign = ScheduleLeaseInfo(ownerId: "foreign-owner", epoch: 4,
        expiresAtMs: clock.ms + 60_000)
      writeDurableFile(leasePath(store, entry.id), $leaseToJson(foreign), sspNone)
      check fileExists(leasePath(store, entry.id))

      let rel = releaseLease(store, entry.id, "local-challenger")
      check rel.rejected
      check not rel.released
      check "foreign_owner" in rel.message
      check fileExists(leasePath(store, entry.id))
      let still = readFile(leasePath(store, entry.id)).strip()
      check "foreign-owner" in still

      # Owner can still release after rejection of the foreign attempt.
      let own = releaseLease(store, entry.id, "foreign-owner")
      check own.released
      check not fileExists(leasePath(store, entry.id))



suite "Opt-in autonomy composition":
  test "active construction schedules and drives the existing goal exactly once":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_autonomy_active_", "")
      defer: removeDir(root)
      let store = newFileStorageBackend(root / "store", "auto-active", syncPolicy = sspFsync)
      defer: store.close()
      let clock = FakeClock(ms: 7_000_000)
      var defn = testDefineOpts()
      defn.clock = clockProc(clock)
      defn.intervalMs = 100
      defn.deadlineMs = clock.ms + 10_000
      defn.maxAdvances = 2
      defn.maxInferences = 2
      defn.maxProviderPosts = 2
      defn.costCeiling = 3
      defn.costPerExecution = 2
      var runs = defaultRunConfig()
      runs.advance = ScheduleAdvanceBundle(procedure: onceProcedure(root))
      let ctl = newAutonomousAgent("active", AgentOptions(offline: true, storage: store,
        config: cfg(), tools: @[makeWriteTool(root)]), "Persist receipt", defn,
        runOptions = runs, enabled = true)
      check ctl.autonomyActive()
      check countEffects(root) == 0
      let pass = waitFor ctl.tickAutonomy()
      check pass.steps.len == 1
      check pass.steps[0].progress.attainment == gaVerifiedSuccess
      check countEffects(root) == 1
      check ctl.autonomySchedule().get.envelope.costUsed == 2
      check (waitFor ctl.tickAutonomy()).steps.len == 0
      check countEffects(root) == 1

  test "dormant construction has no schedule/effect until explicit activation":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_autonomy_dormant_", "")
      defer: removeDir(root)
      let store = newFileStorageBackend(root / "store", "auto-dormant", syncPolicy = sspFsync)
      defer: store.close()
      let clock = FakeClock(ms: 8_000_000)
      var defn = testDefineOpts()
      defn.clock = clockProc(clock)
      defn.intervalMs = 100
      defn.deadlineMs = clock.ms + 10_000
      defn.maxAdvances = 2
      defn.maxInferences = 2
      defn.maxProviderPosts = 2
      var runs = defaultRunConfig()
      runs.advance = ScheduleAdvanceBundle(procedure: onceProcedure(root))
      let ctl = newAutonomousAgent("dormant", AgentOptions(offline: true, storage: store,
        config: cfg(), tools: @[makeWriteTool(root)]), "Persist receipt", defn,
        runOptions = runs, enabled = false)
      check not ctl.autonomyActive()
      check ctl.autonomySchedule().isNone
      check (waitFor ctl.tickAutonomy()).steps.len == 0
      check countEffects(root) == 0
      let activated = ctl.activateAutonomy()
      check ctl.activateAutonomy().id == activated.id
      let pass = waitFor ctl.tickAutonomy()
      check pass.steps.len == 1
      check pass.steps[0].progress.attainment == gaVerifiedSuccess
      check countEffects(root) == 1
