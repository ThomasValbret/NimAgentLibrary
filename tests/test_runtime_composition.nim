## Homogeneity of execution: organization, transmission, observation (guarantees).
import std/[unittest, json, asyncdispatch, asynchttpserver, strutils, options, sequtils, os, osproc, times, monotimes]
import nimagent
import nimagent/context/presentation
import nimagent/adaptation/behavior
import nimagent/adaptation/selection
import nimagent/validation/json_schema
from nimagent/utils/async_compat import NetworkError
import nimagent/context/compaction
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

proc mkAgent(script: seq[Message], mode = emReAct, maxPosts = 0, maxSends = 0,
    storage: StorageBackend = nil, systemPrompt = ""): (Agent, ScriptedProv) =
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.maxProviderPosts = maxPosts
  cfg.maxProviderSends = maxSends
  cfg.maxSteps = 6
  let p = ScriptedProv(script: script, options: defaultGenerationOptions())
  let agent = newAgent("comp", p, config = cfg, executionMode = mode, storage = storage, systemPrompt = systemPrompt)
  agent.tools.register Tool(name: "echo", schema: %*{"type": "object", "properties": {"v": {"type": "string"}},
    "required": ["v"]},
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} = return args{"v"}.getStr("ok"))
  agent.tools.register Tool(name: "secret", schema: %*{"type": "object", "properties": {}},
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} = return "leak")
  (agent, p)

type TerminalSink = ref object of JournalSink
  successes: int

method writeEvent(s: TerminalSink, ev: JournalEvent) =
  if ev.kind == jekRunCompleted and ev.attributes{"outcome"}.getStr == "completed":
    inc s.successes
    raise newException(IOError, "terminal delivery failed")

proc reopenPlan(path, runId: string) =
  let storage = newFileStorageBackend(path, "b-reopen")
  defer: storage.close()
  let p = ScriptedProv(script: @[assistantMsg("reopened")], options: defaultGenerationOptions())
  let agent = newAgent(provider = p, storage = storage, executionMode = emDirect)
  doAssert agent.journal.events.anyIt(it.runId == runId and it.kind == jekPlanGenerated)
  doAssert agent.session.systemPrompt == "HOST-SYSTEM-PROMPT-UNIQUE-ALPHA"
  for entry in agent.session.entries:
    if entry.message.role == Role.System:
      doAssert "Create a concise numbered" notin entry.message.content
  var presentation = PresentationOptions(tools: some(@["echo"]))
  presentation.setPrompt("host", "module.instruction",
    PromptChange(replacement: some("HOST-PLAN-INSTRUCTION")))
  agent.configurePresentation(presentation)
  let follow = agent.runSync("follow-up")
  doAssert follow.status == rsCompleted, $follow
  let sys = p.snapshots[0].messages[0].content
  doAssert agent.session.systemPrompt in sys and "Create a concise numbered" notin sys

