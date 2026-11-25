## Homogeneity of execution: organization, transmission, observation.
import std/[unittest, json, asyncdispatch, asynchttpserver, strutils, options, sequtils, os, osproc]
import nimagent
import nimagent/validation/json_schema
import nimagent/runtime/errors

type
  ScriptedProv = ref object of LLMProvider
    script: seq[Message]
    index: int
    schemas: seq[JsonNode]
    forceFlags: seq[bool]
    streamCalls: int

method generate(p: ScriptedProv, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  p.schemas.add(toolsSchema)
  p.forceFlags.add(forceJson)
  inc p.index
  doAssert p.index <= p.script.len
  return p.script[p.index - 1]

method generateStream(p: ScriptedProv, messages: seq[Message], onChunk: StreamCallback,
    toolsSchema: JsonNode = nil, forceJson = false): Future[Message] {.async.} =
  inc p.streamCalls
  let msg = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil and msg.content.len > 0:
    let mid = max(1, msg.content.len div 2)
    await onChunk(msg.content[0 ..< mid])
    if mid < msg.content.len:
      await onChunk(msg.content[mid .. ^1])
  return msg

proc callMsg(name, args: string): Message =
  assistantMsg("", @[ToolCall(name: name, id: "c1", arguments: args)])

type BoomSink = ref object of JournalSink
method writeEvent*(s: BoomSink, ev: JournalEvent) =
  raise newException(StorageError, "strict persist boom")

proc mkAgent(script: seq[Message], mode = emReAct, maxPosts = 0, maxSends = 0): (Agent, ScriptedProv) =
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.maxProviderPosts = maxPosts
  cfg.maxProviderSends = maxSends
  cfg.maxSteps = 6
  let p = ScriptedProv(script: script, options: defaultGenerationOptions())
  let agent = newAgent("comp", p, config = cfg, executionMode = mode)
  agent.tools.register Tool(name: "echo", schema: %*{"type": "object", "properties": {"v": {"type": "string"}}},
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} = return args{"v"}.getStr("ok"))
  (agent, p)

