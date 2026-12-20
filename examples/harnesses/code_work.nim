## Compile with -d:withCli; give tasks via --prompt or the TUI.
## Choose a real dedicated Git workspace and its authorized paths first.
## An approved command may execute candidate code; provide suitable isolation.
import nimagent

proc codeWorkModules*(root: string, modifiableFiles: seq[string],
    commands: seq[ApprovedCommandSpec] = @[],
    ranking = CatalogueRanking(mode: crmProgressive)): seq[ControlModule] =
  @[workspaceModule(root, catalogueRanking = ranking),
    workModule(root, modifiableFiles, commands = commands)]

when isMainModule:
  let agent = newAgent(config = buildConfig(interactive = true, workspaceTools = false,
    modules = codeWorkModules("./workspace", @["src/main.nim"])))
  quit(waitFor agent.runCliMain(tui = TuiOptions(enabled: true)))
