## Public durable-scheduler API. Calls `advanceGoal` only; no second journal or tool grant.

import std/[json, options, os, strutils, tables, times, sysrand, algorithm]
import ../utils/async_compat
import ../utils/provider_send_registry
import ../storage/backend
import ../core/runtime
import ../core/goal
import ./types
import ./leases

export types, leases

type
  ScheduleAdvanceBundle* = object
    ## Host-supplied advance knobs forwarded to `advanceGoal`.
    procedure*: Procedure
    policy*: TaskPolicy
    verifier*: GoalVerifier
    stopAfterStep*: string
    baseDir*: string

  ScheduleRunConfig* = object
    clock*: ScheduleClockProc
    ownerId*: string
    leaseTtlMs*: int64
    advance*: ScheduleAdvanceBundle
    ## When true, clears `reconcile_stale_lease` / allows advance after host review.
    acknowledgeStaleLease*: bool

  ScheduleStepResult* = object
    scheduleId*: string
    goalId*: string
    outcome*: ScheduleStepOutcome
    message*: string
    progress*: GoalProgress
    hasProgress*: bool

  SchedulePassResult* = object
    steps*: seq[ScheduleStepResult]
    ownerId*: string
    atMs*: int64

proc scheduleNowMs(clock: ScheduleClockProc): int64 =
  if clock != nil: clock()
  else: int64(epochTime() * 1000)

proc newScheduleId(): string =
  result = "sched_"
  for b in urandom(16): result.add(toHex(b, 2))

proc requireFileStore(agent: Agent): FileStorageBackend =
  if agent == nil or agent.storage == nil:
    raise newException(ValueError, "Scheduler requires an agent with FileStorageBackend")
  if not (agent.storage of FileStorageBackend):
    raise newException(ValueError, "Scheduler requires FileStorageBackend for durable leases")
  FileStorageBackend(agent.storage)

proc loadScheduleBoard*(session: Session): ScheduleBoard =
  if session == nil: return emptyScheduleBoard()
  let raw = session.getFact(SchedulesFact)
  if raw.strip().len == 0: return emptyScheduleBoard()
  try:
    return scheduleBoardFromJson(parseJson(raw))
  except CatchableError:
    raise newException(ValueError,
      "Session schedule board is malformed; restore intact session storage.")

proc saveScheduleBoard*(session: Session, board: ScheduleBoard) =
  if session == nil: return
  session.setFact(SchedulesFact, $scheduleBoardToJson(board))

proc listSchedules*(agent: Agent): seq[ScheduleEntry] =
  result = @[]
  if agent == nil or agent.session == nil: return
  let board = loadScheduleBoard(agent.session)
  for _, e in board.entries.pairs:
    result.add(e)

proc getSchedule*(agent: Agent, scheduleId: string): Option[ScheduleEntry] =
  if agent == nil or agent.session == nil: return none(ScheduleEntry)
  let board = loadScheduleBoard(agent.session)
  if board.entries.hasKey(scheduleId): return some(board.entries[scheduleId])
  none(ScheduleEntry)

proc defineSchedule*(
  agent: Agent,
  goalId: string,
  options: ScheduleDefineOptions = defaultScheduleDefineOptions()
): ScheduleEntry =
  ## Registers a wake schedule for an existing goal. Opt-in; never imported by the façade.
  requireSchedulerLeases()
  discard requireFileStore(agent)
  if agent.session == nil:
    raise newException(ValueError, "defineSchedule requires an agent session")
  let gid = goalId.strip()
  if gid.len == 0:
    raise newException(ValueError, "defineSchedule requires a non-empty goalId")
  let goalOpt = agent.getGoal(gid)
  if goalOpt.isNone:
    raise newException(ValueError, "Unknown goalId: " & gid)
  let g = goalOpt.get
  if g.phase == gpCancelled:
    raise newException(ValueError, "Cannot schedule a cancelled goal")
  if g.origin == goSystemProposed and not options.hostMandate:
    raise newException(ValueError,
      "defineSchedule refuses goSystemProposed without host mandate")
  if options.costCeiling <= 0:
    raise newException(ValueError,
      "defineSchedule refuses a mission without a defined costCeiling (> 0)")
  if options.costPerExecution < 0:
    raise newException(ValueError,
      "defineSchedule refuses a negative costPerExecution")

  var board = loadScheduleBoard(agent.session)
  for _, existing in board.entries.pairs:
    if existing.goalId == gid and existing.state != seDone:
      raise newException(ValueError, "goalId already scheduled: " & gid)

  let now = scheduleNowMs(options.clock)
  let interval = if options.intervalMs > 0: options.intervalMs else: DefaultScheduleIntervalMs
  let nextDue = if options.nextDueAtMs > 0: options.nextDueAtMs else: now
  let entry = ScheduleEntry(
    id: newScheduleId(),
    goalId: gid,
    intervalMs: interval,
    nextDueAtMs: nextDue,
    deadlineMs: options.deadlineMs,
    maxAdvances: options.maxAdvances,
    advancesUsed: 0,
    envelope: ScheduleEnvelope(
      maxInferences: options.maxInferences,
      maxProviderPosts: options.maxProviderPosts,
      costPerExecution: options.costPerExecution,
      costCeiling: options.costCeiling,
      costUsed: 0
    ),
    state: seActive,
    suspensionReason: "",
    resumeCondition: "",
    lastLease: ScheduleLeaseInfo(),
    staleLease: none(ScheduleLeaseInfo),
    createdAtMs: now,
    updatedAtMs: now
  )
  board.entries[entry.id] = entry
  saveScheduleBoard(agent.session, board)
  ensureLeasesDir(requireFileStore(agent))
  entry

