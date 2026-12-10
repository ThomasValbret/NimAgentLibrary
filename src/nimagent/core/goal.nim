## nimagent - Explicit, durable, revisable goals (Lot A1)
## =====================================================
## Thin lifecycle over existing Session / WorkingMemory.goal, ReAct (`runResult`),
## procedural `runTask`, EvidenceLedger and journal. Does not introduce a second
## runtime or journal of truth.
##
## Distinctions enforced by the API:
## - requested objective (immutable) vs strategy (revisable)
## - observation vs hypothesis
## - model final answer (`gaFinalAnswerReceived`) vs verified success (`gaVerifiedSuccess`)

import std/[json, options, strutils, tables, times, sysrand, sets]
import ../utils/async_compat
import ../providers/base
import ../memory/session
import ../runtime/[journal, errors]
import ../tools/[registry, permissions]
import ../context/evidence
import ./runtime
import ./execution
import ./procedure
import ./task_runtime
import ./run_result

export run_result, procedure, task_runtime

const
  GoalsFact* = "_nimagent.goals"
  GoalBoardSchemaVersion* = 2
  DefaultMaxStrategyRevisions* = 8
  RecordContradictionToolName* = "recordContradiction"
  ReviseStrategyToolName* = "reviseStrategy"
  SupplyGoalInformationToolName* = "supplyGoalInformation"

type
  GoalOrigin* = enum
    goUserExplicit = "user_explicit"
    goSystemProposed = "system_proposed"

  GoalPhase* = enum
    gpActive = "active"
    gpSuspended = "suspended"
    gpAwaitingInfo = "awaiting_info"
    gpFailed = "failed"
    gpCancelled = "cancelled"
    gpCompletedUnverified = "completed_unverified"
    gpVerified = "verified"

  GoalAttainment* = enum
    gaFinalAnswerReceived = "final_answer_received"
    gaProgressObserved = "progress_observed"
    gaVerifiedSuccess = "verified_success"
    gaUnverifiable = "unverifiable"
    gaSuspended = "suspended"
    gaFailed = "failed"
    gaCancelled = "cancelled"

  GoalHypothesis* = object
    id*: string
    text*: string
    valid*: bool
    invalidatedBy*: string

  GoalObservation* = object
    id*: string
    kind*: string
    summary*: string
    proofRefs*: seq[string]
    atMs*: int64
    supersedes*: seq[string]

  GoalStrategy* = object
    revision*: int
    planSummary*: string
    nextAction*: string
    hypotheses*: seq[GoalHypothesis]

  GoalCheckOutcome* = object
    reviewedActions*: seq[string] ## Host verifier explicitly clears these revision-checked actions for a new proposal.
    partial*: bool ## Verifier can identify completed work within a failed result.
    passed*: bool
    detail*: string
    proofRefs*: seq[string]
    unverifiable*: bool
    needsInformation*: string ## Missing input named by the host verifier.

  GoalRecord* = ref object
    id*: string
    requested*: string                 ## Immutable user/system request
    origin*: GoalOrigin
    successCriteria*: string
    constraints*: seq[string]
    phase*: GoalPhase
    transitionReason*: string
    strategy*: GoalStrategy
    observations*: seq[GoalObservation]
    openDependencies*: seq[string]
    resumeCondition*: string
    procedureId*: string
    taskId*: string
    journalRefs*: seq[string]
    createdAtMs*: int64
    updatedAtMs*: int64
    maxStrategyRevisions*: int
    revisionsUsed*: int
    active*: bool                      ## Bound as session WorkingMemory.goal when true
    enableModelMissionTools*: bool     ## Mission opt-in: model may call mission tools (D1)

  GoalVerifier* = proc(goal: GoalRecord, agent: Agent): GoalCheckOutcome {.closure.}

  GoalBoard* = object
    schemaVersion*: int
    goals*: OrderedTable[string, GoalRecord]
    activeGoalId*: string

  GoalProgress* = object
    goalId*: string
    attainment*: GoalAttainment
    message*: string
    goal*: GoalRecord
    run*: RunResult
    hasRun*: bool
    task*: TaskRunResult
    hasTask*: bool

  GoalStartOptions* = object
    successCriteria*: string
    constraints*: seq[string]
    origin*: GoalOrigin
    procedure*: Procedure
    policy*: TaskPolicy
    verifier*: GoalVerifier
    maxStrategyRevisions*: int
    makeActive*: bool
    enableModelMissionTools*: bool     ## Default false; never enables model tools alone

  GoalAdvanceOptions* = object
    procedure*: Procedure
    policy*: TaskPolicy
    verifier*: GoalVerifier
    stopAfterStep*: string
    baseDir*: string
    pauseOnCancellation*: bool ## Opt-in conversational goal pause, not task replay.
proc goalNowMs(): int64 =
  int64(epochTime() * 1000)

proc newGoalId(prefix: string = "goal"): string =
  result = prefix & "_"
  for b in urandom(16): result.add(toHex(b, 2))

proc defaultGoalStartOptions*(): GoalStartOptions =
  GoalStartOptions(
    origin: goUserExplicit,
    maxStrategyRevisions: DefaultMaxStrategyRevisions,
    makeActive: true,
    enableModelMissionTools: false
  )

proc emptyGoalBoard*(): GoalBoard =
  GoalBoard(schemaVersion: GoalBoardSchemaVersion, goals: initOrderedTable[string, GoalRecord]())

proc hypothesisToJson(h: GoalHypothesis): JsonNode =
  %*{
    "id": h.id,
    "text": h.text,
    "valid": h.valid,
    "invalidatedBy": h.invalidatedBy
  }

proc hypothesisFromJson(n: JsonNode): GoalHypothesis =
  GoalHypothesis(
    id: n{"id"}.getStr(""),
    text: n{"text"}.getStr(""),
    valid: n{"valid"}.getBool(true),
    invalidatedBy: n{"invalidatedBy"}.getStr("")
  )

proc observationToJson(o: GoalObservation): JsonNode =
  %*{
    "id": o.id,
    "kind": o.kind,
    "summary": o.summary,
    "proofRefs": o.proofRefs,
    "atMs": o.atMs,
    "supersedes": o.supersedes
  }

