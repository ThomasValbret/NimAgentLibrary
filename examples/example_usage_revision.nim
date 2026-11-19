## Installed consumer, two invocations: observe STATE SOURCE MCP_SERVER; verify same args.
## Host plumbing is deterministic; finding/correction text comes from the provider.
import std/[os, options, strutils]
import nimagent
import nimagent/memory
import nimagent/mcp
import nimagent/delegation
when defined(usageFixture): import ./usage_fixture

proc main() =
  if paramCount() != 4 or paramStr(1) notin ["observe", "verify"]:
    quit("usage: revision observe|verify STATE SOURCE MCP_SERVER_PY", 2)
  let mode = paramStr(1)
  let state = absolutePath(paramStr(2))
  let scope = projectMemoryScope("usage-corpus") # Grant chosen by this application.
  let notes = openMemory(state / "memory", @[scope])
  let backend = newFileStorageBackend(state / "sessions", mode, syncPolicy = sspFsync)
  defer: backend.close()
  var provider: LLMProvider
  when defined(usageFixture):
    provider = usageProvider(mode)
  else:
    # Full revision journeys: NIMAGENT_CAMPAIGN_PROVIDER=openai|api. Local is opt-in only.
    let campaign = getEnv("NIMAGENT_CAMPAIGN_PROVIDER", "local").strip().toLowerAscii()
    case campaign
    of "openai", "api", "openrouter":
      when NimAgentWithOpenAI:
        let key = getEnv("OPENAI_API_KEY").strip()
        if key.len == 0: quit("API revision requires OPENAI_API_KEY; refusing local fallback", 2)
        provider = newOpenAIProvider(apiKey = key,
          model = getEnv("NIMAGENT_API_MODEL", "gpt-4o-mini"),
          baseUrl = getEnv("OPENAI_BASE_URL", getEnv("OPENROUTER_BASE_URL", "https://api.openai.com/v1")),
          lockProvider = true, lockModel = true)
      else:
        quit("API revision requires -d:nimagentProfile=openai|standard|cli", 2)
    of "", "local", "ollama":
      when NimAgentWithOllama:
        provider = newOllamaProvider(baseUrl = "http://127.0.0.1:11434",
          model = getEnv("NIMAGENT_LOCAL_MODEL", "llama3.2"), temperature = 0)
      else:
        quit("local revision recipe requires -d:nimagentProfile=ollama|standard|cli", 2)
    else:
      quit("unsupported NIMAGENT_CAMPAIGN_PROVIDER=" & campaign, 2)
  provider.options.maxRetries = 0
  provider.options.timeoutMs = 180_000
  provider.options.maxTokens = some(256)
  let client = waitFor connectMcpStdio("python3", @[absolutePath(paramStr(4)), absolutePath(paramStr(3))])
  let parent = newAgent(provider = provider, session = newSession(storage = backend, sessionId = mode), storage = backend,
    tools = waitFor client.discoverMcpTools(@["read_value"], namespace = "source",
      permissions = {tpSafe, tpReadOnly, tpNoNetwork}),
    config = AgentConfig(enableTracing: false, maxProviderSends: 3, maxProviderPosts: 3))
  let controller = newDelegator(parent, maxToolCalls = 2) # Install shared quotas before any tool.
  # Host chooses this permitted read; server descriptions confer no authority.
  var observed, observationAction: string
  try:
    let read = waitFor parent.dispatchToolCall(ToolCall(id: mode & "-read", name: "source__read_value",
      arguments: $(%*{"path": absolutePath(paramStr(3))})), "Read approved authority", mode)
    if read.state != asCompleted: raise newException(ValueError, "MCP read did not complete")
    let payload = parseJson(read.rawOutput)
    if payload["result"].hasKey("isError") and payload["result"]["isError"].getBool():
      raise newException(ValueError, "MCP returned an explicit tool error")
    observed = payload["result"]["structuredContent"]["content"].getStr()
    observationAction = read.actionId
  finally:
    if not (waitFor client.close()).stopped:
      raise newException(IOError, "MCP process stop is unconfirmed")
  echo "Tools after read: ", parent.toolCallBudget.reservedCount
  # Reading is complete: the model must not be offered a disconnected server.
  parent.tools = newToolRegistry()
  let old = notes.readMemory(scope, "finding")
  let source = notes.observeMemorySource(scope, "authority", observed, producerActionId = observationAction)
  let context = newAutonomousContextStore()
  discard context.putContextSource("authority", observed)
  if mode == "observe":
    if old.isSome: quit("Finding already exists; use verify with the existing state", 2)
    parent.useContext(context, maxContextTokens = 4096)
    let reply = parent.runSync("State the retention policy from authority, citing that source. Do not invent missing facts.")
    if reply.status != rsCompleted: quit($reply.status & ": " & reply.message, 1)
    let saved = notes.createMemory(scope, "finding", reply.text, @[memoryDependency(source)])
    if saved.status != mwsApplied: quit($saved.status, 1)
    echo "Finding: ", saved.card.get().text, " revision=", saved.currentRevision
  else:
    if old.isNone: quit("No persisted finding: run observe first", 2)
    discard context.putContextSource("previous-finding", old.get().text)
    let handle = controller.startDelegation("verify-authority", [DelegationChildSpec(id: "reader",
      prompt: "Compare previous-finding with current authority. State the current retention policy, cite authority, and explain any contradiction.",
      provider: provider, context: context.contextRequest("authority retention previous finding", 4096, 256),
      maxInferences: 1, maxPosts: 1, maxToolCalls: 0, timeoutMs: 180_000)])
    let checked = waitFor handle.awaitStopped()
    if checked.status != rsCompleted: quit($checked.status & ": child verification incomplete", 1)
    let saved = notes.updateMemory(scope, "finding", old.get().revision,
      checked.children[0].outcome.text, @[memoryDependency(source)])
    if saved.status != mwsApplied: quit($saved.status & ": re-read and reconcile before retry", 1)
    echo "Finding: ", saved.card.get().text, " revision=", saved.currentRevision
    echo "Child: ", checked.children[0].sessionId, " parent=", checked.parentSessionId
  echo "Tools after conclusion: ", parent.toolCallBudget.reservedCount

main()
