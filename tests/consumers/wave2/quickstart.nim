import nimagent
import ./provider_fixture # consumer fixture, no model or service
llmTool "Adds two integers":
  proc add(a, b: int): int = a + b
let agent = newAgent(provider = answerFixture(), tools = [addTool()],
  config = AgentConfig(enableTracing: false))
# Exported declarations do not grant any source or work authority.
for name in ["read_context_fragment", "searchRelevantPassages", "scopeDiscover",
    "workRead", "workEdit", "workCommand"]:
  doAssert not agent.tools.hasTool(name), "undeclared tool: " & name
doAssert agent.contributorIds().len == 0
let reply = agent.runSync("Use add to calculate 20 + 22.")
doAssert reply.status == rsCompleted and reply.text == "42"
echo "PASS quickstart: 42"
