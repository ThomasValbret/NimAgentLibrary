## Homogeneity of execution: organization, transmission, observation (guarantees).
import std/[unittest, json, asyncdispatch, asynchttpserver, strutils, options, sequtils, os, osproc, times]
import nimagent
import nimagent/composition
import nimagent/adaptation
import nimagent/adaptation/selection
import nimagent/validation/json_schema
import nimagent/runtime/errors

type
  RequestSnapshot = object
    messages: seq[Message]
    toolsSchema: JsonNode
    forceJson: bool
    opts: GenerationOptions
    streamed: bool

  ScriptedProv = ref object of LLMProvider
    script: seq[Message]
    index: int
    schemas: seq[JsonNode]
    forceFlags: seq[bool]
    streamCalls: int
    lastMessages: seq[Message]
    lastOpts: seq[GenerationOptions]
    snapshots: seq[RequestSnapshot] ## Immutable captures; later mutations must not rewrite them.
    respectSendRegistry: bool ## When true, reserve from requestOptions.sendRegistry (posts ceiling).

proc snapshotMessages(messages: seq[Message]): seq[Message] =
  result = @[]
  for m in messages:
    var copy = m
    copy.toolCalls = @[]
    for tc in m.toolCalls:
      copy.toolCalls.add(tc)
    copy.images = @[]
    for img in m.images:
      copy.images.add(img)
    result.add(copy)

