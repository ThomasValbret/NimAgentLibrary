## Opt-in ergonomic composition over the existing durable scheduler.
## Constructors never send an inference or start an implicit worker.
import std/[options, times, monotimes]
import ../agent
import ../runtime/errors
import ./api

export api

type AutonomyController* = ref object
  agent*: Agent
  goalId*: string
  scheduleId: string
  definition: ScheduleDefineOptions
  runOptions: ScheduleRunConfig

proc autonomyNow(c: AutonomyController): int64 =
  if c.definition.clock != nil: c.definition.clock()
  else: int64(epochTime() * 1000)

proc validateDefinition(definition: ScheduleDefineOptions) =
  if definition.intervalMs <= 0 or definition.deadlineMs <= 0 or
      definition.maxAdvances <= 0 or definition.maxInferences <= 0 or
      definition.maxProviderPosts <= 0 or definition.costPerExecution <= 0 or
      definition.costCeiling < definition.costPerExecution:
    raise newException(ValueError,
      "Autonomy needs a finite deadline, advance/inference/POST limits and positive cost envelope")

proc validateAgent(agent: Agent, definition: ScheduleDefineOptions) =
  validateDefinition(definition)
  requireSchedulerLeases()
  if agent == nil or agent.storage == nil or not (agent.storage of FileStorageBackend):
    raise newException(ValueError, "Autonomy requires FileStorageBackend")
  if not agent.security or (agent.mandateRequired and agent.mandateCheck == nil):
    raise newException(ValueError, "Autonomy preserves active security and existing mandates")
  if agent.config.maxSteps <= 0:
    raise newException(ValueError, "Autonomy requires a bounded run step count")
  agent.ensureProviderSendRegistry()
  if agent.config.maxProviderSends notin 1..definition.maxInferences or
      agent.config.maxProviderPosts notin 1..definition.maxProviderPosts:
    raise newException(ValueError, "Session inference/POST ceilings must be finite and no wider than mission limits")

proc autonomySchedule*(c: AutonomyController): Option[ScheduleEntry] =
  if c == nil or c.scheduleId.len == 0: return none(ScheduleEntry)
  c.agent.getSchedule(c.scheduleId)

proc autonomyActive*(c: AutonomyController): bool =
  let entry = c.autonomySchedule()
  entry.isSome and entry.get.state == seActive

proc requireExclusiveSchedule(c: AutonomyController) =
  for entry in c.agent.listSchedules():
    if entry.state != seDone and entry.id != c.scheduleId:
      raise newException(ValueError, "Use a dedicated session for this autonomy controller")

proc activateAutonomy*(c: AutonomyController): ScheduleEntry =
  ## One explicit host action to arm a dormant mission. Existing suspended or
  ## terminal entries are never replaced/restarted; use scheduler reconciliation.
  if c == nil: raise newException(ValueError, "Autonomy controller required")
  c.agent.requireModuleIdle()
  validateAgent(c.agent, c.definition)
  c.requireExclusiveSchedule()
  let existing = c.autonomySchedule()
  if existing.isSome:
    if existing.get.state != seActive:
      raise newException(ValueError, "Existing schedule requires host review; cannot silently restart")
    return existing.get
  if c.definition.deadlineMs <= c.autonomyNow():
    raise newException(ValueError, "Autonomy deadline already elapsed")
  result = c.agent.defineSchedule(c.goalId, c.definition)
  c.scheduleId = result.id

