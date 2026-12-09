## Pure deterministic SDK regressions; no HTTP provider is invoked.
import std/[unittest, strutils]
import nimagent

type FixtureProvider = ref object of LLMProvider
  scenario: RunStatus
  calls: int
  received: seq[Message]

method generate(p: FixtureProvider, messages: seq[Message],
                toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  p.received = messages
  case p.scenario
  of rsFailed:
    raise newException(IOError, "fixture failure")
  of rsSuspended:
    return Message(role: Role.Assistant, toolCalls: @[
      ToolCall(id: "call", name: "add", arguments: "{\"a\":20,\"b\":22}")])
  of rsPartial:
    return Message(role: Role.Assistant, content: "part", finishReason: "length",
      usage: TokenUsage(totalTokens: 3, isReported: true))
  else:
    return assistantMsg("42")

method generateStream(p: FixtureProvider, messages: seq[Message],
                      onChunk: StreamCallback, toolsSchema: JsonNode = nil,
                      forceJson: bool = false): Future[Message] {.async.} =
  let message = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil:
    await onChunk(message.content)
  return message

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

proc fixtureAgent(status: RunStatus): Agent =
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.maxSteps = 1
  result = newAgent(FixtureProvider(scenario: status, options: defaultGenerationOptions()),
    tools = [addTool()], config = cfg)
  if status == rsBlocked:
    result.hooks.beforeInference = proc(a: Agent, messages: seq[Message]): Future[bool] {.async.} =
      return false

suite "Simple SDK entrypoints":
  test "array, seq, empty list, named and unnamed constructors":
    let toolList = @[addTool()]
    for agent in [newAgent(tools = [addTool()]), newAgent("Named", tools = toolList),
                  newAgent(nil, tools = toolList), newAgent("Named", nil, tools = [addTool()])]:
      check agent.tools.hasTool("add")
      check agent.tools.getToolSecurity("add") == secNone
      let issued = waitFor agent.dispatchToolCall(ToolCall(id: "sum", name: "add",
        arguments: """{"a":20,"b":22}"""), "Compute", agent.journal.newRunId())
      check issued.state == asCompleted and issued.rawOutput == "42"
    for agent in [newAgent(), newAgent("Named"), newAgent(tools = nil)]:
      for name in ["workspaceList","workspaceRead","workspaceWrite","workspaceSearch"]:
        check agent.tools.hasTool(name)
      check agent.security
      check agent.config.systemPrompt==GeneralistAgentPrompt
      check agent.allowsControl(cmArguments) and not agent.allowsControl(cmRemote)
      check not agent.allowsControl(cmInteractive)
      check agent.provider of OllamaProvider
    for agent in [newAgent(tools = []), newAgent(tools = @[]), newAgent("Named", tools = []),
                  newAgent("Named", tools = @[]), newAgent(nil, tools = []),
                  newAgent("Named", nil, tools = @[]), newAgent(config=defaultConfig())]:
      check agent.tools.getToolsSchema() == nil
      check agent.provider of OllamaProvider
      check agent.provider.resolvedModel() == "llama3.2"
    let registry = newToolRegistry([addTool()])
    check newAgent(tools = registry).tools == registry
    check newAgent("Old", nil, nil, registry).tools == registry

  test "runSync and await runResult preserve all five outcomes":
    for status in RunStatus:
      let syncAgent = fixtureAgent(status)
      let asyncAgent = fixtureAgent(status)
      let syncResult = syncAgent.runSync("fixture")
      let asyncResult = waitFor asyncAgent.runResult("fixture")
      check syncResult.status == status
      check syncResult.status == asyncResult.status
      check syncResult.code == asyncResult.code
      check syncResult.text == asyncResult.text
      # Debug async tracebacks contain the caller's line/function, by design.
      check syncResult.message.splitLines()[0] == asyncResult.message.splitLines()[0]
      check syncResult.usage == asyncResult.usage
      check syncResult.checkpointId.len == asyncResult.checkpointId.len
      check syncResult.runId.len > 0
      check syncResult.manifestId.len > 0

  test "runSync forwards streaming callback and images":
    let agent = fixtureAgent(rsCompleted)
    var chunks = ""
    let images = @["data:image/png;base64,ZmFrZQ=="]
    let reply = agent.runSync("fixture", images = images,
      onChunk = proc(chunk: string): Future[void] {.async.} = chunks.add(chunk))
    check reply.status == rsCompleted
    check reply.text == "42"
    check chunks == "42"
    var sawImages = false
    for message in FixtureProvider(agent.provider).received:
      if message.role == Role.User:
        check message.images == images
        sawImages = true
    check sawImages

  test "list constructor keeps security metadata and custom confirmation":
    var tool = addTool()
    tool.securityLevel = secAlways
    tool.permissions = {tpRequiresConfirmation, tpNoNetwork}
    var confirmations = 0
    let agent = newAgent(tools = [tool],
      confirmationHandler = proc(a: Agent, name: string, args: JsonNode,
                                 reason: string): Future[bool] {.async.} =
        inc confirmations
        return false)
    check agent.tools.getToolSecurity("add") == secAlways
    check agent.tools.getTool("add").permissions == tool.permissions
    let denied = waitFor agent.dispatchToolCall(
      ToolCall(id: "call", name: "add", arguments: "{\"a\":20,\"b\":22}"), "add", "run_test")
    check confirmations == 1
    check denied.state == asDenied
    check "Denied by user confirmation" in denied.rawOutput

  when not NimAgentWithCli:
    test "SDK without CLI keeps missing-handler refusal":
      var tool = addTool()
      tool.securityLevel = secAlways
      let agent = newAgent(tools = [tool])
      check agent.confirmationHandler == nil
      let denied = waitFor agent.dispatchToolCall(
        ToolCall(id: "call", name: "add", arguments: "{\"a\":20,\"b\":22}"), "add", "run_test")
      check denied.state == asDenied
      check "Confirmation required" in denied.rawOutput
