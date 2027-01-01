## Compile with -d:withCli; give tasks via --prompt or the TUI.
## Choose a real dedicated Git workspace and its authorized paths first.
## An approved command may execute candidate code; provide suitable isolation.
import nimagent

proc codeWorkModules*(root: string, modifiableFiles: seq[string],
    commands: seq[ApprovedCommandSpec] = @[],
    ranking = CatalogueRanking(mode: crmProgressive),
    strategy = esExact, catalogueEditAnchors = false): seq[ControlModule] =
  @[projectSearchModule(root, catalogueRanking = ranking, catalogueEditAnchors = catalogueEditAnchors),
    projectEditModule(root, modifiableFiles, strategy = strategy, commands = commands)]

when isMainModule:
  let agent = newAgent(config = applicationConfig(interactive = true, workspaceTools = false,
    modules = codeWorkModules("./workspace", @["src/main.py"], catalogueEditAnchors = true)))
  quit(waitFor agent.runCliMain(tui = TuiOptions(enabled: true)))
