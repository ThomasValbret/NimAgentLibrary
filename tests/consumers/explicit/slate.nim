import nimagent

let agent = buildAgent("Slate", AgentOptions(offline: true,
  config: AgentConfig(systemPrompt: "Keep an inventory.", enableTracing: false)))
doAssert agent.offline and agent.provider == nil
echo agent.name