proc observationFromJson(n: JsonNode): GoalObservation =
  var proofs: seq[string] = @[]
  var supersedes: seq[string] = @[]
  if n.hasKey("proofRefs") and n["proofRefs"].kind == JArray:
    for x in n["proofRefs"]: proofs.add(x.getStr())
  if n.hasKey("supersedes") and n["supersedes"].kind == JArray:
    for x in n["supersedes"]: supersedes.add(x.getStr())
  GoalObservation(
    id: n{"id"}.getStr(""),
    kind: n{"kind"}.getStr(""),
    summary: n{"summary"}.getStr(""),
    proofRefs: proofs,
    atMs: n{"atMs"}.getBiggestInt(0),
    supersedes: supersedes
  )

proc strategyToJson(s: GoalStrategy): JsonNode =
  var hyps = newJArray()
  for h in s.hypotheses: hyps.add(hypothesisToJson(h))
  %*{
    "revision": s.revision,
    "planSummary": s.planSummary,
    "nextAction": s.nextAction,
    "hypotheses": hyps
  }

proc strategyFromJson(n: JsonNode): GoalStrategy =
  var hyps: seq[GoalHypothesis] = @[]
  if n.hasKey("hypotheses") and n["hypotheses"].kind == JArray:
    for x in n["hypotheses"]: hyps.add(hypothesisFromJson(x))
  GoalStrategy(
    revision: n{"revision"}.getInt(0),
    planSummary: n{"planSummary"}.getStr(""),
    nextAction: n{"nextAction"}.getStr(""),
    hypotheses: hyps
  )

proc goalToJson*(g: GoalRecord): JsonNode =
  var obs = newJArray()
  for o in g.observations: obs.add(observationToJson(o))
  %*{
    "id": g.id,
    "requested": g.requested,
    "origin": $g.origin,
    "successCriteria": g.successCriteria,
    "constraints": g.constraints,
    "phase": $g.phase,
    "transitionReason": g.transitionReason,
    "strategy": strategyToJson(g.strategy),
    "observations": obs,
    "openDependencies": g.openDependencies,
    "resumeCondition": g.resumeCondition,
    "procedureId": g.procedureId,
    "taskId": g.taskId,
    "journalRefs": g.journalRefs,
    "createdAtMs": g.createdAtMs,
    "updatedAtMs": g.updatedAtMs,
    "maxStrategyRevisions": g.maxStrategyRevisions,
    "revisionsUsed": g.revisionsUsed,
    "active": g.active,
    "enableModelMissionTools": g.enableModelMissionTools
  }

proc parseGoalOrigin(s: string): GoalOrigin =
  for o in GoalOrigin:
    if $o == s: return o
  raise newException(ValueError, "Unknown goal origin")

proc parseGoalPhase(s: string): GoalPhase =
  for p in GoalPhase:
    if $p == s: return p
  raise newException(ValueError, "Unknown goal phase")

proc goalFromJson*(n: JsonNode): GoalRecord =
  var constraints: seq[string] = @[]
  var deps: seq[string] = @[]
  var jrefs: seq[string] = @[]
  var obs: seq[GoalObservation] = @[]
  if n.hasKey("constraints") and n["constraints"].kind == JArray:
    for x in n["constraints"]: constraints.add(x.getStr())
  if n.hasKey("openDependencies") and n["openDependencies"].kind == JArray:
    for x in n["openDependencies"]: deps.add(x.getStr())
  if n.hasKey("journalRefs") and n["journalRefs"].kind == JArray:
    for x in n["journalRefs"]: jrefs.add(x.getStr())
  if n.hasKey("observations") and n["observations"].kind == JArray:
    for x in n["observations"]: obs.add(observationFromJson(x))
  GoalRecord(
    id: n{"id"}.getStr(""),
    requested: n{"requested"}.getStr(""),
    origin: parseGoalOrigin(n{"origin"}.getStr($goUserExplicit)),
    successCriteria: n{"successCriteria"}.getStr(""),
    constraints: constraints,
    phase: parseGoalPhase(n{"phase"}.getStr($gpActive)),
    transitionReason: n{"transitionReason"}.getStr(""),
    strategy: strategyFromJson(n{"strategy"}),
    observations: obs,
    openDependencies: deps,
    resumeCondition: n{"resumeCondition"}.getStr(""),
    procedureId: n{"procedureId"}.getStr(""),
    taskId: n{"taskId"}.getStr(""),
    journalRefs: jrefs,
    createdAtMs: n{"createdAtMs"}.getBiggestInt(0),
    updatedAtMs: n{"updatedAtMs"}.getBiggestInt(0),
    maxStrategyRevisions: n{"maxStrategyRevisions"}.getInt(DefaultMaxStrategyRevisions),
    revisionsUsed: n{"revisionsUsed"}.getInt(0),
    active: n{"active"}.getBool(false),
    enableModelMissionTools: n{"enableModelMissionTools"}.getBool(false)
  )

proc boardToJson*(board: GoalBoard): JsonNode =
  var goals = newJObject()
  for id, g in board.goals.pairs:
    goals[id] = goalToJson(g)
  %*{
    "schemaVersion": board.schemaVersion,
    "activeGoalId": board.activeGoalId,
    "goals": goals
  }

proc migrateV1Timestamp(value: int64): int64 =
  # v1 wrote the bit pattern of a float containing milliseconds.
  if value > 253402300799999'i64:
    let ms = cast[float64](value)
    if ms >= 0 and ms <= 253402300799999.0: return int64(ms)
    raise newException(ValueError, "Invalid v1 goal timestamp")
  value

proc boardFromJson*(n: JsonNode): GoalBoard =
  result = emptyGoalBoard()
  if n == nil or n.kind != JObject or n{"goals"} == nil or n["goals"].kind != JObject:
    raise newException(ValueError, "Malformed goal board")
  let version = n{"schemaVersion"}.getInt(1)
  if version notin [1, GoalBoardSchemaVersion]:
    raise newException(ValueError, "Unsupported goal board schema")
  result.activeGoalId = n{"activeGoalId"}.getStr("")
  if n.hasKey("goals") and n["goals"].kind == JObject:
    for id, gnode in n["goals"].pairs:
      let g = goalFromJson(gnode)
      if version == 1:
        g.createdAtMs = migrateV1Timestamp(g.createdAtMs)
        g.updatedAtMs = migrateV1Timestamp(g.updatedAtMs)
        for o in g.observations.mitems: o.atMs = migrateV1Timestamp(o.atMs)
        if g.phase == gpActive and g.taskId.len == 0:
          # v1 had no write-ahead association. A first advance might have
          # produced an effect immediately before a crash.
          g.phase = gpSuspended
          g.transitionReason = "legacy_advance_unknown"
          g.resumeCondition = "reconcile_interrupted_run"
      if g.id.len == 0: g.id = id
      if g.id != id: raise newException(ValueError, "Goal key mismatch")
      result.goals[g.id] = g

