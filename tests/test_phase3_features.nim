## Phase 3 End-to-End Feature Tests
## Covers: VectorMemory (RAG + persistence), SkillManager injection, `runStream`,
## `runStructured[T]`, `parallelToolCalls`, `TokenUsage` accounting, and `compactContext`.

import std/[unittest, asyncdispatch, json, os, strutils, times, sequtils, tempfiles, options]
import ../src/nimagent
import ../src/nimagent/context/presentation
import ../src/nimagent/skills/skill_manager
import ../src/nimagent/tools/builtin/web
import ../src/nimagent/utils/provider_send_registry

type
  Phase3MockProvider = ref object of LLMProvider
    lastContext*: seq[Message]
    replies*: seq[Message]
    idx*: int

  ExtractedTicket = object
    title*: string
    severity*: int
    tags*: seq[string]

method generate*(
  p: Phase3MockProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  p.lastContext = messages
  if p.idx < p.replies.len:
    result = p.replies[p.idx]
    inc p.idx
  else:
    result = Message(
      role: Role.Assistant,
      content: "Fallback",
      usage: TokenUsage(promptTokens: 5, completionTokens: 5, totalTokens: 10)
    )

method generate*(
  p: Phase3MockProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  ## Per-request overload: mock consumes the snapshot without touching shared options.
  discard requestOptions
  return await p.generate(messages, toolsSchema, forceJson)

method generateStream*(
  p: Phase3MockProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  p.lastContext = messages
  let msg = await p.generate(messages, toolsSchema, forceJson)
  if msg.content.len > 0 and onChunk != nil:
    # Emit content in 2 chunks to simulate live token streaming
    let mid = max(1, msg.content.len div 2)
    await onChunk(msg.content[0 ..< mid])
    if mid < msg.content.len:
      await onChunk(msg.content[mid .. ^1])
  return msg

method generateStream*(
  p: Phase3MockProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  discard requestOptions
  return await p.generateStream(messages, onChunk, toolsSchema, forceJson)

method getEmbedding*(p: Phase3MockProvider, text: string): Future[seq[float]] {.async.} =
  let lowTxt = text.toLowerAscii()
  if "nim" in lowTxt or "compile" in lowTxt:
    return @[1.0, 0.0, 0.0]
  elif "billing" in lowTxt or "invoice" in lowTxt:
    return @[0.0, 1.0, 0.0]
  else:
    return @[0.0, 0.0, 1.0]

method getMaxContextTokens*(p: Phase3MockProvider): Future[int] {.async.} =
  return 4096

suite "Phase 3 Features: VectorMemory RAG, Skills, Streaming, Structured Output, Parallel Tools":

  test "VectorMemory chunking, cosine search, disk persistence, and automatic RAG injection in Agent":
    check abs(cosineSimilarity(@[1.0, 0.0], @[1.0, 0.0]) - 1.0) < 1e-9
    check abs(cosineSimilarity(@[1.0, 0.0], @[0.0, 1.0])) < 1e-9

    let longDoc = "Nim compiles to native C binaries with zero runtime VM overhead. ".repeat(6)
    let chunks = chunkText(longDoc, chunkSize = 120, chunkOverlap = 25)
    check chunks.len >= 3

    let prov = Phase3MockProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "Nim compiles to fast native binaries.",
        usage: TokenUsage(promptTokens: 30, completionTokens: 10, totalTokens: 40)
      )
    ])

    let vm = newVectorMemory(chunkSize = 200, chunkOverlap = 30)
    discard waitFor vm.ingestText(prov, "Nim compiles to native standalone binaries.", sourceId = "arch_doc")
    discard waitFor vm.ingestText(prov, "Invoices and billing are processed monthly.", sourceId = "finance_doc")

    let tmpVecFile = getTempDir() / "nimagent_vec_" & $getCurrentProcessId() & ".json"
    defer:
      if fileExists(tmpVecFile):
        removeFile(tmpVecFile)

    vm.saveToDisk(tmpVecFile)
    let reloadedVm = loadVectorMemoryFromDisk(tmpVecFile)
    check reloadedVm.documents.len == 2

    # Also test SkillManager loading from temp skill directory
    let tmpSkillDir = getTempDir() / "nimagent_skills_" & $getCurrentProcessId()
    createDir(tmpSkillDir)
    defer:
      if dirExists(tmpSkillDir):
        removeDir(tmpSkillDir)
    writeFile(tmpSkillDir / "coding_style.md", "Always prefer pure enums.")

    let sm = newSkillManager(tmpSkillDir)
    var cfg = defaultConfig()
    cfg.enableTracing = false

    let ag = newAgent("RagAgent", prov, vectorMemory = reloadedVm, skills = sm, config = cfg)
    ag.exposeSkills(@["coding_style"])
    let answer = waitFor ag.run("How does Nim compile?")
    check "native" in answer
    check ag.totalUsage.totalTokens == 40

    # Skills remain instructions and retrieved passages are presented as data.
    check prov.lastContext.len >= 2
    check prov.lastContext[0].role == Role.System
    check "arch_doc" notin prov.lastContext[0].content
    check prov.lastContext.anyIt(it.role == Role.User and "arch_doc" in it.content and "native standalone binaries" in it.content)
    check "Always prefer pure enums." in prov.lastContext[0].content
    check not prov.lastContext.anyIt("finance_doc" in it.content)

  test "runStream streams live chunks across multi-step tool loop":
    let reg = newToolRegistry()
    reg.register(echoTool())

    let prov = Phase3MockProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[ToolCall(id: "st_1", name: "echo", arguments: """{"message":"pong"}""")]
      ),
      Message(
        role: Role.Assistant,
        content: "Streamed final answer!",
        usage: TokenUsage(promptTokens: 15, completionTokens: 7, totalTokens: 22)
      )
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    let ag = newAgent("StreamAgent", prov, tools = reg, config = cfg)

    var receivedChunks: seq[string] = @[]
    let finalText = waitFor ag.runStream(
      "Ping with stream",
      onChunk = proc(delta: string): Future[void] {.async.} =
        receivedChunks.add(delta)
    )

    check finalText == "Streamed final answer!"
    check receivedChunks.len == 2
    check receivedChunks.join("") == "Streamed final answer!"
    check ag.totalUsage.totalTokens == 22

  test "runStructured enforces compile-time JSON Schema and deserializes Nim object (both UFCS and bracket syntax)":
    let prov = Phase3MockProvider(replies: @[
      assistantMsg("""```json
{"title": "Fix SSL handshake", "severity": 1, "tags": ["network", "tls"]}
```"""),
      assistantMsg("""{"title": "Add SSE stream", "severity": 2, "tags": ["http"]}""")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    let ag = newAgent("StructAgent", prov, config = cfg)

    let ticket = waitFor ag.runStructured(ExtractedTicket, "Extract bug report")
    check ticket.title == "Fix SSL handshake"
    check ticket.severity == 1
    check ticket.tags == @["network", "tls"]

    let ticket2 = waitFor runStructured[ExtractedTicket](ag, "Extract second report")
    check ticket2.title == "Add SSE stream"
    check ticket2.severity == 2

    # Verify provider options were cleanly restored after runStructured
    check ag.forceJson == false
    check prov.options.responseSchema == nil

  test "parallelToolCalls executes multiple tools concurrently while preserving deterministic result order":
    var active, maximum = 0
    let slowToolA = Tool(
      name: "slowA",
      description: "Sleeps 80ms and returns A",
      schema: %*{"type": "object", "properties": {}, "required": []},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc active
        maximum = max(maximum, active)
        await sleepAsync(10)
        dec active
        return "ResultA"
    )
    let slowToolB = Tool(
      name: "slowB",
      description: "Sleeps 80ms and returns B",
      schema: %*{"type": "object", "properties": {}, "required": []},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc active
        maximum = max(maximum, active)
        await sleepAsync(10)
        dec active
        return "ResultB"
    )

    let reg = newToolRegistry()
    reg.register(slowToolA)
    reg.register(slowToolB)

    let prov = Phase3MockProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[
          ToolCall(id: "p1", name: "slowA", arguments: "{}"),
          ToolCall(id: "p2", name: "slowB", arguments: "{}")
        ]
      ),
      assistantMsg("Both finished")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.parallelToolCalls = true
    let ag = newAgent("ParallelAgent", prov, tools = reg, config = cfg)

    let ans = waitFor ag.run("Run A and B")

    check ans == "Both finished"
    check maximum == 2
    check ag.memory.messages[2].toolCallId == "p1" and ag.memory.messages[2].content == "ResultA"
    check ag.memory.messages[3].toolCallId == "p2" and ag.memory.messages[3].content == "ResultB"

  test "compactContext summarizes older messages when token threshold is exceeded":
    let prov = Phase3MockProvider(replies: @[
      assistantMsg("Condensed summary of turns 1..4.")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.maxContextTokens = 60 # 80% threshold = 48 tokens
    let ag = newAgent("CompactAgent", prov, config = cfg)

    for i in 1 .. 16:
      ag.memory.addMessage(userMsg("User historical message number " & $i & " with extra words"))
      ag.memory.addMessage(assistantMsg("Assistant historical reply number " & $i & " with details"))

    let countBefore = ag.memory.messages.len
    waitFor ag.compactContext()
    check ag.memory.messages.len < countBefore
    check ag.memory.messages[0].role == Role.System
    check ag.memory.messages[0].content.startsWith("[SUMMARY]")

suite "Admission to parallel tool groups":
  test "only independently declared reads overlap; confirmations and effects keep proposal order":
    for kinds in [@[tpReadOnly,tpReadOnly], @[tpWriteOnly,tpWriteOnly], @[tpReadOnly,tpWriteOnly]]:
      var active, peak, confirmed, confirming, maxConfirming: int
      var completed: seq[string]
      proc make(name:string, kind:ToolPermission):Tool =
        result = Tool(name:name, schema: %*{"type":"object","properties":{}},
          permissions:{kind}, securityLevel:secStandard, mandatoryConfirmation: kind == tpWriteOnly,
          action:proc(args:JsonNode):Future[string] {.async.} =
            inc active
            peak = max(peak,active)
            await sleepAsync(10)
            completed.add(name)
            dec active
            return name)
      let p = Phase3MockProvider(replies: @[Message(role:Role.Assistant, toolCalls: @[
        ToolCall(id:"a",name:"first",arguments:"{}"),ToolCall(id:"b",name:"second",arguments:"{}")]), assistantMsg("done")])
      let a = newAgent("batch",p,tools = [make("first",kinds[0]), make("second",kinds[1])],
        config=AgentConfig(enableTracing:false,parallelToolCalls:true),
        confirmationHandler=proc(agent:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
          inc confirming
          maxConfirming=max(maxConfirming,confirming)
          await sleepAsync(10)
          dec confirming
          inc confirmed
          return true)
      check a.runSync("exercise batch").status == rsCompleted
      check completed == @["first","second"]
      check peak == (if kinds == @[tpReadOnly,tpReadOnly]: 2 else: 1)
      check confirmed == kinds.count(tpWriteOnly)
      check maxConfirming <= 1

  test "a failing read cannot abandon an already started sibling":
    var finished = false
    var heldUntilFinish = false
    var owner: Agent
    let a = Tool(name:"readOne",permissions:{tpReadOnly},
      action:proc(args:JsonNode):Future[string] {.async.} =
        await sleepAsync(4)
        raise newException(StorageError, "fixture storage failure"))
    let b = Tool(name:"readTwo",permissions:{tpReadOnly},
      action:proc(args:JsonNode):Future[string] {.async.} =
        await sleepAsync(25)
        heldUntilFinish = not owner.session.tryAcquireSessionRun("probe")
        if not heldUntilFinish: owner.session.releaseSessionRun("probe")
        finished = true
        return "received")
    let p = Phase3MockProvider(replies: @[Message(role:Role.Assistant, toolCalls: @[
      ToolCall(id:"1",name:"readOne",arguments:"{}"), ToolCall(id:"2",name:"readTwo",arguments:"{}")])])
    owner = newAgent("read-group",p,tools = [a,b],
      config=AgentConfig(enableTracing:false,parallelToolCalls:true))
    var failed = false
    try: discard owner.runSync("read")
    except StorageError as err: failed = "fixture storage failure" in err.msg
    check failed and finished and heldUntilFinish
    check owner.session.tryAcquireSessionRun("next")
    owner.session.releaseSessionRun("next")

  test "automatic steps and session inference reservations retain distinct semantics":
    let noop = Tool(name:"readValue", permissions:{tpReadOnly},
      action:proc(args:JsonNode): Future[string] {.async.} = return "one")
    let p = Phase3MockProvider()
    for i in 0..<11:
      p.replies.add(Message(role:Role.Assistant,toolCalls: @[ToolCall(id: $i,name:"readValue",arguments:"{}")]))
    p.replies.add(assistantMsg("twelve"))
    let a = buildAgent("unlimited", AgentOptions(provider:p,tools: @[noop],
      config:AgentConfig(maxSteps:0,maxProviderSends:0,maxProviderPosts:0, enableTracing:false)))
    check a.runSync("observe until done").text == "twelve"
    check p.idx == 12 and a.session.providerSends.reservedCount() == 12

type NarrowProvider = ref object of Phase3MockProvider
method knownContextTokens(p: NarrowProvider): int = 512

suite "Explicit construction boundaries":
  test "a known adapter window bounds a larger host ceiling before inference":
    let p = NarrowProvider(replies: @[assistantMsg("unexpected")])
    let a = buildAgent("window", AgentOptions(provider:p,executionMode:emDirect,
      config:AgentConfig(maxContextTokens:32000,systemPrompt:"indispensable ".repeat(800),enableTracing:false)))
    let outcome = a.runSync("hello")
    check outcome.status == rsSuspended and p.idx == 0
    check outcome.code == a.lastContextManifest.get.budgetFailureCode
    check a.lastContextManifest.get.maxContextTokens == 512
    check a.lastContextManifest.get.indispensableTokens > a.lastContextManifest.get.usableInputBudget

  test "reopen preserves reservations and disallows an implicit increase":
    let dir = createTempDir("explicit-budget-", "")
    defer: removeDir(dir)
    let p = Phase3MockProvider(replies: @[assistantMsg("one"),assistantMsg("two")])
    for limit in [2,0,20]:
      let storage = newFileStorageBackend(dir,"bounded")
      let a = buildAgent("bounded", AgentOptions(provider:p,storage:storage,executionMode:emDirect,
        config:AgentConfig(maxProviderSends:limit,enableTracing:false)))
      check a.config.maxProviderSends == 2
      case limit
      of 2:
        check a.session.providerSends.reservedCount() == 0
        check a.runSync("first").text == "one"
      of 0:
        check a.session.providerSends.reservedCount() == 1
        check a.runSync("second").text == "two"
      else:
        let outcome = a.runSync("over")
        check outcome.status == rsSuspended and outcome.code == RunCodeProviderSendExhausted
        check p.idx == 2 and a.session.providerSends.reservedCount() == 2
      storage.close()

  test "construction is explicit and does not import cwd secrets":
    let dir = createTempDir("explicit-env-", "")
    let prior = getCurrentDir()
    const key = "NIMAGENT_TEST_EXPLICIT_FILE_ONLY"
    let previous = getEnv(key)
    let present = existsEnv(key)
    defer:
      setCurrentDir(prior)
      removeDir(dir)
      if present: putEnv(key,previous)
      else: delEnv(key)
    setCurrentDir(dir)
    delEnv(key)
    writeFile(".env",key & "=from-file\n")
    writeFile(".envkey",key & "=other-file\n")
    expect ValueError: discard buildAgent("ambiguous",AgentOptions())
    expect ValueError: discard buildAgent("both",AgentOptions(provider:Phase3MockProvider(),offline:true))
    discard newAgent("compatibility")
    discard buildAgent("offline",AgentOptions(offline:true))
    check not existsEnv(key)
    check loadLocalSecretsFile(dir/".env") == 1
    check getEnv(key) == "from-file"

  test "cancellation during an overlapping read waits before unlocking and prevents another inference":
    var finished = 0
    let token = newRunCancellation()
    proc reader(name:string, stop:bool): Tool =
      Tool(name:name,permissions:{tpReadOnly},action:proc(args:JsonNode): Future[string] {.async.} =
        await sleepAsync(if stop: 5 else: 25)
        if stop: token.requestCancellation()
        inc finished
        return "observed")
    let p = Phase3MockProvider(replies: @[Message(role:Role.Assistant, toolCalls: @[
      ToolCall(id:"1",name:"early",arguments:"{}"), ToolCall(id:"2",name:"late",arguments:"{}")]),
      assistantMsg("unexpected")])
    let a = buildAgent("stop",AgentOptions(provider:p,tools: @[reader("early",true),reader("late",false)],
      config:AgentConfig(enableTracing:false,parallelToolCalls:true)))
    a.runCancellation = token
    let outcome = a.runSync("read pair")
    check outcome.status == rsSuspended and outcome.code == "run_cancelled"
    check finished == 2 and p.idx == 1
    check a.session.tryAcquireSessionRun("next")
    a.session.releaseSessionRun("next")

type GatedProvider = ref object of LLMProvider
  release: Future[void]
  observed: ProviderSendRegistry
  label: string
  calls: int

method generate(p: GatedProvider, messages: seq[Message], toolsSchema: JsonNode,
                forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  p.observed = requestOptions.sendRegistry
  discard reserveSsePost(p.observed, p.label & $p.calls)
  inc p.calls
  await p.release
  return assistantMsg("answer from " & p.label)

llmTool "Compatibility example without declared permissions":
  proc oldLength(input: string): int = input.len

suite "Construction and coexisting instances":
  test "facade defaults to strict registration and direct injection retains its identity":
    let legacy = oldLengthTool()
    var denied = ""
    try: discard buildAgent("strict", AgentOptions(offline:true, tools: @[legacy]))
    except ValueError as e: denied = e.msg
    check denied == "Explicit tool permissions required for oldLength"
    var conflict = legacy
    conflict.permissionsInferred = false
    conflict.permissions = {tpNetwork, tpNoNetwork}
    denied = ""
    try: discard buildAgent("contradiction", AgentOptions(offline:true, tools: @[conflict]))
    except ValueError as e: denied = e.msg
    check denied == "Conflicting tool permissions for oldLength"
    let compat = buildAgent("compat", AgentOptions(offline:true, tools: @[legacy],
      requireExplicitPermissions:false))
    check compat.tools.getTool("oldLength").permissionsInferred
    let registry = newToolRegistry([legacy])
    let direct = newAgent("direct", tools = registry, offline = true, executionMode = emDirect, config = defaultConfig())
    check direct.tools == registry and direct.offline and direct.tools.hasTool("oldLength")

  test "overlapping Direct and ReAct runs own their journals, policies, and allowances":
    proc exercise() {.async.} =
      # The only deliberately shared SDK object is the explicit transport parent.
      let pool = newProviderSendRegistry(3)
      let left = GatedProvider(label:"left", release:newFuture[void](), sendRegistry:pool)
      let right = GatedProvider(label:"right", release:newFuture[void](), sendRegistry:pool)
      let a = buildAgent("first", AgentOptions(provider:left, executionMode:emDirect,
        config:AgentConfig(maxProviderPosts:1, maxProviderSends:1, enableTracing:false)))
      let b = newAgent("second", provider=right, executionMode=emReAct,
        config=AgentConfig(maxProviderPosts:2, maxProviderSends:0, enableTracing:false,
          control:some(ControlPolicy(modes:{cmInteractive}))))
      check a.session != b.session and a.journal != b.journal and a.storage != b.storage
      check a.session.sessionId != b.session.sessionId
      check a.allowsControl(cmEmbedded) and not a.allowsControl(cmInteractive)
      check b.allowsControl(cmInteractive) and not b.allowsControl(cmEmbedded)
      let one = a.runResult("first prompt")
      let two = b.runResult("second prompt")
      check left.calls == 1 and right.calls == 1 and not one.finished and not two.finished
      check left.observed == a.session.providerPosts and right.observed == b.session.providerPosts
      check left.observed != right.observed and pool.reservedCount() == 2
      right.release.complete()
      let second = await two
      check not one.finished and second.status == rsCompleted and second.text == "answer from right"
      left.release.complete()
      let first = await one
      check first.status == rsCompleted and first.text == "answer from left"
      for (agent, outcome) in [(a, first), (b, second)]:
        var terminals = 0
        for event in agent.journal.events:
          if event.kind == jekRunCompleted:
            inc terminals
            check event.runId == outcome.runId and event.sessionId == agent.session.sessionId
        check terminals == 1 and agent.session.providerSends.reservedCount() == 1
      let refused = await a.runResult("over")
      check refused.status == rsSuspended and refused.code == RunCodeProviderSendExhausted
      let extra = await b.runResult("again")
      check extra.status == rsCompleted and extra.text == "answer from right"
      check left.calls == 1 and right.calls == 2 and pool.reservedCount() == 3
      check left.observed.reservedCount() == 1 and right.observed.reservedCount() == 2
    waitFor exercise()

  test "web policy refusal is recorded as a failed tool action":
    let agent = buildAgent("reader", AgentOptions(offline:true, tools: @[httpFetchTool()]))
    let run = agent.journal.newRunId()
    let issued = waitFor agent.dispatchToolCall(ToolCall(id:"read", name:"httpFetch",
      arguments:"""{"url":"file:///denied?privateMarker"}"""), "read", run)
    check issued.state == asFailed and "blocked_scheme" in issued.rawOutput
    check "privateMarker" notin issued.rawOutput
    check agent.journal.events.anyIt(it.runId == run and it.actionId == issued.actionId and it.kind == jekToolFailed)
