## Local deterministic checks using only the public package API.
import std/[unittest, strutils]
import nimagent

var events: seq[string]
var entered, release: Future[void]
var effects = 0

llmTool("Waits for the peer task and adds", async = true):
  proc addLater*(a: int, b: int = 22): int =
    inc effects
    events.add("tool:entered")
    entered.complete()
    await release
    events.add("tool:resumed")
    return a + b

llmTool "Historical pure tool":
  proc pureAdd(a, b: int): int = a + b

llmTool "Historical inferred return type":
  proc inferredAnswer(): auto = 42

llmTool "Historical async tool":
  proc oldAdd(a, b: int): Future[int] {.async.} =
    await sleepAsync(1)
    return a + b

llmTool "Historical Future-returning adapter without an async pragma":
  proc oldFutureFactory(): Future[int] = oldAdd(20, 22)

llmTool("Already async, metadata is idempotent", async = true):
  proc alreadyAsync(): Future[int] {.async.} =
    await sleepAsync(1)
    return 42

type Answer = int
llmTool("Business type alias", async = true):
  proc aliasedAnswer(): Answer =
    await sleepAsync(1)
    return 42

const enableAsync = true
llmTool("Returns structured JSON", async = enableAsync):
  proc structured(value: int): JsonNode =
    await sleepAsync(1)
    return %*{"value": value, "ready": true}

var voidEffects = 0
llmTool("Void result", async = true):
  proc notify(): void =
    await sleepAsync(1)
    inc voidEffects

llmTool("Implicit void result", async = true):
  proc notifyImplicit() =
    await sleepAsync(1)
    inc voidEffects

llmTool "Historical void":
  proc notifyOld(): Future[void] {.async.} =
    await sleepAsync(1)
    inc voidEffects

type Nothing = void
var aliasEntered, aliasRelease: Future[void]
var aliasEffects = 0

llmTool("Aliased void with a real wait", async = true):
  proc notifyAlias(): Nothing =
    aliasEntered.complete()
    await aliasRelease
    inc aliasEffects

# Classify the resolved return type in historical forms too.
llmTool "Historical void alias":
  proc notifyOldAlias(): Future[Nothing] {.async.} =
    await sleepAsync(1)
    inc aliasEffects

llmTool "Pure void alias":
  proc notifyPureAlias(): Nothing =
    inc aliasEffects

llmTool("Pure with explicit false", async = false):
  proc explicitSync(a: int): Answer = a

llmTool("Fails after yielding", async = true):
  proc failsLater(): int =
    await sleepAsync(1)
    raise newException(ValueError, "failure after await")

var confirmedEffects = 0
llmTool("Protected async tool", secAlways, {tpRequiresConfirmation, tpNoNetwork}, async = true):
  proc protectedLater(value: int = 42): int =
    await sleepAsync(1)
    inc confirmedEffects
    return value

llmTool("Security only", secAlways, async = true):
  proc securityOnly(): int =
    await sleepAsync(1)
    return 42

llmTool("Permissions only", {tpNoNetwork, tpReadOnly}, async = true):
  proc permissionsOnly(): int =
    await sleepAsync(1)
    return 42

# agentTool keeps its historical contract and delegates to llmTool.
let inlinePure = agentTool("Inline pure"):
  proc inlineMultiply(a, b: int): int = a * b
let inlineAsync = agentTool("Inline old async", secNone):
  proc inlineLater(): Future[int] {.async.} =
    await sleepAsync(1)
    return 42

type FixtureProvider = ref object of LLMProvider
  requests: seq[ToolCall]
  received: seq[Message]
  sends: int

