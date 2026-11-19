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

import std/[json, options, strutils, tables, times]
import ../utils/async_compat
import ../providers/base
import ../memory/session
import ../runtime/journal
import ../context/evidence
import ./runtime
import ./execution
import ./procedure
import ./task_runtime
import ./run_result

export run_result, procedure, task_runtime

const
  GoalsFact* = "_nimagent.goals"
  GoalBoardSchemaVersion* = 1
  DefaultMaxStrategyRevisions* = 8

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
    passed*: bool
    detail*: string
    proofRefs*: seq[string]
    unverifiable*: bool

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

  GoalAdvanceOptions* = object
    procedure*: Procedure
    policy*: TaskPolicy
    verifier*: GoalVerifier
    stopAfterStep*: string
    baseDir*: string
proc goalNowMs(): int64 =
  cast[int64](epochTime() * 1000)

proc newGoalId(prefix: string = "goal"): string =
  prefix & "_" & $goalNowMs() & "_" & $((goalNowMs() div 7) mod 9973)

proc defaultGoalStartOptions*(): GoalStartOptions =
  GoalStartOptions(
    origin: goUserExplicit,
    maxStrategyRevisions: DefaultMaxStrategyRevisions,
    makeActive: true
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
    "active": g.active
  }

proc parseGoalOrigin(s: string): GoalOrigin =
  for o in GoalOrigin:
    if $o == s: return o
  goUserExplicit

proc parseGoalPhase(s: string): GoalPhase =
  for p in GoalPhase:
    if $p == s: return p
  gpActive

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
    active: n{"active"}.getBool(false)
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

proc boardFromJson*(n: JsonNode): GoalBoard =
  result = emptyGoalBoard()
  if n == nil or n.kind != JObject: return
  result.schemaVersion = n{"schemaVersion"}.getInt(GoalBoardSchemaVersion)
  result.activeGoalId = n{"activeGoalId"}.getStr("")
  if n.hasKey("goals") and n["goals"].kind == JObject:
    for id, gnode in n["goals"].pairs:
      let g = goalFromJson(gnode)
      if g.id.len == 0: g.id = id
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
  for c in goal.constraints:
    if c.len > 0 and c notin agent.session.workingMemory.constraints:
      agent.session.addConstraint(c)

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
  if goal.revisionsUsed >= goal.maxStrategyRevisions and goal.strategy.revision > 0:
    return false
  for hid in invalidateHypothesisIds:
    for i in 0 ..< goal.strategy.hypotheses.len:
      if goal.strategy.hypotheses[i].id == hid or goal.strategy.hypotheses[i].text == hid:
        goal.strategy.hypotheses[i].valid = false
        goal.strategy.hypotheses[i].invalidatedBy = "contradiction"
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
    let recent = goal.observations[^min(5, goal.observations.len) .. ^1]
    var lines: seq[string] = @[]
    for o in recent:
      lines.add("- [" & o.kind & "] " & o.summary)
    parts.add("Recent observations:\n" & lines.join("\n"))
  if goal.resumeCondition.len > 0:
    parts.add("Resume condition: " & goal.resumeCondition)
  parts.add("Pursue the requested objective. Do not replace it with a different mandate.")
  parts.join("\n")

proc mapRunToAttainment(run: RunResult, verified: bool, unverifiable: bool): GoalAttainment =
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
    active: options.makeActive
  )
  if options.makeActive:
    for id, existing in board.goals.mpairs:
      existing.active = false
    board.activeGoalId = g.id
    bindRequestedGoalToSession(agent, g)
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

proc recordContradiction*(
  agent: Agent,
  goalId: string,
  hypothesisIdOrText: string,
  observationSummary: string,
  nextAction: string = "reassess"
): GoalProgress =
  ## Invalidates a hypothesis and revises strategy; requested objective unchanged.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "recordContradiction requires an agent session")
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

proc markStaleProof*(
  agent: Agent,
  goalId: string,
  proofRef: string,
  ledger: EvidenceLedger
): GoalProgress =
  ## A prior conclusion tied to a revised source must not remain current proof.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "markStaleProof requires an agent session")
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
  if g.phase == gpVerified:
    transitionGoal(g, gpActive, "proof_stale_requires_reverification")
  board.goals[goalId] = g
  saveGoalBoard(agent.session, board)
  GoalProgress(goalId: goalId, attainment: gaProgressObserved,
    message: "Stale proof invalidated", goal: g)

proc advanceGoal*(
  agent: Agent,
  goalId: string,
  options: GoalAdvanceOptions = GoalAdvanceOptions()
): Future[GoalProgress] {.async.} =
  ## One bounded autonomy step: context → existing ReAct/procedure → evaluate → revise/stop.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "advanceGoal requires an agent session")
  var board = loadGoalBoard(agent.session)
  if not board.goals.hasKey(goalId):
    raise newException(ValueError, "Unknown goalId: " & goalId)
  var g = board.goals[goalId]

  if g.phase == gpCancelled:
    return GoalProgress(goalId: goalId, attainment: gaCancelled,
      message: g.transitionReason, goal: g)

  if g.phase == gpVerified:
    return GoalProgress(goalId: goalId, attainment: gaVerifiedSuccess,
      message: "Already verified", goal: g)

  if g.revisionsUsed > g.maxStrategyRevisions:
    transitionGoal(g, gpSuspended, "max_strategy_revisions")
    board.goals[goalId] = g
    saveGoalBoard(agent.session, board)
    return GoalProgress(goalId: goalId, attainment: gaSuspended,
      message: "Strategy revision limit reached", goal: g)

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
    let recovered = recoverTaskState(agent, procedure, options.baseDir)
    if recovered.isSome:
      taskState = recovered.get()
      g.taskId = taskState.taskId
    let task = await agent.runTask(
      procedure,
      policy = options.policy,
      state = taskState,
      stopAfterStep = options.stopAfterStep
    )
    g.taskId = task.taskId
    if agent.journal != nil and task.runId.len > 0:
      g.journalRefs.add(task.runId)
    let attainment = mapTaskToAttainment(task)
    discard appendObservation(g, "task_run", task.summary,
      proofRefs = (if task.primaryArtifactRef.len > 0: @[task.primaryArtifactRef] else: @[]))
    applyAttainmentPhase(g, attainment, task.summary)
    if task.status == tosSuspended:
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
  let run = await agent.runResult(prompt)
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
    if check.unverifiable:
      unverifiable = true
      detail = check.detail
    elif check.passed:
      verified = true
      detail = check.detail
      discard appendObservation(g, "verification", check.detail, proofRefs = check.proofRefs)
    else:
      # Failed verification is progress + optional strategy revision, not silent success.
      discard appendObservation(g, "verification_failed", check.detail, proofRefs = check.proofRefs)
      let revised = reviseStrategy(g, "Verification failed; revise approach", "retry_with_tools",
        newHypothesis = "previous answer insufficient: " & check.detail)
      if not revised:
        transitionGoal(g, gpSuspended, "max_strategy_revisions")
        board.goals[goalId] = g
        saveGoalBoard(agent.session, board)
        return GoalProgress(goalId: goalId, attainment: gaSuspended,
          message: "Verification failed and revision limit reached", goal: g, run: run, hasRun: true)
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
  agent.advanceGoalSync(g.id, adv)
