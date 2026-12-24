## Compile with -d:withCli; choose a dedicated Git workspace and its authorized paths.
import nimagent

let agent = newAgent(config = buildConfig(interactive = true, workspaceTools = false,
  modules = @[workspaceModule("./workspace", catalogueEditAnchors = true),
    workModule("./workspace", @["src/main.py"], strategy = esHashline)]))
quit(waitFor agent.runCliMain(tui = TuiOptions(enabled: true)))
