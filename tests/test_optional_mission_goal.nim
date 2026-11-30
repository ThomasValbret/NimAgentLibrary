## DEM-6: mission tools wrap Goal API (no AutonomyEngine).
import std/[json, strutils, unittest, asyncdispatch]
import nimagent
import nimagent/optional_tools

type DemoProvider = ref object of LLMProvider

method generate(p: DemoProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  discard messages
  discard toolsSchema
  discard forceJson
  return assistantMsg("noop")

suite "Optional mission/goal tools (DEM-6)":
  test "add/list/cancel via Goal board":
    let agent = newAgent(
      DemoProvider(options: defaultGenerationOptions()),
      offline = true
    )
    let reg = newToolRegistry()
    for t in missionGoalTools(agent):
      reg.register(t)

    let added = waitFor reg.invokeToolRaw("add_mission",
      $(%*{"objective": "Ship DEM-6", "makeActive": true}))
    let addNode = parseJson(added)
    check addNode["status"].getStr == "ok"
    check "goal_" in addNode["payload"].getStr

    let listed = waitFor reg.invokeToolRaw("list_missions", "{}")
    check parseJson(listed)["status"].getStr == "ok"
    check "Ship DEM-6" in parseJson(listed)["payload"].getStr

    let goalId = addNode["payload"].getStr.splitWhitespace()[0]
    let cancelled = waitFor reg.invokeToolRaw("cancel_mission",
      $(%*{"goalId": goalId, "reason": "done testing"}))
    check parseJson(cancelled)["status"].getStr == "ok"
    check "gaCancelled" in parseJson(cancelled)["payload"].getStr or
      "cancelled" in parseJson(cancelled)["payload"].getStr.toLowerAscii

  test "gap catalog names mcp and autonomy exclusions":
    let gaps = optionalToolGapReasons()
    var ids: seq[string] = @[]
    for g in gaps: ids.add(g.id)
    check "mcp_agent_connector" in ids
    check "mission_autonomy_engine" in ids
    check "sql_db_connector" in ids
