## Role-based provider router: explicit selection, fallback attribution, stream gate.

import std/[unittest, asyncdispatch, json, strutils]
import ../src/nimagent/providers/router
import ../src/nimagent/messages

type
  ScriptProvider = ref object of LLMProvider
    label*: string
    replies*: seq[Message]
    failWith*: string
    failAfterChunk*: bool
    calls*: int
    streamCalls*: int

method providerKind*(p: ScriptProvider): string = "Script:" & p.label

method generate*(
  p: ScriptProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  discard messages
  discard toolsSchema
  discard forceJson
  inc p.calls
  if p.failWith.len > 0:
    raise newException(CatchableError, p.failWith)
  doAssert p.replies.len > 0
  return p.replies[min(p.calls - 1, p.replies.high)]

method generateStream*(
  p: ScriptProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  discard messages
  discard toolsSchema
  discard forceJson
  inc p.streamCalls
  if p.failAfterChunk:
    if onChunk != nil:
      await onChunk("partial")
    raise newException(CatchableError, "stream broke after chunk")
  if p.failWith.len > 0:
    raise newException(CatchableError, p.failWith)
  doAssert p.replies.len > 0
  let msg = p.replies[min(p.streamCalls - 1, p.replies.high)]
  if onChunk != nil and msg.content.len > 0:
    await onChunk(msg.content)
  return msg

suite "Provider router (explicit roles)":
  test "addRole and getTargetProvider honor explicit activeRole over tools schema":
    let mainP = ScriptProvider(label: "main", replies: @[assistantMsg("m")])
    let toolP = ScriptProvider(label: "tool", replies: @[assistantMsg("t")])
    let secP = ScriptProvider(label: "sec", replies: @[assistantMsg("s")])
    let router = newRouterLLMProvider(mainP)
    router.addRole(rTool, toolP)
    router.addRole(rSecurity, secP)
    let schema = %*[{"type": "function", "function": {"name": "echo"}}]
    # French system text is test material only — must not drive selection.
    let msgs = @[systemMsg("superviseur de sécurité — réflexion et mémoire")]
    var (role, prov) = router.getTargetProvider(msgs, schema)
    check role == rTool
    check ScriptProvider(prov).label == "tool"
    router.setActiveRole(rSecurity)
    (role, prov) = router.getTargetProvider(msgs, schema)
    check role == rSecurity
    check ScriptProvider(prov).label == "sec"

  test "French prompt keywords alone never select rSecurity or rCognitive":
    let mainP = ScriptProvider(label: "main", replies: @[assistantMsg("ok")])
    let secP = ScriptProvider(label: "sec", replies: @[assistantMsg("sec")])
    let cogP = ScriptProvider(label: "cog", replies: @[assistantMsg("cog")])
    let router = newRouterLLMProvider(mainP)
    router.addRole(rSecurity, secP)
    router.addRole(rCognitive, cogP)
    let msgs = @[systemMsg("Tu es le superviseur de sécurité. Fais une réflexion et un résumé de mémoire.")]
    let (role, prov) = router.getTargetProvider(msgs, nil)
    check role == rMain
    check ScriptProvider(prov).label == "main"

  test "fallback attributes usage/cost of both attempts":
    let mainP = ScriptProvider(label: "main", failWith: "main down",
      replies: @[assistantMsg("unused")])
    let fbP = ScriptProvider(label: "fb", replies: @[Message(
      role: Role.Assistant,
      content: "from-fallback",
      usage: TokenUsage(promptTokens: 7, completionTokens: 3, totalTokens: 10, isReported: true)
    )])
    let router = newRouterLLMProvider(mainP)
    router.addRole(rFallback, fbP)
    let msg = waitFor router.generate(@[userMsg("hi")])
    check msg.content == "from-fallback"
    check router.lastAttempts.len == 2
    check router.lastAttempts[0].role == rMain
    check router.lastAttempts[0].failed == true
    check router.lastAttempts[1].role == rFallback
    check router.lastAttempts[1].failed == false
    check router.lastAttempts[1].usage.promptTokens == 7
    check msg.usage.promptTokens == 7
    check msg.usage.completionTokens == 3
    check msg.usage.isReported

  test "after stream starts, fallback is refused":
    let mainP = ScriptProvider(label: "main", failAfterChunk: true,
      replies: @[assistantMsg("x")])
    let fbP = ScriptProvider(label: "fb", replies: @[assistantMsg("fallback-should-not-run")])
    let router = newRouterLLMProvider(mainP)
    router.addRole(rFallback, fbP)
    var chunks: seq[string] = @[]
    expect CatchableError:
      discard waitFor router.generateStream(@[userMsg("hi")],
        proc(c: string): Future[void] {.async.} = chunks.add(c))
    check chunks == @["partial"]
    check fbP.streamCalls == 0
    check router.lastAttempts.len == 1
    check router.lastAttempts[0].streamed == true
    check router.lastAttempts[0].failed == true

  test "stream failure before first chunk still falls back":
    let mainP = ScriptProvider(label: "main", failWith: "no chunk",
      replies: @[assistantMsg("x")])
    let fbP = ScriptProvider(label: "fb", replies: @[Message(
      role: Role.Assistant,
      content: "rescued",
      usage: TokenUsage(promptTokens: 2, completionTokens: 1, totalTokens: 3, isReported: true)
    )])
    let router = newRouterLLMProvider(mainP)
    router.addRole(rFallback, fbP)
    var chunks: seq[string] = @[]
    let msg = waitFor router.generateStream(@[userMsg("hi")],
      proc(c: string): Future[void] {.async.} = chunks.add(c))
    check msg.content == "rescued"
    check chunks == @["rescued"]
    check router.lastAttempts.len == 2
    check router.lastAttempts[0].streamed == false
    check router.lastAttempts[1].role == rFallback
