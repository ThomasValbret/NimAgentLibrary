import nimagent
llmTool "Adds two integers":
  proc add(a, b: int): int = a + b
let agent = newAgent(tools = [addTool()])
agent.provider.options.timeoutMs = 180_000
quit(waitFor agent.runCliMain())
