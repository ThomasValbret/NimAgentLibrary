## Minimal agent with an explicit goal — one import, no GoalStore/Planner wiring.
## Uses a scripted offline provider so the example runs without network.
import nimagent

type DemoProvider = ref object of LLMProvider
  n: int

method generate(p: DemoProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  inc p.n
  if p.n == 1:
    return assistantMsg("", @[ToolCall(id: "1", name: "add", arguments: "{\"a\":20,\"b\":22}")])
  return assistantMsg("42")

llmTool "Additionne deux entiers":
  proc add(a, b: int): int = a + b

proc main() =
  var cfg = defaultConfig()
  cfg.enableTracing = false
  let agent = newAgent(
    DemoProvider(options: defaultGenerationOptions()),
    tools = [addTool()],
    config = cfg
  )
  # Ordinary path unchanged:
  let quick = agent.runSync("Calcule 20 + 22 avec add")
  echo "runSync status=", quick.status, " text=", quick.text

  # Goal path: same agent, explicit objective, typed attainment
  let progress = agent.runTowardGoalSync("Calcule 20 + 22 avec add")
  echo "goal attainment=", progress.attainment
  echo "requested=", progress.goal.requested
  echo "phase=", progress.goal.phase
  doAssert progress.goal.requested == "Calcule 20 + 22 avec add"
  doAssert progress.attainment == gaFinalAnswerReceived

when isMainModule:
  main()