proc cancelSchedule*(agent: Agent, scheduleId: string, reason: string = "cancelled_by_host"): ScheduleEntry =
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "cancelSchedule requires an agent session")
  var board = loadScheduleBoard(agent.session)
  if not board.entries.hasKey(scheduleId):
    raise newException(ValueError, "Unknown scheduleId: " & scheduleId)
  let e = board.entries[scheduleId]
  let now = scheduleNowMs(nil)
  e.state = seDone
  e.suspensionReason = reason
  e.resumeCondition = ""
  e.updatedAtMs = now
  board.entries[scheduleId] = e
  saveScheduleBoard(agent.session, board)
  let store = requireFileStore(agent)
  try:
    let path = leasePath(store, scheduleId)
    if fileExists(path): removeFile(path)
  except CatchableError:
    discard
  e

proc resumeSchedule*(
  agent: Agent,
  scheduleId: string,
  clock: ScheduleClockProc = nil,
  nextDueAtMs: int64 = 0
): ScheduleEntry =
  ## Host relance after `budget_exhausted`, stale-lease reconciliation, or suspension.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "resumeSchedule requires an agent session")
  var board = loadScheduleBoard(agent.session)
  if not board.entries.hasKey(scheduleId):
    raise newException(ValueError, "Unknown scheduleId: " & scheduleId)
  let e = board.entries[scheduleId]
  if e.state == seDone:
    raise newException(ValueError, "Cannot resume a done schedule")
  let now = scheduleNowMs(clock)
  e.state = seActive
  e.suspensionReason = ""
  e.resumeCondition = ""
  e.staleLease = none(ScheduleLeaseInfo)
  if nextDueAtMs > 0:
    e.nextDueAtMs = nextDueAtMs
  elif e.nextDueAtMs > now:
    discard
  else:
    e.nextDueAtMs = now
  e.updatedAtMs = now
  board.entries[scheduleId] = e
  saveScheduleBoard(agent.session, board)
  e

proc suspendEntry(e: ScheduleEntry, reason, resumeCond: string, now: int64) =
  e.state = seSuspended
  e.suspensionReason = reason
  e.resumeCondition = resumeCond
  e.updatedAtMs = now

proc finishEntry(e: ScheduleEntry, reason: string, now: int64) =
  e.state = seDone
  e.suspensionReason = reason
  e.resumeCondition = ""
  e.updatedAtMs = now

proc envelopeExhausted(e: ScheduleEntry): bool =
  (e.envelope.maxInferences > 0 and e.envelope.inferencesUsed >= e.envelope.maxInferences) or
    (e.envelope.maxProviderPosts > 0 and e.envelope.providerPostsUsed >= e.envelope.maxProviderPosts)

proc costCeilingMissing(e: ScheduleEntry): bool =
  e.envelope.costCeiling <= 0

proc costCeilingExceeded(e: ScheduleEntry): bool =
  e.envelope.costCeiling > 0 and (e.envelope.costUsed >= e.envelope.costCeiling or
    max(0, e.envelope.costPerExecution) > e.envelope.costCeiling - e.envelope.costUsed)

proc inferenceReserved(agent: Agent): int =
  if agent.session != nil and agent.session.providerSends != nil:
    agent.session.providerSends.reservedCount()
  else: 0

proc postsReserved(agent: Agent): int =
  if agent.session != nil and agent.session.providerPosts != nil:
    agent.session.providerPosts.reservedCount()
  else: 0

proc dueEntries(board: ScheduleBoard, now: int64): seq[ScheduleEntry] =
  result = @[]
  for _, e in board.entries.pairs:
    if e.state == seActive and e.nextDueAtMs <= now:
      result.add(e)
  result.sort(proc(a, b: ScheduleEntry): int =
    result = cmp(a.nextDueAtMs, b.nextDueAtMs)
    if result == 0: result = cmp(a.id, b.id)
  )

