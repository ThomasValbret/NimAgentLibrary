## Executed against the deterministic HTTP fixture by sdk_async_acceptance.
import std/os
import nimagent

var afterAwait = 0
llmTool("Adds two integers asynchronously", async = true):
  proc addLater(a, b: int): int =
    await sleepAsync(1)
    inc afterAwait
    return a + b

llmTool "Historical pure add":
  proc pureAdd(a, b: int): int = a + b

llmTool "Historical async add":
  proc oldAdd(a, b: int): Future[int] {.async.} =
    await sleepAsync(1)
    return a + b

let provider = newOpenAIProvider(apiKey = "fixture", model = "fixture",
  baseUrl = getEnv("NIMAGENT_FIXTURE_URL"))
let agent = newAgent(provider, tools = [addLaterTool(), pureAddTool(), oldAddTool()])
let reply = agent.runSync("Use all three tools to calculate 20 + 22.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)

var count = 0
for message in agent.memory.messages:
  if message.role == Role.Tool:
    doAssert message.content == "42"
    echo "tool result: ", message.toolName, "=", message.content
    inc count
doAssert count == 3
doAssert afterAwait == 1
echo "after await: ", afterAwait
