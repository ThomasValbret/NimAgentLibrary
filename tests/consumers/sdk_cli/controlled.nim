## One host, two builds. Only the dynamic build accepts the second model.
import std/[json, os, options]
import nimagent

let root = getEnv("NIMAGENT_CONTROL_ROOT")
let endpoint = getEnv("NIMAGENT_CONTROL_ENDPOINT")

llmTool "Read the note chosen by the host":
  proc readNote(): string = readFile(root / "note.txt")

proc provider(model: string): LLMProvider =
  result = newOpenAIProvider(apiKey = "fixture", model = model, baseUrl = endpoint)
  result.options.maxRetries = 0
  result.options.timeoutMs = 8000

proc main(): int =
  let first = provider("host-default")
  let modes = {cmArguments, cmInteractive, cmEmbedded}
  when defined(fixedControl):
    let policy = ControlPolicy(modes: modes)
  else:
    let policy = ControlPolicy(modes: modes, features: {cfgModel},
      selections: @[first, provider("host-second")])
  let sessionDir = getEnv("NIMAGENT_CONTROL_SESSION")
  let store: StorageBackend = if sessionDir.len > 0:
    newFileStorageBackend(sessionDir, "controlled-cli")
  else:
    newMemoryStorageBackend()
  defer: store.close()

  let agent = newAgent(first, tools = [readNoteTool()], storage = store,
    config = AgentConfig(control: some(policy), workspaceRoot: root, maxProviderPosts: 4))
  agent.tools.setToolSecurity("readNote", secStandard)
  doAssert agent.confirmationHandler == nil  # Enabling a CLI channel cannot supply effect approval.
  let before = agent.session.providerPosts.reservedCount
  result = waitFor agent.runCliMain()
  stderr.writeLine("HOST ", $(%*{"pid": getCurrentProcessId(), "session": agent.session.sessionId,
    "provider": agent.provider.providerKind(), "model": agent.config.model,
    "endpoint": OpenAIProvider(agent.provider).baseUrl, "workspace": agent.config.workspaceRoot,
    "toolLevel": $agent.tools.getTool("readNote").securityLevel,
    "security": agent.security, "previousPosts": before,
    "posts": agent.session.providerPosts.reservedCount}))

quit main()
