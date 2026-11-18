import nimagent
import ./provider_fixture # consumer fixture, no model or service
llmTool "Adds two integers":
  proc add(a, b: int): int = a + b
let agent = newAgent(provider = answerFixture(), tools = [addTool()],
  config = AgentConfig(enableTracing: false))
let reply = agent.runSync("Use add to calculate 20 + 22.")
doAssert reply.status == rsCompleted and reply.text == "42"
echo "PASS quickstart: 42"
