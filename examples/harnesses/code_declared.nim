## Compile with -d:withCli; choose a dedicated Git workspace and its authorized paths.
import nimagent

let agent = newAgent(config = applicationConfig(interactive = true, workspaceTools = false,
  modules = @[projectSearchModule("./workspace", catalogueEditAnchors = true),
    projectEditModule("./workspace", @["src/main.py"], strategy = esDeclared)]))
quit(waitFor agent.runCliMain(tui = TuiOptions(enabled: true)))
