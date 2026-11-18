## Installed consumer: repair a disposable Git checkout with public tools.
## args: REPO EDITABLE_RELATIVE_PATH OUTSIDE_VERIFIER_PY REQUEST
import std/[os, options]
import nimagent
import nimagent/worktools
when defined(usageFixture): import ./usage_fixture

if paramCount() != 4:
  quit("usage: repair REPO EDITABLE_RELATIVE_PATH OUTSIDE_VERIFIER_PY REQUEST", 2)
let session = newSession()
when defined(usageFixture):
  let provider = usageProvider("repair") # Explicit deterministic acceptance fixture.
else:
  let provider = newOllamaProvider(baseUrl = "http://127.0.0.1:11434",
    model = getEnv("NIMAGENT_LOCAL_MODEL", "llama3.2"), temperature = 0)
provider.options.maxRetries = 0
provider.options.timeoutMs = 180_000
provider.options.maxTokens = some(384)
let agent = newAgent(provider = provider, session = session,
  tools = newWorkTools(absolutePath(paramStr(1)), session,
    modifiableFiles = @[paramStr(2)],
    commands = @[approvedCommand("verify", "python3", @[absolutePath(paramStr(3))])]),
  config = AgentConfig(enableTracing: false, maxSteps: 10,
    maxProviderSends: 10, maxProviderPosts: 10))
let sources = newAutonomousContextStore()
discard sources.putContextSource("request", paramStr(4))
agent.useContext(sources, maxContextTokens = 8192)
let reply = agent.runSync(paramStr(4) & " Inspect sources with the tools. Use the revision from workRead for workEdit. " &
  "Run the approved verify command after editing. Report only observed results and remaining limits.")
echo "Response: ", reply.status, " ", reply.text
for action in agent.toolActions(reply):
  echo "Action: ", action.actionId, " ", action.state
for message in agent.memory.messages:
  if message.role == Role.Tool: echo "Tool: ", message.toolName, " ", message.content
if reply.status != rsCompleted: quit(1)
