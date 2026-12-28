## Per-request provider options isolation & session busy guard.

import std/[asyncdispatch, json, options, strutils, unittest]
import ../src/nimagent

type
  CapturedRequest = object
    label*: string
    forceJson*: bool
    hasSchema*: bool
    schemaDump*: string

  LeakProbeProvider = ref object of LLMProvider
    captures*: seq[CapturedRequest]
    holdStructured*: bool
    structuredEntered*: Future[void]
    structuredRelease*: Future[void]
    callIndex*: int

  GateProvider = ref object of LLMProvider
    calls*: int
    gate*: bool
    enteredFlag*: bool
    releaseFlag*: bool
    lastForceJson*: bool
    lastHasSchema*: bool

proc silentConfig(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.autoSaveMemory = false

proc newLeakProbeProvider(): LeakProbeProvider =
  LeakProbeProvider(
    options: defaultGenerationOptions(),
    structuredEntered: newFuture[void]("structuredEntered"),
    structuredRelease: newFuture[void]("structuredRelease")
  )

method getMaxContextTokens*(p: LeakProbeProvider): Future[int] {.async.} =
  return 8192

proc classifyLabel(messages: seq[Message]): string =
  let isStructuredPrompt =
    messages.len > 0 and ("Respond strictly with valid JSON" in messages[^1].content or
      messages[^1].content.startsWith("STRUCT:"))
  let isCompaction =
    messages.len > 0 and messages[0].role == Role.System and
    "Summarize the conversation history" in messages[0].content
  if isCompaction: "compact"
  elif isStructuredPrompt: "A-struct"
  else: "B-plain"

method generate*(
  p: LeakProbeProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  let label = classifyLabel(messages)
  if label == "A-struct" and p.holdStructured:
    if not p.structuredEntered.finished:
      p.structuredEntered.complete()
    await p.structuredRelease

  let schema = requestOptions.responseSchema
  p.captures.add(CapturedRequest(
    label: label,
    forceJson: forceJson,
    hasSchema: schema != nil,
    schemaDump: (if schema != nil: $schema else: "")
  ))

  if label == "compact":
    return Message(
      role: Role.Assistant,
      content: "Objective: test\nConstraints: none",
      finishReason: "stop",
      usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true)
    )
  if label == "A-struct":
    return Message(
      role: Role.Assistant,
      content: """{"ok":true}""",
      finishReason: "stop",
      usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true)
    )
  return Message(
    role: Role.Assistant,
    content: "plain-ok",
    finishReason: "stop",
    usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true)
  )

