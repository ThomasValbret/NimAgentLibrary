## Bounded mission briefing (lot D2).
## Projection only: reconstructs from the existing session goal fact `_nimagent.goals`.
## No second journal, no new durable persistence.

import std/[strutils, sets]
import ../memory/session
import ../utils/token_estimator
import ./goal
import ./runtime

type
  MissionBriefingBudget* = object
    ## Strategy-revision ceiling (SDK max 8) plus optional host execution ceilings.
    maxStrategyRevisions*: int
    revisionsUsed*: int
    maxContextTokens*: int ## 0 when the host did not supply a context ceiling
    maxSteps*: int         ## 0 when the host did not supply a step ceiling

  MissionBriefing* = object
    ## Ordered briefing: requested → strategy → constraints → budget → supplied info.
    goalId*: string
    requested*: string                 ## Immutable requested objective
    successCriteria*: string
    constraints*: seq[string]
    strategy*: GoalStrategy            ## Revisable; revision ceiling capped at 8
    budget*: MissionBriefingBudget
    suppliedInformation*: seq[GoalObservation] ## `host_information` only
    estimatedTokens*: int
    truncated*: bool

const
  HostInformationKind* = "host_information"

proc strategyRevisionCeiling(goal: GoalRecord): int =
  ## Briefing never advertises a strategy ceiling above the SDK max of 8.
  let raw =
    if goal.maxStrategyRevisions > 0: goal.maxStrategyRevisions
    else: DefaultMaxStrategyRevisions
  min(raw, DefaultMaxStrategyRevisions)

proc collectSuppliedInformation(goal: GoalRecord): seq[GoalObservation] =
  result = @[]
  var superseded = initHashSet[string]()
  for o in goal.observations:
    for id in o.supersedes: superseded.incl(id)
  for o in goal.observations:
    if o.kind == HostInformationKind and o.id notin superseded:
      result.add(o)

proc copyStrategy(s: GoalStrategy): GoalStrategy =
  GoalStrategy(
    revision: s.revision,
    planSummary: s.planSummary,
    nextAction: s.nextAction,
    hypotheses: s.hypotheses
  )

proc renderMissionBriefing*(briefing: MissionBriefing): string =
  ## Stable, ordered text form for hosts / later prompt composition (E1).
  var parts: seq[string] = @[]
  parts.add("Requested objective (immutable): " & briefing.requested)
  if briefing.successCriteria.len > 0:
    parts.add("Success criteria: " & briefing.successCriteria)
  if briefing.strategy.planSummary.len > 0:
    parts.add("Current strategy (revisable, revision " & $briefing.strategy.revision &
      "/" & $briefing.budget.maxStrategyRevisions & "): " & briefing.strategy.planSummary)
  elif briefing.strategy.revision > 0 or briefing.strategy.nextAction.len > 0:
    parts.add("Current strategy (revisable, revision " & $briefing.strategy.revision &
      "/" & $briefing.budget.maxStrategyRevisions & ")")
  if briefing.strategy.nextAction.len > 0:
    parts.add("Next intended action: " & briefing.strategy.nextAction)
  var validHyps: seq[string] = @[]
  for h in briefing.strategy.hypotheses:
    if h.valid: validHyps.add(h.text)
  if validHyps.len > 0:
    parts.add("Active hypotheses: " & validHyps.join("; "))
  if briefing.constraints.len > 0:
    parts.add("Constraints: " & briefing.constraints.join("; "))
  var budgetBits: seq[string] = @[]
  budgetBits.add("strategy_revisions=" & $briefing.budget.revisionsUsed &
    "/" & $briefing.budget.maxStrategyRevisions)
  if briefing.budget.maxContextTokens > 0:
    budgetBits.add("max_context_tokens=" & $briefing.budget.maxContextTokens)
  if briefing.budget.maxSteps > 0:
    budgetBits.add("max_steps=" & $briefing.budget.maxSteps)
  parts.add("Budget: " & budgetBits.join(", "))
  if briefing.suppliedInformation.len > 0:
    var lines: seq[string] = @[]
    for o in briefing.suppliedInformation:
      lines.add("- " & o.summary)
    parts.add("Supplied information:\n" & lines.join("\n"))
  parts.join("\n")