proc loadGoalBoard*(session: Session): GoalBoard =
  if session == nil: return emptyGoalBoard()
  let raw = session.getFact(GoalsFact)
  if raw.strip().len == 0: return emptyGoalBoard()
  try:
    return boardFromJson(parseJson(raw))
  except CatchableError:
    raise newException(ValueError, "Session goal board is malformed; restore intact session storage.")

proc saveGoalBoard*(session: Session, board: GoalBoard) =
  if session == nil: return
  session.setFact(GoalsFact, $boardToJson(board))

proc getGoal*(agent: Agent, goalId: string): Option[GoalRecord] =
  if agent == nil or agent.session == nil: return none(GoalRecord)
  let board = loadGoalBoard(agent.session)
  if board.goals.hasKey(goalId): return some(board.goals[goalId])
  none(GoalRecord)

proc listGoals*(agent: Agent): seq[GoalRecord] =
  result = @[]
  if agent == nil or agent.session == nil: return
  let board = loadGoalBoard(agent.session)
  for _, g in board.goals.pairs:
    result.add(g)

proc bindRequestedGoalToSession*(agent: Agent, goal: GoalRecord) =
  ## Session WorkingMemory.goal always mirrors the requested objective, never the strategy.
  if agent == nil or agent.session == nil or goal == nil: return
  if goal.requested.len > 0:
    agent.session.setGoal(goal.requested)
  # Goal-specific constraints are projected by composeGoalPrompt.

proc transitionGoal*(goal: GoalRecord, phase: GoalPhase, reason: string) =
  goal.phase = phase
  goal.transitionReason = reason
  goal.updatedAtMs = goalNowMs()

proc appendObservation*(goal: GoalRecord, kind, summary: string, proofRefs: seq[string] = @[],
    supersedes: seq[string] = @[]): GoalObservation =
  let obs = GoalObservation(
    id: "obs_" & $goalNowMs() & "_" & $goal.observations.len,
    kind: kind,
    summary: summary,
    proofRefs: proofRefs,
    atMs: goalNowMs(),
    supersedes: supersedes
  )
  goal.observations.add(obs)
  goal.updatedAtMs = goalNowMs()
  obs

proc reviseStrategy*(goal: GoalRecord, planSummary, nextAction: string,
    invalidateHypothesisIds: seq[string] = @[], newHypothesis: string = ""): bool =
  ## Revises strategy without altering `requested`. Returns false when revision limit hit.
  for hid in invalidateHypothesisIds:
    for i in 0 ..< goal.strategy.hypotheses.len:
      if goal.strategy.hypotheses[i].id == hid or goal.strategy.hypotheses[i].text == hid:
        goal.strategy.hypotheses[i].valid = false
        goal.strategy.hypotheses[i].invalidatedBy = "contradiction"
  if goal.revisionsUsed >= goal.maxStrategyRevisions:
    return false
  if newHypothesis.len > 0:
    goal.strategy.hypotheses.add(GoalHypothesis(
      id: "hyp_" & $goal.strategy.hypotheses.len,
      text: newHypothesis,
      valid: true
    ))
  inc goal.strategy.revision
  inc goal.revisionsUsed
  goal.strategy.planSummary = planSummary
  goal.strategy.nextAction = nextAction
  goal.updatedAtMs = goalNowMs()
  true

proc composeGoalPrompt(goal: GoalRecord): string =
  var parts: seq[string] = @[]
  parts.add("Requested objective (immutable): " & goal.requested)
  if goal.successCriteria.len > 0:
    parts.add("Success criteria: " & goal.successCriteria)
  if goal.constraints.len > 0:
    parts.add("Constraints: " & goal.constraints.join("; "))
  if goal.strategy.planSummary.len > 0:
    parts.add("Current strategy (revisable, revision " & $goal.strategy.revision & "): " &
      goal.strategy.planSummary)
  if goal.strategy.nextAction.len > 0:
    parts.add("Next intended action: " & goal.strategy.nextAction)
  var validHyps: seq[string] = @[]
  for h in goal.strategy.hypotheses:
    if h.valid: validHyps.add(h.text)
  if validHyps.len > 0:
    parts.add("Active hypotheses: " & validHyps.join("; "))
  if goal.observations.len > 0:
    var lines: seq[string] = @[]
    var superseded = initHashSet[string]()
    for o in goal.observations:
      for id in o.supersedes: superseded.incl(id)
    # Select the last five *current* observations, not the last five raw slots.
    # Proposals have no host authority and do not enter the mission prompt.
    for i in countdown(goal.observations.high,0):
      let o = goal.observations[i]
      if o.id in superseded or o.kind == "model_information_proposal": continue
      lines.insert("- [" & o.kind & "] " & o.summary,0)
      if lines.len >= 5: break
    if lines.len > 0: parts.add("Recent observations:\n" & lines.join("\n"))
  if goal.resumeCondition.len > 0:
    parts.add("Resume condition: " & goal.resumeCondition)
  if goal.observations.len>0 and goal.observations[^1].kind=="host_intervention":
    parts.add("Address the latest host intervention explicitly, then pursue the unchanged objective within its existing authority.")
  parts.add("Pursue the requested objective. Do not replace it with a different mandate.")
  parts.join("\n")

proc mapRunToAttainment(run: RunResult, verified: bool, unverifiable: bool): GoalAttainment =
  if run.code == "run_cancelled": return gaCancelled
  if verified: return gaVerifiedSuccess
  if unverifiable: return gaUnverifiable
  case run.status
  of rsCompleted: gaFinalAnswerReceived
  of rsPartial: gaProgressObserved
  of rsSuspended: gaSuspended
  of rsBlocked: gaSuspended
  of rsFailed: gaFailed

proc mapTaskToAttainment(task: TaskRunResult): GoalAttainment =
  case task.status
  of tosCompleted:
    if task.businessStatus == bcsFailed: gaFailed
    elif task.businessStatus == bcsPassed: gaVerifiedSuccess
    else: gaFinalAnswerReceived  ## completed without separate domain check
  of tosSuspended: gaSuspended
  of tosNeedsReconciliation: gaSuspended
  of tosFailed: gaFailed

proc applyAttainmentPhase(goal: GoalRecord, attainment: GoalAttainment, reason: string) =
  case attainment
  of gaVerifiedSuccess: transitionGoal(goal, gpVerified, reason)
  of gaFinalAnswerReceived: transitionGoal(goal, gpCompletedUnverified, reason)
  of gaProgressObserved: transitionGoal(goal, gpActive, reason)
  of gaUnverifiable: transitionGoal(goal, gpCompletedUnverified, reason)
  of gaSuspended: transitionGoal(goal, gpSuspended, reason)
  of gaFailed: transitionGoal(goal, gpFailed, reason)
  of gaCancelled: transitionGoal(goal, gpCancelled, reason)

