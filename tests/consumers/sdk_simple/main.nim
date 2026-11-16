import std/os
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

# Local deterministic server for the acceptance recipe; no paid provider.
let provider = newOpenAIProvider(apiKey = "fixture", model = "fixture",
  baseUrl = getEnv("NIMAGENT_FIXTURE_URL"))
let agent = newAgent(provider, tools = [addTool()])
let reply = agent.runSync("Use add to calculate 20 + 22.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)

var found = false
for msg in agent.memory.messages:
  if msg.role == Role.Tool:
    doAssert msg.content == "42"
    echo "tool result: ", msg.content
    found = true
doAssert found
