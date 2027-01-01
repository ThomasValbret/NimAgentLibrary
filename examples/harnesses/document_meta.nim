## Compile with -d:withCli; pass the task using --prompt.
import nimagent

proc documentHarness*(root = "./documents", state = "./document-state",
    provider: LLMProvider = nil): Agent =
  newAgent(provider = provider, config = applicationConfig(interactive = true, workspaceTools = false,
    modules = [documentaryModule(root, state), cognitionModule(amMeta)]))

when isMainModule:
  quit(waitFor documentHarness().runCliMain(tui = TuiOptions(enabled: true)))