proc startGoal*(
  agent: Agent,
  requested: string,
  options: GoalStartOptions = defaultGoalStartOptions()
): GoalRecord =
  ## Registers an explicit goal. String-only callers get sane defaults.
  ## System-proposed goals (`goSystemProposed`) are recorded but do not grant
  ## external-effect mandates beyond existing tool permissions.
  if agent == nil:
    raise newException(ValueError, "startGoal requires an Agent")
  if agent.session == nil:
    raise newException(ValueError, "startGoal requires an agent session")
  let text = requested.strip()
  if text.len == 0:
    raise newException(ValueError, "startGoal requires a non-empty requested objective")
  if agent.session.advancingGoal or agent.session.isSessionRunBusy:
    raise newException(ValueError, "Session is busy")
  var board = loadGoalBoard(agent.session)
  let now = goalNowMs()
  let g = GoalRecord(
    id: newGoalId(),
    requested: text,
    origin: options.origin,
    successCriteria: options.successCriteria.strip(),
    constraints: options.constraints,
    phase: gpActive,
    transitionReason: "started",
    strategy: GoalStrategy(revision: 0, planSummary: "", nextAction: "assess"),
    observations: @[],
    openDependencies: @[],
    resumeCondition: "",
    procedureId: (if options.procedure != nil: options.procedure.id else: ""),
    taskId: "",
    journalRefs: @[],
    createdAtMs: now,
    updatedAtMs: now,
    maxStrategyRevisions: (if options.maxStrategyRevisions > 0: options.maxStrategyRevisions
      else: DefaultMaxStrategyRevisions),
    revisionsUsed: 0,
    active: options.makeActive,
    enableModelMissionTools: options.enableModelMissionTools
  )
  if options.origin == goSystemProposed:
    g.active = false
    g.resumeCondition = "host starts an explicit goal"
    transitionGoal(g, gpAwaitingInfo, "proposal_requires_host_mandate")
  elif options.makeActive:
    for id, existing in board.goals.mpairs:
      existing.active = false
    board.activeGoalId = g.id
    agent.session.workingMemory.goal = g.requested
  board.goals[g.id] = g
  saveGoalBoard(agent.session, board)
  if agent.journal != nil:
    let ev = agent.journal.emitEvent(
      kind = jekRunStarted,
      runId = g.id,
      message = "goal_started",
      attributes = %*{
        "goalId": g.id,
        "origin": $g.origin,
        "procedureId": g.procedureId
      }
    )
    discard ev
  g

proc cancelGoal*(agent: Agent, goalId: string, reason: string = "cancelled_by_host"): GoalProgress =
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "cancelGoal requires an agent session")
  if agent.session.advancingGoal or agent.session.isSessionRunBusy:
    raise newException(ValueError, "Session is busy")
  var board = loadGoalBoard(agent.session)
  if not board.goals.hasKey(goalId):
    raise newException(ValueError, "Unknown goalId: " & goalId)
  let g = board.goals[goalId]
  if g.phase != gpCancelled:
    transitionGoal(g, gpCancelled, reason)
    discard appendObservation(g, "cancellation", reason)
    board.goals[goalId] = g
    saveGoalBoard(agent.session, board)
  GoalProgress(
    goalId: goalId,
    attainment: gaCancelled,
    message: reason,
    goal: g
  )

proc missionModelMayMutateGoal*(session: Session, goalId: string): bool =
  ## Model mission tools may mutate while their owning goal advance is in flight.
  ## Host-side Goal APIs still require a fully idle session.
  if session == nil or goalId.strip.len == 0:
    return false
  if not session.advancingGoal and not session.isSessionRunBusy:
    return true
  session.advancingGoal and session.advancingGoalId == goalId

proc recordContradiction*(
  agent: Agent,
  goalId: string,
  hypothesisIdOrText: string,
  observationSummary: string,
  nextAction: string = "reassess",
  fromMissionModelTool: bool = false
): GoalProgress =
  ## Invalidates a hypothesis and revises strategy; requested objective unchanged.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "recordContradiction requires an agent session")
  if agent.session.advancingGoal or agent.session.isSessionRunBusy:
    if not (fromMissionModelTool and missionModelMayMutateGoal(agent.session, goalId)):
      raise newException(ValueError, "Session is busy")
  var board = loadGoalBoard(agent.session)
  if not board.goals.hasKey(goalId):
    raise newException(ValueError, "Unknown goalId: " & goalId)
  let g = board.goals[goalId]
  if g.phase == gpCancelled:
    return GoalProgress(goalId: goalId, attainment: gaCancelled, message: g.transitionReason, goal: g)
  discard appendObservation(g, "contradiction", observationSummary)
  let ok = reviseStrategy(g, planSummary = "Hypothesis contradicted; strategy revised",
    nextAction = nextAction, invalidateHypothesisIds = @[hypothesisIdOrText])
  if not ok:
    transitionGoal(g, gpSuspended, "max_strategy_revisions")
    g.resumeCondition = "host raises revision ceiling or supplies new evidence"
    board.goals[goalId] = g
    saveGoalBoard(agent.session, board)
    return GoalProgress(goalId: goalId, attainment: gaSuspended,
      message: "Strategy revision limit reached", goal: g)
  transitionGoal(g, gpActive, "strategy_revised_after_contradiction")
  board.goals[goalId] = g
  saveGoalBoard(agent.session, board)
  GoalProgress(goalId: goalId, attainment: gaProgressObserved,
    message: "Strategy revised after contradiction", goal: g)

proc supplyGoalInformation*(
  agent: Agent,
  goalId, observation: string,
  fromMissionModelTool: bool = false
): GoalRecord =
  ## Only the host supplies the missing fact and releases a waiting goal.
  ## The model may record a proposal, never a host-authenticated observation.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "An idle goal session is required")
  if agent.session.advancingGoal or agent.session.isSessionRunBusy:
    if not (fromMissionModelTool and missionModelMayMutateGoal(agent.session, goalId)):
      raise newException(ValueError, "An idle goal session is required")
  var board = loadGoalBoard(agent.session)
  if goalId notin board.goals or observation.strip.len == 0:
    raise newException(ValueError, "A known goal and a non-empty observation are required")
  result = board.goals[goalId]
  if result.origin != goUserExplicit or result.phase != gpAwaitingInfo:
    raise newException(ValueError, "Goal is not awaiting information")
  if fromMissionModelTool:
    if observation.len > 8192:
      raise newException(ValueError, "Model information proposal exceeds byte limit")
    discard appendObservation(result, "model_information_proposal", observation.strip)
    saveGoalBoard(agent.session, board)
    return
  discard appendObservation(result, "host_information", observation.strip)
  result.resumeCondition = ""
  transitionGoal(result, gpActive, "information_received")
  saveGoalBoard(agent.session, board)

