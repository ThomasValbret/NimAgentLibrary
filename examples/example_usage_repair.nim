## Installed consumer: repair a disposable Git checkout with public tools.
## Full journey: explicit OpenAI-compatible API only (see journey_api_provider.nim).
## args: REPO EDITABLE_RELATIVE_PATH OUTSIDE_VERIFIER_PY REQUEST
import std/[os, options, strutils]
import nimagent
import nimagent/worktools
when defined(usageFixture): import ./usage_fixture
else: import ./journey_api_provider

if paramCount() != 4:
  quit("usage: repair REPO EDITABLE_RELATIVE_PATH OUTSIDE_VERIFIER_PY REQUEST", 2)
let session = newSession()
var provider: LLMProvider
when defined(usageFixture):
  provider = usageProvider("repair") # Explicit deterministic acceptance fixture.
else:
  provider = requireApiJourneyProvider("repair")
provider.options.maxRetries = 0
provider.options.timeoutMs = parseInt(getEnv("NIMAGENT_API_TIMEOUT_MS", "180000"))
provider.options.maxTokens = some(parseInt(getEnv("NIMAGENT_API_MAX_TOKENS", "1024")))
let postCap = parseInt(getEnv("NIMAGENT_API_MAX_POSTS", "8"))
let agent = newAgent(provider = provider, session = session,
  tools = newWorkTools(absolutePath(paramStr(1)), session,
    modifiableFiles = @[paramStr(2)],
    commands = @[approvedCommand("verify", "python3", @[absolutePath(paramStr(3))])]),
  config = AgentConfig(enableTracing: false, maxSteps: max(postCap, 4),
    maxProviderSends: postCap, maxProviderPosts: postCap))
let sources = newAutonomousContextStore()
# An authorized host read seeds bounded evidence; subsequent actions are model choices.
let initial = waitFor agent.dispatchToolCall(ToolCall(id: "seed-source", name: WorkReadToolName,
  arguments: $(%*{"path": paramStr(2)})), paramStr(4), "seed-context")
if initial.state != asCompleted: quit("Initial source read did not complete", 1)
let evidence = parseJson(initial.rawOutput)
if evidence["status"].getStr() != "ok" or evidence["truncated"].getBool():
  quit("Source must fit the bounded seed read; select a smaller source or raise explicit host limits", 1)
discard sources.putContextSource(paramStr(2), evidence["content"].getStr())
agent.useContext(sources, maxContextTokens = 8192)
let reply = agent.runSync(paramStr(4) & " Inspect sources with the tools. Use the revision from workRead for workEdit. " &
  "Run the approved verify command after editing. Report only observed results and remaining limits.")
echo "Response: ", reply.status, " ", reply.text
for action in agent.toolActions(reply):
  echo "Action: ", action.actionId, " ", action.state
for message in agent.memory.messages:
  if message.role == Role.Tool: echo "Tool: ", message.toolName, " ", message.content
if reply.status != rsCompleted: quit(1)
