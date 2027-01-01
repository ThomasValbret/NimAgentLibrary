## Compile with -d:withCli; send the mission via CLI or TUI.
import nimagent

proc navigationHarness*(root = "./documents", state = "./document-state",
    provider: LLMProvider = nil): Agent =
  newAgent(provider = provider, config = applicationConfig(interactive = true, workspaceTools = false,
    modules = [documentaryModule(root, state, automaticRetrieval = false,
      catalogueRanking = CatalogueRanking(mode: crmProgressive))]))

when isMainModule:
  quit(waitFor navigationHarness().runCliMain(tui = TuiOptions(enabled: true)))