proc goalInterventionReady*(agent:Agent,goalId:string):bool =
  if agent==nil or agent.session==nil or agent.session.advancingGoal or
      agent.session.isSessionRunBusy or agent.runCancellation.cancellationRequested() or
      (agent.journal!=nil and agent.journal.indeterminateActions().len>0): return false
  let g=agent.getGoal(goalId)
  g.isSome and g.get.origin==goUserExplicit and g.get.phase==gpSuspended and
    g.get.resumeCondition=="operator_intervention_required" and
    g.get.procedureId.len==0 and g.get.taskId.len==0

proc supplyGoalIntervention*(agent:Agent,goalId,observation:string):GoalRecord =
  ## Trusted host only. Does not grant permission, reconcile effects, change
  ## the requested objective, or resume a procedure checkpoint.
  if not agent.goalInterventionReady(goalId):
    raise newException(ValueError,"Goal is not safely paused for operator intervention")
  if observation.strip.len==0 or observation.len>4095 or '\0' in observation:
    raise newException(ValueError,"Invalid goal intervention")
  var board=loadGoalBoard(agent.session)
  result=board.goals[goalId]
  discard appendObservation(result,"host_intervention",observation.strip)
  result.resumeCondition=""
  transitionGoal(result,gpActive,"operator_information_received")
  saveGoalBoard(agent.session,board)

proc markStaleProof*(
  agent: Agent,
  goalId: string,
  proofRef: string,
  ledger: EvidenceLedger
): GoalProgress =
  ## A prior conclusion tied to a revised source must not remain current proof.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "markStaleProof requires an agent session")
  if agent.session.advancingGoal or agent.session.isSessionRunBusy:
    raise newException(ValueError, "Session is busy")
  var board = loadGoalBoard(agent.session)
  if not board.goals.hasKey(goalId):
    raise newException(ValueError, "Unknown goalId: " & goalId)
  let g = board.goals[goalId]
  var superseded: seq[string] = @[]
  for o in g.observations:
    if proofRef in o.proofRefs:
      superseded.add(o.id)
  discard appendObservation(g, "stale_proof",
    "Proof '" & proofRef & "' no longer current",
    proofRefs = @[proofRef], supersedes = superseded)
  if ledger != nil:
    discard observeSourceRevision(ledger, EvidenceFragmentMeta(
      fragmentId: proofRef,
      sourceUri: proofRef,
      revision: "stale-for-goal-" & $goalNowMs(),
      scope: "goal",
      dataSubject: goalId
    ), agent.session)
  if superseded.len > 0 and g.phase == gpVerified:
    transitionGoal(g, gpActive, "proof_stale_requires_reverification")
  board.goals[goalId] = g
  saveGoalBoard(agent.session, board)
  GoalProgress(goalId: goalId, attainment: gaProgressObserved,
    message: "Stale proof invalidated", goal: g)

