## Tests for the main Agent

import std/[asyncdispatch, json, unittest]
import nimagent
import nimagent/providers/base

type
  MockProvider = ref object of LLMProvider
    responseQueue: seq[Message]
    callCount: int

proc newMockProvider(): MockProvider =
  MockProvider(responseQueue: @[], callCount: 0, options: defaultGenerationOptions())

proc queueResponse(provider: MockProvider, msg: Message) =
  provider.responseQueue.add(msg)

method generate*(provider: MockProvider, messages: seq[Message],
                 toolsSchema: JsonNode = nil,
                 forceJson: bool = false): Future[Message] {.async.} =
  provider.callCount += 1
  if provider.responseQueue.len > 0:
    result = provider.responseQueue[0]
    provider.responseQueue.delete(0)
  else:
    result = Message(role: Role.Assistant, content: "Default mock response")

method getEmbedding*(provider: MockProvider, text: string): Future[seq[float]] {.async.} =
  return @[1.0, 2.0, 3.0]

suite "Agent":
  test "Creating a minimal agent":
    let mock = newMockProvider()
    let agent = newAgent(name = "TestAgent", provider = mock)
    check agent.name == "TestAgent"
    check agent.config.maxSteps == 10
    check agent.config.systemPrompt == GeneralistAgentPrompt
    check agent.memory.systemPrompt == GeneralistAgentPrompt

  test "Partial AgentConfig literal still receives default systemPrompt":
    let mock = newMockProvider()
    let agent = newAgent(
      name = "PartialCfgAgent",
      provider = mock,
      config = AgentConfig(maxSteps: 5, enableTracing: false)
    )
    check agent.config.maxSteps == 5
    check agent.config.enableTracing == false
    check agent.config.systemPrompt == "You are a helpful AI assistant."
    check agent.memory.systemPrompt == "You are a helpful AI assistant."

  test "Simple execution with mock":
    let mock = newMockProvider()
    mock.queueResponse(Message(role: Role.Assistant, content: "Hello!"))

    let agent = newAgent(
      name = "TestAgent",
      provider = mock,
      config = AgentConfig(maxSteps: 10, enableTracing: false)
    )

    let response = waitFor agent.run("Say hello")
    check response == "Hello!"
    check mock.callCount == 1

  test "Exact final step completion does NOT emit false [Limit reached]":
    let mock = newMockProvider()
    mock.queueResponse(Message(
      role: Role.Assistant,
      content: "",
      toolCalls: @[ToolCall(id: "tc1", name: "echo", arguments: "{\"message\":\"hi\"}")]
    ))
    mock.queueResponse(Message(role: Role.Assistant, content: "Done on step 2"))

    let reg = newToolRegistry()
    reg.register(echoTool())

    let agent = newAgent(
      name = "TwoStepAgent",
      provider = mock,
      tools = reg,
      config = AgentConfig(maxSteps: 2, enableTracing: false)
    )
    let resp = waitFor agent.run("Test")
    check resp == "Done on step 2"

  test "applyRuntimeConfig respects allowedRuntimeConfigs flags":
    let p = newOpenAIProvider("sk-init", model = "gpt-4o-mini")
    let reg = newToolRegistry([echoTool()])
    let agent = newAgent(
      name = "CfgBot",
      provider = p,
      tools = reg,
      config = AgentConfig(maxSteps: 5, enableTracing: false)
    )
    agent.allowedRuntimeConfigs = {}
    # Explicit selection locks; security remains locked by default.
    check agent.security == true
    expect ValueError:
      agent.applyRuntimeConfig(%*{"model": "gpt-4o", "security": false})
    check agent.config.model == "gpt-4o-mini"
    check agent.security == true

    # Unlock cfgModel, cfgSecurity, and cfgProvider
    agent.allowedRuntimeConfigs = {cfgModel, cfgSecurity, cfgProvider}
    agent.applyRuntimeConfig(%*{
      "security": false,
      "toolSecurity": {"echo": "secAlways"},
      "provider": {"baseUrl": "https://proxy.example.com/v1/", "model": "gpt-4o"}
    })
    check agent.config.model == "gpt-4o"
    check agent.provider.resolvedModel() == "gpt-4o"
    check p.model == "gpt-4o-mini"
    check OpenAIProvider(agent.provider).baseUrl == "https://proxy.example.com/v1"
    check agent.security == false
    check agent.tools.getToolSecurity("echo") == secAlways

  test "One-liner agent construction with inline tools, systemPrompt, and security switch":
    let mock = newMockProvider()
    let agent = newAgent(
      "OneLinerBot",
      mock,
      tools = newToolRegistry([echoTool(), workspaceReadTool()]),
      systemPrompt = "Concise bot."
    )
    check agent.memory.systemPrompt == "Concise bot."
    check agent.security == true
    check agent.getToolSecurity("echo") == secNone
    check agent.getToolSecurity("workspaceRead") == secStandard