proc attachAutonomy*(agent: Agent, goalId: string, definition: ScheduleDefineOptions,
    runOptions = defaultRunConfig(), enabled = false): AutonomyController =
  ## For an existing goal or a reopened session. Reuses its durable schedule
  ## and refuses conflicting limits rather than resetting its allowance.
  validateAgent(agent, definition)
  agent.requireModuleIdle()
  if agent.getGoal(goalId).isNone:
    raise newException(ValueError, "Autonomy requires an existing explicit goal")
  if agent.getGoal(goalId).get.origin != goUserExplicit:
    raise newException(ValueError, "Autonomy requires an explicit user mission")
  result = AutonomyController(agent: agent, goalId: goalId, definition: definition,
    runOptions: runOptions)
  result.runOptions.clock = definition.clock
  result.runOptions.acknowledgeStaleLease = false
  for entry in agent.listSchedules():
    if entry.goalId != goalId: continue
    if result.scheduleId.len > 0:
      raise newException(ValueError, "Ambiguous existing schedules; host must inspect")
    if entry.deadlineMs != definition.deadlineMs or entry.intervalMs != definition.intervalMs or
        entry.maxAdvances != definition.maxAdvances or
        entry.envelope.maxInferences != definition.maxInferences or
        entry.envelope.maxProviderPosts != definition.maxProviderPosts or
        entry.envelope.costCeiling != definition.costCeiling or
        entry.envelope.costPerExecution != definition.costPerExecution:
      raise newException(ValueError, "Existing mission envelope differs; never reset or widen it")
    result.scheduleId = entry.id
  result.requireExclusiveSchedule()
  if enabled: discard result.activateAutonomy()

proc newAutonomousAgent*(name: string, options: AgentOptions, requested: string,
    definition: ScheduleDefineOptions, start = defaultGoalStartOptions(),
    runOptions = defaultRunConfig(), enabled = false): AutonomyController =
  ## Both forms share the same agent constructor and existing goal machinery.
  ## enabled=true registers a schedule, false registers only the durable goal.
  validateDefinition(definition)
  requireSchedulerLeases()
  if start.origin != goUserExplicit:
    raise newException(ValueError, "Autonomy requires an explicit user mission")
  var opts = options
  if opts.config.maxProviderSends == 0: opts.config.maxProviderSends = definition.maxInferences
  if opts.config.maxProviderPosts == 0: opts.config.maxProviderPosts = definition.maxProviderPosts
  let agent = buildAgent(name, opts)
  validateAgent(agent, definition)
  agent.requireModuleIdle()
  if agent.listGoals().len > 0:
    raise newException(ValueError, "Existing goals: reopen with attachAutonomy rather than create a new mission")
  for entry in agent.listSchedules():
    if entry.state != seDone:
      raise newException(ValueError, "Existing schedule: use attachAutonomy")
  let goal = agent.startGoal(requested, start)
  result = attachAutonomy(agent, goal.id, definition, runOptions, enabled)

proc tickAutonomy*(c: AutonomyController): Future[SchedulePassResult] {.async.} =
  ## One host-driven pass. Dormant/terminal/suspended means no dispatch.
  if c == nil: raise newException(ValueError, "Autonomy controller required")
  if not c.autonomyActive(): return SchedulePassResult()
  validateAgent(c.agent, c.definition)
  c.requireExclusiveSchedule()
  return await c.agent.runScheduled(c.runOptions)

proc runAutonomy*(c: AutonomyController, maxWaitMs = 60_000): Future[SchedulePassResult] {.async.} =
  ## Foreground convenience driver, not a second runtime. Each wake delegates to
  ## tickAutonomy; return on host action required, terminal state or wall wait
  ## bound. A host may invoke again later. Deadline is checked at wake boundaries.
  if c == nil or maxWaitMs <= 0: raise newException(ValueError, "Finite positive wall wait required")
  let stop = getMonoTime() + initDuration(milliseconds = maxWaitMs)
  while c.autonomyActive():
    if c.agent.runCancellation.cancellationRequested() or getMonoTime() >= stop: break
    let entry = c.autonomySchedule().get
    let now = c.autonomyNow()
    if entry.nextDueAtMs > now:
      if entry.deadlineMs <= now: break
      let waitMs = min(1000'i64, min(entry.nextDueAtMs - now,
        (stop - getMonoTime()).inMilliseconds))
      if waitMs <= 0: break
      await sleepAsync(int(waitMs))
      continue
    let pass = await c.tickAutonomy()
    result.ownerId = pass.ownerId
    result.atMs = pass.atMs
    result.steps.add(pass.steps)
    if pass.steps.len == 0: break
    let step = pass.steps[^1]
    if step.outcome != ssoAdvanced or
        (step.hasProgress and step.progress.attainment in {gaSuspended, gaUnverifiable}): break
