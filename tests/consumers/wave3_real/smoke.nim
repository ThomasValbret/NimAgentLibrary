include common
llmTool "Return the sum of two integers":
  proc add(a, b: int): int = a + b

block:
  let campaignProvider = provider()
  let agent = newAgent(provider = campaignProvider, tools = [addTool()],
    config = AgentConfig(enableTracing: false, maxSteps: 3, maxProviderSends: 2, maxProviderPosts: 2))
  save(output(agent, agent.runSync("Call add with a=17 and b=9, then report the actual tool result.")))
