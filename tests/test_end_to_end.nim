## End-to-end tests for the complete SDK

import std/[asyncdispatch, json, unittest, os, strutils]
import nimagent
import nimagent/providers/base

type
  E2EMockProvider = ref object of LLMProvider
    responses: seq[Message]
    currentIndex: int

proc newE2EMockProvider(): E2EMockProvider =
  E2EMockProvider(responses: @[], currentIndex: 0, options: defaultGenerationOptions())

proc addResponse(provider: E2EMockProvider, msg: Message) =
  provider.responses.add(msg)

method generate*(provider: E2EMockProvider, messages: seq[Message],
                 toolsSchema: JsonNode = nil,
                 forceJson: bool = false): Future[Message] {.async.} =
  if provider.currentIndex < provider.responses.len:
    result = provider.responses[provider.currentIndex]
    provider.currentIndex += 1
  else:
    result = Message(role: Role.Assistant, content: "Default response")

method getEmbedding*(provider: E2EMockProvider, text: string): Future[seq[float]] {.async.} =
  return @[1.0, 2.0, 3.0]

proc quietCfg(maxSteps: int = 10): AgentConfig =
  result = defaultConfig()
  result.maxSteps = maxSteps
  result.enableTracing = false

suite "End-to-End":
  test "Simple agent conversation":
    let mock = newE2EMockProvider()
    mock.addResponse(Message(role: Role.Assistant, content: "Hello!"))
    let agent = newAgent(name = "E2EAgent", provider = mock, config = quietCfg())
    let response1 = waitFor agent.run("Say hello")
    check response1 == "Hello!"

  test "Agent with persistent memory":
    let mock = newE2EMockProvider()
    mock.addResponse(Message(role: Role.Assistant, content: "I'm doing well"))
    let agent = newAgent(name = "MemoryAgent", provider = mock, config = quietCfg())
    discard waitFor agent.run("How are you?")
    check agent.memory.messages.len == 2

  test "Agent with complete tool calling":
    let mock = newE2EMockProvider()
    let tc = ToolCall(id: "call_1", name: "calculator", arguments: "{\"a\": 5, \"b\": 3}")
    mock.addResponse(Message(role: Role.Assistant, content: "I'm calculating", toolCalls: @[tc]))
    mock.addResponse(Message(role: Role.Assistant, content: "The result is 8"))

    proc calcAction(args: JsonNode): Future[string] {.async.} =
      return $(args["a"].getInt() + args["b"].getInt())

    let tools = newToolRegistry()
    tools.register(Tool(
      name: "calculator",
      description: "Calculates a sum",
      schema: %*{
        "type": "object",
        "properties": {"a": {"type": "integer"}, "b": {"type": "integer"}},
        "required": ["a", "b"]
      },
      action: calcAction
    ))

    let agent = newAgent(name = "ToolAgent", provider = mock, tools = tools, config = quietCfg())
    let response = waitFor agent.run("Calculate 5 + 3")
    check response == "The result is 8"
    check agent.memory.messages.len == 4

  test "Multiple tool calls in a single response":
    let mock = newE2EMockProvider()
    let tc1 = ToolCall(id: "call_1", name: "get_weather", arguments: "{\"city\": \"Paris\"}")
    let tc2 = ToolCall(id: "call_2", name: "get_time", arguments: "{}")

    mock.addResponse(Message(role: Role.Assistant, content: "Retrieving", toolCalls: @[tc1, tc2]))
    mock.addResponse(Message(role: Role.Assistant, content: "Information retrieved"))

    let tools = newToolRegistry()
    tools.register(Tool(
      name: "get_weather",
      description: "Get weather",
      schema: %*{},
      action: proc(args: JsonNode): Future[string] {.async.} = return "Sunny in " & args["city"].getStr()
    ))
    tools.register(Tool(
      name: "get_time",
      description: "Get time",
      schema: %*{},
      action: proc(args: JsonNode): Future[string] {.async.} = return "12:00"
    ))

    let agent = newAgent(name = "MultiToolAgent", provider = mock, tools = tools, config = quietCfg())
    let response = waitFor agent.run("Weather and time")
    check response == "Information retrieved"

  test "Agent with step limit":
    let mock = newE2EMockProvider()
    let tc = ToolCall(id: "call_loop", name: "loop", arguments: "{}")
    for i in 0 ..< 20:
      mock.addResponse(Message(role: Role.Assistant, content: "Loop " & $i, toolCalls: @[tc]))

    let tools = newToolRegistry()
    tools.register(Tool(
      name: "loop",
      description: "Loop tool",
      schema: %*{},
      action: proc(args: JsonNode): Future[string] {.async.} = return "loop result"
    ))

    let agent = newAgent(name = "LimitedAgent", provider = mock, tools = tools, config = quietCfg(maxSteps = 5))
    let response = waitFor agent.run("Test loop")
    check "[Limit reached after 5 steps]" in response

  test "Session save and restore":
    let mock = newE2EMockProvider()
    mock.addResponse(Message(role: Role.Assistant, content: "Message 1"))
    mock.addResponse(Message(role: Role.Assistant, content: "Message 2"))

    let agent = newAgent(name = "SessionAgent", provider = mock, config = quietCfg())
    discard waitFor agent.run("First message")
    discard waitFor agent.run("Second message")
    check agent.memory.messages.len == 4

    let sessionPath = getTempDir() / "nimagent_test_e2e_session.json"
    agent.memory.saveToDisk(sessionPath)
    defer: removeFile(sessionPath)

    let loadedMem = loadHistoryFromDisk(sessionPath)
    check loadedMem.messages.len == 4