method generate(p: FixtureProvider, messages: seq[Message],
                toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  inc p.sends
  p.received = messages
  if p.sends == 1:
    return assistantMsg("", p.requests)
  return assistantMsg("All tools completed")

proc quietConfig(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false

proc resetBarrier() =
  effects = 0
  events = @[]
  entered = newFuture[void]("entered")
  release = newFuture[void]("release")

suite "llmTool async metadata":
  test "an actual awaiting tool yields to a peer in the same agent loop":
    resetBarrier()
    let provider = FixtureProvider(options: defaultGenerationOptions(), requests: @[
      ToolCall(id: "later", name: "addLater", arguments: "{\"a\":20}")])
    let agent = newAgent(provider, tools = [addLaterTool()], config = quietConfig())
    proc exercise() {.async.} =
      let pending = agent.runResult("Add 20 and 22")
      await entered
      events.add("peer:progress")
      check not pending.finished
      release.complete()
      let reply = await pending
      check reply.status == rsCompleted
    waitFor exercise()
    check effects == 1
    check events == @["tool:entered", "peer:progress", "tool:resumed"]
    check provider.sends == 2
    var receivedTool = false
    for msg in provider.received:
      if msg.role == Role.Tool:
        check msg.toolCallId == "later"
        check msg.content == "42"
        receivedTool = true
    check receivedTool
    var storedTool = false
    for msg in agent.memory.messages:
      if msg.role == Role.Tool:
        check msg.content == "42"
        storedTool = true
    check storedTool
    echo "order: ", events.join(" -> ")

  test "pure, old async and metadata async coexist and really execute":
    resetBarrier()
    release.complete()
    let provider = FixtureProvider(options: defaultGenerationOptions(), requests: @[
      ToolCall(id: "pure", name: "pureAdd", arguments: "{\"a\":20,\"b\":22}"),
      ToolCall(id: "old", name: "oldAdd", arguments: "{\"a\":20,\"b\":22}"),
      ToolCall(id: "new", name: "addLater", arguments: "{\"a\":20,\"b\":22}")])
    let agent = newAgent(provider, tools = [pureAddTool(), oldAddTool(), addLaterTool()],
                         config = quietConfig())
    check agent.runSync("Use all three tools").status == rsCompleted
    var count = 0
    for msg in provider.received:
      if msg.role == Role.Tool:
        check msg.content == "42"
        inc count
    check count == 3
    check effects == 1

  test "void has empty payload, structured serialization, idempotence and inline compatibility":
    voidEffects = 0
    let tools = newToolRegistry([notifyTool(), notifyImplicitTool(), notifyOldTool(),
      structuredTool(), inferredAnswerTool(), aliasedAnswerTool(), alreadyAsyncTool(), oldFutureFactoryTool(), explicitSyncTool(), inlinePure, inlineAsync])
    for name in ["notify", "notifyImplicit", "notifyOld"]:
      check (waitFor tools.invokeToolRaw(name, "{}")) == ""
    check voidEffects == 3
    check parseJson(waitFor tools.invokeToolRaw("structured", "{\"value\":42}")) ==
      %*{"value":42,"ready":true}
    check (waitFor tools.invokeToolRaw("inferredAnswer", "{}")) == "42"
    check (waitFor tools.invokeToolRaw("aliasedAnswer", "{}")) == "42"
    check (waitFor tools.invokeToolRaw("alreadyAsync", "{}")) == "42"
    check (waitFor tools.invokeToolRaw("oldFutureFactory", "{}")) == "42"
    check (waitFor tools.invokeToolRaw("explicitSync", "{\"a\":42}")) == "42"
    check (waitFor tools.invokeToolRaw("inlineMultiply", "{\"a\":6,\"b\":7}")) == "42"
    check (waitFor tools.invokeToolRaw("inlineLater", "{}")) == "42"

  test "void aliases await completion once and keep historical forms":
    aliasEntered = newFuture[void]("aliasEntered")
    aliasRelease = newFuture[void]("aliasRelease")
    aliasEffects = 0
    let tools = newToolRegistry([notifyAliasTool(), notifyOldAliasTool(), notifyPureAliasTool()])
    proc exerciseAlias() {.async.} =
      let pending = tools.invokeToolRaw("notifyAlias", "{}")
      await aliasEntered
      check aliasEffects == 0
      check not pending.finished
      aliasRelease.complete()
      check (await pending) == ""
      check aliasEffects == 1
    waitFor exerciseAlias()
    check (waitFor tools.invokeToolRaw("notifyOldAlias", "{}")) == ""
    check aliasEffects == 2
    check (waitFor tools.invokeToolRaw("notifyPureAlias", "{}")) == ""
    check aliasEffects == 3

  test "wrong argument type is refused before any effect; exception after await is explicit":
    resetBarrier()
    let tools = newToolRegistry([addLaterTool(), failsLaterTool()])
    check "Error validating arguments" in (waitFor tools.invokeToolRaw("addLater", "{\"a\":\"20\"}"))
    check effects == 0
    check events.len == 0
    let failure = waitFor tools.invokeToolRaw("failsLater", "{}")
    check "Error executing tool" in failure
    check "failure after await" in failure

  test "metadata, defaults and confirmation authorization remain intact":
    let tool = addLaterTool()
    check tool.name == "addLater"
    check tool.description == "Waits for the peer task and adds"
    check tool.schema == %*{"type":"object", "properties":{
      "a":{"type":"integer"}, "b":{"type":"integer"}}, "required":["a"]}
    check tool.securityLevel == secNone
    check tool.permissions == defaultSafePermissions()
    check securityOnlyTool().securityLevel == secAlways
    check securityOnlyTool().permissions == defaultSafePermissions()
    check permissionsOnlyTool().securityLevel == secNone
    check permissionsOnlyTool().permissions == {tpNoNetwork, tpReadOnly}
    let guarded = protectedLaterTool()
    check guarded.description == "Protected async tool"
    check guarded.securityLevel == secAlways
    check guarded.permissions == {tpRequiresConfirmation, tpNoNetwork}
    confirmedEffects = 0
    var approvals = 0
    var approve = false
    let agent = newAgent(tools = [guarded], config = quietConfig(),
      confirmationHandler = proc(a: Agent, name: string, args: JsonNode,
                                 reason: string): Future[bool] {.async.} =
        inc approvals
        return approve)
    let request = ToolCall(id: "protected", name: "protectedLater", arguments: "{}")
    let denied = waitFor agent.dispatchToolCall(request, "protected", "run_denied")
    check denied.state == asDenied
    check confirmedEffects == 0
    approve = true
    let allowed = waitFor agent.dispatchToolCall(request, "protected", "run_allowed")
    check allowed.rawOutput == "42"
    check confirmedEffects == 1
    check approvals == 2
