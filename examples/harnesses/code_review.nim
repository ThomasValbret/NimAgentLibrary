## Compile with -d:withCli; pass the task using --prompt.
import nimagent

proc codeReviewHarness*(root = "./workspace", provider: LLMProvider = nil): Agent =
  newAgent(provider = provider, config = buildConfig(interactive = true, workspaceTools = false,
    modules = [workspaceModule(root), cognitionModule(amReview)]))

when isMainModule:
  quit(waitFor codeReviewHarness().runCliMain(tui = TuiOptions(enabled: true)))
