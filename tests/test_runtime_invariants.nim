## Runtime invariants: durable POST registry, exceeded-budget import,
## compaction coverage fidelity, indispensable budget on public paths.

import std/[asyncdispatch, asynchttpserver, httpcore, json, os, strutils, tables, unittest, options, locks, sequtils, sets]
import ../src/nimagent
import nimagent/tools/registry
import nimagent/tools/permissions
import ../examples/procedures/service_diagnostic

type
  ScriptedProvider = ref object of LLMProvider
    replies*: seq[Message]
    callIndex*: int
    maxCtx*: int
    lastMessages*: seq[Message]
    generateCalls*: int

method getMaxContextTokens*(p: ScriptedProvider): Future[int] {.async.} =
  return (if p.maxCtx > 0: p.maxCtx else: 8192)

method generate*(
  p: ScriptedProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.generateCalls
  p.lastMessages = messages
  let idx = p.callIndex
  p.callIndex += 1
  if idx < p.replies.len:
    return p.replies[idx]
  return Message(role: Role.Assistant, content: "Default", finishReason: "stop")

method generateStream*(
  p: ScriptedProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  let msg = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil and msg.content.len > 0:
    await onChunk(msg.content)
  return msg

proc silentConfig(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.autoSaveMemory = false

when not defined(useChronos):
  suite "Standard HTTP transport reservations":
    test "one reserved POST cannot follow a redirect in JSON or SSE":
      let server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      defer: server.close()
      let url = "http://127.0.0.1:" & $server.getPort().int
      var original, forwarded: int
      proc handle(req: Request) {.async, gcsafe.} =
        if req.url.path == "/forwarded":
          inc forwarded
          await req.respond(Http400, "unexpected redirect")
        else:
          inc original
          await req.respond(Http307, "use the canonical endpoint",
            newHttpHeaders([("Location", "/forwarded")]))
      proc accept() {.async.} =
        while true: await server.acceptRequest(handle)
      let serving = accept()
      for progressive in [false, true]:
        let agent = newAgent(provider = newOpenAIProvider(apiKey = "fixture", baseUrl = url),
          config = silentConfig(), executionMode = emDirect)
        agent.config.maxProviderPosts = 1
        agent.provider.options.maxRetries = 0
        let cb = if progressive: (proc(s: string): Future[void] {.async.} = discard) else: nil
        let r = agent.runSync("check endpoint", onChunk = cb)
        check r.status == rsFailed and r.code == RunCodeProviderError
        check "HTTP 307" in r.message
        check reservedCount(agent.session.providerPosts) == 1
      check original == 2
      check forwarded == 0
      discard serving

when NimAgentWithGemini:
  suite "Gemini uses the common tool-turn boundary":
    test "a truncated native call stays partial in both JSON and SSE":
      let server = newAsyncHttpServer()
      server.listen(Port(0), "127.0.0.1")
      defer: server.close()
      var posts = 0
      var streamPosts = 0
      proc respond(req: Request) {.async, gcsafe.} =
        inc posts
        let content = %*{"parts": [{"text": "Partial"},
          {"functionCall": {"name": "record", "args": {}}}]}
        if req.url.path.endsWith(":streamGenerateContent"):
          inc streamPosts
          let events = [
            %*{"candidates": [{"content": content}]},
            %*{"candidates": [{"finishReason": "MAX_TOKENS"}]},
            %*{"usageMetadata": {"totalTokenCount": 5}}]
          var body = ""
          for event in events:
            body.add("data: " & $event & "\n\n")
          await req.respond(Http200, body, newHttpHeaders([("Content-Type", "text/event-stream")]))
        else:
          let body = %*{"candidates": [{"content": content, "finishReason": "MAX_TOKENS"}]}
          await req.respond(Http200, $body, newHttpHeaders([("Content-Type", "application/json")]))

      let endpoint = "http://127.0.0.1:" & $server.getPort().int
      for mode in [emReAct, emStream]:
        let accepting = server.acceptRequest(respond)
        let provider = newGeminiProvider(apiKey = "fixture", model = "fixture", baseUrl = endpoint)
        var cfg = silentConfig()
        cfg.maxSteps = 1
        let agent = newAgent("GeminiFixture", provider, config = cfg, executionMode = mode)
        var calls = 0
        agent.tools.register Tool(name: "record", schema: %*{"type": "object"},
          permissions: defaultSafePermissions(),
          action: proc(args: JsonNode): Future[string] {.async.} =
            inc calls
            return "recorded")
        let outcome = agent.runSync("record")
        check accepting.finished
        check outcome.status == rsPartial
        check outcome.code == RunCodeOutputTruncated
        check outcome.text == "Partial"
        check calls == 0
        let saved = agent.session.entries[^1].message
        check saved.role == Role.Assistant
        check saved.finishReason == "MAX_TOKENS"
        check saved.toolCalls.len == 0
      check posts == 2
      check streamPosts == 1

suite "Invariant: durable provider POST registry":
  test "503 with retries + maxPosts=1 yields exactly 1 server POST; reopen same id allows 0":
    var postCount = 0
    var server = newAsyncHttpServer()
    server.listen(Port(0), "127.0.0.1")
    let portNum = int(server.getPort())

    proc serveLoop() {.async.} =
      while true:
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          {.cast(gcsafe).}:
            inc postCount
            await req.respond(Http503, """{"error":{"message":"unavailable"}}""",
              newHttpHeaders([("Content-Type", "application/json")]))
        )

    let serveFut = serveLoop()
    let reg = newProviderSendRegistry(maxPosts = 1)
    let prov = newOpenAIProvider(apiKey = "test", baseUrl = "http://127.0.0.1:" & $portNum)
    prov.options.maxRetries = 2
    prov.options.timeoutMs = 2_000
    prov.sendRegistry = reg

    var raised = false
    try:
      discard waitFor prov.generate(@[userMsg("ping")])
    except CatchableError:
      raised = true
    check raised
    check postCount == 1
    check reg.reservedCount == 1

    # Reopen registry with same durable payload → 0 new POST for same id family
    let snap = reg.toJson()
    let reopened = loadProviderSendRegistry(snap)
    check reopened.reservedCount == 1
    let before = postCount
    var blocked = false
    let prov2 = newOpenAIProvider(apiKey = "test", baseUrl = "http://127.0.0.1:" & $portNum)
    prov2.options.maxRetries = 2
    prov2.sendRegistry = reopened
    # Force reuse of the already-reserved id
    let existingId = snap["reservedIds"][0].getStr()
    check tryReservePost(reopened, existingId) == psrAlreadyReserved
    try:
      # New generate would allocate a fresh id and hit exhausted without posting
      discard waitFor prov2.generate(@[userMsg("again")])
    except ProviderSendExhaustedError:
      blocked = true
    except CatchableError:
      # May also surface as exhausted before network
      blocked = true
    check blocked
    check postCount == before

    server.close()
    discard serveFut

  test "concurrent callers sharing registry respect common ceiling":
    let reg = newProviderSendRegistry(maxPosts = 1)
    var results: seq[ProviderSendReserveResult] = @[]
    var mu: Lock
    initLock(mu)

    proc attempt(id: string): Future[void] {.async.} =
      # Yield so both tasks interleave around the lock.
      await sleepAsync(1)
      let r = tryReservePost(reg, id)
      withLock mu:
        results.add(r)

    waitFor all(attempt("a"), attempt("b"), attempt("c"))
    var news = 0
    var fails = 0
    for r in results:
      if r == psrReservedNew: inc news
      else: inc fails
    check news == 1
    check fails == 2
    check reg.reservedCount == 1

  test "timeout keeps reservation (no second POST for same logical send family)":
    # Port 9 is typically discard/blackhole — connection fails or times out quickly.
    let reg = newProviderSendRegistry(maxPosts = 1)
    let prov = newOpenAIProvider(apiKey = "test", baseUrl = "http://127.0.0.1:9")
    prov.options.maxRetries = 2
    prov.options.timeoutMs = 200
    prov.sendRegistry = reg
    var failed = false
    try:
      discard waitFor prov.generate(@[userMsg("timeout")])
    except CatchableError:
      failed = true
    check failed
    check reg.reservedCount >= 1
    let before = reg.reservedCount
    # Fresh id under exhausted ceiling
    check tryReservePost(reg, "brand_new") == psrExhausted
    check reg.reservedCount == before

suite "Invariant: exceeded token budget remains importable":
  test "12 tokens with maxTotalTokens=1 import visible; resume makes 0 provider calls; incoherent rejected":
    let workdir = getTempDir() / ("nimagent_over_budget_" & $getCurrentProcessId())
    if dirExists(workdir): removeDir(workdir)
    createDir(workdir)
    defer:
      if dirExists(workdir): removeDir(workdir)

    writeFile(workdir / "service.json", pretty(%*{"schemaVersion": 1, "mode": "test"}))
    var cfg = silentConfig()
    cfg.workspaceRoot = workdir
    let counters = newServiceDiagnosticCounters()
    let tools = newToolRegistry(newServiceDiagnosticTools(workdir, counters))
    let exporter = newAgent("Exporter", tools = tools, config = cfg, offline = true, executionMode = emDirect)
    let procDef = newServiceDiagnosticProcedure(baseDir = workdir)
    let stopRes = waitFor exporter.runProcedure(procDef, stopAfterStep = "write_report")
    let cpPath = workdir / "cp.json"
    exporter.exportTaskCheckpoint(stopRes.state, cpPath)
    var cp = parseFile(cpPath)
    cp["budget"]["maxTotalTokens"] = %1
    cp["budget"]["tokensUsed"] = %*{
      "promptTokens": 8,
      "completionTokens": 4,
      "totalTokens": 12
    }
    # Keep inferencesUsed coherent with tokens
    if cp["budget"]{"inferencesUsed"}.getInt(0) == 0:
      cp["budget"]["inferencesUsed"] = %1
      cp["budget"]["inferenceAttempts"] = %1
    writeFile(cpPath, pretty(cp))

    let resCounters = newServiceDiagnosticCounters()
    let resTools = newToolRegistry(newServiceDiagnosticTools(workdir, resCounters))
    let scripted = ScriptedProvider(
      replies: @[Message(role: Role.Assistant, content: "should not call")],
      options: defaultGenerationOptions()
    )
    var resCfg = silentConfig()
    resCfg.workspaceRoot = workdir
    let importer = newAgent("Importer", scripted, tools = resTools, config = resCfg)
    let procReg = newProcedureRegistry([procDef])
    var boundedCfg = resCfg
    boundedCfg.maxProviderPosts = 1
    let boundedImporter = newAgent("BoundedImporter", scripted, tools = resTools, config = boundedCfg)
    expect CheckpointCompatibilityError:
      discard importTaskCheckpoint(boundedImporter, cpPath, procReg, workdir)
    check scripted.generateCalls == 0
    let (loadedProc, loadedState) = importTaskCheckpoint(importer, cpPath, procReg, workdir)
    check loadedProc.id == procDef.id
    check loadedState.budget.tokensUsed.totalTokens == 12
    check loadedState.budget.maxTotalTokens == 1

    let resumeRes = waitFor resumeFromCheckpoint(
      importer, cpPath, procReg, workdir
    )
    check scripted.generateCalls == 0
    check resumeRes.state.budget.tokensUsed.totalTokens == 12

    # Incoherent counters still rejected
    var bad = cp.copy()
    bad["budget"]["tokensUsed"] = %*{
      "promptTokens": 5,
      "completionTokens": 5,
      "totalTokens": 12
    }
    let badPath = workdir / "bad.json"
    writeFile(badPath, pretty(bad))
    var rejected = false
    try:
      discard importTaskCheckpoint(importer, badPath, procReg, workdir)
    except CheckpointCompatibilityError:
      rejected = true
    check rejected

suite "Invariant: compaction covers only what it received":
  test "omitted long turn stays uncovered and selectable; stale/no-proof summaries hide nothing":
    let prov = ScriptedProvider(
      replies: @[Message(
        role: Role.Assistant,
        content: "Summary of early turns only.",
        usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true)
      )],
      maxCtx: 2048,
      options: defaultGenerationOptions()
    )
    prov.options.maxTokens = some(256)
    let sess = newSession("You are a diagnostic assistant.")
    # Short early turns
    for i in 1 .. 3:
      discard sess.appendMessage(userMsg("Q" & $i))
      discard sess.appendMessage(assistantMsg("A" & $i))
    # Long turn with requirement at the end
    let requirement = "REQUIREMENT_RETENTION_90_DAYS"
    let longBody = "x".repeat(4000) & "\n" & requirement
    discard sess.appendMessage(userMsg(longBody))
    discard sess.appendMessage(assistantMsg("ack long"))

    var cfg = defaultContextBudgetConfig()
    cfg.maxCompactionInputTokens = 120  # force bound to clip/omit the long turn
    cfg.compactionTriggerRatio = 0.01
    cfg.compactionTargetRatio = 0.5
    cfg.preferredRecentTurns = 1

    let outcome = waitFor maybeCompactSession(
      sess, prov, maxContextTokens = 800, fixedOverheadTokens = 20, cfg = cfg, force = true
    )
    check outcome.triggered
    let covered = sess.coveredMessageIdSet()
    # Find message ids of the long turn
    var longMsgIds: seq[string] = @[]
    for e in sess.entries:
      if requirement in e.projectedMessage().content or e.projectedMessage().content == "ack long":
        longMsgIds.add(e.messageId)
    for mid in longMsgIds:
      check mid notin covered

    # Bounded transcript must not claim full coverage of the long requirement turn
    let turns = sess.computeTurns()
    var longTurn: TurnSlice
    for t in turns:
      for mid in t.messageIds:
        if mid in longMsgIds:
          longTurn = t
    let bounded = formatBoundedSummaryInput(prov, sess, @[longTurn], 80)
    check requirement notin bounded.text or "...[compaction input bounded]..." in bounded.text
    check bounded.coveredMessageIds.len == 0 or longMsgIds[0] notin bounded.coveredMessageIds

    # Builder can still select uncovered long-turn messages
    let built = buildContextView(
      session = sess,
      provider = prov,
      maxContextTokens = 2000,
      cfg = cfg
    )
    var sawRequirement = false
    for m in built.messages:
      if requirement in m.content:
        sawRequirement = true
    check sawRequirement

    # Invalidated (stale) summary → coverage empty
    if sess.summaries.len > 0:
      sess.summaries[0].stale = true
      sess.summaries[0].staleReason = "test invalidate"
    check sess.coveredMessageIdSet().len == 0

    # Historical summary without coverage proof
    discard sess.recordSummary(
      content = "legacy blob without proof",
      coveredMessageIds = @[],
      coveredTurnIds = @[]
    )
    check sess.coveredMessageIdSet().len == 0

suite "Invariant: indispensable context blocks public paths":
  test "direct, ReAct, and stream: 0 provider sends + rsSuspended + code":
    proc overBudgetAgent(mode: ExecutionMode): (Agent, ScriptedProvider) =
      let prov = ScriptedProvider(
        replies: @[Message(role: Role.Assistant, content: "unreachable")],
        maxCtx: 48,
        options: defaultGenerationOptions()
      )
      var cfg = silentConfig()
      cfg.maxContextTokens = 48
      cfg.systemPrompt = "SYSTEM_DOC " & "retention-policy-diagnostic-fixture ".repeat(40)
      cfg.contextBudget.reservedOutputTokens = 32
      let agent = newAgent("OverBudget", prov, config = cfg)
      agent.executionMode = mode
      (agent, prov)

    block:
      let (agent, prov) = overBudgetAgent(emDirect)
      let reply = waitFor agent.runResult("Read the document.")
      check reply.status == rsSuspended
      check reply.code == IndispensableContextExceedsBudgetCode
      check prov.generateCalls == 0

    block:
      let (agent, prov) = overBudgetAgent(emReAct)
      let reply = waitFor agent.runResult("Read the document.")
      check reply.status == rsSuspended
      check reply.code == IndispensableContextExceedsBudgetCode
      check prov.generateCalls == 0

    block:
      let (agent, prov) = overBudgetAgent(emStream)
      let reply = waitFor agent.runResult(
        "Read the document.",
        onChunk = proc(s: string): Future[void] {.async.} = discard
      )
      check reply.status == rsSuspended
      check reply.code == IndispensableContextExceedsBudgetCode
      check prov.generateCalls == 0

suite "runResult boundary: truncation tools + plan/ReAct":
  test "truncated tool call: toolRuns=0, next request valid; plan+ReAct shared runId single terminal":
    var toolRuns = 0
    let provider = ScriptedProvider(
      replies: @[
        Message(
          role: Role.Assistant,
          content: "calling",
          finishReason: "length",
          toolCalls: @[ToolCall(id: "t1", name: "calc", arguments: "{")],
          usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true)
        ),
        Message(role: Role.Assistant, content: "next ok", finishReason: "stop",
          usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true))
      ],
      options: defaultGenerationOptions()
    )
    let agent = newAgent("Bound", provider, config = silentConfig())
    agent.tools.register(Tool(
      name: "calc", description: "calc", schema: newJObject(),
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc toolRuns
        return "1"
    ))
    let first = waitFor agent.runResult("trunc")
    check first.status == rsPartial
    check toolRuns == 0
    let second = waitFor agent.runResult("cont")
    check second.status == rsCompleted
    check toolRuns == 0

    # plan → ReAct
    let planProv = ScriptedProvider(
      replies: @[
        Message(role: Role.Assistant, content: "1. check", finishReason: "stop",
          usage: TokenUsage(promptTokens: 3, completionTokens: 3, totalTokens: 6, isReported: true)),
        Message(role: Role.Assistant, content: "done", finishReason: "stop",
          usage: TokenUsage(promptTokens: 4, completionTokens: 2, totalTokens: 6, isReported: true))
      ],
      options: defaultGenerationOptions()
    )
    let planAgent = newAgent("Plan", planProv, config = silentConfig())
    planAgent.executionMode = emPlanAndExecute
    let planReply = waitFor planAgent.runResult("go")
    check planReply.status == rsCompleted
    check planReply.usage.totalTokens == 12
    var terminals = 0
    var planEvt = 0
    for ev in planAgent.journal.events:
      if ev.runId == planReply.runId and ev.kind in {jekRunCompleted, jekRunFailed}:
        inc terminals
      if ev.runId == planReply.runId and ev.kind == jekPlanGenerated:
        inc planEvt
    check planEvt == 1
    check terminals == 1
