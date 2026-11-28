import std/[os, json, strutils]
import nimagent
let scenario = getEnv("NIMAGENT_CLI_CASE", "completed")
llmTool "Adds two integers":
  proc add(a, b: int): int =
    if scenario == "tool-error": raise newException(ValueError, "harmless tool failure")
    a + b
let interactive = scenario.startsWith("model")
let provider: LLMProvider = if interactive:
  newOllamaProvider(baseUrl = getEnv("OLLAMA_HOST"), model = "qwen2.5-coder:7b",
    lockProvider = scenario == "model-provider-lock", lockModel = scenario == "model-lock")
else:
  when NimAgentWithOpenAI:
    newOpenAIProvider(apiKey = "fixture", baseUrl = getEnv("NIMAGENT_FIXTURE_URL"), model = scenario)
  else:
    newOllamaProvider(baseUrl = getEnv("OLLAMA_HOST"), model = scenario)
provider.options.maxRetries = 0
let a = newAgent(provider, tools = (if interactive: @[] else: @[addTool()]),
  config = AgentConfig(enableTracing: false, maxContextTokens: 8192,
    maxProviderPosts: (if scenario == "suspended": 1 else: 8)))
if scenario == "blocked":
  a.hooks.beforeInference = proc(a: Agent, messages: seq[Message]): Future[bool] {.async.} = return false
if scenario == "suspended":
  a.tools = newToolRegistry()
  doAssert a.runSync("warm up allowance").status == rsCompleted
if interactive:
  discard a.session.appendMessage(userMsg("preserve this history"))
  let prior = a.session.entries.len
  when defined(legacyCli): discard waitFor a.runCli()
  else: doAssert (waitFor a.runCliMain()) == 0
  doAssert a.session.entries.len == prior
  echo "STATE ", $(%*{"provider": a.provider.providerKind(), "model": a.config.model,
    "history": a.session.entries.len, "posts": a.session.providerPosts.reservedCount})
else:
  a.config.enableTracing = true # Verify the recommended default does not pollute stdout.
  when defined(legacyCli): discard waitFor a.runCli()
  else: quit(waitFor a.runCliMain())