proc advanceGoalInternal(
  agent: Agent,
  goalId: string,
  options: GoalAdvanceOptions = GoalAdvanceOptions()
): Future[GoalProgress] {.async.} =
  ## One bounded autonomy step: context → existing ReAct/procedure → evaluate → revise/stop.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "advanceGoal requires an agent session")
  if agent.session.advancingGoal or agent.session.isSessionRunBusy:
    raise newException(ValueError, "Session is busy")
  var board = loadGoalBoard(agent.session)
  if not board.goals.hasKey(goalId):
    raise newException(ValueError, "Unknown goalId: " & goalId)
  var g = board.goals[goalId]

  if g.phase == gpCancelled:
    return GoalProgress(goalId: goalId, attainment: gaCancelled,
      message: g.transitionReason, goal: g)

  if g.taskId.len > 0:
    for other in board.goals.values:
      if other.id != g.id and other.taskId == g.taskId:
        transitionGoal(g, gpSuspended, "ambiguous_goal_checkpoint")
        g.resumeCondition = "host must disambiguate the shared historical task"
        saveGoalBoard(agent.session, board)
        return GoalProgress(goalId: g.id, attainment: gaSuspended, goal: g, message: g.transitionReason)

  if g.phase == gpVerified:
    return GoalProgress(goalId: goalId, attainment: gaVerifiedSuccess,
      message: "Already verified", goal: g)

  if g.phase == gpCompletedUnverified:
    let unverifiable = g.observations.len > 0 and g.observations[^1].kind == "unverifiable"
    return GoalProgress(goalId: goalId, goal: g, message: g.transitionReason,
      attainment: (if unverifiable: gaUnverifiable else: gaFinalAnswerReceived))
  if g.phase == gpFailed:
    return GoalProgress(goalId: goalId, goal: g, message: g.transitionReason, attainment: gaFailed)
  if g.origin == goSystemProposed or g.phase == gpAwaitingInfo or
      g.resumeCondition in ["reconcile_interrupted_run","operator_intervention_required"]:
    return GoalProgress(goalId: goalId, goal: g, message: g.resumeCondition, attainment: gaSuspended)
  if g.transitionReason == "max_strategy_revisions" and g.revisionsUsed >= g.maxStrategyRevisions:
    transitionGoal(g, gpSuspended, "max_strategy_revisions")
    board.goals[goalId] = g
    saveGoalBoard(agent.session, board)
    return GoalProgress(goalId: goalId, attainment: gaSuspended,
      message: "Strategy revision limit reached", goal: g)

  agent.session.advancingGoal = true
  agent.session.advancingGoalId = goalId
  defer:
    agent.session.advancingGoalId = ""
    agent.session.advancingGoal = false
  for id, item in board.goals.mpairs: item.active = id == goalId
  board.activeGoalId = goalId
  bindRequestedGoalToSession(agent, g)

  let procedure =
    if options.procedure != nil: options.procedure
    else: nil

  if procedure != nil or g.procedureId.len > 0:
    if procedure == nil:
      raise newException(ValueError, "advanceGoal for procedure-bound goal requires options.procedure")
    if g.procedureId.len > 0 and procedure.id != g.procedureId:
      raise newException(ValueError, "Procedure id mismatch for goal")
    g.procedureId = procedure.id
    var taskState: TaskState = nil
    if g.taskId.len == 0:
      taskState = newTaskState(procedure, taskId = g.id, goalOverride = g.requested,
        budget = initTaskBudget(maxSteps = (if agent.config.maxSteps > 0:
          max(12, agent.config.maxSteps) else: 24)))
      g.taskId = taskState.taskId
      saveGoalBoard(agent.session, board)
    else:
      var recovered = recoverTaskState(agent, procedure, options.baseDir, g.id)
      # Historical v1 boards used the session's single checkpoint slot.
      if recovered.isNone and agent.session.getFact("_nimagent.goalTask." & g.id).len == 0:
        recovered = recoverTaskState(agent, procedure, options.baseDir)
      if recovered.isNone or recovered.get.taskId != g.taskId:
        transitionGoal(g, gpSuspended, "goal_checkpoint_requires_reconciliation")
        saveGoalBoard(agent.session, board)
        return GoalProgress(goalId: g.id, attainment: gaSuspended, goal: g, message: g.transitionReason)
      taskState = recovered.get
    taskState.goalCheckpointId = g.id
    let task = await agent.runTask(
      procedure,
      policy = options.policy,
      state = taskState,
      stopAfterStep = options.stopAfterStep
    )
    g.taskId = task.taskId
    if agent.journal != nil and task.runId.len > 0:
      g.journalRefs.add(task.runId)
    var attainment = mapTaskToAttainment(task)
    var proofs: seq[string]
    if task.primaryArtifactRef.len > 0: proofs.add(task.primaryArtifactRef)
    for attempt in task.state.stepAttempts:
      if attempt.verified and not attempt.superseded and attempt.actionId.len > 0:
        proofs.add(attempt.actionId)
    if proofs.len == 0 and task.runId.len > 0: proofs.add(task.runId)
    if attainment == gaVerifiedSuccess:
      for obs in g.observations:
        if obs.kind == "stale_proof":
          for reference in obs.proofRefs:
            if reference in proofs: attainment = gaUnverifiable
    discard appendObservation(g, (if attainment == gaUnverifiable: "unverifiable" else: "task_run"), task.summary, proofRefs = proofs)
    applyAttainmentPhase(g, attainment, task.summary)
    if task.status in {tosSuspended, tosNeedsReconciliation}:
      g.resumeCondition = (if task.state != nil and task.state.suspension.isSome:
        task.state.suspension.get().reason else: "task_suspended")
    # Task sync may copy Procedure.goal into WorkingMemory; restore the requested objective.
    bindRequestedGoalToSession(agent, g)
    board.goals[goalId] = g
    saveGoalBoard(agent.session, board)
    return GoalProgress(
      goalId: goalId, attainment: attainment, message: task.summary, goal: g,
      task: task, hasTask: true
    )

  # Conversational / ReAct path — reuses execution.runResult, no second loop.
  let prompt = composeGoalPrompt(g)
  transitionGoal(g, gpSuspended, "advance_in_flight")
  g.resumeCondition = "reconcile_interrupted_run"
  saveGoalBoard(agent.session, board)
  if agent.journal != nil and agent.journal.indeterminateActions().len > 0:
    return GoalProgress(goalId: g.id, attainment: gaSuspended, goal: g, message: g.resumeCondition)
  let eventStart = if agent.journal != nil: agent.journal.events.len else: 0
  let run = await agent.runResult(prompt)
  # D1 mission model tools may have mutated `_nimagent.goals` during the run.
  # Reload before post-run observation / verification so we do not clobber them.
  board = loadGoalBoard(agent.session)
  if goalId in board.goals:
    g = board.goals[goalId]
  var effectNeedsReview = false
  var reviewableActions: seq[string]
  var unreviewableEffect = false
  if agent.journal != nil:
    for idx in eventStart ..< agent.journal.events.len:
      let event = agent.journal.events[idx]
      if event.runId == run.runId and event.kind in {jekToolCompleted, jekToolDenied, jekToolFailed}:
        if event.kind in {jekToolCompleted, jekToolFailed}:
          let name = event.attributes{"toolName"}.getStr
          if not agent.tools.hasTool(name):
            effectNeedsReview = true
            unreviewableEffect = true
          else:
            let perms = agent.tools.getTool(name).permissions
            if tpReadOnly notin perms or perms * {tpWriteOnly, tpShell, tpDangerous} != {}:
              effectNeedsReview = true
              if event.kind == jekToolCompleted and agent.tools.getTool(name).revisionCheckedWrite and event.actionId.len > 0:
                reviewableActions.add(event.actionId)
              else:
                unreviewableEffect = true
        discard appendObservation(g, $event.kind, event.message[0 ..< min(200, event.message.len)],
          proofRefs = @[event.actionId])
  if run.code == "tool_outcome_unknown" or
      (effectNeedsReview and run.status != rsCompleted) or
      (agent.journal != nil and agent.journal.indeterminateActions().len > 0):
    if run.runId.len > 0: g.journalRefs.add(run.runId)
    saveGoalBoard(agent.session, board)
    return GoalProgress(goalId: g.id, attainment: gaSuspended, goal: g, run: run,
      hasRun: true, message: g.resumeCondition)
  if options.pauseOnCancellation and run.code=="run_cancelled" and g.origin==goUserExplicit:
    if run.runId.len>0: g.journalRefs.add(run.runId)
    transitionGoal(g,gpSuspended,"operator_pause")
    g.resumeCondition="operator_intervention_required"
    discard appendObservation(g,"operator_pause","Run returned after cancellation; awaiting host information")
    board.goals[goalId]=g
    saveGoalBoard(agent.session,board)
    return GoalProgress(goalId:g.id,attainment:gaSuspended,goal:g,run:run,
      hasRun:true,message:g.resumeCondition)
  g.resumeCondition = ""
  transitionGoal(g, gpActive, "run_returned")
  if agent.journal != nil and run.runId.len > 0:
    g.journalRefs.add(run.runId)
  let textPreview =
    if run.text.len <= 200: run.text
    else: run.text[0 .. 199]
  discard appendObservation(g, "run_result",
    "status=" & $run.status & " text=" & textPreview,
    proofRefs = (if run.manifestId.len > 0: @[run.manifestId] else: @[]))

  var verified = false
  var unverifiable = false
  var detail = run.message
  if options.verifier != nil and run.status == rsCompleted:
    let check = options.verifier(g, agent)
    if check.needsInformation.strip.len > 0 and not effectNeedsReview:
      if agent.behavior != nil and agent.behavior.verifierResult != nil:
        agent.behavior.verifierResult(agent,run.runId,"clarification",check.proofRefs)
      transitionGoal(g, gpAwaitingInfo, "missing_information")
      g.resumeCondition = check.needsInformation.strip
      discard appendObservation(g, "missing_information", g.resumeCondition)
      saveGoalBoard(agent.session, board)
      return GoalProgress(goalId: goalId, attainment: gaSuspended, message: g.resumeCondition,
        goal: g, hasRun: true, run: run)
    var stale = initHashSet[string]()
    for obs in g.observations:
      if obs.kind == "stale_proof":
        for reference in obs.proofRefs: stale.incl(reference)
    var currentProof = false
    for reference in check.proofRefs:
      if reference.strip.len > 0: currentProof = true
      if reference in stale:
        currentProof = false
        break
    if agent.behavior != nil and agent.behavior.verifierResult != nil:
      let verdict = if check.unverifiable or (check.passed and not currentProof): "unverifiable"
                    elif check.passed: "passed"
                    elif check.partial: "partial"
                    else: "failed"
      agent.behavior.verifierResult(agent,run.runId,verdict,check.proofRefs)
    if check.unverifiable or (check.passed and not currentProof):
      discard appendObservation(g, "unverifiable", check.detail)
      unverifiable = true
      detail = check.detail
    elif check.passed:
      verified = true
      detail = check.detail
      discard appendObservation(g, "verification", check.detail, proofRefs = check.proofRefs)
    else:
      # Failed verification is progress + optional strategy revision, not silent success.
      discard appendObservation(g, "verification_failed", check.detail, proofRefs = check.proofRefs)
      var cleared = currentProof and not unreviewableEffect and reviewableActions.len > 0
      for id in reviewableActions:
        if id notin check.reviewedActions or id in stale: cleared = false
      if effectNeedsReview and not cleared:
        transitionGoal(g, gpSuspended, "effect_requires_host_verification")
        g.resumeCondition = "reconcile_interrupted_run"
        saveGoalBoard(agent.session, board)
        return GoalProgress(goalId: goalId, attainment: gaSuspended, message: check.detail,
          goal: g, hasRun: true, run: run)
      if effectNeedsReview and cleared:
        discard appendObservation(g,"reviewed_effects","Host verified the effects before revision",reviewableActions)
      let revised = reviseStrategy(g, "Verification failed; revise approach", "retry_with_tools",
        newHypothesis = "previous answer insufficient: " & check.detail)
      if not revised:
        transitionGoal(g, gpSuspended, "max_strategy_revisions")
        board.goals[goalId] = g
        saveGoalBoard(agent.session, board)
        return GoalProgress(goalId: goalId, attainment: gaSuspended,
          message: "Verification failed and revision limit reached", goal: g, run: run, hasRun: true)
      transitionGoal(g, gpActive, "verification_requires_revision")
      board.goals[goalId] = g
      saveGoalBoard(agent.session, board)
      return GoalProgress(goalId: goalId, attainment: gaProgressObserved,
        message: check.detail, goal: g, run: run, hasRun: true)

  let attainment = mapRunToAttainment(run, verified, unverifiable)
  applyAttainmentPhase(g, attainment, detail)
  if attainment == gaSuspended:
    g.resumeCondition = run.message
  board.goals[goalId] = g
  saveGoalBoard(agent.session, board)
  return GoalProgress(
    goalId: goalId, attainment: attainment, message: detail, goal: g,
    run: run, hasRun: true
  )

