## Mission tools via Goal API — replaces origine AutonomyEngine mission_tool.
## No second autonomous loop: add/list/cancel map to startGoal/listGoals/cancelGoal.
import std/[strutils, sequtils]
import ../utils/async_compat
import ../utils/json_compat
import ../core/goal
import ../core/runtime
import ../tools/registry
import ../tools/permissions
import ./external_runner

proc missionGoalTools*(agent: Agent): seq[Tool] =
  ## Registers thin Goal wrappers. Requires a live agent with a session.
  if agent == nil:
    raise newException(ValueError, "missionGoalTools requires an Agent")
  let bound = agent

  let addSchema = %*{
    "type": "object",
    "properties": {
      "objective": {"type": "string"},
      "successCriteria": {"type": "string"},
      "makeActive": {"type": "boolean"}
    },
    "required": ["objective"],
    "additionalProperties": false
  }
  proc addAction(args: JsonNode): Future[string] {.async.} =
    let objective = args{"objective"}.getStr("").strip()
    if objective.len == 0:
      return outcomeJson(eokFailure, "objective is required")
    var opts = defaultGoalStartOptions()
    opts.origin = goSystemProposed
    opts.successCriteria = args{"successCriteria"}.getStr("")
    opts.makeActive = args{"makeActive"}.getBool(false)
    # System-proposed stays awaiting host mandate unless makeActive was requested
    # with an explicit user-style start: when makeActive, treat as user_explicit.
    if opts.makeActive:
      opts.origin = goUserExplicit
    let g = startGoal(bound, objective, opts)
    return outcomeJson(eokOk, "goal_started", g.id & " phase=" & $g.phase)

  let listSchema = %*{
    "type": "object",
    "properties": newJObject(),
    "required": [],
    "additionalProperties": false
  }
  proc listAction(args: JsonNode): Future[string] {.async.} =
    discard args
    let goals = listGoals(bound)
    let lines = goals.mapIt(it.id & "\t" & $it.phase & "\t" & it.requested)
    if lines.len == 0:
      return outcomeJson(eokEmptyResult, "no goals")
    return outcomeJson(eokOk, "goals", lines.join("\n"))

  let cancelSchema = %*{
    "type": "object",
    "properties": {
      "goalId": {"type": "string"},
      "reason": {"type": "string"}
    },
    "required": ["goalId"],
    "additionalProperties": false
  }
  proc cancelAction(args: JsonNode): Future[string] {.async.} =
    let goalId = args{"goalId"}.getStr("").strip()
    if goalId.len == 0:
      return outcomeJson(eokFailure, "goalId is required")
    let reason = args{"reason"}.getStr("cancelled_by_tool")
    let progress = cancelGoal(bound, goalId, reason)
    return outcomeJson(eokOk, "cancelled", progress.goalId & " " & $progress.attainment)

  result = @[
    Tool(
      name: "add_mission",
      description: "Register an explicit Goal (not a second autonomy engine). " &
        "makeActive=true starts a user-explicit goal; otherwise records a system proposal.",
      schema: addSchema,
      securityLevel: secStandard,
      permissions: {tpSafe, tpNoNetwork, tpWriteOnly},
      action: addAction
    ),
    Tool(
      name: "list_missions",
      description: "List Goal records on the current session board.",
      schema: listSchema,
      securityLevel: secStandard,
      permissions: defaultSafePermissions(),
      action: listAction
    ),
    Tool(
      name: "cancel_mission",
      description: "Cancel a Goal by id via cancelGoal.",
      schema: cancelSchema,
      securityLevel: secStandard,
      permissions: {tpSafe, tpNoNetwork, tpWriteOnly, tpRequiresConfirmation},
      action: cancelAction
    )
  ]
