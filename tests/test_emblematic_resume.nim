## F9: emblematic resume-without-replay proof (offline, stubbed/scripted provider).
## Composes existing primitives only — no new runtime / state machine.
##
## Scenario A: durable goal + bounded policy + correlated approval + schedule/lease,
##   crash after effect start before result, restart, no replay, independent-proof
##   reconciliation, resume → gaVerifiedSuccess, publish candidate + journal + cost.
## Scenario B: deadline failure with zero effects (expected failure).

import std/[os, osproc, json, options, strutils, unittest, tempfiles]
import ../src/nimagent
import ../src/nimagent/scheduler
import ../src/nimagent/workspace/candidate
import ../src/nimagent/workspace/fingerprint
import ../src/nimagent/runtime/journal
import ../src/nimagent/utils/platform

const
  SessionId = "emblematic_f9"
  PublishRef = "refs/nimagent/candidates/emblematic-f9"
  ReceiptBody = "committed-v1"

type
  FakeClock = ref object
    ms*: int64
  ScriptedProvider = ref object of LLMProvider
    scripts*: seq[Message]
    calls*: int
  MissionMeta = object
    goalId*: string
    scheduleId*: string
    baseSha*: string
    clockMs*: int64

proc clockProc(c: FakeClock): ScheduleClockProc =
  result = proc(): int64 = c.ms

