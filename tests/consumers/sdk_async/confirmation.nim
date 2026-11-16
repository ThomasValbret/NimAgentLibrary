## Same terminal entrypoint as lot 1; the protected tool now uses async metadata.
import std/os
import nimagent

var calls = 0
llmTool("Adds after approval", secAlways, {tpRequiresConfirmation, tpNoNetwork}, async = true):
  proc addLater(a, b: int): int =
    await sleepAsync(1)
    inc calls
    return a + b

let provider = newOpenAIProvider(apiKey = "fixture", model = "fixture",
  baseUrl = getEnv("NIMAGENT_FIXTURE_URL"))
let agent = newAgent(provider, tools = [addLaterTool()])
discard waitFor agent.runCli(@["--prompt=Use addLater to calculate 20 + 22"])
echo "calls=", calls
for message in agent.memory.messages:
  if message.role == Role.Tool:
    echo "tool result: ", message.content
