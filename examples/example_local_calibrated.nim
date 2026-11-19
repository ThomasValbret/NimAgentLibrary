## Calibrated local sub-task only: bounded excerpts via localCalibratedContextRequest.
## Not a full repair/revision journey. Optional local provider; never an API fallback target.
import std/[os, options, strutils]
import nimagent
import nimagent/context

if paramCount() < 1:
  quit("usage: local_calibrated \"task text\"", 2)

let excerptPath = getEnv("NIMAGENT_LOCAL_EXCERPT", "")
let excerptText =
  if excerptPath.len > 0: readFile(excerptPath)
  else: "proc add(a, b: int): int = a - b\n"
let excerptId = getEnv("NIMAGENT_LOCAL_EXCERPT_ID", "excerpt:fn")
let request = localCalibratedContextRequest(
  [LocalCalibratedExcerpt(id: excerptId, text: excerptText)],
  paramStr(1),
  parseInt(getEnv("NIMAGENT_LOCAL_CTX", "1024")),
  constraints = @[getEnv("NIMAGENT_LOCAL_CONSTRAINT", "Keep the public signature")],
  options = @[getEnv("NIMAGENT_LOCAL_OPTION_A", "a + b"), getEnv("NIMAGENT_LOCAL_OPTION_B", "a - b")],
  outputFormat = getEnv("NIMAGENT_LOCAL_OUTPUT", "single statement"))
let prepared = request.prepareContext()
if not prepared.ok:
  quit("local calibrated context preparation failed: " & prepared.failureCode, 1)
echo "LOCAL_CALIBRATED_CONTEXT_OK fragments=", prepared.manifest.includedFragments.len

when defined(runLocalModel):
  when NimAgentWithOllama:
    let provider = newOllamaProvider(baseUrl = getEnv("NIMAGENT_LOCAL_URL", "http://127.0.0.1:11434"),
      model = getEnv("NIMAGENT_LOCAL_MODEL", "llama3.2"), temperature = 0)
    provider.options.maxRetries = 0
    provider.options.maxTokens = some(128)
    let agent = newAgent(provider = provider, config = AgentConfig(enableTracing: false, maxSteps: 1,
      maxProviderSends: 1, maxProviderPosts: 1))
    agent.contextRequestFactory = proc(active: Agent): DecisionContextRequest = request
    let reply = agent.runSync(paramStr(1))
    echo "Response: ", reply.status, " ", reply.text
    if reply.status != rsCompleted: quit(1)
  else:
    quit("runLocalModel requires -d:nimagentProfile=ollama|standard|cli", 2)
