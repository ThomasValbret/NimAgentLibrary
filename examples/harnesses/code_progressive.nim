## Compile with -d:withCli; give tasks via --prompt or the TUI.
import nimagent

let agent = newAgent(config = applicationConfig(interactive = true, workspaceTools = false,
  modules = [projectSearchModule("./workspace",
    catalogueRanking = CatalogueRanking(mode: crmProgressive))]))
quit(waitFor agent.runCliMain(tui = TuiOptions(enabled: true)))