proc advanceGoal*(
  agent: Agent,
  goalId: string,
  options: GoalAdvanceOptions = GoalAdvanceOptions()
): Future[GoalProgress] {.async.} =
  result=await advanceGoalInternal(agent,goalId,options)
  # Internal defer released advancingGoal. Do not send duplicate events for
  # previously completed goals, unverified answers or procedural task runs.
  if not agent.hasGoalSettlementObservers() or not result.hasRun or
      result.run.status!=rsCompleted or result.goal==nil: return
  let g=result.goal
  let passed=result.attainment==gaVerifiedSuccess and g.phase==gpVerified
  let failed=(g.phase==gpActive and g.transitionReason=="verification_requires_revision") or
    (g.phase==gpSuspended and g.transitionReason=="max_strategy_revisions")
  if not passed and not failed: return
  var proof,stale:seq[string]
  for obs in g.observations:
    if obs.kind=="run_result": proof.setLen(0)
    elif (passed and obs.kind=="verification") or
        (failed and obs.kind=="verification_failed"):
      proof= @(obs.proofRefs)
    elif obs.kind=="stale_proof": stale.add(obs.proofRefs)
  if proof.len==0: return
  for refId in proof:
    if refId.strip().len==0 or refId in stale: return
  agent.notifyGoalSettlement(GoalSettlementEvent(sessionId:agent.session.sessionId,
    goalId:result.goalId,runId:result.run.runId,
    verdict:(if passed:gsvVerifiedSuccess else:gsvVerifiedFailure)))

proc advanceGoalSync*(
  agent: Agent,
  goalId: string,
  options: GoalAdvanceOptions = GoalAdvanceOptions()
): GoalProgress =
  waitFor agent.advanceGoal(goalId, options)

proc runTowardGoalSync*(
  agent: Agent,
  requested: string,
  options: GoalStartOptions = defaultGoalStartOptions(),
  advance: GoalAdvanceOptions = GoalAdvanceOptions()
): GoalProgress =
  ## Convenience: start + one advance. Preserves `runSync` for plain prompts.
  let g = agent.startGoal(requested, options)
  var adv = advance
  if options.procedure != nil and adv.procedure == nil:
    adv.procedure = options.procedure
  if options.policy != nil and adv.policy == nil:
    adv.policy = options.policy
  if options.verifier != nil and adv.verifier == nil:
    adv.verifier = options.verifier
  result = agent.advanceGoalSync(g.id, adv)
  while result.attainment == gaProgressObserved and
      result.goal.transitionReason == "verification_requires_revision":
    result = agent.advanceGoalSync(g.id, adv)

