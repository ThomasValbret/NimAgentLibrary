## Lot D1: opt-in mission model tools (dispatch → execution). Four tests only.
import std/[json, options, strutils, unittest]
import nimagent

proc cfg(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.maxSteps = 4

proc startOptInGoal(agent: Agent, requested: string): GoalRecord =
  var opts = defaultGoalStartOptions()
  opts.enableModelMissionTools = true
  agent.startGoal(requested, opts)

suite "D1 mission model tools":
  test "recordContradiction dispatch executes and revises strategy":
    let agent = newAgent(offline = true, config = cfg())
    installMissionModelTools(agent)
    let g = startOptInGoal(agent, "Find root cause")
    discard reviseStrategy(g, "Assume cache", "check_cache", newHypothesis = "cache is stale")
    var board = loadGoalBoard(agent.session)
    board.goals[g.id] = g
    saveGoalBoard(agent.session, board)
    let dispatched = waitFor agent.dispatchToolCall(
      ToolCall(
        id: "d1-contradict",
        name: RecordContradictionToolName,
        arguments: $(%*{
          "goalId": g.id,
          "hypothesisIdOrText": "cache is stale",
          "observationSummary": "backend mismatch",
          "nextAction": "check_backend"
        })
      ),
      "d1",
      agent.journal.newRunId()
    )
    check dispatched.state == asCompleted
    let body = parseJson(dispatched.rawOutput)
    check body["nextAction"].getStr == "check_backend"
    check body["requested"].getStr == "Find root cause"
    check agent.getGoal(g.id).get.strategy.nextAction == "check_backend"
    check agent.getGoal(g.id).get.requested == "Find root cause"

  test "reviseStrategy dispatch executes without altering requested":
    let agent = newAgent(offline = true, config = cfg())
    installMissionModelTools(agent)
    let g = startOptInGoal(agent, "Ship the feature")
    let dispatched = waitFor agent.dispatchToolCall(
      ToolCall(
        id: "d1-revise",
        name: ReviseStrategyToolName,
        arguments: $(%*{
          "goalId": g.id,
          "planSummary": "Try the alternate path",
          "nextAction": "inspect_logs",
          "newHypothesis": "logs explain the failure"
        })
      ),
      "d1",
      agent.journal.newRunId()
    )
    check dispatched.state == asCompleted
    let body = parseJson(dispatched.rawOutput)
    check body["ok"].getBool
    check body["requested"].getStr == "Ship the feature"
    check body["nextAction"].getStr == "inspect_logs"
    let live = agent.getGoal(g.id).get
    check live.requested == "Ship the feature"
    check live.strategy.nextAction == "inspect_logs"
    check live.strategy.revision == 1

  test "supplyGoalInformation dispatch executes bounded briefing addition":
    let agent = newAgent(offline = true, config = cfg())
    installMissionModelTools(agent)
    let g = startOptInGoal(agent, "Need a missing fact")
    var board = loadGoalBoard(agent.session)
    var live = board.goals[g.id]
    transitionGoal(live, gpAwaitingInfo, "missing_information")
    live.resumeCondition = "host supplies observation"
    board.goals[g.id] = live
    saveGoalBoard(agent.session, board)
    let before = agent.getGoal(g.id).get.observations.len
    let dispatched = waitFor agent.dispatchToolCall(
      ToolCall(
        id: "d1-supply",
        name: SupplyGoalInformationToolName,
        arguments: $(%*{
          "goalId": g.id,
          "observation": "observed count is zero"
        })
      ),
      "d1",
      agent.journal.newRunId()
    )
    check dispatched.state == asCompleted
    let body = parseJson(dispatched.rawOutput)
    check body["phase"].getStr == $gpActive
    check body["requested"].getStr == "Need a missing fact"
    check body["observationCount"].getInt == before + 1
    let after = agent.getGoal(g.id).get
    check after.phase == gpActive
    check after.requested == "Need a missing fact"
    check after.observations[^1].kind == "host_information"

  test "rejects mission model tool when mission opt-in is off":
    let agent = newAgent(offline = true, config = cfg())
    installMissionModelTools(agent)
    let g = agent.startGoal("Default mission has no model tools")
    check not g.enableModelMissionTools
    let dispatched = waitFor agent.dispatchToolCall(
      ToolCall(
        id: "d1-reject",
        name: RecordContradictionToolName,
        arguments: $(%*{
          "goalId": g.id,
          "hypothesisIdOrText": "h1",
          "observationSummary": "should not run"
        })
      ),
      "d1",
      agent.journal.newRunId()
    )
    check dispatched.state == asDenied
    check dispatched.diagnosticCode == "tool_forbidden"
    check "not enabled" in dispatched.rawOutput
    check agent.getGoal(g.id).get.strategy.revision == 0
