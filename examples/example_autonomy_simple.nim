## Minimal agent with an explicit goal — one import, no GoalStore/Planner wiring.
## Uses a scripted offline provider so the example runs without network.
import nimagent

type DemoProvider = ref object of LLMProvider

method generate(p: DemoProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  if messages[^1].role != Role.Tool:
    return assistantMsg("", @[ToolCall(id: "1", name: "add", arguments: "{\"a\":20,\"b\":22}")])
  return assistantMsg(messages[^1].content)

llmTool "Additionne deux entiers":
  proc add(a, b: int): int = a + b

proc main() =
  let agent = newAgent(DemoProvider(options: defaultGenerationOptions()), tools = [addTool()])
  # Ordinary path unchanged:
  let quick = agent.runSync("Calcule 20 + 22 avec add")
  doAssert quick.status == rsCompleted and quick.text == "42"
  echo "runSync status=", quick.status, " text=", quick.text

  # Goal path: same agent, explicit objective, typed attainment
  let progress = agent.runTowardGoalSync("Calcule 20 + 22 avec add")
  echo "goal attainment=", progress.attainment
  echo "requested=", progress.goal.requested
  echo "phase=", progress.goal.phase
  doAssert progress.run.text == "42"
  doAssert progress.goal.requested == "Calcule 20 + 22 avec add"
  doAssert progress.attainment == gaFinalAnswerReceived

when isMainModule:
  main()