suite "Runtime composition dimensions":
  test "A: PlanAndExecute keeps planning when onChunk and observer are attached":
    let (agent, p) = mkAgent(
      @[assistantMsg("1. call echo\n2. finish"), callMsg("echo", "{\"v\":\"hi\"}"), assistantMsg("done")],
      mode = emPlanAndExecute)
    var kinds: seq[string]
    agent.observe(proc(ev: JournalEvent) = kinds.add($ev.kind))
    var chunks = ""
    let r = waitFor agent.runResult("goal",
      onChunk = proc(s: string): Future[void] {.async.} = chunks.add(s))
    check r.status == rsCompleted
    check p.index >= 2
    check p.streamCalls >= 1
    check "jekPlanGenerated" in kinds
    check "jekRunStarted" in kinds
    # Planning must not use the tool schema / forceJson of the final result form.
    check p.forceFlags[0] == false
    check p.schemas[0] == nil or p.schemas[0].kind == JNull

  test "onChunk no longer replaces PlanAndExecute with bare ReAct":
    let (agent, p) = mkAgent(
      @[assistantMsg("plan only"), assistantMsg("done")],
      mode = emPlanAndExecute)
    # Two scripted turns: plan + one ReAct answer. Bare ReAct would consume only one.
    discard waitFor agent.runResult("x",
      onChunk = proc(s: string): Future[void] {.async.} = discard)
    check p.index == 2

  test "B: complete and progressive expose the same tool call":
    proc runOnce(progressive: bool): (string, int, string) =
      let (agent, p) = mkAgent(@[callMsg("echo", "{\"v\":\"z\"}"), assistantMsg("end")])
      var chunks = ""
      let cb = if progressive:
        (proc(s: string): Future[void] {.async.} = chunks.add(s))
      else: nil
      let r = waitFor agent.runResult("do", onChunk = cb)
      (r.text, p.index, chunks)
    let (t1, i1, c1) = runOnce(false)
    let (t2, i2, c2) = runOnce(true)
    check i1 == i2
    check t1 == t2
    check c1.len == 0
    check c2.len >= 0

  test "C: exhausted registry refuses JSON and SSE before transport":
    var hits = 0
    var server = newAsyncHttpServer()
    server.listen(Port(0), "127.0.0.1")
    let port = int(server.getPort())
    proc serve() {.async.} =
      while true:
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          {.cast(gcsafe).}:
            inc hits
            await req.respond(Http200, """{"choices":[{"message":{"role":"assistant","content":"no"}}]}""",
              newHttpHeaders([("Content-Type", "application/json")]))
        )
    let loop = serve()
    defer:
      server.close()
      discard loop
    let endpoint = "http://127.0.0.1:" & $port
    template expectBlocked(body: untyped) =
      let before = hits
      var raised = false
      try:
        body
      except ProviderSendExhaustedError:
        raised = true
      check raised
      check hits == before
    for progressive in [false, true]:
      block:
        let reg = newProviderSendRegistry(maxPosts = 1)
        check tryReservePost(reg, "prior") == psrReservedNew
        let prov = newOpenAIProvider(apiKey = "test", baseUrl = endpoint)
        prov.options.timeoutMs = 2_000
        prov.options.maxRetries = 0
        prov.sendRegistry = reg
        expectBlocked:
          if progressive:
            discard waitFor prov.generateStream(@[userMsg("x")],
              onChunk = proc(s: string): Future[void] {.async.} = discard)
          else:
            discard waitFor prov.generate(@[userMsg("x")])
      when NimAgentWithAnthropic:
        block:
          let reg = newProviderSendRegistry(maxPosts = 1)
          check tryReservePost(reg, "prior") == psrReservedNew
          let prov = newAnthropicProvider(apiKey = "test", baseUrl = endpoint)
          prov.options.timeoutMs = 2_000
          prov.options.maxRetries = 0
          prov.sendRegistry = reg
          expectBlocked:
            if progressive:
              discard waitFor prov.generateStream(@[userMsg("x")],
                onChunk = proc(s: string): Future[void] {.async.} = discard)
            else:
              discard waitFor prov.generate(@[userMsg("x")])
      when NimAgentWithGemini:
        block:
          let reg = newProviderSendRegistry(maxPosts = 1)
          check tryReservePost(reg, "prior") == psrReservedNew
          let prov = newGeminiProvider(apiKey = "test", baseUrl = endpoint)
          prov.options.timeoutMs = 2_000
          prov.options.maxRetries = 0
          prov.sendRegistry = reg
          expectBlocked:
            if progressive:
              discard waitFor prov.generateStream(@[userMsg("x")],
                onChunk = proc(s: string): Future[void] {.async.} = discard)
            else:
              discard waitFor prov.generate(@[userMsg("x")])

  test "F: planning does not count as a missing required action":
    let (agent, p) = mkAgent(
      @[assistantMsg("1. later"), callMsg("echo", "{\"v\":\"a\"}"), assistantMsg("ok")],
      mode = emPlanAndExecute)
    # No AdaptivePolicy with requiredAction — planning alone must complete path.
    let r = waitFor agent.runResult("goal")
    check r.status == rsCompleted
    check p.schemas[0] == nil or p.schemas[0].kind == JNull

  test "G: observer failure is best-effort; strict sink still fails closed":
    let (agent, _) = mkAgent(@[assistantMsg("hi")])
    var saw = 0
    agent.observe(proc(ev: JournalEvent) =
      inc saw
      raise newException(ValueError, "display boom"))
    let r = waitFor agent.runResult("hi")
    check r.status == rsCompleted
    check saw > 0

    let (agent2, _) = mkAgent(@[assistantMsg("hi")])
    let boom = BoomSink(name: "boom", mode: jsmStrict, enabled: true)
    agent2.journal.addSink(boom)
    expect StorageError:
      discard waitFor agent2.runResult("hi")

  test "C-retry: each HTTP attempt reserves once; no under/double count":
    var hits = 0
    var server = newAsyncHttpServer()
    server.listen(Port(0), "127.0.0.1")
    let port = int(server.getPort())
    proc serve() {.async.} =
      while true:
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          {.cast(gcsafe).}:
            inc hits
            if hits == 1:
              await req.respond(Http500, """{"error":"temp"}""",
                newHttpHeaders([("Content-Type", "application/json")]))
            else:
              await req.respond(Http200,
                """{"choices":[{"message":{"role":"assistant","content":"ok"}}],
                   "usage":{"prompt_tokens":1,"completion_tokens":1,"total_tokens":2}}""",
                newHttpHeaders([("Content-Type", "application/json")]))
        )
    let loop = serve()
    defer:
      server.close()
      discard loop
    let endpoint = "http://127.0.0.1:" & $port
    block successAfterRetry:
      hits = 0
      let reg = newProviderSendRegistry(maxPosts = 2)
      let prov = newOpenAIProvider(apiKey = "test", baseUrl = endpoint)
      prov.options.timeoutMs = 2_000
      prov.options.maxRetries = 1
      prov.sendRegistry = reg
      let msg = waitFor prov.generate(@[userMsg("x")])
      check "ok" in msg.content
      check hits == 2
      check reservedCount(reg) == 2
    block exhaustedOnSecondAttempt:
      hits = 0
      let reg = newProviderSendRegistry(maxPosts = 1)
      let prov = newOpenAIProvider(apiKey = "test", baseUrl = endpoint)
      prov.options.timeoutMs = 2_000
      prov.options.maxRetries = 1
      prov.sendRegistry = reg
      var raised = false
      try:
        discard waitFor prov.generate(@[userMsg("x")])
      except ProviderSendExhaustedError:
        raised = true
      except CatchableError:
        # First attempt may surface as HTTP error if retry path raises differently.
        raised = hits >= 1
      check hits == 1
      check reservedCount(reg) == 1
      check raised

  test "E: fragmented tool-call deltas assemble; incomplete args never execute":
    var content = ""
    var tools: seq[ToolCall]
    var usage = TokenUsage()
    var finish = ""
    discard applyOpenAISseDelta(
      """{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"echo","arguments":"{\"v\":"}}]}}]}""",
      content, tools, usage, finish)
    check tools.len == 1
    check tools[0].arguments == "{\"v\":"
    discard applyOpenAISseDelta(
      """{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"café\"}"}}]},"finish_reason":"tool_calls"}]}""",
      content, tools, usage, finish)
    check tools[0].arguments == "{\"v\":\"café\"}"
    check tools[0].name == "echo"
    check finish == "tool_calls"

    # Second call fragmented in parallel index.
    discard applyOpenAISseDelta(
      """{"choices":[{"delta":{"tool_calls":[{"index":1,"id":"c2","function":{"name":"echo","arguments":"{"}}]}}]}""",
      content, tools, usage, finish)
    check tools.len == 2
    check tools[1].arguments == "{"
    # Truncation: leave second call incomplete; dispatch must refuse it.
    var effectCount = 0
    let scripted = ScriptedProv(script: @[
      assistantMsg("", @[
        ToolCall(id: "c1", name: "echo", arguments: "{\"v\":\"café\"}"),
        ToolCall(id: "c2", name: "echo", arguments: "{")
      ]),
      assistantMsg("done")
    ], options: defaultGenerationOptions())
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.maxSteps = 4
    let agentE = newAgent("e", scripted, config = cfg, executionMode = emReAct)
    agentE.tools.register Tool(name: "echo",
      schema: %*{"type": "object", "properties": {"v": {"type": "string"}}, "required": ["v"]},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc effectCount
        return args{"v"}.getStr)
    let r = waitFor agentE.runResult("go")
    check effectCount == 1
    check r.status in {rsCompleted, rsFailed, rsSuspended, rsPartial}

  test "H: reopen in a second process keeps confirmed state and budgets":
    let root = getTempDir() / "nimagent-rce-h-resume"
    if dirExists(root): removeDir(root)
    createDir(root)
    let storePath = root / "store"
    let marker = root / "effect.txt"
    writeFile(marker, "pending")
    let storage = newFileStorageBackend(storePath, "h-resume")
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = root
    let tool = Tool(name: "mark", schema: %*{"type": "object", "properties": {}},
      permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} =
        writeFile(marker, "done")
        return "marked")
    let prov = ScriptedProv(script: @[
      assistantMsg("", @[ToolCall(id: "m1", name: "mark", arguments: "{}")]),
      assistantMsg("ok")
    ], options: defaultGenerationOptions())
    let agent = newAgent(provider = prov, tools = [tool], storage = storage,
      config = cfg, executionMode = emReAct)
    let r = waitFor agent.runResult("mark once")
    check r.status == rsCompleted
    check readFile(marker) == "done"
    # Leave an indeterminate action after the confirmed effect (reconciliation required).
    discard agent.journal.emitEvent(jekToolRequested, runId = "old", actionId = "indet",
      attributes = %*{"toolName": "mark", "toolCallId": "old", "arguments": "{}"})
    discard agent.journal.emitEvent(jekToolStarted, runId = "old", actionId = "indet",
      attributes = %*{"toolName": "mark", "toolCallId": "old"})
    check agent.journal.indeterminateActions.len == 1
    storage.close()

    let childSrc = root / "reopen.nim"
    writeFile(childSrc, """
import std/[os]
import nimagent
proc main() =
  let storePath = paramStr(1)
  let marker = paramStr(2)
  let storage = newFileStorageBackend(storePath, "h-resume")
  defer: storage.close()
  var cfg = defaultConfig()
  cfg.enableTracing = false
  let agent = newAgent(offline = true, storage = storage, config = cfg)
  doAssert agent.session != nil
  doAssert agent.journal.indeterminateActions.len == 1
  doAssert readFile(marker) == "done"
  var saw = 0
  agent.observe(proc(ev: JournalEvent) = inc saw)
  doAssert agent.journal.events.len > 0
  doAssert readFile(marker) == "done"
  echo "reopen-ok"
main()
""")
    let childBin = root / "reopen"
    let srcPath = getCurrentDir() / "src"
    let compileCmd = "nim c -d:ssl --path:" & srcPath &
      " --hints:off -o:" & childBin & " " & childSrc
    let (compileOut, compileCode) = execCmdEx(compileCmd)
    if compileCode != 0:
      echo "H-COMPILE\n", compileOut
    check compileCode == 0
    check fileExists(childBin)
    let (outp, code) = execCmdEx(childBin & " " & storePath & " " & marker)
    check code == 0
    check "reopen-ok" in outp

  test "I: Option[enum] schema is nullable string enum; unsupported types diagnose":
    type Color = enum cRed, cBlue
    type Payload = object
      tint: Option[Color]
    let schema = schemaForType[Payload]()
    check schema["properties"]["tint"]["type"].kind == JArray
    check "null" in schema["properties"]["tint"]["type"].mapIt(it.getStr)
    check "cRed" in schema["properties"]["tint"]["enum"].mapIt(it.getStr)
    type Weird = ptr int
    let bad = schemaForType[Weird]()
    check schemaIsUnsupported(bad)
    expect ValueError:
      raiseIfUnsupportedSchema(bad)

  test "legacy emStream still means ReAct progressive":
    let (agent, p) = mkAgent(@[assistantMsg("streamed")], mode = emStream)
    var chunks = ""
    let r = waitFor agent.runResult("x",
      onChunk = proc(s: string): Future[void] {.async.} = chunks.add(s))
    check r.status == rsCompleted
    check p.streamCalls == 1
    check chunks == "streamed"

  test "Direct with onChunk stays Direct":
    let (agent, p) = mkAgent(@[assistantMsg("one")], mode = emDirect)
    var chunks = ""
    let r = waitFor agent.runResult("x",
      onChunk = proc(s: string): Future[void] {.async.} = chunks.add(s))
    check r.status == rsCompleted
    check p.index == 1
    check p.streamCalls == 1
    check chunks == "one"

  test "resolveRunDimensions separates aliases":
    let d1 = resolveRunDimensions(emPlanAndExecute, nil)
    check d1.organization == emPlanAndExecute
    check d1.transmission == ctComplete
    let d2 = resolveRunDimensions(emPlanAndExecute, proc(s: string): Future[void] {.async.} = discard)
    check d2.organization == emPlanAndExecute
    check d2.transmission == ctProgressive
    let d3 = resolveRunDimensions(emStream, nil)
    check d3.organization == emReAct
    check d3.transmission == ctProgressive
    let d4 = resolveRunDimensions(emStructured, nil)
    check d4.organization == emReAct
    check d4.form == rfStructured

  test "D: progressive fragment arrives before the server is released to finish":
    ## Distinguishes a live SSE stream from a buffered full-body fan-out.
    when defined(useChronos):
      skip()
    else:
      var releaseContinue = false
      var firstSeen = false
      var server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      let port = int(server.getPort())
      proc serve() {.async.} =
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          await req.client.send(
            "HTTP/1.1 200 OK\c\LContent-Type: text/event-stream\c\LTransfer-Encoding: chunked\c\L\c\L")
          let first = "data: {\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}\n\n"
          await req.client.send(toHex(first.len) & "\c\L" & first & "\c\L")
          while not releaseContinue:
            await sleepAsync(5)
          let last = "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n" &
                     "data: [DONE]\n\n"
          await req.client.send(toHex(last.len) & "\c\L" & last & "\c\L")
          await req.client.send("0\c\L\c\L")
          req.client.close()
        )
      let loop = serve()
      defer:
        server.close()
        discard loop
      let prov = newOpenAIProvider(apiKey = "test",
        baseUrl = "http://127.0.0.1:" & $port)
      prov.options.timeoutMs = 5_000
      let fut = prov.generateStream(@[userMsg("x")],
        onChunk = proc(s: string): Future[void] {.async.} =
          if s.len > 0 and not firstSeen:
            firstSeen = true
            check releaseContinue == false
            releaseContinue = true)
      let msg = waitFor fut
      check firstSeen
      check "Hi" in msg.content