proc estimateBriefingTokens(briefing: MissionBriefing, estimator: TokenEstimator): int =
  max(0, estimator.estimateString(renderMissionBriefing(briefing)))

proc applyTokenBound(briefing: var MissionBriefing, estimator: TokenEstimator, maxBriefingTokens: int) =
  ## Drop oldest supplied info, then trim strategy prose; never touch `requested`.
  briefing.estimatedTokens = estimateBriefingTokens(briefing, estimator)
  if maxBriefingTokens <= 0 or briefing.estimatedTokens <= maxBriefingTokens:
    return
  briefing.truncated = true
  while briefing.suppliedInformation.len > 0 and
      briefing.estimatedTokens > maxBriefingTokens:
    briefing.suppliedInformation.delete(0)
    briefing.estimatedTokens = estimateBriefingTokens(briefing, estimator)
  while briefing.strategy.hypotheses.len > 0 and
      briefing.estimatedTokens > maxBriefingTokens:
    briefing.strategy.hypotheses.setLen(briefing.strategy.hypotheses.len - 1)
    briefing.estimatedTokens = estimateBriefingTokens(briefing, estimator)
  if briefing.estimatedTokens > maxBriefingTokens and briefing.strategy.planSummary.len > 0:
    briefing.strategy.planSummary = ""
    briefing.estimatedTokens = estimateBriefingTokens(briefing, estimator)
  if briefing.estimatedTokens > maxBriefingTokens and briefing.strategy.nextAction.len > 0:
    briefing.strategy.nextAction = ""
    briefing.estimatedTokens = estimateBriefingTokens(briefing, estimator)

proc briefingFromGoal(
  goal: GoalRecord,
  estimator: TokenEstimator,
  maxBriefingTokens: int,
  maxContextTokens: int,
  maxSteps: int
): MissionBriefing =
  result = MissionBriefing(
    goalId: goal.id,
    requested: goal.requested,
    successCriteria: goal.successCriteria,
    constraints: goal.constraints,
    strategy: copyStrategy(goal.strategy),
    budget: MissionBriefingBudget(
      maxStrategyRevisions: strategyRevisionCeiling(goal),
      revisionsUsed: goal.revisionsUsed,
      maxContextTokens: max(0, maxContextTokens),
      maxSteps: max(0, maxSteps)
    ),
    suppliedInformation: collectSuppliedInformation(goal),
    estimatedTokens: 0,
    truncated: false
  )
  applyTokenBound(result, estimator, maxBriefingTokens)

proc reconstructMissionBriefing*(
  session: Session,
  goalId: string,
  estimator: TokenEstimator = defaultTokenEstimator(),
  maxBriefingTokens: int = 0,
  maxContextTokens: int = 0,
  maxSteps: int = 0
): MissionBriefing =
  ## Rebuild a bounded briefing from the existing `_nimagent.goals` session fact.
  if session == nil:
    raise newException(ValueError, "reconstructMissionBriefing requires a session")
  let id = goalId.strip()
  if id.len == 0:
    raise newException(ValueError, "reconstructMissionBriefing requires a goalId")
  let board = loadGoalBoard(session)
  if not board.goals.hasKey(id):
    raise newException(ValueError, "Unknown goalId: " & id)
  let est = resolveTokenEstimator(estimator)
  briefingFromGoal(board.goals[id], est, maxBriefingTokens, maxContextTokens, maxSteps)

proc reconstructMissionBriefing*(
  agent: Agent,
  goalId: string,
  estimator: TokenEstimator = defaultTokenEstimator(),
  maxBriefingTokens: int = 0
): MissionBriefing =
  ## Agent convenience: forwards `maxContextTokens` / `maxSteps` from config.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "reconstructMissionBriefing requires an agent session")
  reconstructMissionBriefing(
    agent.session,
    goalId,
    estimator = estimator,
    maxBriefingTokens = maxBriefingTokens,
    maxContextTokens = agent.config.maxContextTokens,
    maxSteps = agent.config.maxSteps
  )
