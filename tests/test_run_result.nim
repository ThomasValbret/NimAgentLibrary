## Deterministic regressions for typed `runResult` / `RunResult` outcomes.

import std/[asyncdispatch, json, options, strutils, unittest]
import ../src/nimagent
import nimagent/tools/registry
import nimagent/tools/permissions
import nimagent/utils/provider_send_registry

type
  ScriptedProvider = ref object of LLMProvider
    replies*: seq[Message]
    callIndex*: int
    maxCtx*: int
    lastMessages*: seq[Message]
    schemas*: seq[JsonNode]
    contexts*: seq[string]
    retryCaps*: seq[int]
    countPhysicalPosts*: bool

  FailingProvider = ref object of LLMProvider
    maxCtx*: int

method getMaxContextTokens*(p: ScriptedProvider): Future[int] {.async.} =
  return (if p.maxCtx > 0: p.maxCtx else: 8192)

method getMaxContextTokens*(p: FailingProvider): Future[int] {.async.} =
  return (if p.maxCtx > 0: p.maxCtx else: 8192)

method generate*(
  p: ScriptedProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  p.lastMessages = messages
  p.schemas.add(if toolsSchema == nil: newJNull() else: toolsSchema.copy())
  var context = ""
  for message in messages: context.add(message.content & "\n")
  p.contexts.add(context)
  let idx = p.callIndex
  p.callIndex += 1
  if idx < p.replies.len:
    return p.replies[idx]
  return Message(
    role: Role.Assistant,
    content: "Default",
    usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true)
  )

method generate*(
  p: ScriptedProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  p.retryCaps.add(requestOptions.maxRetries)
  if p.countPhysicalPosts:
    requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("effort-fixture"))
  return await p.generate(messages, toolsSchema, forceJson)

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