method generate(p: ScriptedProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  if p.scripts.len == 0: return assistantMsg("stub-empty")
  let idx = min(p.calls - 1, p.scripts.len - 1)
  return p.scripts[idx]

method generateStream(p: ScriptedProvider, messages: seq[Message],
    onChunk: StreamCallback, toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  let m = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil: await onChunk(m.content)
  return m

proc cfg(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.maxSteps = 8  # bounded policy: finite step ceiling

proc effectCount(root: string): int =
  if fileExists(root / "effect.count"): parseInt(readFile(root / "effect.count")) else: 0

proc writeMeta(root: string, meta: MissionMeta) =
  writeFile(root / "mission.json", $(%*{
    "goalId": meta.goalId,
    "scheduleId": meta.scheduleId,
    "baseSha": meta.baseSha,
    "clockMs": meta.clockMs
  }))

proc readMeta(root: string): MissionMeta =
  let n = parseJson(readFile(root / "mission.json"))
  MissionMeta(
    goalId: n["goalId"].getStr,
    scheduleId: n["scheduleId"].getStr,
    baseSha: n["baseSha"].getStr,
    clockMs: n["clockMs"].getBiggestInt
  )

proc checkedGit(dir: string, args: openArray[string]): string =
  let r = runGit(dir, args)
  doAssert r.exitCode == 0 and not r.timedOut and not r.launchFailed, r.output
  r.output.strip()

proc initFixtureRepo(repo: string): string =
  createDir(repo)
  discard checkedGit(repo, ["init", "--quiet"])
  writeFile(repo / "source", "before")
  discard checkedGit(repo, ["add", "."])
  discard checkedGit(repo, ["-c", "user.name=f9", "-c", "user.email=f9@example.invalid",
    "commit", "--quiet", "-m", "fixture"])
  checkedGit(repo, ["rev-parse", "HEAD"])

proc missionProcedure(root: string, withReconcile: bool): Procedure =
  let receiptPath = root / "receipt.txt"
  var reconcile: proc(v: TaskStateView, a: ActionRecord): Option[StepCheckOutcome] {.closure.} = nil
  if withReconcile:
    reconcile = proc(v: TaskStateView, a: ActionRecord): Option[StepCheckOutcome] =
      # Independent proof: observe the destination, never re-execute the tool.
      if fileExists(receiptPath) and readFile(receiptPath) == ReceiptBody:
        some(passOutcome("independent receipt confirms write",
          criterion = "receipt_matches",
          proofRef = receiptPath,
          proofVersion = ReceiptBody))
      else:
        none(StepCheckOutcome)
  newProcedure("emblematic-write", "Approved write once, verify by receipt", @[
    newProcedureStep("write", "Persist receipt under correlated approval",
      referencedTools = @["commitReceipt"],
      # After a crash the durable receipt is the proof: do not re-propose the write.
      isApplicable = proc(v: TaskStateView): bool =
        not v.isStepVerified("write") and not fileExists(receiptPath),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "commitReceipt", arguments: %*{"mark": %"ok"}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "written":
          passOutcome("tool returned written", proofRef = receiptPath)
        elif fileExists(receiptPath) and readFile(receiptPath) == ReceiptBody:
          passOutcome("receipt already durable", proofRef = receiptPath)
        else:
          failCheckOutcome("write not confirmed"),
      reconcile = reconcile)
  ], globalVerify = proc(v: TaskStateView): StepCheckOutcome =
    if fileExists(receiptPath) and readFile(receiptPath) == ReceiptBody:
      passOutcome("goal met by durable receipt", businessPassed = some(true))
    else:
      failCheckOutcome("incomplete"))

proc makeWriteTool(root: string, crash: bool): Tool =
  Tool(
    name: "commitReceipt",
    description: "Write a durable receipt once (requires correlated approval)",
    schema: %*{
      "type": "object",
      "properties": {"mark": {"type": "string"}},
      "required": ["mark"]
    },
    securityLevel: secStandard,
    permissions: {tpWriteOnly, tpRequiresConfirmation},
    mandatoryConfirmation: true,
    requiresResolvedActions: true,
    action: proc(args: JsonNode): Future[string] {.async.} =
      let n = effectCount(root)
      writeFile(root / "effect.count", $(n + 1))
      writeFile(root / "receipt.txt", ReceiptBody)
      # Also stage the artefact into the candidate workspace when prepared.
      let candSource = root / "candidate" / "source"
      if dirExists(root / "candidate"):
        writeFile(candSource, ReceiptBody)
      if crash:
        proc c_exit(code: cint) {.importc: "_exit", header: "<unistd.h>", noreturn.}
        c_exit(41)
      return "written"
  )

proc installApproval(agent: Agent) =
  agent.approvalHandler = proc(req: ApprovalRequest): Future[ApprovalDecision] {.async.} =
    doAssert req.sessionId == agent.session.sessionId
    doAssert req.toolName == "commitReceipt"
    doAssert req.actionId.len > 0 and req.runId.len > 0
    return ApprovalDecision(
      sessionId: req.sessionId,
      runId: req.runId,
      actionId: req.actionId,
      approved: true,
      decisionId: "human-" & req.actionId
    )

proc openMissionAgent(root: string, crash: bool): tuple[
    store: FileStorageBackend, agent: Agent, provider: ScriptedProvider] =
  let store = newFileStorageBackend(root / "store", SessionId, syncPolicy = sspFsync)
  let provider = ScriptedProvider(
    options: defaultGenerationOptions(),
    scripts: @[assistantMsg("scripted stub — procedure path should not consume this")])
  let agent = newAgent(
    provider,
    tools = [makeWriteTool(root, crash)],
    storage = store,
    config = cfg())
  installApproval(agent)
  (store, agent, provider)

proc scheduleOpts(clock: FakeClock): ScheduleDefineOptions =
  result = defaultScheduleDefineOptions()
  result.intervalMs = 1_000
  result.nextDueAtMs = clock.ms
  result.clock = clockProc(clock)
  result.costPerExecution = 3
  result.costCeiling = 30
  result.maxAdvances = 4

proc goalVerifier(root: string): GoalVerifier =
  result = proc(g: GoalRecord, a: Agent): GoalCheckOutcome =
    if fileExists(root / "receipt.txt") and readFile(root / "receipt.txt") == ReceiptBody:
      GoalCheckOutcome(passed: true, detail: "receipt attested",
        proofRefs: @[root / "receipt.txt"])
    else:
      GoalCheckOutcome(detail: "receipt missing")

# ── Child process: crash after effect start, before tool result ──────────────
proc crashChild(root: string) =
  let clock = FakeClock(ms: 10_000_000)
  let base = initFixtureRepo(root / "repo")
  let candidate = prepareCandidate(
    root / "repo", base, root / "candidate",
    @["source"], publishRef = PublishRef)
  discard candidate  # workspace path is root/candidate
  let (store, agent, _) = openMissionAgent(root, crash = true)
  defer: store.close()
  var start = defaultGoalStartOptions()
  start.procedure = missionProcedure(root, withReconcile = false)
  start.successCriteria = "durable receipt present"
  start.verifier = goalVerifier(root)
  let goal = agent.startGoal("Emblematic write once under approval", start)
  let entry = agent.defineSchedule(goal.id, scheduleOpts(clock))
  writeMeta(root, MissionMeta(
    goalId: goal.id,
    scheduleId: entry.id,
    baseSha: base,
    clockMs: clock.ms))
  var runOpts = defaultRunConfig()
  runOpts.clock = clockProc(clock)
  runOpts.ownerId = "crash-owner"
  runOpts.leaseTtlMs = 2_000
  runOpts.advance = ScheduleAdvanceBundle(
    procedure: missionProcedure(root, withReconcile = false),
    policy: newDeterministicPolicy(id = "bounded-deterministic"),
    verifier: goalVerifier(root))
  discard agent.runScheduledSync(runOpts)
  quit(42)  # should not reach: tool _exit(41)

if paramCount() == 2 and paramStr(1) == "--crash-dir":
  crashChild(paramStr(2))
  quit(42)

suite "F9 emblematic resume-without-replay":
  test "A. crash after approved write → restart → no replay → reconcile → resume → gaVerifiedSuccess → publish":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_f9_resume_", "")
      defer: removeDir(root)

      # Process 1: approved write starts, receipt durable, crash before result.
      echo "F9-A process1: wake schedule under correlated approval; crash after effect start"
      let selfBin = getAppFilename()
      let (_, code) = execCmdEx(quoteShell(selfBin) & " --crash-dir " & quoteShell(root))
      check code == 41
      check effectCount(root) == 1
      check fileExists(root / "receipt.txt")
      check readFile(root / "receipt.txt") == ReceiptBody
      let meta = readMeta(root)
      echo "F9-A process1: exit=", code, " effects=", effectCount(root),
        " goal=", meta.goalId, " schedule=", meta.scheduleId

      # Process 2: reopen same durable store.
      echo "F9-A process2: reopen FileStorageBackend session=", SessionId
      let clock = FakeClock(ms: meta.clockMs)
      let (store, agent, provider) = openMissionAgent(root, crash = false)
      defer: store.close()
      check agent.listGoals.len == 1
      check agent.listGoals[0].id == meta.goalId
      check agent.journal.indeterminateActions().len == 1

      # Approval correlation retained in the journal.
      var approvalDecided = 0
      var toolStarted = 0
      var toolCompleted = 0
      for ev in agent.journal.events:
        if ev.kind == jekApprovalDecided: inc approvalDecided
        if ev.kind == jekToolStarted: inc toolStarted
        if ev.kind == jekToolCompleted: inc toolCompleted
      check approvalDecided >= 1
      check toolStarted >= 1
      check toolCompleted == 0  # crash before result
      echo "F9-A journal: approvalDecided=", approvalDecided,
        " toolStarted=", toolStarted, " toolCompleted=", toolCompleted,
        " indeterminate=", agent.journal.indeterminateActions().len

      # Expected failure 1: scheduler refuses advance while indeterminate.
      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      runOpts.ownerId = "recovery"
      runOpts.leaseTtlMs = 2_000
      runOpts.advance = ScheduleAdvanceBundle(
        procedure: missionProcedure(root, withReconcile = true),
        policy: newDeterministicPolicy(id = "bounded-deterministic"),
        verifier: goalVerifier(root))
      # Make schedule due again if needed.
      var board = loadScheduleBoard(agent.session)
      if meta.scheduleId in board.entries:
        board.entries[meta.scheduleId].nextDueAtMs = clock.ms
        if board.entries[meta.scheduleId].state == seSuspended:
          discard agent.resumeSchedule(meta.scheduleId, clockProc(clock), nextDueAtMs = clock.ms)
        else:
          saveScheduleBoard(agent.session, board)
      let blocked = agent.runScheduledSync(runOpts)
      check blocked.steps.len == 1
      check blocked.steps[0].outcome == ssoSuspended
      check blocked.steps[0].message == "reconcile_interrupted_run"
      check effectCount(root) == 1  # no replay
      echo "F9-A expected-failure-1: outcome=", blocked.steps[0].outcome,
        " message=", blocked.steps[0].message, " effects=", effectCount(root)

      # Independent-proof reconciliation: Phase-0 procedure.reconcile reads the
      # destination receipt (same primitive path as simple_procedures). The mid-tool
      # crash left an empty goal checkpoint, so the host reconciles via runProcedure
      # (never by replaying the write), then applies GoalVerifier and records the
      # verified goal phase before asking the scheduler to resume.
      check fileExists(root / "receipt.txt") and readFile(root / "receipt.txt") == ReceiptBody
      let reconciledProc = waitFor agent.runProcedure(
        missionProcedure(root, withReconcile = true),
        policy = newDeterministicPolicy(id = "bounded-deterministic"))
      check reconciledProc.status == tosCompleted
      check agent.journal.indeterminateActions().len == 0
      check effectCount(root) == 1
      check reconciledProc.state.verifiedSteps == @["write"]
      check reconciledProc.businessStatus == bcsPassed
      echo "F9-A reconcile: status=", reconciledProc.status,
        " verified=", reconciledProc.state.verifiedSteps,
        " indeterminate=", agent.journal.indeterminateActions().len,
        " effects=", effectCount(root)

      let verifyOutcome = goalVerifier(root)(agent.getGoal(meta.goalId).get, agent)
      check verifyOutcome.passed
      var goals = loadGoalBoard(agent.session)
      discard appendObservation(goals.goals[meta.goalId], "independent_proof",
        verifyOutcome.detail, proofRefs = verifyOutcome.proofRefs)
      transitionGoal(goals.goals[meta.goalId], gpVerified, verifyOutcome.detail)
      goals.goals[meta.goalId].resumeCondition = ""
      saveGoalBoard(agent.session, goals)
      check agent.getGoal(meta.goalId).get.phase == gpVerified
      echo "F9-A goal-verify: phase=", agent.getGoal(meta.goalId).get.phase,
        " detail=", verifyOutcome.detail

      # Expire the crashed lease beyond reclaim skew.
      clock.ms = meta.clockMs + 2_000 + LeaseClockSkewMs + 5

      # Expected failure 2: stale lease without host ack → no advance / no replay.
      board = loadScheduleBoard(agent.session)
      if meta.scheduleId in board.entries:
        discard agent.resumeSchedule(meta.scheduleId, clockProc(clock), nextDueAtMs = clock.ms)
      let staleGate = agent.runScheduledSync(runOpts)
      check staleGate.steps.len == 1
      check staleGate.steps[0].outcome == ssoSuspended
      check staleGate.steps[0].message == "reconcile_stale_lease"
      check effectCount(root) == 1
      echo "F9-A expected-failure-2: outcome=", staleGate.steps[0].outcome,
        " message=", staleGate.steps[0].message, " effects=", effectCount(root)

      # Host acknowledges stale lease and resumes the schedule.
      discard agent.resumeSchedule(meta.scheduleId, clockProc(clock), nextDueAtMs = clock.ms)
      runOpts.acknowledgeStaleLease = true
      let resumed = agent.runScheduledSync(runOpts)
      check resumed.steps.len == 1
      check resumed.steps[0].outcome in {ssoAdvanced, ssoDone}
      check resumed.steps[0].hasProgress
      check resumed.steps[0].progress.attainment == gaVerifiedSuccess
      check effectCount(root) == 1  # still no replay
      check agent.getGoal(meta.goalId).get.phase == gpVerified
      echo "F9-A resume: outcome=", resumed.steps[0].outcome,
        " attainment=", resumed.steps[0].progress.attainment,
        " effects=", effectCount(root)

      # Declared mission cost published on the schedule envelope.
      let after = agent.getSchedule(meta.scheduleId).get
      check after.envelope.costCeiling == 30
      check after.envelope.costPerExecution == 3
      check after.envelope.costUsed >= 3
      check after.state == seDone
      echo "F9-A declared-cost: costUsed=", after.envelope.costUsed,
        "/", after.envelope.costCeiling, " perExec=", after.envelope.costPerExecution,
        " scheduleState=", after.state

      # Publish artefacts via candidate chain (independent oracle on receipt bytes).
      let cand = reopenCandidate(
        root / "repo", meta.baseSha, root / "candidate",
        @["source"], publishRef = PublishRef)
      check readFile(cand.workspace / "source") == ReceiptBody
      let proof = cand.verifyCandidate(agent.journal, "receipt-oracle",
        proc(dir: string): bool = readFile(dir / "source") == ReceiptBody)
      check proof.passed
      let receipt = cand.publishCandidate(agent.journal, proof)
      check receipt.published
      check not receipt.reconciliationRequired
      check checkedGit(root / "repo", ["rev-parse", PublishRef & "^{tree}"]) == proof.revision
      echo "F9-A publish: published=", receipt.published,
        " commit=", receipt.commit, " revision=", proof.revision

      # Journal retained; scripted provider unused on the procedure path.
      check agent.journal.events.len > 0
      check provider.calls == 0
      var reconciledEvents = 0
      for ev in agent.journal.events:
        if ev.kind == jekActionReconciled: inc reconciledEvents
      check reconciledEvents >= 1
      echo "F9-A journal-final: events=", agent.journal.events.len,
        " actionReconciled=", reconciledEvents, " providerCalls=", provider.calls

  test "B. deadline exceeded → clean stop, zero effects (expected failure)":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_f9_deadline_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 20_000_000)
      let (store, agent, _) = openMissionAgent(root, crash = false)
      defer: store.close()
      var start = defaultGoalStartOptions()
      start.procedure = missionProcedure(root, withReconcile = false)
      start.verifier = goalVerifier(root)
      let goal = agent.startGoal("Must stop before write", start)
      var defOpts = scheduleOpts(clock)
      defOpts.deadlineMs = clock.ms  # already due and past/at deadline
      let entry = agent.defineSchedule(goal.id, defOpts)

      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      runOpts.advance = ScheduleAdvanceBundle(
        procedure: missionProcedure(root, withReconcile = false),
        policy: newDeterministicPolicy(id = "bounded-deterministic"),
        verifier: goalVerifier(root))
      echo "F9-B: schedule due with deadlineMs already reached"
      let pass = agent.runScheduledSync(runOpts)
      check pass.steps.len == 1
      check pass.steps[0].outcome == ssoDone
      check pass.steps[0].message == "deadline_exceeded"
      check agent.getSchedule(entry.id).get.state == seDone
      check effectCount(root) == 0
      check not fileExists(root / "receipt.txt")
      echo "F9-B expected-failure: outcome=", pass.steps[0].outcome,
        " message=", pass.steps[0].message, " effects=", effectCount(root)

      # No silent relaunch on a later pass.
      clock.ms += 60_000
      let again = agent.runScheduledSync(runOpts)
      check again.steps.len == 0
      check effectCount(root) == 0
      echo "F9-B second-pass: steps=", again.steps.len, " effects=", effectCount(root)