method generate*(
  p: LeakProbeProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  ## Historical signature: would observe shared provider.options (pre-fix leak path).
  return await generate(
    p, messages, toolsSchema, forceJson, snapshotGenerationOptions(p.options))

proc newGateProvider(): GateProvider =
  GateProvider(options: defaultGenerationOptions())

method getMaxContextTokens*(p: GateProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: GateProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  inc p.calls
  p.lastForceJson = forceJson
  p.lastHasSchema = requestOptions.responseSchema != nil
  if p.gate:
    p.enteredFlag = true
    while not p.releaseFlag:
      await sleepAsync(5)
  return Message(role: Role.Assistant, content: "ok", finishReason: "stop")

method generate*(
  p: GateProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  return await generate(
    p, messages, toolsSchema, forceJson, snapshotGenerationOptions(p.options))

type
  HistoricalOnlyProvider = ref object of LLMProvider
    calls*: int
    sawSharedSchema*: bool

method getMaxContextTokens*(p: HistoricalOnlyProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: HistoricalOnlyProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  p.sawSharedSchema = p.options.responseSchema != nil
  return Message(role: Role.Assistant, content: "hist-ok", finishReason: "stop")

suite "Provider options isolation":
  test "B ordinary request does not observe A's structured schema while A is suspended":
    let prov = newLeakProbeProvider()
    prov.holdStructured = true
    let agentA = newAgent("AgentA", prov, config = silentConfig())
    let agentB = newAgent("AgentB", prov, config = silentConfig())

    type Retention = object
      ok: bool

    proc runA() {.async.} =
      discard await agentA.runStructured(Retention, "STRUCT: retention")

    proc runB() {.async.} =
      await prov.structuredEntered
      let reply = await agentB.runResult("ordinary diagnostic ping")
      check reply.status == rsCompleted
      check reply.text == "plain-ok"
      if not prov.structuredRelease.finished:
        prov.structuredRelease.complete()

    waitFor all(runA(), runB())

    var bCap: CapturedRequest
    var aCap: CapturedRequest
    var sawB = false
    var sawA = false
    for c in prov.captures:
      if c.label == "B-plain":
        bCap = c
        sawB = true
      elif c.label == "A-struct":
        aCap = c
        sawA = true
    check sawA and sawB
    check aCap.hasSchema == true
    check aCap.forceJson == true
    check bCap.hasSchema == false
    check bCap.forceJson == false
    check prov.options.responseSchema == nil

  test "compaction during structured run does not leave schema on shared provider":
    let prov = newLeakProbeProvider()
    var cfg = silentConfig()
    cfg.maxContextTokens = 400
    cfg.contextBudget.maxCompactionInputTokens = 80
    cfg.contextBudget.compactionTriggerRatio = 0.01
    cfg.contextBudget.compactionTargetRatio = 0.5
    let agent = newAgent("CompactStruct", prov, config = cfg)
    for i in 1 .. 6:
      discard agent.session.appendMessage(userMsg("hist " & $i & " " & "telemetry ".repeat(30)))
      discard agent.session.appendMessage(assistantMsg("ans " & $i & " " & "telemetry ".repeat(30)))

    type Retention = object
      ok: bool
    discard waitFor agent.runStructured(Retention, "STRUCT: after compact")

    var sawCompact = false
    var sawStruct = false
    var structHadSchema = false
    var compactHadSchema = false
    for c in prov.captures:
      if c.label == "compact":
        sawCompact = true
        compactHadSchema = c.hasSchema
      elif c.label == "A-struct":
        sawStruct = true
        structHadSchema = c.hasSchema
    check sawStruct
    check structHadSchema
    if sawCompact:
      check compactHadSchema == false
    check prov.options.responseSchema == nil

  test "exception in A does not leave schema on shared provider for the next request":
    let prov = newLeakProbeProvider()
    let agentA = newAgent("AgentA", prov, config = silentConfig())
    let agentB = newAgent("AgentB", prov, config = silentConfig())

    type BadShape = object
      missingFieldDefinitely: int

    expect ValueError:
      discard waitFor agentA.runStructured(BadShape, "STRUCT: will fail validation")

    check prov.options.responseSchema == nil
    let reply = waitFor agentB.runResult("plain after failure")
    check reply.status == rsCompleted
    var bCap: CapturedRequest
    for c in prov.captures:
      if c.label == "B-plain":
        bCap = c
    check bCap.hasSchema == false

  test "historical adapter rejects per-request schema explicitly":
    let hist = HistoricalOnlyProvider(options: defaultGenerationOptions())
    var opts = snapshotGenerationOptions(hist.options)
    opts.responseSchema = %*{"type": "object"}
    expect RequestOptionsUnsupportedError:
      discard waitFor hist.generate(
        @[userMsg("x")], toolsSchema = nil, forceJson = true, requestOptions = opts)
    # Ordinary historical generate still works
    let msg = waitFor hist.generate(@[userMsg("y")])
    check msg.content == "hist-ok"
    check hist.calls == 1

  test "prompt fallback refuses a legacy adapter with a shared native schema":
    let hist = HistoricalOnlyProvider(options: defaultGenerationOptions())
    hist.options.responseSchema = %*{"type":"object"}
    var opts = defaultGenerationOptions()
    opts.schemaPolicy = spPromptOnly
    expect RequestOptionsUnsupportedError:
      discard waitFor hist.generate(@[userMsg("task")], nil, false, opts)
    check hist.calls == 0
    check hist.options.responseSchema != nil

suite "Session busy guard":
  test "tryAcquireSessionRun refuses a second owner on the same Session":
    let sess = newSession("unit-busy")
    check tryAcquireSessionRun(sess, "owner-a")
    check tryAcquireSessionRun(sess, "owner-a") # reentrant
    check not tryAcquireSessionRun(sess, "owner-b")
    releaseSessionRun(sess, "owner-a")
    releaseSessionRun(sess, "owner-a")
    check tryAcquireSessionRun(sess, "owner-b")
    releaseSessionRun(sess, "owner-b")

  test "shared Session: concurrent runResult yields rsBlocked session_busy and one provider call":
    let p = newGateProvider()
    p.gate = true
    let sess = newSession("shared-busy")
    let a = newAgent("A", p, config = silentConfig(), session = sess)
    let b = newAgent("B", p, config = silentConfig(), session = sess)
    var aReply, bReply: RunResult

    proc runA() {.async.} =
      aReply = await a.runResult("first")

    proc runB() {.async.} =
      var spins = 0
      while not p.enteredFlag and spins < 1000:
        await sleepAsync(5)
        inc spins
      doAssert p.enteredFlag, "A never entered gated generate"
      doAssert isSessionRunBusy(sess)
      bReply = await b.runResult("second")
      p.releaseFlag = true

    waitFor all(runA(), runB())
    check aReply.status == rsCompleted
    check bReply.status == rsBlocked
    check bReply.code == RunCodeSessionBusy
    check p.calls == 1

  test "distinct sessions with shared provider both complete":
    let p = newGateProvider()
    p.gate = false
    let a = newAgent("A", p, config = silentConfig())
    let b = newAgent("B", p, config = silentConfig())
    let ra = waitFor a.runResult("one")
    let rb = waitFor b.runResult("two")
    check ra.status == rsCompleted
    check rb.status == rsCompleted
    check p.calls == 2