proc installMissionModelTools*(agent: Agent) =
  ## Opt-in: register model tools for host Goal ops. Never called by newAgent.
  ## Each tool still requires `GoalRecord.enableModelMissionTools` (mission config).
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "installMissionModelTools requires an agent session")
  if agent.tools == nil:
    raise newException(ValueError, "installMissionModelTools requires a tool registry")
  for name in [RecordContradictionToolName, ReviseStrategyToolName, SupplyGoalInformationToolName]:
    if agent.tools.hasTool(name):
      raise newException(ValueError, "Mission model tool already registered: " & name)
  let bound = agent
  const missionWritePerms: ToolPermissions = {tpSafe, tpNoNetwork, tpWriteOnly}

  proc authorizeMissionModelTool(args: JsonNode, information: bool): string =
    let goalId = args{"goalId"}.getStr("").strip()
    if goalId.len == 0:
      return "Missing goalId"
    if bound.session == nil:
      return "Mission model tools require an agent session"
    let board = loadGoalBoard(bound.session)
    if goalId notin board.goals:
      return "Unknown goalId: " & goalId
    let g = board.goals[goalId]
    if not g.enableModelMissionTools:
      return "Mission model tools are not enabled for this goal"
    if g.origin != goUserExplicit or not g.active or board.activeGoalId != goalId or
        not missionModelMayMutateGoal(bound.session, goalId):
      return "Model mission tools require the active explicit goal"
    if information:
      if g.phase != gpAwaitingInfo: return "Goal is not awaiting information"
      if args{"observation"}.getStr.strip.len == 0 or args{"observation"}.getStr.len > 8192:
        return "Invalid or oversized information proposal"
    elif g.phase != gpActive and not (g.phase == gpSuspended and
        g.transitionReason == "advance_in_flight" and bound.session.advancingGoal and
        bound.session.advancingGoalId == goalId):
      return "Goal is not open for model strategy changes"
    ""

  let contradictionSchema = %*{
    "type": "object",
    "properties": {
      "goalId": {"type": "string", "minLength": 1},
      "hypothesisIdOrText": {"type": "string", "minLength": 1},
      "observationSummary": {"type": "string", "minLength": 1},
      "nextAction": {"type": "string"}
    },
    "required": ["goalId", "hypothesisIdOrText", "observationSummary"],
    "additionalProperties": false
  }
  proc contradictionAction(args: JsonNode): Future[string] {.async.} =
    let progress = bound.recordContradiction(
      args["goalId"].getStr.strip(),
      args["hypothesisIdOrText"].getStr.strip(),
      args["observationSummary"].getStr.strip(),
      nextAction = args{"nextAction"}.getStr("reassess"),
      fromMissionModelTool = true
    )
    return $ %*{
      "goalId": progress.goalId,
      "attainment": $progress.attainment,
      "message": progress.message,
      "requested": progress.goal.requested,
      "nextAction": progress.goal.strategy.nextAction,
      "revision": progress.goal.strategy.revision
    }

  let reviseSchema = %*{
    "type": "object",
    "properties": {
      "goalId": {"type": "string", "minLength": 1},
      "planSummary": {"type": "string", "minLength": 1},
      "nextAction": {"type": "string", "minLength": 1},
      "invalidateHypothesisIds": {"type": "array", "items": {"type": "string"}},
      "newHypothesis": {"type": "string"}
    },
    "required": ["goalId", "planSummary", "nextAction"],
    "additionalProperties": false
  }
  proc reviseAction(args: JsonNode): Future[string] {.async.} =
    let goalId = args["goalId"].getStr.strip()
    if bound.session == nil or not missionModelMayMutateGoal(bound.session, goalId):
      raise newException(ValueError, "An idle goal session is required")
    var board = loadGoalBoard(bound.session)
    if goalId notin board.goals:
      raise newException(ValueError, "Unknown goalId: " & goalId)
    let g = board.goals[goalId]
    let requestedBefore = g.requested
    var invalidate: seq[string] = @[]
    if args.hasKey("invalidateHypothesisIds") and args["invalidateHypothesisIds"].kind == JArray:
      for x in args["invalidateHypothesisIds"]:
        invalidate.add(x.getStr())
    let ok = reviseStrategy(
      g,
      planSummary = args["planSummary"].getStr,
      nextAction = args["nextAction"].getStr,
      invalidateHypothesisIds = invalidate,
      newHypothesis = args{"newHypothesis"}.getStr("")
    )
    if g.requested != requestedBefore:
      raise newException(ValueError, "reviseStrategy must not alter requested")
    board.goals[goalId] = g
    saveGoalBoard(bound.session, board)
    return $ %*{
      "goalId": goalId,
      "ok": ok,
      "requested": g.requested,
      "revision": g.strategy.revision,
      "nextAction": g.strategy.nextAction,
      "revisionsUsed": g.revisionsUsed
    }

  let supplySchema = %*{
    "type": "object",
    "properties": {
      "goalId": {"type": "string", "minLength": 1},
      "observation": {"type": "string", "minLength": 1}
    },
    "required": ["goalId", "observation"],
    "additionalProperties": false
  }
  proc supplyAction(args: JsonNode): Future[string] {.async.} =
    let g = bound.supplyGoalInformation(
      args["goalId"].getStr.strip(),
      args["observation"].getStr,
      fromMissionModelTool = true
    )
    return $ %*{
      "goalId": g.id,
      "phase": $g.phase,
      "requested": g.requested,
      "observationCount": g.observations.len,
      "requiresHostReview": true
    }

  agent.tools.register(Tool(
    name: RecordContradictionToolName,
    owner: "mission",
    description: "Invalidate a hypothesis and revise strategy after a contradiction. " &
      "Does not change the immutable requested objective. Requires mission opt-in.",
    schema: contradictionSchema,
    securityLevel: secStandard,
    permissions: missionWritePerms,
    authorizeArgs: proc(args: JsonNode): string = authorizeMissionModelTool(args, false),
    action: contradictionAction
  ))
  agent.tools.register(Tool(
    name: ReviseStrategyToolName,
    owner: "mission",
    description: "Revise the revisable strategy (plan, next action, hypotheses) only. " &
      "Requested goals stay immutable. Requires mission opt-in.",
    schema: reviseSchema,
    securityLevel: secStandard,
    permissions: missionWritePerms,
    authorizeArgs: proc(args: JsonNode): string = authorizeMissionModelTool(args, false),
    action: reviseAction
  ))
  agent.tools.register(Tool(
    name: SupplyGoalInformationToolName,
    owner: "mission",
    description: "Propose a bounded observation for host review. Does not resolve missing host information. " &
      "Requires active mission opt-in and gpAwaitingInfo.",
    schema: supplySchema,
    securityLevel: secStandard,
    permissions: missionWritePerms,
    authorizeArgs: proc(args: JsonNode): string = authorizeMissionModelTool(args, true),
    action: supplyAction
  ))
