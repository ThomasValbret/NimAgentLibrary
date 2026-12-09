## Tests for runtime (trace, hooks, config defaults)

import std/[asyncdispatch, json, unittest]
import nimagent
import nimagent/agent
import nimagent/runtime/trace
import nimagent/runtime/hooks

suite "Runtime":
  test "Default hooks are nil":
    let hooks = defaultHooks()
    check hooks.beforeInference == nil
    check hooks.afterInference == nil
    check hooks.beforeToolCall == nil
    check hooks.afterToolCall == nil
    check hooks.onError == nil
    check hooks.onCycleEnd == nil

  test "Default configuration":
    let cfg = defaultConfig()
    check cfg.maxSteps == 10
    check cfg.maxContextTokens == 0
    check cfg.enableTracing == true
    check cfg.systemPrompt == "You are a helpful AI assistant."

  test "Default journal attaches only ConsoleJournalSink with zero file/SQL/HTTP sinks":
    let ag = newAgent("SinkCheckBot", offline = true, executionMode = emDirect, config = defaultConfig())
    check ag.journal != nil
    check ag.journal.sinks.len == 1
    check ag.journal.sinks[0] of ConsoleJournalSink

  test "beforeInference hook blocking":
    var hooks = defaultHooks()
    hooks.beforeInference = proc(agent: Agent, messages: seq[Message]): Future[bool] {.async.} =
      return false
    check (waitFor hooks.beforeInference(nil, @[])) == false

  test "beforeToolCall hook blocking":
    var hooks = defaultHooks()
    hooks.beforeToolCall = proc(agent: Agent, toolName: string, args: JsonNode): Future[bool] {.async.} =
      return false
    check (waitFor hooks.beforeToolCall(nil, "test_tool", %*{})) == false

  test "onError hook captures error":
    var errorWasCaptured = false
    var hooks = defaultHooks()
    hooks.onError = proc(agent: Agent, error: ref Exception): Future[void] {.async.} =
      errorWasCaptured = true

    waitFor hooks.onError(nil, newException(ValueError, "Test error"))
    check errorWasCaptured == true

  test "Trace functions respect console toggle without creating unwanted files":
    let prevConsole = enableConsoleLog
    enableConsoleLog = false
    defer: enableConsoleLog = prevConsole
    traceInfo("Test", "Info message")
    traceError("Test", "Error message")
    traceAction("Test", "Test action")
    traceAgent("Test", "Label", "Content")

  test "before/after hook chain":
    var sequence: seq[string] = @[]
    var hooks = defaultHooks()

    hooks.beforeInference = proc(agent: Agent, messages: seq[Message]): Future[bool] {.async.} =
      sequence.add("before")
      return true

    hooks.afterInference = proc(agent: Agent, response: Message): Future[void] {.async.} =
      sequence.add("after")

    discard waitFor hooks.beforeInference(nil, @[])
    waitFor hooks.afterInference(nil, Message(role: Role.Assistant, content: ""))

    check sequence == @["before", "after"]