if paramCount() == 3 and paramStr(1) == "--reopen-plan":
  reopenPlan(paramStr(2), paramStr(3))
  quit(0)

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
    let path = getTempDir() / ("plan-reopen-" & $getCurrentProcessId())
    let storage = newFileStorageBackend(path, "b-reopen")
    let (agent, p) = mkAgent(
      @[assistantMsg("1. echo"), callMsg("echo", "{\"v\":\"z\"}"), assistantMsg("end")],
      mode = emPlanAndExecute, storage = storage, systemPrompt = HostSys)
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
    let planning = agent.journal.events.filterIt(it.kind == jekInferenceStarted and
      it.attributes{"phase"}.getStr == "planning")
    require planning.len == 1
    var estimated = 0
    for msg in planSnap.messages:
      estimated += estimateMessageTokens(p, msg)
    let manifests = storage.listRecords({srkContextManifest}).filterIt(it.recordId == planning[0].manifestId)
    require manifests.len == 1
    check manifests[0].payload{"estimatedPromptTokens"}.getInt == estimated
    check manifests[0].payload{"runId"}.getStr == planning[0].runId
    check estimated <= manifests[0].payload{"usableInputBudget"}.getInt
    storage.close()
    let (output, code) = execCmdEx(quoteShellCommand(
      @[getAppFilename(), "--reopen-plan", path, planning[0].runId]))
    checkpoint output
    check code == 0

  test "B-budget: indispensable plan exceeds window before provider send":
    let (agent, p) = mkAgent(@[assistantMsg("plan"), assistantMsg("end")], mode = emPlanAndExecute)
    agent.config.maxContextTokens = 48
    let r = agent.runSync("x")
    let m = agent.lastContextManifest.get()
    check r.status == rsSuspended
    check r.code == IndispensableContextExceedsBudgetCode
    check r.manifestId == m.manifestId
    check m.step == 0
    check m.indispensableTokens > m.usableInputBudget
    check p.index == 0

  test "B-window: old conversation yields room for the planning request":
    let (agent, p) = mkAgent(@[assistantMsg("1. answer"), assistantMsg("ok")], mode = emPlanAndExecute)
    agent.config.maxContextTokens = 96
    agent.config.contextBudget.compactionTriggerRatio = 100
    discard agent.session.appendMessage(userMsg("previous"))
    discard agent.session.appendMessage(assistantMsg("history".repeat(32)))
    var plan: ContextManifest
    agent.hooks.beforeInference = proc(a: Agent, messages: seq[Message]): Future[bool] {.async.} =
      if a.lastContextManifest.get().step != 0: return false
      plan = a.lastContextManifest.get()
      return true
    discard agent.runSync("x")
    require p.snapshots.len == 1
    var estimated = 0
    for m in p.snapshots[0].messages: estimated += estimateMessageTokens(p, m)
    check plan.step == 0 and plan.omittedTurnIds.len == 1
    check estimated == plan.estimatedPromptTokens and estimated <= plan.usableInputBudget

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
    hits = 0
    let one = newProviderSendRegistry(maxPosts = 1)
    prov.sendRegistry = one
    var refusedId = ""
    try:
      discard waitFor prov.generate(@[userMsg("retry within one generation")])
    except ProviderSendExhaustedError as e:
      refusedId = e.sendId
    check refusedId.endsWith("#r1")
    check hits == 1
    check reservedCount(one) == 1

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
      var requests, delivered: int
      proc serve() {.async.} =
        for i in 0 ..< 2:
          await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
            {.cast(gcsafe).}:
              inc requests
              let data = """data: {"choices":[{"delta":{"content":"{\"a\":1}"}}]}""" & "\n\n"
              await req.respond(Http200, data, newHttpHeaders([("Content-Type", "text/event-stream")]))
              inc delivered)
      let loop = serve()
      defer: server.close()
      let prov = newOpenAIProvider(apiKey = "test",
        baseUrl = "http://127.0.0.1:" & $server.getPort().int)
      prov.options.timeoutMs = 2_000
      let agent = newAgent(provider = prov, executionMode = emDirect)
      var chunks = ""
      let cb = proc(s: string): Future[void] {.async.} = chunks.add(s)
      let r = agent.runSync("go", onChunk = cb)
      check r.status == rsPartial and r.code == RunCodeIncompleteStream
      check chunks == """{"a":1}"""
      chunks = ""
      var reason = ""
      try:
        discard waitFor agent.runStructured(Pair, "pair", onChunk = cb)
      except ValueError as e:
        reason = e.msg
      check RunCodeIncompleteStream in reason
      require requests == 2 and delivered == 2
      check chunks == """{"a":1}"""
      waitFor loop
      let starts = agent.journal.events.filterIt(it.kind == jekRunStarted)
      let ends = agent.journal.events.filterIt(it.kind in {jekRunCompleted, jekRunFailed})
      require starts.len == 2 and ends.len == 2
      check starts[0].runId == r.runId and starts[1].runId != r.runId
      for i, ev in ends:
        check ev.runId == starts[i].runId and ev.kind == jekRunCompleted
        check ev.attributes{"outcome"}.getStr == "partial"
        check ev.attributes{"code"}.getStr == RunCodeIncompleteStream

  test "E-complete: Anthropic and Gemini dispatch parsed tool arguments once":
    when defined(useChronos):
      skip()
    else:
      proc sse(data: JsonNode): string = "data: " & $data & "\n\n"
      proc anthropicTurn(tool: bool): string =
        let blockType = if tool: %*{"type":"tool_use","id":"c1","name":"echo","input":{}}
                        else: %*{"type":"text","text":""}
        let delta = if tool: %*{"type":"input_json_delta","partial_json":"{\"v\":\"z\"}"}
                    else: %*{"type":"text_delta","text":"finished"}
        let stop = if tool: "tool_use" else: "end_turn"
        sse(%*{"type":"message_start","message":{"id":"msg","type":"message","role":"assistant","content":[]}}) &
          sse(%*{"type":"content_block_start","index":0,"content_block":blockType}) &
          sse(%*{"type":"content_block_delta","index":0,"delta":delta}) &
          sse(%*{"type":"content_block_stop","index":0}) &
          sse(%*{"type":"message_delta","delta":{"stop_reason":stop}}) &
          sse(%*{"type":"message_stop"})
      proc geminiTurn(tool: bool): string =
        let part = if tool: %*{"functionCall":{"name":"echo","args":{"v":"z"}}}
                   else: %*{"text":"finished"}
        sse(%*{"candidates":[{"content":{"role":"model","parts":[part]},"finishReason":"STOP"}]})
      for anthropic in [true, false]:
        var server = newAsyncHttpServer()
        server.listen(Port(0), "127.0.0.1")
        var requests: seq[string]
        proc serve() {.async.} =
          for i in 0 ..< 2:
            await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
              {.cast(gcsafe).}:
                let tool = requests.len == 0
                requests.add(req.body)
                let reply = if anthropic: anthropicTurn(tool) else: geminiTurn(tool)
                await req.respond(Http200, reply, newHttpHeaders([("Content-Type","text/event-stream")])))
        let loop = serve()
        defer: server.close()
        let url = "http://127.0.0.1:" & $server.getPort().int
        let prov: LLMProvider = if anthropic: newAnthropicProvider(apiKey = "test", baseUrl = url)
                                else: newGeminiProvider(apiKey = "test", baseUrl = url)
        prov.options.timeoutMs = 2_000
        var effects: seq[string]
        let agent = newAgent(provider = prov, executionMode = emReAct)
        agent.tools.register Tool(name: "echo", permissions: {tpSafe},
          schema: %*{"type":"object","properties":{"v":{"type":"string"}},"required":["v"]},
          action: proc(args: JsonNode): Future[string] {.async.} =
            effects.add(args{"v"}.getStr)
            return "echo-receipt")
        var chunks = ""
        let r = agent.runSync("echo", onChunk = proc(s: string): Future[void] {.async.} = chunks.add(s))
        check r.status == rsCompleted and r.text == "finished"
        check chunks == "finished" and effects == @["z"]
        require requests.len == 2
        check "echo-receipt" in requests[1]
        waitFor loop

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
    check reservedCount(agent.session.providerPosts) == 2
    check prov.index == 2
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
  doAssert reservedCount(agent.session.providerPosts) == 2
  var terminals: seq[string]
  let sub = agent.observe(proc(ev: JournalEvent) =
    if ev.kind == jekRunCompleted: terminals.add(ev.runId))
  let r = waitFor agent.runResult("continue")
  doAssert r.status == rsCompleted and r.text == "more", $r
  doAssert reservedCount(agent.session.providerPosts) == 3 and prov.i == 1
  let last = waitFor agent.runResult("over")
  doAssert last.status == rsSuspended and last.code == RunCodeProviderSendExhausted, $last
  doAssert reservedCount(agent.session.providerPosts) == 3 and prov.i == 1
  doAssert r.runId != last.runId and terminals == @[r.runId, last.runId]
  sub.close()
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
  sent: int
