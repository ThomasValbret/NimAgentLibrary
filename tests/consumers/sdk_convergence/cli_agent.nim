import nimagent
llmTool "Adds two integers":
  proc add(a, b: int): int = a + b
let agent = newAgent(tools = [addTool()])
discard waitFor agent.runCli()
