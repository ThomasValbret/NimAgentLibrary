## Public installed consumer: OpenAI Chat Completions -> native Ollama protocol.
import std/[os, strutils, options]
import nimagent
var effects = 0
llmTool "Adds two integers":
  proc add(a, b: int): int = a + b
llmTool("Adds after yielding", async = true):
  proc addLater(a, b: int): int =
    await sleepAsync(1)
    inc effects
    return a + b

let mode = paramStr(1)
let p = newOpenAIProvider(apiKey = "fixture", model = "fixture",
  baseUrl = getEnv("NIMAGENT_FIXTURE_URL"),
  lockProvider = mode in ["cli-lock-provider", "locks-seed"],
  lockModel = mode in ["cli-lock-model", "model-locks-seed"])
p.options.maxRetries = 0
p.options.timeoutMs = 1000
let store: StorageBackend = if mode in ["seed", "resume", "locks-seed", "locks-resume", "model-locks-seed", "model-locks-resume"]:
  newFileStorageBackend(paramStr(2), "campaign") else: newMemoryStorageBackend()
let a = newAgent(p, tools = [addTool(), addLaterTool()], storage = store,
  config = AgentConfig(enableTracing: false, maxContextTokens: 8192, maxProviderPosts: 4, maxProviderSends: 8))
let sessionId = a.session.sessionId
if mode.startsWith("cli"):
  when NimAgentWithCli:
    discard waitFor a.runCli(@["-i"])
    doAssert a.session.sessionId == sessionId
    echo "CLI active=", a.provider.providerKind(), ":", a.config.model, " effects=", effects
  else: quit("CLI profile required", QuitFailure)
elif mode in ["locks-seed", "model-locks-seed"]:
  doAssert a.runSync("use add").status == rsCompleted
  doAssert a.session.providerPosts.reservedCount == 2
  echo "LOCK seed persisted"
elif mode in ["locks-resume", "model-locks-resume"]:
  doAssert a.session.entries.len == 4 and a.session.providerPosts.reservedCount == 2
  let previous = a.provider
  when NimAgentWithOllama:
    var refused = false
    try: a.setProvider(newOllamaProvider(baseUrl = getEnv("OLLAMA_HOST"), model = "fixture"))
    except ValueError: refused = true
    doAssert refused and a.provider == previous
  if mode == "locks-resume":
    # The fixture supplies a local envelope for switches with retained history.
    # Withhold it first to verify the refusal without a provider probe.
    let window = a.config.maxContextTokens
    a.config.maxContextTokens = 0
    var unknownWindow = false
    try: a.setModel("next-model")
    except ValueError as e: unknownWindow = "capacity is unknown locally" in e.msg
    doAssert unknownWindow and a.provider == previous
    a.config.maxContextTokens = window
    a.setModel("next-model")
    doAssert a.config.model == "next-model"
  else:
    var refused = false
    try: a.setModel("next-model")
    except ValueError: refused = true
    doAssert refused and a.provider == previous
  echo "LOCK restored without POST"
elif mode == "resume":
  doAssert a.session.entries.len == 8
  let reply = a.runSync("must not reset the session ceiling")
  doAssert reply.status == rsSuspended, $reply.status & ": " & reply.message
  doAssert a.session.providerPosts.reservedCount == 4
  doAssert a.session.providerSends.reservedCount >= 4
  echo "RESUME suspended; retained tool outputs and four reservations"
else:
  let first = a.runSync("use add")
  doAssert first.status == rsCompleted, first.message
  doAssert a.toolActions(first).len == 1
  doAssert a.toolActions(first)[0].state == asCompleted
  a.session.setFact("evidence", "fixture-proof-42")
  let entries = a.session.entries.len
  when NimAgentWithOllama:
    a.setProvider(newOllamaProvider(baseUrl = getEnv("OLLAMA_HOST"), model = "fixture"))
    a.provider.options.maxRetries = 0
    doAssert a.session.sessionId == sessionId and a.session.entries.len == entries
    doAssert a.session.getFact("evidence") == "fixture-proof-42"
    let second = a.runSync("continue with addLater")
    doAssert second.status == rsCompleted, second.message
    doAssert a.toolActions(second).len == 1
    doAssert a.toolActions(second)[0].state == asCompleted
    doAssert effects == 1
    var outputs = 0
    for entry in a.session.entries:
      if entry.message.role == Role.Tool:
        doAssert entry.message.content == "42"
        echo "INSPECTED ", entry.message.toolName, "=", entry.message.content
        inc outputs
    doAssert outputs == 2
    doAssert a.session.providerPosts.reservedCount == 4
    echo "SWITCH retained history, evidence, usage and four reservations; await effects=1"
  else:
    doAssert a.session.providerPosts.reservedCount == 2
    let previous = a.provider
    var refused = false
    try: a.setProvider("ollama", "fixture")
    except ValueError as e:
      refused = true
      doAssert "adapter is absent" in e.msg
    doAssert refused and a.provider == previous
    echo "SINGLE provider tool=42; absent adapter explicitly refused"
store.close()