method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  inc p.sent
  if p.sent == 2: return assistantMsg("acknowledged refusal")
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
  doAssert r.status == rsCompleted and r.text == "acknowledged refusal"
  var matched = 0
  for ev in agent.journal.events:
    if ev.runId == r.runId and ev.kind == jekToolDenied:
      doAssert ev.attributes{"toolCallId"}.getStr == "m2"
      doAssert ev.attributes{"toolName"}.getStr == "bump"
      doAssert ev.attributes{"errorKind"}.getStr == "ekSecurity"
      doAssert ev.message == "Reconcile the outstanding session action before another effect."
      inc matched
  doAssert matched == 1 and prov.sent == 2
  doAssert agent.journal.indeterminateActions[0].actionId == "indet"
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
    check agentTool.journal.events.anyIt(it.runId == denied.runId and it.kind == jekToolDenied and
      it.attributes{"toolName"}.getStr == "paint" and it.attributes{"errorKind"}.getStr == "ekValidation")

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
    var terminalCheckpoint = ""
    discard agent.observe(proc(ev: JournalEvent) =
      if ev.kind == jekRunCompleted:
        terminalUsageReported = ev.usage.isReported
        terminalManifest = ev.manifestId
        terminalCheckpoint = ev.attributes{"checkpointId"}.getStr
        check ev.usage.totalTokens == 5
    )
    let value = waitFor agent.runStructured(Pair, "pair")
    check value.a == 1
    check terminalUsageReported
    let cp = agent.journal.checkpoints[^1]
    check terminalCheckpoint == cp.checkpointId
    check terminalManifest == agent.lastContextManifest.get().manifestId
    check agent.journal.events[^1].runId == cp.runId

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
    agentRaw.hooks.beforeInference = proc(a: Agent, messages: seq[Message]): Future[bool] {.async.} =
      await sleepAsync(40)
      return true
    var rawKinds: seq[string]
    discard agentRaw.observe(proc(ev: JournalEvent) = rawKinds.add($ev.kind))
    let rawText = waitFor agentRaw.runStructuredRaw("raw", schemaForType[Pair]())
    check "{\"a\":4}" in rawText
    check "jekRunCompleted" in rawKinds
    let rawEvents = agentRaw.journal.events
    let first = rawEvents.filterIt(it.kind == jekRunStarted)[0]
    let call = rawEvents.filterIt(it.kind == jekInferenceStarted)[0]
    check call.timestampMs > first.timestampMs
    check rawEvents[^1].durationMs >= call.timestampMs - first.timestampMs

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

  test "D-raw: no storage write follows the terminal":
    let (agent, p) = mkAgent(@[assistantMsg("{}")], mode = emDirect)
    discard agent.observe(proc(ev: JournalEvent) =
      if ev.kind == jekRunCompleted:
        agent.session.storage.close())
    let raw = waitFor agent.runStructuredRaw("raw", %*{"type":"object"})
    check raw == "{}"
    check p.index == 1
    let events = agent.journal.events
    check events[^1].kind == jekRunCompleted

  test "D-publication: strict terminal failure retains its cause and single receipt":
    type Answer = object
      a: int
    let (agent, p) = mkAgent(@[assistantMsg("{\"a\":1}"), assistantMsg("later")], mode = emDirect)
    let sink = TerminalSink(name: "delivery", mode: jsmStrict, enabled: true)
    agent.journal.addSink(sink)
    var deliveredError = false
    try:
      discard waitFor agent.runStructured(Answer, "typed")
    except IOError as e:
      deliveredError = e.msg.startsWith("terminal delivery failed")
    check deliveredError
    check sink.successes == 1
    let terminals = agent.journal.events.filterIt(it.kind in {jekRunCompleted, jekRunFailed})
    require terminals.len == 1
    check terminals[0].attributes{"outcome"}.getStr == "completed"
    sink.enabled = false
    check agent.runSync("next").text == "later"
    check p.index == 2

  test "D-owner: typed terminal observer cannot enter another run":
    type Answer = object
      a: int
    let (agent, p) = mkAgent(@[assistantMsg("{\"a\":1}"), assistantMsg("next")], mode = emDirect)
    var nested: Future[RunResult]
    var sub: ObservationSubscription
    sub = agent.observe(proc(ev: JournalEvent) =
      if ev.kind == jekRunCompleted:
        sub.close()
        nested = agent.runResult("nested"))
    check (waitFor agent.runStructured(Answer, "outer")).a == 1
    require nested != nil
    let refused = waitFor nested
    check refused.status == rsBlocked and refused.code == RunCodeSessionBusy
    require p.index == 1
    check agent.runSync("later").text == "next"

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

  test "timeoutMs: phase-specific deadline per standard HTTP attempt":
    when defined(useChronos):
      skip()
    else:
      for phase in ["headers", "fragments", "sse-error", "json-error"]:
        let server = newAsyncHttpServer()
        server.listen(Port(0), "127.0.0.1")
        let url = "http://127.0.0.1:" & $server.getPort().int
        let retries = if phase == "json-error": 1 else: 0
        var hits, slowPhase, finishes, received: int
        var arrivals: seq[MonoTime]
        var release = false
        proc handle(req: Request) {.async, gcsafe.} =
          {.cast(gcsafe).}:
            try:
              doAssert req.reqMethod == HttpPost
              inc hits
              arrivals.add(getMonoTime())
              if phase != "headers":
                let status = if phase == "fragments": "200 OK" else: "503 Service Unavailable"
                await req.client.send("HTTP/1.1 " & status & "\c\LTransfer-Encoding: chunked\c\L\c\L")
                if phase.endsWith("error"):
                  await req.client.send("1\c\L{\c\L")
              inc slowPhase
              # Bound the fixture even if a broken client ignores its timeout.
              for i in 0 ..< 60:
                if release: break
                if phase == "fragments":
                  let chunk = """data: {"choices":[{"delta":{"content":"x"}}]}""" & "\n\n"
                  await req.client.send(toHex(chunk.len) & "\c\L" & chunk & "\c\L")
                await sleepAsync(50)
            finally:
              req.client.close()
              inc finishes
        proc serve() {.async.} =
          for i in 0 .. retries:
            await server.acceptRequest(handle)
        let loop = serve()
        let prov = newOpenAIProvider(apiKey = "test", baseUrl = url)
        prov.options.timeoutMs = 350
        prov.options.maxRetries = retries
        let t0 = getMonoTime()
        var caughtAt: MonoTime
        var reason = ""
        try:
          if phase == "json-error":
            discard waitFor prov.generate(@[userMsg("slow")])
          else:
            discard waitFor prov.generateStream(@[userMsg("slow")],
              onChunk = proc(s: string): Future[void] {.async.} = received += s.len)
        except NetworkError as e:
          caughtAt = getMonoTime()
          reason = e.msg.splitLines()[0]
        finally:
          release = true
          server.close()
          while finishes < hits: waitFor sleepAsync(10)
        let elapsedMs = (caughtAt - t0).inMilliseconds
        require hits == retries + 1 and slowPhase == hits
        check (caughtAt - arrivals[^1]).inMilliseconds >= 290
        check loop.finished and not loop.failed
        case phase
        of "headers": check reason.startsWith("SSE stream connection timed out after 350ms:")
        of "fragments":
          check received >= 2
          check reason.startsWith("SSE stream read timed out after 350ms:") or
                reason.startsWith("SSE stream total timed out after 350ms:")
        of "sse-error": check reason.startsWith("SSE error body timed out after 350ms:")
        else: check reason.startsWith("HTTP POST timed out after 350ms:")
        check elapsedMs < 2500 + retries * 1000