method generateStream*(
  p: ScriptedProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  discard requestOptions
  return await p.generateStream(messages, onChunk, toolsSchema, forceJson)

method generate*(
  p: FailingProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  raise newException(IOError, "provider unavailable")

method generate*(
  p: FailingProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  discard requestOptions
  return await p.generate(messages, toolsSchema, forceJson)

proc silentConfig(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.autoSaveMemory = false

proc terminalForRun(agent: Agent, runId: string): Option[JournalEvent] =
  if agent.journal == nil:
    return none(JournalEvent)
  for i in countdown(agent.journal.events.len - 1, 0):
    let ev = agent.journal.events[i]
    if ev.runId == runId and ev.kind in {jekRunCompleted, jekRunFailed}:
      return some(ev)
  return none(JournalEvent)

proc outcomeOf(ev: JournalEvent): string =
  if ev.attributes != nil and ev.attributes.hasKey("outcome"):
    return ev.attributes["outcome"].getStr()
  return ""

proc codeOf(ev: JournalEvent): string =
  if ev.attributes != nil and ev.attributes.hasKey("code"):
    return ev.attributes["code"].getStr()
  return ""

suite "runResult typed outcomes":
  test "completed on last allowed step and Error: text remains typed success":
    let provider = ScriptedProvider(
      replies: @[
        Message(
          role: Role.Assistant,
          content: "Error: retention is 30 days",
          finishReason: "stop",
          usage: TokenUsage(promptTokens: 4, completionTokens: 6, totalTokens: 10, isReported: true)
        )
      ],
      options: defaultGenerationOptions()
    )
    var cfg = silentConfig()
    cfg.maxSteps = 1
    let agent = newAgent("RetentionCheck", provider, config = cfg)
    let reply = waitFor agent.runResult("Vérifie la durée de rétention indiquée.")
    check reply.status == rsCompleted
    check reply.code.len == 0
    check reply.text.startsWith("Error:")
    check reply.usage.isReported
    check reply.usage.totalTokens == 10
    let term = terminalForRun(agent, reply.runId)
    check term.isSome
    check outcomeOf(term.get()) == "completed"
    let legacy = waitFor agent.run("legacy path")
    check legacy == "Default"

  test "truncation with text only yields rsPartial and keeps text":
    let provider = ScriptedProvider(
      replies: @[
        Message(
          role: Role.Assistant,
          content: "Partial diagnostic note about latency",
          finishReason: "length",
          usage: TokenUsage(promptTokens: 2, completionTokens: 3, totalTokens: 5, isReported: true)
        )
      ],
      options: defaultGenerationOptions()
    )
    let agent = newAgent("PartialText", provider, config = silentConfig())
    let reply = waitFor agent.runResult("Summarize the synthetic diagnostic.")
    check reply.status == rsPartial
    check reply.code == RunCodeOutputTruncated
    check reply.text == "Partial diagnostic note about latency"
    let term = terminalForRun(agent, reply.runId)
    check term.isSome
    check outcomeOf(term.get()) == "partial"
    check codeOf(term.get()) == RunCodeOutputTruncated

  test "truncation with incomplete tool call does not execute the tool and leaves next request valid":
    var toolRuns = 0
    let provider = ScriptedProvider(
      replies: @[
        Message(
          role: Role.Assistant,
          content: "Calling calc…",
          finishReason: "length",
          toolCalls: @[ToolCall(id: "tc_trunc", name: "calc", arguments: "{\"a\":1")],
          usage: TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5, isReported: true)
        ),
        Message(
          role: Role.Assistant,
          content: "Next turn ok",
          finishReason: "stop",
          usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true)
        )
      ],
      options: defaultGenerationOptions()
    )
    let agent = newAgent("TruncTool", provider, config = silentConfig())
    agent.tools.register(Tool(
      name: "calc",
      description: "Add numbers for synthetic fixtures",
      schema: %*{"type": "object"},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc toolRuns
        return "42"
    ))
    let first = waitFor agent.runResult("Compute retention days.")
    check first.status == rsPartial
    check toolRuns == 0
    # Truncated assistant must not retain pending toolCalls in session.
    var pendingToolAssistant = false
    for m in agent.memory.messages:
      if m.role == Role.Assistant and m.toolCalls.len > 0:
        pendingToolAssistant = true
    check pendingToolAssistant == false

    let second = waitFor agent.runResult("Continue.")
    check second.status == rsCompleted
    check second.text == "Next turn ok"
    check toolRuns == 0
    # History sent on the follow-up must not end with an unpaired tool call.
    check provider.lastMessages.len > 0
    let lastSent = provider.lastMessages[^1]
    check not (lastSent.role == Role.Assistant and lastSent.toolCalls.len > 0)

  test "SSE finish_reason=length propagates into Message.finishReason":
    var accContent = ""
    var accTools: seq[ToolCall] = @[]
    var accUsage = TokenUsage()
    var accFinish = ""
    discard applyOpenAISseDelta(
      """{"choices":[{"delta":{"content":"{\"ok\":"},"finish_reason":null}]}""",
      accContent, accTools, accUsage, accFinish
    )
    discard applyOpenAISseDelta(
      """{"choices":[{"delta":{"content":"true}"},"finish_reason":"length"}],"usage":{"prompt_tokens":2,"completion_tokens":2,"total_tokens":4}}""",
      accContent, accTools, accUsage, accFinish
    )
    check accContent == """{"ok":true}"""
    check accFinish == "length"
    check accUsage.isReported
    check accUsage.totalTokens == 4

    let parsed = parseOpenAIChatResponse(parseJson("""{
      "choices":[{"message":{"role":"assistant","content":"{\"ok\":true}"},"finish_reason":"length"}],
      "usage":{"prompt_tokens":2,"completion_tokens":2,"total_tokens":4}
    }"""))
    check parsed.finishReason == "length"
    check parsed.usage.isReported

  test "runStructured rejects truncated JSON even when bytes parse":
    type RetentionReport = object
      days: int
    let provider = ScriptedProvider(
      replies: @[
        Message(
          role: Role.Assistant,
          content: """{"days":30}""",
          finishReason: "length",
          usage: TokenUsage(promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true)
        )
      ],
      options: defaultGenerationOptions()
    )
    let agent = newAgent("StructTrunc", provider, config = silentConfig())
    expect ValueError:
      discard waitFor agent.runStructured(RetentionReport, "Return retention days as JSON.")

  test "beforeInference block, max steps, indispensable budget, send registry, provider error":
    # Hook deny — no provider send
    block:
      let provider = ScriptedProvider(
        replies: @[Message(role: Role.Assistant, content: "should not run")],
        options: defaultGenerationOptions()
      )
      let agent = newAgent("Blocked", provider, config = silentConfig())
      agent.hooks.beforeInference = proc(a: Agent, messages: seq[Message]): Future[bool] {.async.} =
        return false
      let reply = waitFor agent.runResult("Blocked prompt")
      check reply.status == rsBlocked
      check reply.code == RunCodeInferenceBlocked
      check provider.callIndex == 0
      let term = terminalForRun(agent, reply.runId)
      check term.isSome
      check outcomeOf(term.get()) == "blocked"

    # Max steps
    block:
      let provider = ScriptedProvider(
        replies: @[
          Message(role: Role.Assistant, content: "", toolCalls: @[
            ToolCall(id: "t1", name: "noop", arguments: "{}")
          ], finishReason: "tool_calls"),
          Message(role: Role.Assistant, content: "", toolCalls: @[
            ToolCall(id: "t2", name: "noop", arguments: "{}")
          ], finishReason: "tool_calls")
        ],
        options: defaultGenerationOptions()
      )
      var cfg = silentConfig()
      cfg.maxSteps = 2
      let agent = newAgent("MaxSteps", provider, config = cfg)
      agent.tools.register(Tool(
        name: "noop",
        description: "noop",
        schema: newJObject(),
        permissions: defaultSafePermissions(),
        action: proc(args: JsonNode): Future[string] {.async.} = return "ok"
      ))
      let reply = waitFor agent.runResult("Loop")
      check reply.status == rsSuspended
      check reply.code == RunCodeMaxSteps
      check provider.callIndex == 2
      check "[Limit reached after 2 steps]" in reply.message
      check "[Limit reached after 2 steps]" in runResultToLegacyString(reply)
      let term = terminalForRun(agent, reply.runId)
      check term.isSome
      check outcomeOf(term.get()) == "suspended"
      check codeOf(term.get()) == RunCodeMaxSteps

    # Indispensable context exceeds budget
    block:
      let provider = ScriptedProvider(
        replies: @[Message(role: Role.Assistant, content: "unreachable")],
        maxCtx: 48,
        options: defaultGenerationOptions()
      )
      var cfg = silentConfig()
      cfg.maxContextTokens = 48
      cfg.systemPrompt = "SYSTEM_DOC " & "retention-policy-diagnostic-fixture ".repeat(40)
      cfg.contextBudget.reservedOutputTokens = 32
      let agent = newAgent("OverBudget", provider, config = cfg)
      let reply = waitFor agent.runResult("Read the document.")
      check reply.status == rsSuspended
      check reply.code == RunCodeIndispensableBudget or
            reply.code == IndispensableContextExceedsBudgetCode
      check provider.callIndex == 0
      let term = terminalForRun(agent, reply.runId)
      check term.isSome
      check outcomeOf(term.get()) == "suspended"

    # Provider send registry exhausted
    block:
      let provider = ScriptedProvider(
        replies: @[
          Message(role: Role.Assistant, content: "", toolCalls: @[
            ToolCall(id: "t1", name: "noop", arguments: "{}")
          ], finishReason: "tool_calls"),
          Message(role: Role.Assistant, content: "should not send")
        ],
        options: defaultGenerationOptions()
      )
      var cfg = silentConfig()
      cfg.maxProviderSends = 1
      cfg.maxSteps = 5
      let agent = newAgent("SendGuard", provider, config = cfg)
      agent.tools.register(Tool(
        name: "noop",
        description: "noop",
        schema: newJObject(),
        permissions: defaultSafePermissions(),
        action: proc(args: JsonNode): Future[string] {.async.} = return "ok"
      ))
      let reply = waitFor agent.runResult("Need two sends")
      check reply.status == rsSuspended
      check reply.code == RunCodeProviderSendExhausted
      check provider.callIndex == 1
      let term = terminalForRun(agent, reply.runId)
      check term.isSome
      check outcomeOf(term.get()) == "suspended"
      check codeOf(term.get()) == RunCodeProviderSendExhausted

    # Provider error
    block:
      let agent = newAgent(
        "FailProv",
        FailingProvider(options: defaultGenerationOptions()),
        config = silentConfig()
      )
      let reply = waitFor agent.runResult("Ping")
      check reply.status == rsFailed
      check reply.code == RunCodeProviderError
      check "unavailable" in reply.message
      let term = terminalForRun(agent, reply.runId)
      check term.isSome
      check outcomeOf(term.get()) == "failed"
      let legacyFail = waitFor agent.chat("x")
      check legacyFail.startsWith("Error:")

  test "plan+ReAct shares runId and accumulates usage; truncated plan skips ReAct":
    block:
      let provider = ScriptedProvider(
        replies: @[
          Message(
            role: Role.Assistant,
            content: "1. Read retention note\n2. Answer",
            finishReason: "stop",
            usage: TokenUsage(promptTokens: 5, completionTokens: 5, totalTokens: 10, isReported: true)
          ),
          Message(
            role: Role.Assistant,
            content: "Retention is 30 days.",
            finishReason: "stop",
            usage: TokenUsage(promptTokens: 7, completionTokens: 3, totalTokens: 10, isReported: true)
          )
        ],
        options: defaultGenerationOptions()
      )
      var cfg = silentConfig()
      let agent = newAgent("PlanOk", provider, config = cfg)
      agent.executionMode = emPlanAndExecute
      let reply = waitFor agent.runResult("What is the retention?")
      check reply.status == rsCompleted
      check reply.text == "Retention is 30 days."
      check provider.callIndex == 2
      check reply.usage.isReported
      check reply.usage.totalTokens == 20
      check reply.runId.len > 0
      var planEvt = false
      for ev in agent.journal.events:
        if ev.kind == jekPlanGenerated and ev.runId == reply.runId:
          planEvt = true
        if ev.kind == jekRunCompleted and ev.runId == reply.runId:
          check outcomeOf(ev) == "completed"
      check planEvt

    block:
      let provider = ScriptedProvider(
        replies: @[
          Message(
            role: Role.Assistant,
            content: "1. Incomplete plan…",
            finishReason: "length",
            usage: TokenUsage(promptTokens: 2, completionTokens: 2, totalTokens: 4, isReported: true)
          ),
          Message(role: Role.Assistant, content: "should not run ReAct")
        ],
        options: defaultGenerationOptions()
      )
      let agent = newAgent("PlanTrunc", provider, config = silentConfig())
      agent.executionMode = emPlanAndExecute
      let reply = waitFor agent.runResult("Plan the diagnostic.")
      check reply.status == rsPartial
      check reply.code == RunCodeOutputTruncated
      check provider.callIndex == 1
      check reply.usage.totalTokens == 4

  test "import nimagent exposes RunResult and legacy adapters stay compatible":
    check compiles((
      let r: RunResult = completedRun("ok", "run_1")
      discard r.status
    ))
    let provider = ScriptedProvider(
      replies: @[Message(role: Role.Assistant, content: "streamed ok", finishReason: "stop")],
      options: defaultGenerationOptions()
    )
    let agent = newAgent("Compat", provider, config = silentConfig())
    var chunks = 0
    let streamed = waitFor agent.runStream(
      "Hi",
      proc(s: string): Future[void] {.async.} = inc chunks
    )
    check streamed == "streamed ok"
    check chunks >= 1


suite "Opt-in read observation stagnation":
  test "same observations despite reordered calls and modified arguments suspend before another inference":
    for parallel in [false,true]:
      var cfg = silentConfig()
      cfg.maxRepeatedReadTurns = 3
      cfg.maxSteps = 0
      cfg.parallelToolCalls = parallel
      var replies: seq[Message]
      for i in 1..3:
        var calls = @[ToolCall(id:"a" & $i,name:"searchFixture",arguments: $(%*{"query":"overview","limit":i})),
          ToolCall(id:"b" & $i,name:"searchFixture",arguments: $(%*{"query":"memory","limit":i}))]
        if i==2: swap(calls[0],calls[1])
        replies.add(assistantMsg("",calls))
      replies.add(assistantMsg("must not be reached"))
      let p=ScriptedProvider(replies:replies,options:defaultGenerationOptions())
      let a=newAgent("stagnation",p,config=cfg)
      var executed=0
      a.tools.register(Tool(name:"searchFixture",description:"Read-only fixture",
        schema: %*{"type":"object","properties":{"query":{"type":"string"},"limit":{"type":"integer"}}},
        permissions:defaultSafePermissions(),
        action:proc(args:JsonNode):Future[string] {.async.} =
          inc executed
          return "candidate:" & args["query"].getStr()))
      let receipt=waitFor a.runResult("Find evidence")
      check receipt.status==rsSuspended
      check receipt.code==RunCodeReadStagnation
      check p.callIndex==3
      check executed==6
      let terminal=terminalForRun(a,receipt.runId)
      check terminal.isSome
      check outcomeOf(terminal.get())=="suspended"
      check codeOf(terminal.get())==RunCodeReadStagnation
      check (waitFor a.runResult("Change strategy")).text=="must not be reached"

  test "new observations reset the streak and the default is disabled":
    for threshold in [0,2]:
      var cfg=silentConfig()
      cfg.maxRepeatedReadTurns=threshold
      var replies:seq[Message]
      for i in 1..3:
        replies.add(assistantMsg("",@[ToolCall(id: $i,name:"readFixture",arguments:"{}")]))
      replies.add(assistantMsg("finished"))
      let p=ScriptedProvider(replies:replies,options:defaultGenerationOptions())
      let a=newAgent("progress",p,config=cfg)
      var reads=0
      a.tools.register(Tool(name:"readFixture",description:"Read",
        schema: %*{"type":"object"},permissions:defaultSafePermissions(),
        action:proc(args:JsonNode):Future[string] {.async.} =
          inc reads
          return (if threshold==0:"same" else:"revision-" & $reads)))
      let receipt=waitFor a.runResult("Read evidence")
      check receipt.status==rsCompleted
      check p.callIndex==4

  test "invalid opt-in threshold is refused":
    var cfg=silentConfig()
    cfg.maxRepeatedReadTurns=1
    expect ValueError: discard newAgent(offline=true,config=cfg)

proc effortReadCall(id, key: string): Message =
  assistantMsg("", @[ToolCall(id:id,name:"effortRead",arguments: $(%*{"key":key}))])

proc registerEffortRead(agent: Agent, executed: ref int) =
  agent.tools.register(Tool(name:"effortRead", description:"Read the requested fixture",
    schema: %*{"type":"object","properties":{"key":{"type":"string"}},"required":["key"]},
    permissions:defaultSafePermissions(),
    action:proc(args:JsonNode):Future[string] {.async.} =
      inc executed[]
      return "evidence:" & args["key"].getStr()))

suite "Opt-in budget-aware effort (C04)":
  test "last step is an answer-only report without a cognition module":
    var cfg = silentConfig()
    cfg.budgetAwareEffort = true
    cfg.maxSteps = 2
    let p = ScriptedProvider(replies: @[effortReadCall("a","A"),assistantMsg("Partial evidence A")],
      options:defaultGenerationOptions())
    let a = newAgent("effort-step",p,config=cfg)
    var executed: ref int
    new(executed)
    a.registerEffortRead(executed)
    let r = waitFor a.runResult("Read the fixture")
    check r.status == rsSuspended
    check r.code == RunCodeMaxSteps
    check r.text == "Partial evidence A"
    check executed[] == 1
    require p.schemas.len == 2
    check p.schemas[0].kind == JArray
    check p.schemas[1].kind == JNull
    check "Final budgeted response phase" in p.contexts[1]
    check "evidence:A" in p.contexts[1]

  test "shared last inference and POST are not spent on another tool or retry":
    var cfg = silentConfig()
    cfg.budgetAwareEffort = true
    cfg.maxSteps = 8
    cfg.maxProviderSends = 2
    cfg.maxProviderPosts = 2
    let p = ScriptedProvider(replies: @[effortReadCall("a","A"),assistantMsg("Partial result")],
      options:defaultGenerationOptions(),countPhysicalPosts:true)
    let a = newAgent("effort-posts",p,config=cfg)
    var executed: ref int
    new(executed)
    a.registerEffortRead(executed)
    let r = waitFor a.runResult("Read the fixture")
    check r.status == rsSuspended
    check r.code == RunCodeProviderSendExhausted
    check executed[] == 1
    check p.callIndex == 2
    check p.retryCaps == @[0,0]
    check a.session.providerPosts.reservedCount() == 2
    check a.session.providerSends.reservedCount() == 2
    check p.schemas[1].kind == JNull
    # Reentering the same session cannot create a new allowance.
    let stopped = waitFor a.runResult("Continue")
    check stopped.status == rsSuspended
    check stopped.code == RunCodeProviderSendExhausted
    check p.callIndex == 2

  test "tool quota exhausted by a settled read still permits a budgeted report":
    var cfg = silentConfig()
    cfg.budgetAwareEffort = true
    cfg.maxSteps = 8
    let p = ScriptedProvider(replies: @[effortReadCall("a","A"),assistantMsg("Evidence A only")],
      options:defaultGenerationOptions())
    let storage = newMemoryStorageBackend()
    storage.toolCallBudget = newProviderSendRegistry(1)
    let a = newAgent("effort-tools",p,config=cfg,storage=storage)
    var executed: ref int
    new(executed)
    a.registerEffortRead(executed)
    let r = waitFor a.runResult("Read evidence")
    check r.status == rsSuspended
    check r.code == "tool_call_budget_exhausted"
    check r.text == "Evidence A only"
    check executed[] == 1
    check storage.toolCallBudget.reservedCount() == 1
    require p.schemas.len == 2
    check p.schemas[1].kind == JNull
    check "shared tool-call allowance is exhausted" in p.contexts[1]

  test "oversized batch is withheld; abandonment and insufficient room stay suspended":
    for limit in [2,8]:
      var cfg = silentConfig()
      cfg.budgetAwareEffort = true
      cfg.maxSteps = limit
      let batch = assistantMsg("", @[ToolCall(id:"a",name:"effortRead",arguments:"{\"key\":\"A\"}"),
        ToolCall(id:"b",name:"effortRead",arguments:"{\"key\":\"B\"}")])
      let p = ScriptedProvider(replies: @[batch,assistantMsg("Not inspected")],
        options:defaultGenerationOptions())
      let storage = newMemoryStorageBackend()
      storage.toolCallBudget = newProviderSendRegistry(1)
      let a = newAgent("effort-batch",p,config=cfg,storage=storage)
      var executed: ref int
      new(executed)
      a.registerEffortRead(executed)
      let r = waitFor a.runResult("Read both")
      check r.status == rsSuspended
      if limit == 2:
        check r.code in [RunCodeMaxSteps, "tool_call_budget_exhausted"]
      else:
        check r.code == "tool_call_budget_exhausted"
      check r.budgetReport
      check r.text == "Not inspected"
      check executed[] == 0
      check storage.toolCallBudget.reservedCount() == 0
      require p.schemas.len == 2
      if limit == 2:
        check p.schemas[1].kind == JNull
        # The step ceiling can take precedence over the batch reason.
        check "Final budgeted response phase" in p.contexts[1]
      else:
        check p.schemas[1].kind == JArray
        check "No calls in the previous batch were executed" in p.contexts[1]
      for entry in a.session.entries:
        check entry.message.toolCalls.len == 0
        check entry.message.role != Role.Tool

  test "one resized batch can proceed, a repeated oversized batch cannot":
    for valid in [true,false]:
      var cfg = silentConfig()
      cfg.budgetAwareEffort = true
      cfg.maxSteps = 8
      let batch = assistantMsg("", @[ToolCall(id:"a",name:"effortRead",arguments:"{\"key\":\"A\"}"),
        ToolCall(id:"b",name:"effortRead",arguments:"{\"key\":\"B\"}"),
        ToolCall(id:"c",name:"effortRead",arguments:"{\"key\":\"C\"}")])
      let second = if valid: effortReadCall("new","A") else: batch
      let p = ScriptedProvider(replies: @[batch,second,assistantMsg("Evidence report")],
        options:defaultGenerationOptions())
      let storage = newMemoryStorageBackend()
      storage.toolCallBudget = newProviderSendRegistry(2)
      let a = newAgent("effort-resize",p,config=cfg,storage=storage)
      var executed: ref int
      new(executed)
      a.registerEffortRead(executed)
      let r = waitFor a.runResult("Inspect the fixture")
      require p.schemas.len == 3
      check p.schemas[1].kind == JArray
      check "No calls in the previous batch were executed" in p.contexts[1]
      if valid:
        check r.status == rsCompleted
        check not r.budgetReport
        check executed[] == 1
        check storage.toolCallBudget.reservedCount() == 1
        check p.schemas[2].kind == JArray
      else:
        check r.status == rsSuspended
        check r.code == "tool_call_budget_exhausted"
        check r.budgetReport
        check executed[] == 0
        check storage.toolCallBudget.reservedCount() == 0
        check p.schemas[2].kind == JNull
        for entry in a.session.entries:
          check entry.message.toolCalls.len == 0
          check entry.message.role != Role.Tool

  test "alternating read results trigger one strategy hint then a final report":
    var cfg = silentConfig()
    cfg.budgetAwareEffort = true
    cfg.maxSteps = 10
    let p = ScriptedProvider(replies: @[effortReadCall("a1","A"),effortReadCall("b1","B"),
      effortReadCall("a2","A"),effortReadCall("b2","B"),assistantMsg("No new evidence")],
      options:defaultGenerationOptions())
    let a = newAgent("effort-stall",p,config=cfg)
    var executed: ref int
    new(executed)
    a.registerEffortRead(executed)
    let r = waitFor a.runResult("Investigate")
    check r.status == rsSuspended
    check r.code == RunCodeReadStagnation
    check p.callIndex == 5
    check executed[] == 4
    require p.schemas.len == 5
    check p.schemas[3].kind == JArray
    check "Change the information need or strategy" in p.contexts[3]
    check p.schemas[4].kind == JNull
    check "no new observable progress" in p.contexts[4]

  test "genuinely new read after a repeated one resets the progress counter":
    var cfg = silentConfig()
    cfg.budgetAwareEffort = true
    cfg.maxSteps = 10
    let p = ScriptedProvider(replies: @[effortReadCall("a1","A"),effortReadCall("a2","A"),
      effortReadCall("b1","B"),effortReadCall("a3","A"),assistantMsg("Completed naturally")],
      options:defaultGenerationOptions())
    let a = newAgent("effort-progress",p,config=cfg)
    var executed: ref int
    new(executed)
    a.registerEffortRead(executed)
    let r = waitFor a.runResult("Investigate")
    check r.status == rsCompleted
    check r.text == "Completed naturally"
    check p.callIndex == 5
    check executed[] == 4
    check p.schemas[4].kind == JArray

  test "unsolicited tool in the final report never executes":
    var cfg = silentConfig()
    cfg.budgetAwareEffort = true
    cfg.maxSteps = 2
    let p = ScriptedProvider(replies: @[effortReadCall("a","A"),effortReadCall("b","B")],
      options:defaultGenerationOptions())
    let a = newAgent("effort-withheld",p,config=cfg)
    var executed: ref int
    new(executed)
    a.registerEffortRead(executed)
    let r = waitFor a.runResult("Read evidence")
    check r.status == rsSuspended
    check r.code == RunCodeFinalizationToolCall
    check executed[] == 1
    check p.schemas[1].kind == JNull
    check a.session.entries[^1].message.toolCalls.len == 0

  test "a normal answer before the limit and disabled mode retain completion":
    for enabled in [false,true]:
      var cfg = silentConfig()
      cfg.budgetAwareEffort = enabled
      cfg.maxSteps = if enabled: 3 else: 2
      let p = ScriptedProvider(replies: @[effortReadCall("a","A"),assistantMsg("Complete")],
        options:defaultGenerationOptions())
      let a = newAgent("effort-compat",p,config=cfg)
      var executed: ref int
      new(executed)
      a.registerEffortRead(executed)
      let r = waitFor a.runResult("Read evidence")
      check r.status == rsCompleted
      check r.text == "Complete"
      check executed[] == 1
      check p.schemas[1].kind == JArray

suite "Granular ReAct effort components":
  test "legacy shorthand and explicit full set have identical components":
    var cfg = silentConfig()
    check cfg.effectiveEffortComponents() == {}
    cfg.effortComponents = {ecBudgetHints}
    check cfg.effectiveEffortComponents() == {ecBudgetHints}
    cfg.budgetAwareEffort = true
    check cfg.effectiveEffortComponents() == {ecBudgetHints,ecReadHints,ecReserveReport,
      ecAuthorityStop,ecStagnationReport}

  test "budget hints alone do not withhold the last legitimate tool schema":
    for components in [{ecBudgetHints},{ecBudgetHints,ecReserveReport}]:
      var cfg = silentConfig()
      cfg.effortComponents = components
      cfg.maxSteps = 2
      let p = ScriptedProvider(replies: @[effortReadCall("a","A"),assistantMsg("Evidence A")],
        options:defaultGenerationOptions())
      let a = newAgent("effort-granular-budget",p,config=cfg)
      var executed: ref int
      new(executed)
      a.registerEffortRead(executed)
      let r=waitFor a.runResult("Read the fixture")
      require p.schemas.len == 2
      check "ReAct turns remain" in p.contexts[0]
      check executed[] == 1
      if ecReserveReport in components:
        check r.status == rsSuspended
        check r.code == RunCodeMaxSteps
        check p.schemas[1].kind == JNull
      else:
        check r.status == rsCompleted
        check p.schemas[1].kind == JArray

  test "read guidance alone can recover from two non-progressing turns":
    for components in [{ecBudgetHints,ecReadHints},{ecBudgetHints,ecReadHints,ecStagnationReport}]:
      var cfg = silentConfig()
      cfg.effortComponents = components
      cfg.maxSteps = 10
      let p = ScriptedProvider(replies: @[effortReadCall("a1","A"),effortReadCall("b1","B"),
          effortReadCall("a2","A"),effortReadCall("b2","B"),assistantMsg("No new evidence")],
          options:defaultGenerationOptions())
      let a = newAgent("effort-granular-progress",p,config=cfg)
      var executed: ref int
      new(executed)
      a.registerEffortRead(executed)
      let r = waitFor a.runResult("Investigate")
      check executed[] == 4
      require p.schemas.len == 5
      check "Change the information need or strategy" in p.contexts[3]
      if ecStagnationReport in components:
        check r.status == rsSuspended
        check r.code == RunCodeReadStagnation
        check p.schemas[4].kind == JNull
      else:
        check r.status == rsCompleted
        check p.schemas[4].kind == JArray

  test "authority stop is distinct but an authorization refusal never executes":
    for components in [{ecBudgetHints},{ecBudgetHints,ecAuthorityStop}]:
      var cfg = silentConfig()
      cfg.effortComponents = components
      cfg.maxSteps = 4
      let p = ScriptedProvider(replies: @[effortReadCall("a","A"),assistantMsg("Access refused")],
          options:defaultGenerationOptions())
      let a = newAgent("effort-granular-authority",p,config=cfg)
      var executed: ref int
      new(executed)
      a.tools.register(Tool(name:"effortRead",description:"A restricted read",
        schema: %*{"type":"object","properties":{"key":{"type":"string"}},"required":["key"]},
        permissions:defaultSafePermissions(),
        authorizeArgs:proc(args:JsonNode):string = "Refused by fixture authority",
        action:proc(args:JsonNode):Future[string] {.async.} =
          inc executed[]
          return "Should not execute"))
      let r = waitFor a.runResult("Read if authorized")
      check executed[] == 0
      if ecAuthorityStop in components:
        check r.status == rsSuspended
        check r.code == "cognitive_authority_denied"
        check p.callIndex == 1
      else:
        check r.status == rsCompleted
        check p.callIndex == 2
