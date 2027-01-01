## Compile with -d:withCli; use --prompt for one shot or --interactive for TUI.
import nimagent

when isMainModule:
  let agent = newAgent(config = applicationConfig(interactive = true,
    workspaceTools = false, modules = [cognitionModule(amReview)]))
  quit(waitFor agent.runCliMain(tui = TuiOptions(enabled: true)))