proc toGoalAdvance(bundle: ScheduleAdvanceBundle): GoalAdvanceOptions =
  GoalAdvanceOptions(
    procedure: bundle.procedure,
    policy: bundle.policy,
    verifier: bundle.verifier,
    stopAfterStep: bundle.stopAfterStep,
    baseDir: bundle.baseDir
  )

proc defaultRunConfig*(): ScheduleRunConfig =
  ScheduleRunConfig(leaseTtlMs: DefaultLeaseTtlMs, acknowledgeStaleLease: false)

proc runScheduled*(
  agent: Agent,
  options: ScheduleRunConfig = defaultRunConfig()
): Future[SchedulePassResult] {.async.} =
  ## One host-driven pass: due active entries in due order. Returns control to the host.
  requireSchedulerLeases()
  let store = requireFileStore(agent)
  if agent.session == nil:
    raise newException(ValueError, "runScheduled requires an agent session")

  let now = scheduleNowMs(options.clock)
  let ownerId =
    if options.ownerId.len > 0: options.ownerId
    else: newSchedulerOwnerId()
  let ttl = if options.leaseTtlMs > 0: options.leaseTtlMs else: DefaultLeaseTtlMs

  var board = loadScheduleBoard(agent.session)
  var pass = SchedulePassResult(ownerId: ownerId, atMs: now, steps: @[])

  let due = dueEntries(board, now)
  for entry in due:
    var step = ScheduleStepResult(
      scheduleId: entry.id,
      goalId: entry.goalId,
      outcome: ssoSkipped,
      message: ""
    )

    # Deadline
    if entry.deadlineMs > 0 and now >= entry.deadlineMs:
      finishEntry(entry, "deadline_exceeded", now)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
      step.outcome = ssoDone
      step.message = "deadline_exceeded"
      pass.steps.add(step)
      continue

    # Max advances
    if entry.maxAdvances > 0 and entry.advancesUsed >= entry.maxAdvances:
      finishEntry(entry, "max_advances_reached", now)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
      step.outcome = ssoDone
      step.message = "max_advances_reached"
      pass.steps.add(step)
      continue

    # Cost envelope (E2): ceiling required; exceed → clean terminal stop
    if costCeilingMissing(entry):
      finishEntry(entry, "cost_ceiling_required", now)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
      step.outcome = ssoDone
      step.message = "cost_ceiling_required"
      pass.steps.add(step)
      continue
    if costCeilingExceeded(entry):
      finishEntry(entry, "cost_ceiling_exceeded", now)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
      step.outcome = ssoDone
      step.message = "cost_ceiling_exceeded"
      pass.steps.add(step)
      continue

    # Mission envelope (inferences / posts)
    if envelopeExhausted(entry):
      suspendEntry(entry, "budget_exhausted", "budget_exhausted", now)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
      step.outcome = ssoSuspended
      step.message = "budget_exhausted"
      pass.steps.add(step)
      continue

    # Pending host resume conditions block advance
    if entry.resumeCondition.len > 0 and entry.state == seActive:
      # Defensive: active with resumeCondition should not advance
      suspendEntry(entry, entry.suspensionReason, entry.resumeCondition, now)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
      step.outcome = ssoSuspended
      step.message = entry.resumeCondition
      pass.steps.add(step)
      continue

    let goalOpt = agent.getGoal(entry.goalId)
    if goalOpt.isNone:
      suspendEntry(entry, "missing_goal", "host must restore goal", now)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
      step.outcome = ssoSuspended
      step.message = "missing_goal"
      pass.steps.add(step)
      continue
    let g = goalOpt.get
    if g.resumeCondition == "reconcile_interrupted_run" or
        (agent.journal != nil and agent.journal.indeterminateActions().len > 0):
      suspendEntry(entry, "goal_requires_reconciliation",
        "reconcile_interrupted_run", now)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
      step.outcome = ssoSuspended
      step.message = "reconcile_interrupted_run"
      pass.steps.add(step)
      continue

    # Acquire lease
    var acq = acquireLease(
      store, entry.id, ownerId, now, ttl, previousEpoch = entry.lastLease.epoch)

    if acq.reclaimedStale:
      entry.staleLease = some(acq.stale)
      entry.lastLease = acq.stale
      if not options.acknowledgeStaleLease:
        # Stale lease observed: do not advance until host acknowledges.
        if acq.acquired:
          discard releaseLease(store, entry.id, ownerId)
        suspendEntry(entry, "stale_lease", "reconcile_stale_lease", now)
        board.entries[entry.id] = entry
        saveScheduleBoard(agent.session, board)
        step.outcome = ssoSuspended
        step.message = "reconcile_stale_lease"
        pass.steps.add(step)
        continue
      # Host acknowledged: clear stale marker and continue if we hold the lease.
      entry.staleLease = none(ScheduleLeaseInfo)
      entry.resumeCondition = ""
      if entry.state == seSuspended:
        entry.state = seActive
        entry.suspensionReason = ""

    if acq.lost or not acq.acquired:
      step.outcome = ssoLeaseLost
      step.message = acq.message
      pass.steps.add(step)
      continue

    entry.lastLease = acq.lease
    entry.updatedAtMs = now
    board.entries[entry.id] = entry
    saveScheduleBoard(agent.session, board)

    # Heartbeat before advance
    var held = acq.lease
    try:
      heartbeatLease(store, entry.id, held, scheduleNowMs(options.clock), ttl)
      entry.lastLease = held

      # Reserve the declared cost before advancing, under the existing lease.
      # An interrupted or uncertain advance retains this charge.
      if costCeilingExceeded(entry):
        raise newException(ValueError, "cost_ceiling_exceeded")
      entry.envelope.costUsed += max(0, entry.envelope.costPerExecution)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
      let beforeInf = inferenceReserved(agent)
      let beforePosts = postsReserved(agent)
      let progress = await agent.advanceGoal(entry.goalId, toGoalAdvance(options.advance))
      let afterInf = inferenceReserved(agent)
      let afterPosts = postsReserved(agent)

      # Mission envelope accounting (real provider deltas; at least one inference slot per advance)
      let deltaInf = max(0, afterInf - beforeInf)
      let deltaPosts = max(0, afterPosts - beforePosts)
      entry.envelope.inferencesUsed += (if deltaInf > 0: deltaInf else: 1)
      entry.envelope.providerPostsUsed += deltaPosts
      inc entry.advancesUsed
      entry.updatedAtMs = scheduleNowMs(options.clock)
      entry.nextDueAtMs = entry.updatedAtMs + entry.intervalMs

      step.hasProgress = true
      step.progress = progress
      step.outcome = ssoAdvanced
      step.message = progress.message

      case progress.attainment
      of gaVerifiedSuccess:
        finishEntry(entry, "goal_verified", entry.updatedAtMs)
        step.outcome = ssoDone
        step.message = "goal_verified"
      of gaFailed:
        finishEntry(entry, "goal_failed", entry.updatedAtMs)
        step.outcome = ssoDone
        step.message = "goal_failed"
      of gaCancelled:
        finishEntry(entry, "goal_cancelled", entry.updatedAtMs)
        step.outcome = ssoDone
        step.message = "goal_cancelled"
      of gaSuspended:
        # Goal suspended mid-flight: keep schedule active for next due wake
        # unless resume demands host reconciliation.
        if progress.goal != nil and progress.goal.resumeCondition == "reconcile_interrupted_run":
          suspendEntry(entry, "goal_requires_reconciliation",
            "reconcile_interrupted_run", entry.updatedAtMs)
          step.outcome = ssoSuspended
          step.message = "reconcile_interrupted_run"
      else:
        discard

      if entry.state == seActive and costCeilingExceeded(entry):
        finishEntry(entry, "cost_ceiling_exceeded", entry.updatedAtMs)
        step.outcome = ssoDone
        step.message = "cost_ceiling_exceeded"
      elif entry.state == seActive and envelopeExhausted(entry):
        suspendEntry(entry, "budget_exhausted", "budget_exhausted", entry.updatedAtMs)
        step.outcome = ssoSuspended
        step.message = "budget_exhausted"
      elif entry.state == seActive and entry.maxAdvances > 0 and
          entry.advancesUsed >= entry.maxAdvances:
        finishEntry(entry, "max_advances_reached", entry.updatedAtMs)
        step.outcome = ssoDone
        step.message = "max_advances_reached"
      elif entry.state == seActive and entry.deadlineMs > 0 and
          entry.updatedAtMs >= entry.deadlineMs:
        finishEntry(entry, "deadline_exceeded", entry.updatedAtMs)
        step.outcome = ssoDone
        step.message = "deadline_exceeded"

      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
    except CatchableError as err:
      step.outcome = ssoError
      step.message = err.msg
      entry.updatedAtMs = scheduleNowMs(options.clock)
      board.entries[entry.id] = entry
      saveScheduleBoard(agent.session, board)
    finally:
      discard releaseLease(store, entry.id, ownerId)

    pass.steps.add(step)

  return pass

proc runScheduledSync*(
  agent: Agent,
  options: ScheduleRunConfig = defaultRunConfig()
): SchedulePassResult =
  waitFor agent.runScheduled(options)
