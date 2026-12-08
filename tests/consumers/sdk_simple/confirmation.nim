import std/os
import nimagent
import "nimagent/interface/terminal"

var calls = 0
llmTool("Adds two integers after approval", secAlways):
  proc add(a, b: int): int =
    inc calls
    a + b

let provider = newOpenAIProvider(apiKey = "fixture", model = "fixture",
  baseUrl = getEnv("NIMAGENT_FIXTURE_URL"))
let agent = newAgent(provider, tools = [addTool()],
  config = buildConfig(interactive = true, workspaceTools = false))
# The application profile permits local consent but installs no ambient callback.
doAssert agent.allowsLocalConfirmation()
doAssert agent.confirmationHandler == nil
if paramCount() > 0 and paramStr(1) == "sync":
  # An embedded host must deliberately supply its own terminal callback.
  agent.confirmationHandler = defaultCliConfirmation
  discard agent.runSync("Calculate 20 + 22")
  agent.confirmationHandler = nil
elif paramCount() > 0 and paramStr(1) == "interactive":
  try:
    discard waitFor agent.runCli(@["--interactive"])
    quit("expected terminal requirement", QuitFailure)
  except IOError:
    echo "terminal required"
else:
  discard waitFor agent.runCli(@["--prompt=Calculate 20 + 22"])
# CLI must detach its temporary callback, including on non-TTY refusal.
doAssert agent.confirmationHandler == nil
echo "calls=", calls
for msg in agent.memory.messages:
  if msg.role == Role.Tool:
    echo "tool result: ", msg.content