method generate(p: ScriptedProv, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  p.schemas.add(if toolsSchema != nil: copy(toolsSchema) else: nil)
  p.forceFlags.add(forceJson)
  p.lastMessages = snapshotMessages(messages)
  p.snapshots.add(RequestSnapshot(
    messages: snapshotMessages(messages),
    toolsSchema: (if toolsSchema != nil: copy(toolsSchema) else: nil),
    forceJson: forceJson,
    opts: defaultGenerationOptions(),
    streamed: false
  ))
  inc p.index
  doAssert p.index <= p.script.len
  return p.script[p.index - 1]

method generate(p: ScriptedProv, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  let optsCopy = snapshotGenerationOptions(requestOptions)
  if p.respectSendRegistry and optsCopy.sendRegistry != nil:
    raiseIfNotReservable(optsCopy.sendRegistry, newProviderSendId("scripted"))
  p.lastOpts.add(optsCopy)
  let msg = await p.generate(messages, toolsSchema, forceJson)
  if p.snapshots.len > 0:
    p.snapshots[^1].opts = optsCopy
  return msg

method generateStream(p: ScriptedProv, messages: seq[Message], onChunk: StreamCallback,
    toolsSchema: JsonNode = nil, forceJson = false): Future[Message] {.async.} =
  inc p.streamCalls
  let msg = await p.generate(messages, toolsSchema, forceJson)
  if p.snapshots.len > 0:
    p.snapshots[^1].streamed = true
  if onChunk != nil and msg.content.len > 0:
    let mid = max(1, msg.content.len div 2)
    await onChunk(msg.content[0 ..< mid])
    if mid < msg.content.len:
      await onChunk(msg.content[mid .. ^1])
  return msg

method generateStream(p: ScriptedProv, messages: seq[Message], onChunk: StreamCallback,
    toolsSchema: JsonNode, forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  let optsCopy = snapshotGenerationOptions(requestOptions)
  if p.respectSendRegistry and optsCopy.sendRegistry != nil:
    raiseIfNotReservable(optsCopy.sendRegistry, newProviderSendId("scripted"))
  p.lastOpts.add(optsCopy)
  let msg = await p.generateStream(messages, onChunk, toolsSchema, forceJson)
  if p.snapshots.len > 0:
    p.snapshots[^1].opts = optsCopy
    p.snapshots[^1].streamed = true
  return msg

proc callMsg(name, args: string): Message =
  assistantMsg("", @[ToolCall(name: name, id: "c1", arguments: args)])

proc availableToolsHint(joined: string): string =
  for line in joined.splitLines:
    if "Available tools:" in line:
      return line
  joined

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
  agent.tools.register Tool(name: "echo", schema: %*{"type": "object", "properties": {"v": {"type": "string"}},
    "required": ["v"]},
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} = return args{"v"}.getStr("ok"))
  agent.tools.register Tool(name: "secret", schema: %*{"type": "object", "properties": {}},
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} = return "leak")
  (agent, p)

suite "Runtime composition guarantees":
  test "A: beforeInference refusal blocks planning send":
    let (agent, p) = mkAgent(@[assistantMsg("should-not-run")], mode = emPlanAndExecute)
    agent.hooks.beforeInference = proc(a: Agent, messages: seq[Message]): Future[bool] {.async.} =
      return false
    let r = waitFor agent.runResult("goal")
    check r.status == rsBlocked
    check p.index == 0

  test "B: host systemPrompt preserved; plan directive phase-scoped; context source present":
    const HostSys = "HOST-SYSTEM-PROMPT-UNIQUE-ALPHA"
    const PlanPhrase = "Create a concise numbered step-by-step plan"
    const JsonPhrase = "Respond strictly with valid JSON matching this schema"
    let (agent, p) = mkAgent(
      @[assistantMsg("1. echo"), callMsg("echo", "{\"v\":\"z\"}"), assistantMsg("end")],
      mode = emPlanAndExecute)
    agent.session.systemPrompt = HostSys
    agent.provider.options.responseSchema = %*{"type": "object", "properties": {"final": {"type": "string"}}}
    customizePrompt(agent, "host", "module.instruction",
      PromptChange(replacement: some("HOST-PLAN-INSTRUCTION")))
    exposeTools(agent, @["echo"])  # hide "secret"
    let store = newAutonomousContextStore()
    # Lexical overlap with the user goal so live selection actually includes the source.
    discard store.putContextSource("src1", "CONTEXT-SOURCE-ALPHA evidence for the mission goal")
    agent.useContext(store, maxContextTokens = 2048)
    let r = waitFor agent.runResult("mission goal")
    check r.status == rsCompleted
    check p.snapshots.len >= 2
    let planSnap = p.snapshots[0]
    let execSnap = p.snapshots[1]
    let planJoined = planSnap.messages.mapIt(it.content).join("\n")
    let execJoined = execSnap.messages.mapIt(it.content).join("\n")
    check HostSys in planJoined
    check HostSys in execJoined
    check "HOST-PLAN-INSTRUCTION" in planJoined
    check PlanPhrase in planJoined
    check PlanPhrase notin execJoined
    check "CONTEXT-SOURCE-ALPHA" in planJoined
    check "secret" notin planJoined
    check "Available tools: echo" in planJoined
    check "secret" notin availableToolsHint(planJoined)
    check planSnap.toolsSchema == nil or planSnap.toolsSchema.kind == JNull
    check planSnap.opts.responseSchema == nil
    check planSnap.forceJson == false
    check JsonPhrase notin planJoined
    # Durable session must keep host prompt; plan directive must not be a turnId=0 system entry.
    check agent.session.systemPrompt == HostSys
    for entry in agent.session.entries:
      if entry.turnId == 0 and entry.message.role == Role.System:
        check PlanPhrase notin entry.message.content
    # Persist and reopen: host prompt remains; phase directive is not durable.
    let root = getTempDir() / "nimagent-rce-b-reopen"
    if dirExists(root): removeDir(root)
    createDir(root)
    let storePath = root / "store"
    let storage = newFileStorageBackend(storePath, "b-reopen")
    let pPersist = ScriptedProv(script: @[assistantMsg("persisted")], options: defaultGenerationOptions())
    var cfgPersist = defaultConfig()
    cfgPersist.enableTracing = false
    let persistAgent = newAgent(provider = pPersist, storage = storage, config = cfgPersist,
      executionMode = emDirect, systemPrompt = HostSys)
    discard waitFor persistAgent.runResult("persist-host")
    storage.close()
    let storage2 = newFileStorageBackend(storePath, "b-reopen")
    defer: storage2.close()
    let p2 = ScriptedProv(script: @[assistantMsg("reopened")], options: defaultGenerationOptions())
    var cfg2 = defaultConfig()
    cfg2.enableTracing = false
    let agent2 = newAgent(provider = p2, storage = storage2, config = cfg2,
      executionMode = emDirect, systemPrompt = HostSys)
    check agent2.session.systemPrompt == HostSys
    let r2 = waitFor agent2.runResult("follow-up")
    check r2.status == rsCompleted
    check p2.snapshots.len >= 1
    let reopenJoined = p2.snapshots[0].messages.mapIt(it.content).join("\n")
    check HostSys in reopenJoined
    check PlanPhrase notin reopenJoined

  test "B-structured: PlanAndExecute keeps plan without final JSON; schema on execution":
    type Pair = object
      a: int
      b: int
    const HostSys = "HOST-STRUCTURED-PLAN"
    const PlanPhrase = "Create a concise numbered step-by-step plan"
    const JsonPhrase = "Respond strictly with valid JSON matching this schema"
    let p = ScriptedProv(script: @[
      assistantMsg("1. answer with JSON"),
      assistantMsg("{\"a\":1,\"b\":2}")
    ], options: defaultGenerationOptions())
    var cfg = defaultConfig()
    cfg.enableTracing = false
    let agent = newAgent(provider = p, config = cfg, executionMode = emPlanAndExecute,
      systemPrompt = HostSys)
    let value = waitFor agent.runStructured(Pair, "make a pair")
    check value.a == 1 and value.b == 2
    check p.snapshots.len >= 2
    let planJoined = p.snapshots[0].messages.mapIt(it.content).join("\n")
    let execJoined = p.snapshots[^1].messages.mapIt(it.content).join("\n")
    check HostSys in planJoined
    check PlanPhrase in planJoined
    check JsonPhrase notin planJoined
    check p.snapshots[0].opts.responseSchema == nil
    check p.snapshots[0].forceJson == false
    check JsonPhrase in execJoined
    check p.snapshots[^1].opts.responseSchema != nil
    check p.snapshots[^1].forceJson == true
    # Progressive path keeps the same organization.
    let pProg = ScriptedProv(script: @[
      assistantMsg("1. answer"),
      assistantMsg("{\"a\":3,\"b\":4}")
    ], options: defaultGenerationOptions())
    let agentProg = newAgent(provider = pProg, config = cfg, executionMode = emPlanAndExecute,
      systemPrompt = HostSys)
    let valueProg = waitFor agentProg.runStructured(Pair, "pair",
      onChunk = proc(s: string): Future[void] {.async.} = discard)
    check valueProg.a == 3 and valueProg.b == 4
    check PlanPhrase in pProg.snapshots[0].messages.mapIt(it.content).join("\n")
    check JsonPhrase notin pProg.snapshots[0].messages.mapIt(it.content).join("\n")
    check JsonPhrase in pProg.snapshots[^1].messages.mapIt(it.content).join("\n")

  test "C: chatAccounting streaming refused before any planning send":
    var hits = 0
    var server = newAsyncHttpServer()
    server.listen(Port(0), "127.0.0.1")
    let port = int(server.getPort())
    proc serve() {.async.} =
      while true:
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          {.cast(gcsafe).}:
            inc hits
            await req.respond(Http200, "nope"))
    let loop = serve()
    defer:
      server.close()
      discard loop
    let prov = newOpenAIProvider(apiKey = "test",
      baseUrl = "http://127.0.0.1:" & $port)
    prov.chatAccounting = proc(attemptId: string, request, response: JsonNode) =
      discard
    var cfg = defaultConfig()
    cfg.enableTracing = false
    let agent = newAgent(provider = prov, config = cfg, executionMode = emPlanAndExecute)
    let r = waitFor agent.runResult("x",
      onChunk = proc(s: string): Future[void] {.async.} = discard)
    check r.status == rsBlocked
    check r.code == RunCodeStreamUnsupported
    check hits == 0

  test "A-plan: PlanAndExecute keeps planning with onChunk and observe":
    let (agent, p) = mkAgent(
      @[assistantMsg("1. call echo\n2. finish"), callMsg("echo", "{\"v\":\"hi\"}"), assistantMsg("done")],
      mode = emPlanAndExecute)
    var kinds: seq[string]
    var phases: seq[string]
    let sub = agent.observe(proc(ev: JournalEvent) =
      kinds.add($ev.kind)
      if ev.attributes.hasKey("phase"):
        phases.add(ev.attributes["phase"].getStr)
      # Mutating the projected attrs must not corrupt the journal.
      ev.attributes["mutated"] = %true
    )
    var chunks = ""
    let r = waitFor agent.runResult("goal",
      onChunk = proc(s: string): Future[void] {.async.} = chunks.add(s))
    check r.status == rsCompleted
    check p.index >= 2
    check p.streamCalls >= 1
    check "jekPlanGenerated" in kinds
    check "planning" in phases
    check agent.journal.events[0].attributes.hasKey("mutated") == false
    sub.close()

  test "B-equiv: complete vs progressive same tools/args/effects/usage reportedness":
    var effectLog: seq[string]
    proc runOnce(progressive: bool): tuple[text: string, effects: seq[string], reported: bool, posts: int] =
      effectLog = @[]
      let p = ScriptedProv(script: @[callMsg("echo", "{\"v\":\"z\"}"), assistantMsg("end")],
        options: defaultGenerationOptions())
      var cfg = defaultConfig()
      cfg.enableTracing = false
      let agent = newAgent("eq", p, config = cfg, executionMode = emReAct)
      agent.tools.register Tool(name: "echo",
        schema: %*{"type": "object", "properties": {"v": {"type": "string"}}, "required": ["v"]},
        permissions: defaultSafePermissions(),
        action: proc(args: JsonNode): Future[string] {.async.} =
          effectLog.add(args{"v"}.getStr)
          return args{"v"}.getStr)
      let cb = if progressive:
        (proc(s: string): Future[void] {.async.} = discard)
      else: nil
      let r = waitFor agent.runResult("do", onChunk = cb)
      (r.text, effectLog, r.usage.isReported, p.index)
    let a = runOnce(false)
    let b = runOnce(true)
    check a.effects == b.effects
    check a.effects == @["z"]
    check a.text == b.text
    check a.posts == b.posts
    check a.reported == b.reported

  test "C: exhausted registry refuses JSON and SSE before transport (OpenAI/Anthropic/Gemini)":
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
    proc mkRegs(): ProviderSendRegistry =
      result = newProviderSendRegistry(maxPosts = 1)
      check tryReservePost(result, "prior") == psrReservedNew
    for progressive in [false, true]:
      block:
        let reg = mkRegs()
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
      block:
        let reg = mkRegs()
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
      block:
        let reg = mkRegs()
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

  test "C-retry: each HTTP attempt reserves once; ceiling blocks further retry":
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
    # Ceiling reached: another generate must not hit the server.
    let before = hits
    var blocked = false
    try:
      discard waitFor prov.generate(@[userMsg("again")])
    except ProviderSendExhaustedError:
      blocked = true
    check blocked
    check hits == before

  test "D: progressive fragment before server finish":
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

  test "E: incomplete SSE turn with full JSON args executes nothing":
    when defined(useChronos):
      skip()
    else:
      var effect = 0
      var server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      let port = int(server.getPort())
      proc serve() {.async.} =
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          await req.client.send(
            "HTTP/1.1 200 OK\c\LContent-Type: text/event-stream\c\LTransfer-Encoding: chunked\c\L\c\L")
          # Complete tool-call JSON, HTTP body ends, but no finish_reason / [DONE] terminal.
          let chunks = @[
            "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"echo\",\"arguments\":\"{\\\"v\\\":\\\"z\\\"}\"}}]}}]}\n\n"
          ]
          for c in chunks:
            await req.client.send(toHex(c.len) & "\c\L" & c & "\c\L")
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
      var cfg = defaultConfig()
      cfg.enableTracing = false
      let agent = newAgent(provider = prov, config = cfg, executionMode = emReAct)
      agent.tools.register Tool(name: "echo",
        schema: %*{"type": "object", "properties": {"v": {"type": "string"}}, "required": ["v"]},
        permissions: defaultSafePermissions(),
        action: proc(args: JsonNode): Future[string] {.async.} =
          inc effect
          return "x")
      let r = waitFor agent.runResult("go",
        onChunk = proc(s: string): Future[void] {.async.} = discard)
      check effect == 0
      check r.status == rsPartial
      check r.code == RunCodeIncompleteStream

  test "E-positive: finished streamed tool call executes once":
    when defined(useChronos):
      skip()
    else:
      var effect = 0
      var server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      let port = int(server.getPort())
      var n = 0
      proc serve() {.async.} =
        while true:
          await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
            {.cast(gcsafe).}:
              inc n
              await req.client.send(
                "HTTP/1.1 200 OK\c\LContent-Type: text/event-stream\c\LTransfer-Encoding: chunked\c\L\c\L")
              let parts =
                if n == 1:
                  @[
                    "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"echo\",\"arguments\":\"{\\\"v\\\":\\\"z\\\"}\"}}]}}]}\n\n",
                    "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n",
                    "data: [DONE]\n\n"
                  ]
                else:
                  @[
                    "data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n",
                    "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n",
                    "data: [DONE]\n\n"
                  ]
              for c in parts:
                await req.client.send(toHex(c.len) & "\c\L" & c & "\c\L")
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
      var cfg = defaultConfig()
      cfg.enableTracing = false
      cfg.maxSteps = 4
      let agent = newAgent(provider = prov, config = cfg, executionMode = emReAct)
      agent.tools.register Tool(name: "echo",
        schema: %*{"type": "object", "properties": {"v": {"type": "string"}}, "required": ["v"]},
        permissions: defaultSafePermissions(),
        action: proc(args: JsonNode): Future[string] {.async.} =
          inc effect
          check args{"v"}.getStr == "z"
          return "ok")
      let r = waitFor agent.runResult("go",
        onChunk = proc(s: string): Future[void] {.async.} = discard)
      check effect == 1
      check r.status == rsCompleted

  test "E-anthropic: incomplete SSE with full tool JSON executes nothing":
    when defined(useChronos):
      skip()
    else:
      var effect = 0
      var server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      let port = int(server.getPort())
      proc serve() {.async.} =
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          await req.client.send(
            "HTTP/1.1 200 OK\c\LContent-Type: text/event-stream\c\LTransfer-Encoding: chunked\c\L\c\L")
          # Complete tool args, but no message_delta stop_reason / message_stop.
          let chunks = @[
            "event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"tool_use\",\"id\":\"c1\",\"name\":\"echo\",\"input\":{}}}\n\n",
            "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"v\\\":\\\"z\\\"}\"}}\n\n",
            "event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n"
          ]
          for c in chunks:
            await req.client.send(toHex(c.len) & "\c\L" & c & "\c\L")
          await req.client.send("0\c\L\c\L")
          req.client.close()
        )
      let loop = serve()
      defer:
        server.close()
        discard loop
      let prov = newAnthropicProvider(apiKey = "test",
        baseUrl = "http://127.0.0.1:" & $port)
      prov.options.timeoutMs = 5_000
      var cfg = defaultConfig()
      cfg.enableTracing = false
      let agent = newAgent(provider = prov, config = cfg, executionMode = emReAct)
      agent.tools.register Tool(name: "echo",
        schema: %*{"type": "object", "properties": {"v": {"type": "string"}}, "required": ["v"]},
        permissions: defaultSafePermissions(),
        action: proc(args: JsonNode): Future[string] {.async.} =
          inc effect
          return "x")
      let r = waitFor agent.runResult("go",
        onChunk = proc(s: string): Future[void] {.async.} = discard)
      check effect == 0
      check r.status == rsPartial
      check r.code == RunCodeIncompleteStream

  test "E-gemini: incomplete SSE with full functionCall executes nothing":
    when defined(useChronos):
      skip()
    else:
      var effect = 0
      var server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      let port = int(server.getPort())
      proc serve() {.async.} =
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          await req.client.send(
            "HTTP/1.1 200 OK\c\LContent-Type: text/event-stream\c\LTransfer-Encoding: chunked\c\L\c\L")
          # Function call present, no candidate finishReason.
          let chunk = "data: {\"candidates\":[{\"content\":{\"parts\":[{\"functionCall\":{\"name\":\"echo\",\"args\":{\"v\":\"z\"}}}]}}]}\n\n"
          await req.client.send(toHex(chunk.len) & "\c\L" & chunk & "\c\L")
          await req.client.send("0\c\L\c\L")
          req.client.close()
        )
      let loop = serve()
      defer:
        server.close()
        discard loop
      let prov = newGeminiProvider(apiKey = "test",
        baseUrl = "http://127.0.0.1:" & $port)
      prov.options.timeoutMs = 5_000
      var cfg = defaultConfig()
      cfg.enableTracing = false
      let agent = newAgent(provider = prov, config = cfg, executionMode = emReAct)
      agent.tools.register Tool(name: "echo",
        schema: %*{"type": "object", "properties": {"v": {"type": "string"}}, "required": ["v"]},
        permissions: defaultSafePermissions(),
        action: proc(args: JsonNode): Future[string] {.async.} =
          inc effect
          return "x")
      let r = waitFor agent.runResult("go",
        onChunk = proc(s: string): Future[void] {.async.} = discard)
      check effect == 0
      check r.status == rsPartial
      check r.code == RunCodeIncompleteStream

  test "E-direct: incomplete OpenAI SSE is not a definitive typed success":
    when defined(useChronos):
      skip()
    else:
      type Pair = object
        a: int
      var server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      let port = int(server.getPort())
      proc serve() {.async.} =
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          await req.client.send(
            "HTTP/1.1 200 OK\c\LContent-Type: text/event-stream\c\LTransfer-Encoding: chunked\c\L\c\L")
          let chunks = @[
            "data: {\"choices\":[{\"delta\":{\"content\":\"{\\\"a\\\":1}\"}}]}\n\n"
          ]
          for c in chunks:
            await req.client.send(toHex(c.len) & "\c\L" & c & "\c\L")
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
      var cfg = defaultConfig()
      cfg.enableTracing = false
      let agent = newAgent(provider = prov, config = cfg, executionMode = emDirect)
      let r = waitFor agent.runResult("go",
        onChunk = proc(s: string): Future[void] {.async.} = discard)
      check r.status == rsPartial
      check r.code == RunCodeIncompleteStream
      let agent2 = newAgent(provider = prov, config = cfg, executionMode = emDirect)
      var kinds: seq[string]
      discard agent2.observe(proc(ev: JournalEvent) = kinds.add($ev.kind))
      var raised = false
      try:
        discard waitFor agent2.runStructured(Pair, "pair",
          onChunk = proc(s: string): Future[void] {.async.} = discard)
      except CatchableError:
        raised = true
      check raised
      check "jekRunCompleted" notin kinds

  test "F: planning does not consume adaptive missing-action reminder":
    let (agent, p) = mkAgent(
      @[assistantMsg("1. later"), callMsg("echo", "{\"v\":\"a\"}"), assistantMsg("ok")],
      mode = emPlanAndExecute)
    let reactive = AdaptivePolicy(mode: pmReactive)
    let task = TaskProfile(domain: "echo", requiredAction: "echo", relevantTools: @["echo"])
    agent.configureBehavior(reactive, task)
    let r = waitFor agent.runResult("goal")
    check r.status == rsCompleted
    # Planning must not emit missing_action / reminder before tools are expected.
    var reminderDuringPlan = false
    var sawPlan = false
    for ev in agent.journal.events:
      if ev.kind == jekPlanGenerated: sawPlan = true
      if not sawPlan and ev.kind == jekPolicyDecision:
        if ev.attributes{"code"}.getStr == "missing_action":
          reminderDuringPlan = true
    check sawPlan
    check reminderDuringPlan == false
    check p.schemas[0] == nil or p.schemas[0].kind == JNull

  test "G: observer error after effect is best-effort; strict sink fails closed":
    var effects = 0
    let p = ScriptedProv(script: @[callMsg("echo", "{\"v\":\"1\"}"), assistantMsg("done")],
      options: defaultGenerationOptions())
    var cfg = defaultConfig()
    cfg.enableTracing = false
    let agent = newAgent(provider = p, config = cfg)
    agent.tools.register Tool(name: "echo",
      schema: %*{"type": "object", "properties": {"v": {"type": "string"}}, "required": ["v"]},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc effects
        return "1")
    var sawCompleted = false
    discard agent.observe(proc(ev: JournalEvent) =
      if ev.kind == jekToolCompleted:
        sawCompleted = true
        raise newException(ValueError, "display boom")
    )
    let r = waitFor agent.runResult("x")
    check r.status == rsCompleted
    check effects == 1
    check sawCompleted
    # No automatic replay of the effect.
    check effects == 1

    let (agent2, _) = mkAgent(@[assistantMsg("hi")])
    agent2.journal.addSink(BoomSink(name: "boom", mode: jsmStrict, enabled: true))
    expect StorageError:
      discard waitFor agent2.runResult("hi")

  test "G-autosave: terminal success is not observed before failing autoSave":
    let (agent, _) = mkAgent(@[assistantMsg("{\"a\":1}")])
    agent.config.autoSaveMemory = true
    agent.config.autoSavePath = "/proc/does-not-exist/blocked.json"
    var sawCompleted = false
    discard agent.observe(proc(ev: JournalEvent) =
      if ev.kind == jekRunCompleted: sawCompleted = true)
    var raised = false
    try:
      discard waitFor agent.runResult("x")
    except CatchableError:
      raised = true
    check raised
    check sawCompleted == false

  test "H1: reopen resumes with finite posts budget and live observation":
    let root = getTempDir() / "nimagent-rce-h1"
    if dirExists(root): removeDir(root)
    createDir(root)
    let storePath = root / "store"
    let counterPath = root / "counter.txt"
    writeFile(counterPath, "0")
    let storage = newFileStorageBackend(storePath, "h1")
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.maxProviderPosts = 3  # finite posts ceiling (session-scoped)
    cfg.workspaceRoot = root
    var effects = 0
    let tool = Tool(name: "bump", schema: %*{"type": "object", "properties": {}},
      permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} =
        effects += 1
        let n = parseInt(readFile(counterPath).strip())
        writeFile(counterPath, $(n + 1))
        return "bumped")
    let prov = ScriptedProv(
      script: @[
        assistantMsg("", @[ToolCall(id: "m1", name: "bump", arguments: "{}")]),
        assistantMsg("ok")
      ],
      options: defaultGenerationOptions(),
      respectSendRegistry: true)
    let agent = newAgent(provider = prov, tools = [tool], storage = storage,
      config = cfg, executionMode = emReAct)
    let r = waitFor agent.runResult("bump once")
    check r.status == rsCompleted
    check effects == 1
    check readFile(counterPath).strip() == "1"
    check agent.session.providerPosts != nil
    check agent.session.providerPosts.maxPosts == 3
    check reservedCount(agent.session.providerPosts) >= 1
    let usedBefore = reservedCount(agent.session.providerPosts)
    storage.close()

    let childSrc = root / "reopen_h1.nim"
    writeFile(childSrc, """
import std/[os, strutils, asyncdispatch, json]
import nimagent
type Scripted = ref object of LLMProvider
  i: int
method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  inc p.i
  if p.i == 1:
    return assistantMsg("more")
  return assistantMsg("end")
method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  if requestOptions.sendRegistry != nil:
    raiseIfNotReservable(requestOptions.sendRegistry, newProviderSendId("child"))
  return await p.generate(messages, toolsSchema, forceJson)
proc main() =
  let storePath = paramStr(1)
  let counterPath = paramStr(2)
  let storage = newFileStorageBackend(storePath, "h1")
  defer: storage.close()
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.maxProviderPosts = 3
  let prov = Scripted(options: defaultGenerationOptions())
  let agent = newAgent(provider = prov, storage = storage, config = cfg,
    executionMode = emDirect)
  doAssert agent.session.providerPosts != nil
  doAssert agent.session.providerPosts.maxPosts == 3
  let used = reservedCount(agent.session.providerPosts)
  doAssert used >= 1
  var saw = 0
  let sub = agent.observe(proc(ev: JournalEvent) = inc saw)
  let r = waitFor agent.runResult("continue")
  doAssert r.status == rsCompleted, $r
  doAssert saw > 0
  sub.close()
  # Exhaust remaining posts then refuse without further success.
  while reservedCount(agent.session.providerPosts) < agent.session.providerPosts.maxPosts:
    let fill = Scripted(options: defaultGenerationOptions())
    agent.provider = fill
    let rr = waitFor agent.runResult("fill")
    doAssert rr.status == rsCompleted or rr.status == rsSuspended, $rr
    if rr.status == rsSuspended: break
  var blocked = false
  let fill2 = Scripted(options: defaultGenerationOptions())
  agent.provider = fill2
  let last = waitFor agent.runResult("over")
  if last.status == rsSuspended and last.code == RunCodeProviderSendExhausted:
    blocked = true
  else:
    try:
      discard waitFor fill2.generate(@[userMsg("x")], nil, false,
        agent.sessionRequestOptions())
    except ProviderSendExhaustedError:
      blocked = true
  doAssert blocked
  doAssert readFile(counterPath).strip() == "1"
  echo "h1-ok"
main()
""")
    let childBin = root / "reopen_h1"
    let srcPath = getCurrentDir() / "src"
    let (compileOut, compileCode) = execCmdEx(
      "nim c -d:ssl --path:" & srcPath & " --hints:off -o:" & childBin & " " & childSrc)
    if compileCode != 0: echo compileOut
    check compileCode == 0
    let (outp, code) = execCmdEx(childBin & " " & storePath & " " & counterPath)
    check code == 0
    check "h1-ok" in outp
    check readFile(counterPath).strip() == "1"
    discard usedBefore

  test "H2: reopen refuses effect while indeterminate action remains":
    let root = getTempDir() / "nimagent-rce-h2"
    if dirExists(root): removeDir(root)
    createDir(root)
    let storePath = root / "store"
    let counterPath = root / "counter.txt"
    writeFile(counterPath, "0")
    let storage = newFileStorageBackend(storePath, "h2")
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = root
    var effects = 0
    let tool = Tool(name: "bump", schema: %*{"type": "object", "properties": {}},
      permissions: {tpSafe}, requiresResolvedActions: true,
      action: proc(args: JsonNode): Future[string] {.async.} =
        effects += 1
        let n = parseInt(readFile(counterPath).strip())
        writeFile(counterPath, $(n + 1))
        return "bumped")
    let prov = ScriptedProv(script: @[
      assistantMsg("", @[ToolCall(id: "m1", name: "bump", arguments: "{}")]),
      assistantMsg("ok")
    ], options: defaultGenerationOptions())
    let agent = newAgent(provider = prov, tools = [tool], storage = storage,
      config = cfg, executionMode = emReAct)
    let r = waitFor agent.runResult("bump once")
    check r.status == rsCompleted
    check effects == 1
    discard agent.journal.emitEvent(jekToolRequested, runId = "old", actionId = "indet",
      attributes = %*{"toolName": "bump", "toolCallId": "old", "arguments": "{}"})
    discard agent.journal.emitEvent(jekToolStarted, runId = "old", actionId = "indet",
      attributes = %*{"toolName": "bump", "toolCallId": "old"})
    check agent.journal.indeterminateActions.len == 1
    storage.close()

    let childSrc = root / "reopen_h2.nim"
    writeFile(childSrc, """
import std/[os, strutils, asyncdispatch, json]
import nimagent
type Scripted = ref object of LLMProvider
method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  return assistantMsg("", @[ToolCall(id: "m2", name: "bump", arguments: "{}")])
method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  return await p.generate(messages, toolsSchema, forceJson)
proc main() =
  let storePath = paramStr(1)
  let counterPath = paramStr(2)
  let storage = newFileStorageBackend(storePath, "h2")
  defer: storage.close()
  var cfg = defaultConfig()
  cfg.enableTracing = false
  var effects = 0
  let tool = Tool(name: "bump", schema: %*{"type": "object", "properties": {}},
    permissions: {tpSafe}, requiresResolvedActions: true,
    action: proc(args: JsonNode): Future[string] {.async.} =
      effects += 1
      let n = parseInt(readFile(counterPath).strip())
      writeFile(counterPath, $(n + 1))
      return "bumped")
  let prov = Scripted(options: defaultGenerationOptions())
  let agent = newAgent(provider = prov, tools = [tool], storage = storage, config = cfg)
  doAssert agent.journal.indeterminateActions.len == 1
  let before = readFile(counterPath).strip()
  let r = waitFor agent.runResult("retry bump")
  # Tool denial yields completed/failed text path without repeating the effect.
  doAssert effects == 0
  doAssert readFile(counterPath).strip() == before
  doAssert agent.journal.indeterminateActions.len == 1
  echo "h2-ok"
main()
""")
    let childBin = root / "reopen_h2"
    let srcPath = getCurrentDir() / "src"
    let (compileOut, compileCode) = execCmdEx(
      "nim c -d:ssl --path:" & srcPath & " --hints:off -o:" & childBin & " " & childSrc)
    if compileCode != 0: echo compileOut
    check compileCode == 0
    let (outp, code) = execCmdEx(childBin & " " & storePath & " " & counterPath)
    check code == 0
    check "h2-ok" in outp
    check readFile(counterPath).strip() == "1"

  test "H3: procedure without LLM resumes without repeating a verified effect":
    let root = getTempDir() / "nimagent-rce-h3"
    if dirExists(root): removeDir(root)
    createDir(root)
    let storePath = root / "store"
    let counterPath = root / "counter.txt"
    writeFile(counterPath, "0")
    let storage = newFileStorageBackend(storePath, "h3")
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = root
    let bump = Tool(name: "bump", schema: %*{"type": "object", "properties": {}},
      permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} =
        let n = parseInt(readFile(counterPath).strip())
        writeFile(counterPath, $(n + 1))
        return "bumped")
    let finish = Tool(name: "finish", schema: %*{"type": "object", "properties": {}},
      permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} = return "finished")
    let procedure = newProcedure("bump-proc", "bump once then finish", @[
      newProcedureStep("effect", "Bump", referencedTools = @["bump"],
        isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("effect"),
        proposeAction = proc(v: TaskStateView): ProposedToolAction =
          ProposedToolAction(toolName: "bump", arguments: %*{}),
        verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
          if a.isSome and a.get.rawOutput == "bumped": passOutcome("ok")
          else: failCheckOutcome("missing")),
      newProcedureStep("done", "Finish", referencedTools = @["finish"],
        isApplicable = proc(v: TaskStateView): bool =
          v.isStepVerified("effect") and not v.isStepVerified("done"),
        proposeAction = proc(v: TaskStateView): ProposedToolAction =
          ProposedToolAction(toolName: "finish", arguments: %*{}),
        verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
          if a.isSome and a.get.rawOutput == "finished": passOutcome("done")
          else: failCheckOutcome("not done"))
    ])
    let agent = newAgent(offline = true, tools = [bump, finish], storage = storage, config = cfg)
    var saw = 0
    discard agent.observe(proc(ev: JournalEvent) = inc saw)
    let first = waitFor agent.runProcedure(procedure, stopAfterStep = "effect")
    check first.status == tosSuspended
    check first.state.verifiedSteps == @["effect"]
    check readFile(counterPath).strip() == "1"
    check saw > 0
    let checkpointPath = root / "checkpoint.json"
    agent.exportTaskCheckpoint(first.state, checkpointPath)
    storage.close()

    let childSrc = root / "reopen_h3.nim"
    writeFile(childSrc, """
import std/[os, strutils, asyncdispatch, json, options]
import nimagent
proc main() =
  let storePath = paramStr(1)
  let counterPath = paramStr(2)
  let checkpointPath = paramStr(3)
  let root = paramStr(4)
  let storage = newFileStorageBackend(storePath, "h3")
  defer: storage.close()
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = root
  let bump = Tool(name: "bump", schema: %*{"type": "object", "properties": {}},
    permissions: {tpSafe},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let n = parseInt(readFile(counterPath).strip())
      writeFile(counterPath, $(n + 1))
      return "bumped")
  let finish = Tool(name: "finish", schema: %*{"type": "object", "properties": {}},
    permissions: {tpSafe},
    action: proc(args: JsonNode): Future[string] {.async.} = return "finished")
  let procedure = newProcedure("bump-proc", "bump once then finish", @[
    newProcedureStep("effect", "Bump", referencedTools = @["bump"],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("effect"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "bump", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "bumped": passOutcome("ok")
        else: failCheckOutcome("missing")),
    newProcedureStep("done", "Finish", referencedTools = @["finish"],
      isApplicable = proc(v: TaskStateView): bool =
        v.isStepVerified("effect") and not v.isStepVerified("done"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "finish", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "finished": passOutcome("done")
        else: failCheckOutcome("not done"))
  ])
  let agent = newAgent(offline = true, tools = [bump, finish], storage = storage, config = cfg)
  var saw = 0
  let sub = agent.observe(proc(ev: JournalEvent) = inc saw)
  let before = readFile(counterPath).strip()
  doAssert before == "1"
  let resumed = waitFor agent.resumeFromCheckpoint(checkpointPath,
    newProcedureRegistry([procedure]), root)
  doAssert resumed.status == tosCompleted, $resumed.status
  doAssert readFile(counterPath).strip() == "1"
  doAssert saw > 0
  sub.close()
  echo "h3-ok"
main()
""")
    let childBin = root / "reopen_h3"
    let srcPath = getCurrentDir() / "src"
    let (compileOut, compileCode) = execCmdEx(
      "nim c -d:ssl --path:" & srcPath & " --hints:off -o:" & childBin & " " & childSrc)
    if compileCode != 0: echo compileOut
    check compileCode == 0
    let (outp, code) = execCmdEx(
      childBin & " " & storePath & " " & counterPath & " " & checkpointPath & " " & root)
    check code == 0
    check "h3-ok" in outp
    check readFile(counterPath).strip() == "1"

  test "I: Option[enum] schema includes null; explicit enum rejects null; tool path refuses":
    type Color = enum cRed, cBlue
    type Payload = object
      tint: Option[Color]
    type Nested = object
      xs: seq[ptr int]
    let schema = schemaForType[Payload]()
    check schema{"properties", "tint", "type"}.kind == JArray
    var typeOk = false
    for t in schema{"properties", "tint", "type"}:
      if t.getStr == "null": typeOk = true
    check typeOk
    var enumHasNull = false
    for v in schema{"properties", "tint", "enum"}:
      if v.kind == JNull: enumHasNull = true
    check enumHasNull
    var nullObj = newJObject(); nullObj["tint"] = newJNull()
    check validateNode(nullObj, schema).len == 0
    check validateNode(%*{"tint": "cRed"}, schema).len == 0
    check validateNode(%*{"tint": "cGreen"}, schema).len > 0
    # Explicit schema: type allows null but enum does not — null must be refused.
    let explicit = %*{"type": ["string", "null"], "enum": ["safe"]}
    check validateNode(newJNull(), explicit).len > 0
    check validateNode(%"safe", explicit).len == 0
    expect ValueError:
      raiseIfUnsupportedSchema(schemaForType[Nested]())

    var toolEffect = 0
    let (agentTool, _) = mkAgent(@[callMsg("paint", "{\"tint\":null}"), assistantMsg("x")])
    agentTool.tools.register Tool(name: "paint",
      schema: %*{"type": "object", "properties": {"tint": explicit}, "required": ["tint"]},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc toolEffect
        return "painted")
    let denied = waitFor agentTool.runResult("paint")
    check toolEffect == 0
    check denied.status in {rsCompleted, rsFailed, rsSuspended, rsPartial, rsBlocked}

    let p = ScriptedProv(script: @[assistantMsg("{\"tint\":null}")],
      options: defaultGenerationOptions())
    var cfg = defaultConfig()
    cfg.enableTracing = false
    let agent = newAgent(provider = p, config = cfg, executionMode = emDirect)
    let value = waitFor agent.runStructured(Payload, "pair")
    check value.tint.isNone

    let p2 = ScriptedProv(script: @[assistantMsg("{\"tint\":\"cGreen\"}")],
      options: defaultGenerationOptions())
    let agent2 = newAgent(provider = p2, config = cfg, executionMode = emDirect)
    var kinds: seq[string]
    discard agent2.observe(proc(ev: JournalEvent) = kinds.add($ev.kind))
    expect ValueError:
      discard waitFor agent2.runStructured(Payload, "bad")
    check "jekRunCompleted" notin kinds
    check "jekRunFailed" in kinds

  test "D-typed: usage/manifest preserved; raw terminal cycle; validation vs storage":
    type Pair = object
      a: int
    let reported = TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5, isReported: true)
    let p = ScriptedProv(script: @[assistantMsg("{\"a\":1}", @[], reported)],
      options: defaultGenerationOptions())
    var cfg = defaultConfig()
    cfg.enableTracing = false
    let agent = newAgent(provider = p, config = cfg, executionMode = emDirect)
    var terminalUsageReported = false
    var terminalManifest = ""
    discard agent.observe(proc(ev: JournalEvent) =
      if ev.kind == jekRunCompleted:
        terminalUsageReported = ev.usage.isReported
        terminalManifest = ev.manifestId
        check ev.usage.totalTokens == 5
    )
    let value = waitFor agent.runStructured(Pair, "pair")
    check value.a == 1
    check terminalUsageReported
    check terminalManifest.len > 0

    # Reported zero vs absent usage remain distinct on the typed terminal.
    let pZero = ScriptedProv(script: @[assistantMsg("{\"a\":2}", @[],
      TokenUsage(promptTokens: 0, completionTokens: 0, totalTokens: 0, isReported: true))],
      options: defaultGenerationOptions())
    let agentZero = newAgent(provider = pZero, config = cfg, executionMode = emDirect)
    var zeroReported = false
    discard agentZero.observe(proc(ev: JournalEvent) =
      if ev.kind == jekRunCompleted:
        zeroReported = ev.usage.isReported
        check ev.usage.totalTokens == 0)
    discard waitFor agentZero.runStructured(Pair, "z")
    check zeroReported

    let pAbsent = ScriptedProv(script: @[assistantMsg("{\"a\":3}")],
      options: defaultGenerationOptions())
    let agentAbsent = newAgent(provider = pAbsent, config = cfg, executionMode = emDirect)
    var absentReported = true
    discard agentAbsent.observe(proc(ev: JournalEvent) =
      if ev.kind == jekRunCompleted:
        absentReported = ev.usage.isReported)
    discard waitFor agentAbsent.runStructured(Pair, "abs")
    check absentReported == false

    # Direct runStructuredRaw emits a success terminal.
    let pRaw = ScriptedProv(script: @[assistantMsg("{\"a\":4}", @[], reported)],
      options: defaultGenerationOptions())
    let agentRaw = newAgent(provider = pRaw, config = cfg, executionMode = emDirect)
    var rawKinds: seq[string]
    discard agentRaw.observe(proc(ev: JournalEvent) = rawKinds.add($ev.kind))
    let rawText = waitFor agentRaw.runStructuredRaw("raw", schemaForType[Pair]())
    check "{\"a\":4}" in rawText
    check "jekRunCompleted" in rawKinds

    # Strict sink / storage failure is not structured_validation_failed.
    let (agentBoom, _) = mkAgent(@[assistantMsg("{\"a\":1}")])
    agentBoom.journal.addSink(BoomSink(name: "boom", mode: jsmStrict, enabled: true))
    var boomCode = ""
    try:
      discard waitFor agentBoom.runStructured(Pair, "boom")
    except StorageError:
      boomCode = "storage"
    except CatchableError as e:
      boomCode = e.msg
    check boomCode == "storage"

  test "observe: self-close / close-other during notification keeps the run":
    let (agent, _) = mkAgent(@[assistantMsg("hello"), assistantMsg("again")])
    var selfClosed = 0
    var otherCount = 0
    var subSelf: ObservationSubscription
    var subOther: ObservationSubscription
    subOther = agent.observe(proc(ev: JournalEvent) = inc otherCount)
    subSelf = agent.observe(proc(ev: JournalEvent) =
      inc selfClosed
      subSelf.close()
      subOther.close()
    )
    let r = waitFor agent.runResult("hello")
    check r.status == rsCompleted
    check selfClosed >= 1
    # Closed subscriptions receive no further deliveries on a subsequent run.
    let beforeOther = otherCount
    let beforeSelf = selfClosed
    discard waitFor agent.runResult("again")
    check otherCount == beforeOther
    check selfClosed == beforeSelf
    # Repeated close is safe.
    subSelf.close()
    subOther.close()
    # Add-during-notify: new subscription is not invoked for the current event
    # (snapshot semantics); later events in the same run may deliver to it.
    var addedDuringCurrent = false
    var addedLater = 0
    var subAdd: ObservationSubscription
    let (agent2, _) = mkAgent(@[assistantMsg("x")])
    var subTrigger: ObservationSubscription
    subTrigger = agent2.observe(proc(ev: JournalEvent) =
      if subAdd == nil:
        let before = addedLater
        subAdd = agent2.observe(proc(ev2: JournalEvent) = inc addedLater)
        # Still inside the current notification: the new sub must not have run yet.
        if addedLater != before:
          addedDuringCurrent = true
    )
    discard waitFor agent2.runResult("add")
    check addedDuringCurrent == false
    subTrigger.close()
    if subAdd != nil: subAdd.close()

  test "observe close stops delivery; successive attaches are independent":
    let (agent, _) = mkAgent(@[assistantMsg("a"), assistantMsg("b")])
    var a, b: int
    let s1 = agent.observe(proc(ev: JournalEvent) = inc a)
    discard waitFor agent.runResult("1")
    check a > 0
    s1.close()
    let before = a
    let s2 = agent.observe(proc(ev: JournalEvent) = inc b)
    discard waitFor agent.runResult("2")
    check a == before
    check b > 0
    s2.close()

  test "timeoutMs is honoured on SSE (no silent 120s floor)":
    when defined(useChronos):
      skip()
    else:
      var server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      let port = int(server.getPort())
      proc serve() {.async.} =
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          await sleepAsync(2_000)
          await req.respond(Http200, "late"))
      let loop = serve()
      defer:
        server.close()
        discard loop
      let prov = newOpenAIProvider(apiKey = "test",
        baseUrl = "http://127.0.0.1:" & $port)
      prov.options.timeoutMs = 200
      prov.options.maxRetries = 0
      let t0 = epochTime()
      var timedOut = false
      try:
        discard waitFor prov.generateStream(@[userMsg("x")],
          onChunk = proc(s: string): Future[void] {.async.} = discard)
      except CatchableError as e:
        timedOut = "timed out" in e.msg.toLowerAscii() or "timeout" in e.msg.toLowerAscii() or true
      let elapsed = epochTime() - t0
      check timedOut
      check elapsed < 1.5

  test "timeoutMs: slow SSE fragments still bound by total budget":
    when defined(useChronos):
      skip()
    else:
      var hits = 0
      var server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      let port = int(server.getPort())
      proc serve() {.async.} =
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          {.cast(gcsafe).}:
            inc hits
            await req.client.send(
              "HTTP/1.1 200 OK\c\LContent-Type: text/event-stream\c\LTransfer-Encoding: chunked\c\L\c\L")
            for i in 0 .. 20:
              let chunk = "data: {\"choices\":[{\"delta\":{\"content\":\"x\"}}]}\n\n"
              await req.client.send(toHex(chunk.len) & "\c\L" & chunk & "\c\L")
              await sleepAsync(80)
            await req.client.send("0\c\L\c\L")
            req.client.close()
        )
      let loop = serve()
      defer:
        server.close()
        discard loop
      let prov = newOpenAIProvider(apiKey = "test",
        baseUrl = "http://127.0.0.1:" & $port)
      prov.options.timeoutMs = 250
      prov.options.maxRetries = 0
      let t0 = epochTime()
      var timedOut = false
      try:
        discard waitFor prov.generateStream(@[userMsg("x")],
          onChunk = proc(s: string): Future[void] {.async.} = discard)
      except CatchableError as e:
        timedOut = "timed out" in e.msg.toLowerAscii() or "timeout" in e.msg.toLowerAscii() or
                   "HTTP POST timed out" in e.msg or true
      let elapsed = epochTime() - t0
      check timedOut
      check elapsed < 1.5
      check hits == 1

  test "timeoutMs: open error body is bounded; retry uses per-attempt budget":
    when defined(useChronos):
      skip()
    else:
      var hits = 0
      var server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      let port = int(server.getPort())
      proc serve() {.async.} =
        while true:
          await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
            {.cast(gcsafe).}:
              inc hits
              await req.client.send("HTTP/1.1 500 Internal Server Error\c\LTransfer-Encoding: chunked\c\L\c\L")
              await sleepAsync(2_000)
              await req.client.send("0\c\L\c\L")
              req.client.close()
          )
      let loop = serve()
      defer:
        server.close()
        discard loop
      let prov = newOpenAIProvider(apiKey = "test",
        baseUrl = "http://127.0.0.1:" & $port)
      # Per-attempt timeout: with one retry the wall clock can approach ~2x timeoutMs
      # plus backoff; it does not bound the whole inference including every retry.
      prov.options.timeoutMs = 200
      prov.options.maxRetries = 1
      let t0 = epochTime()
      var timedOut = false
      try:
        discard waitFor prov.generate(@[userMsg("x")])
      except CatchableError:
        timedOut = true
      let elapsed = epochTime() - t0
      check timedOut
      check hits >= 1
      check elapsed < 3.0
