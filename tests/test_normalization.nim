import std/[json, unittest, options, strutils, os, tempfiles, asyncdispatch, times]
import nimagent
import nimagent/context/presentation
import nimagent/normalization/[normalizer, regex]
import nimagent/tools/work_tools
import nimagent/adaptation/presets
import nimagent/providers/[anthropic, ollama, openai_compatible, gemini]
import nimagent/adaptation/editing
import nimagent/workspace/fingerprint
import nimagent/utils/provider_send_registry

type Script = ref object of LLMProvider
  turns: seq[Message]
  seen: seq[seq[Message]]
  schemas: seq[JsonNode]
  requestedSchemas: seq[JsonNode]
  retryCaps: seq[int]
  countPhysicalPosts: bool
  native: bool
  flags: seq[bool]

method nativeSchemaIssue(p: Script, schema: JsonNode, streaming = false): string =
  if p.native: "" else: "native_schema_undeclared"

method generate(p: Script, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  p.flags.add(forceJson)
  p.schemas.add(toolsSchema)
  p.seen.add(messages)
  doAssert p.seen.len <= p.turns.len
  return p.turns[p.seen.high]

method generate(p: Script, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  p.requestedSchemas.add(requestOptions.responseSchema)
  p.retryCaps.add(requestOptions.maxRetries)
  if p.countPhysicalPosts:
    requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("structured-fixture"))
  return await p.generate(messages, toolsSchema, forceJson)

method generateStream(p: Script, messages: seq[Message], onChunk: StreamCallback,
    toolsSchema: JsonNode, forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  let reply = await p.generate(messages, toolsSchema, forceJson, requestOptions)
  if onChunk != nil: await onChunk(reply.content)
  return reply

static:
  # The public view cannot mutate the active inference schema or callbacks.
  doAssert not compiles((block:
    let agent = newAgent(offline = true)
    agent.presentation.presented.add("hidden")))
  doAssert not compiles((block:
    let agent = newAgent(offline = true)
    agent.presentation.allows = proc(owner,name:string):bool = true))

let shape = %*{"type":"object","required":["x"],"additionalProperties":false,"properties":{"x":{"type":"string"}}}
proc request(raw: string, name = "lookup", id = "a"): ToolCall =
  ToolCall(id:id,name:name,arguments:raw)

suite "Bounded structural normalization":
  test "literal envelopes, schema, exact capture, ordering, size and idempotence":
    expect ValueError: discard envelopeRule("unwrap","1","{","}")
    var rules = defaultNormalization()
    rules.putRule(regexEnvelopeRule("host.tag","1","<json>","</json>","lookup"),0)
    let obj = """{"x":"café"}"""
    let fixed = rules.normalizeCall(request("<json>" & obj & "</json>"),shape)
    let escaped = """{"x":"\u00e9"}"""
    check rules.normalizeCall(request("<json>" & escaped & "</json>"),shape).arguments == escaped
    check fixed.arguments == obj
    check fixed.refusal == ""
    check fixed.receipts.len == 1
    check "café" notin $fixed.receipts
    check rules.normalizeCall(request(fixed.arguments),shape).receipts[0]["status"].getStr == "unchanged"
    for raw in ["", "[]", """{"x":1}""", """{"x":"a","x":"b"}""",
                """<json>{"x":"a"}</json> trailing""", """{"x":"""]:
      check rules.normalizeCall(request(raw),shape).refusal.len > 0
    check rules.normalizeCall(request("<json>" & obj & "</json>","other"),shape).refusal.len > 0
    rules.putRule(envelopeRule("host.tag","2","<json>","</json>", capture=proc(input:string):string = "{}"))
    check rules.normalizeCall(request("<json>" & obj & "</json>"),shape).refusal == "invalid_envelope"
    rules.removeRule("host.tag")
    check rules.normalizeCall(request("<json>" & obj & "</json>"),shape).refusal.len > 0
    rules.maxBytes = 4
    check rules.normalizeCall(request(obj),shape).refusal == "normalization_size_limit"

  test "final object normalization is opt-in, exact and bounded":
    let raw = """{"x":"café"}"""
    for wrapped in [raw, "  " & raw & "\n", "```json\n" & raw & "\n```",
                    "```JSON\r\n" & raw & "\r\n```", "```\n" & raw & "\n```"]:
      let fixed = normalizeFinalObject(wrapped, shape)
      check fixed.text == raw and fixed.refusal == ""
      check fixed.receipts.len > 0
      check "café" notin $fixed.receipts
    for invalid in ["extra " & raw, raw & raw, """{"x":1}""",
                    """{"x":"a","x":"b"}""", """{"x":"a","y":2}"""]:
      let fixed = normalizeFinalObject(invalid, shape)
      check fixed.refusal.len > 0 and fixed.text == invalid
    var limited = defaultFinalNormalization()
    limited.maxBytes = 4
    check normalizeFinalObject(raw, shape, limited).refusal == "normalization_size_limit"
    let metadata = projectDiagnosticAttributes(%*{"diagnosticCode":"missing_argument"})
    check metadata["diagnosticCode"].getStr == "missing_argument"
    check projectDiagnosticAttributes(%*{"diagnosticCode":"private payload"})["diagnosticCode"].getStr == "other"

  test "ordinary run module levels, raw history and full versus metadata journal":
    let raw = """{"x":"PRIVATE-FINAL"}"""
    let framed = " \n```json\n" & raw & "\n```\n "
    for level in NormalizationLevel:
      let p = Script(turns: @[assistantMsg(framed)])
      let a = newAgent(p)
      a.config.responseSchema = shape
      a.config.normalizationLevel = level
      let r = a.runSync("External task")
      check r.status == rsCompleted
      check r.text == framed
      check r.finalObject.level == $level
      check r.finalObject.receipts.len > 0
      check "PRIVATE-FINAL" notin $r.finalObject.receipts
      if level == nlEnvelope:
        check r.finalObject.status == fosNormalized
        check r.presentedText == raw
        check runResultToLegacyString(r) == raw
      else:
        check r.finalObjectRefused
        check r.finalObject.text == ""
        check "Error:" in runResultToLegacyString(r)
      check a.session.entries[^1].message.content == framed
      var terminals = 0
      for ev in a.journal.events:
        if ev.kind == jekRunCompleted:
          inc terminals
          let full = eventToDiagnosticJson(ev, demFull)
          let meta = eventToDiagnosticJson(ev, demMetadata)
          check full["attributes"]["finalObjectBefore"].getStr == framed
          if level == nlEnvelope:
            check full["attributes"]["finalObjectAfter"].getStr == raw
          else:
            check full["attributes"]["finalObjectAfter"].kind == JNull
          check meta["attributes"]["finalObjectStatus"].getStr == $r.finalObject.status
          check "PRIVATE-FINAL" notin $meta
      check terminals == 1
      check p.seen.len == 1
    let spaced = " \t" & raw & "\n"
    check normalizeFinalObject(spaced,shape,defaultFinalNormalization(nlValidate)).text == spaced
    check normalizeFinalObject(spaced,shape,defaultFinalNormalization(nlWhitespace)).text == raw
    let a = newAgent(Script(turns: @[assistantMsg(framed)]))
    let r = a.runSync("External task")
    check r.finalObject.status == fosNotRequested
    check r.presentedText == framed

  test "schema transport uses explicit adapter capabilities, including nested strict objects":
    let openai = newOpenAIProvider(apiKey="fixture")
    check openai.nativeSchemaIssue(shape) == ""
    check openai.nativeSchemaIssue(%*{"type":"integer"}) == "strict_object_root_required"
    let deep = %*{"type":"object","properties":{"a":{"type":"array","items":{
      "type":["object","null"],"properties":{"optional":{"type":"string"}},
      "additionalProperties":false,"required":[]}}},"required":["a"],"additionalProperties":false}
    check openai.nativeSchemaIssue(deep) == "strict_all_properties_required"
    let local = newOllamaProvider()
    check local.nativeSchemaIssue(deep) == ""
    check local.nativeSchemaIssue(deep, true) == "strict_all_properties_required"
    check local.nativeSchemaIssue(shape, true) == ""
    check newGeminiProvider(apiKey="fixture").nativeSchemaIssue(shape).len > 0
    check newGeminiProvider(apiKey="fixture").nativeSchemaIssue(%*{"type":"string"}) == ""
    check newAnthropicProvider(apiKey="fixture").nativeSchemaIssue(shape).len > 0

  test "schema transport refuses unsupported native before planning, never probing":
    let p = Script()
    let a = newAgent(p, executionMode=emPlanAndExecute)
    expect ValueError:
      discard waitFor a.runStructuredRaw("task", shape, schemaPolicy=spRequireNative)
    a.config.responseSchema = shape
    p.options.schemaPolicy = spRequireNative
    let r = a.runSync("task")
    check r.status == rsBlocked and r.code == "native_schema_unavailable"
    check p.seen.len == 0
    expect ValueError:
      discard waitFor a.runStructuredRaw("task", %*{"type":"string","pattern":"x"},
        schemaPolicy=spPreferNative)
    check p.seen.len == 0

  test "schema transport falls back only on execution and retains strict local validation":
    type Answer = object
      x: string
    let p = Script(turns: @[assistantMsg("Plan"), assistantMsg("""{"x":"ok"}""")])
    let a = newAgent(p, executionMode=emPlanAndExecute)
    let answer = waitFor a.runStructured(Answer, "task", schemaPolicy=spPreferNative)
    check answer.x == "ok"
    require p.seen.len == 2
    check p.requestedSchemas == @[JsonNode(nil), JsonNode(nil)]
    check p.flags == @[false, false]
    check "matching this schema" notin p.seen[0][^1].content
    check p.seen[1][^1].content.count("matching this schema") == 1
    check p.options.schemaPolicy == spAdapterDefault
    var traced = false
    for ev in a.journal.events:
      if ev.kind == jekPolicyDecision and ev.attributes{"policy"}.getStr == "nimagent/schema_transport/1":
        traced = ev.attributes{"selected"}.getStr == "prompt" and
          ev.attributes{"reason"}.getStr == "native_schema_undeclared"
    check traced
    let bad = Script(turns: @[assistantMsg("""{"x":42}""")])
    let direct = newAgent(bad, executionMode=emDirect)
    expect ValueError:
      discard waitFor runStructured[Answer](direct, "task", schemaPolicy=spPromptOnly)
    check bad.seen.len == 1 and not bad.flags[0]

  test "schema transport preserves streamed fragments and never requests JSON mode on fallback":
    for mode in [emDirect, emReAct, emPlanAndExecute]:
      let reply = assistantMsg("""{"x":"ok"}""")
      let p = Script(turns: (if mode == emPlanAndExecute: @[assistantMsg("plan"),reply] else: @[reply]))
      let a = newAgent(p, executionMode=mode)
      var received = ""
      proc capture(chunk: string): Future[void] {.async.} =
        received.add(chunk)
      let raw = waitFor a.runStructuredRaw("task", shape, onChunk=capture, schemaPolicy=spPreferNative)
      check raw == reply.content and received == raw
      check p.requestedSchemas[^1] == nil and not p.flags[^1]
      check p.seen.len == p.turns.len

  test "schema transport keeps native requests and prompt retries isolated":
    let p = Script(native: true, turns: @[assistantMsg("""{"x":"one"}"""),
      assistantMsg("""{"x":42}"""), assistantMsg("""{"x":"two"}""")])
    let a = newAgent(p)
    discard waitFor a.runStructuredRaw("first", shape, schemaPolicy=spPreferNative)
    check p.flags == @[true] and p.requestedSchemas == @[shape]
    check "matching this schema" notin p.seen[0][^1].content
    a.config.structuredResponseRetries = 1
    a.config.responseSchema = shape
    p.options.schemaPolicy = spPromptOnly
    let r = a.runSync("second")
    check r.presentedText == """{"x":"two"}"""
    check p.flags == @[true,false,false]
    check p.requestedSchemas == @[shape,JsonNode(nil),JsonNode(nil)]
    check p.schemas[^1] == nil and p.retryCaps[^1] == 0
    check a.config.responseSchema == shape
    check p.options.responseSchema == nil

  test "schema preflight blocks before planning, sending or retrying and releases the session":
    for mode in [emDirect, emReAct, emPlanAndExecute, emStructured, emStream]:
      let p = Script(turns: @[assistantMsg("""{"x":"ok"}""")])
      let a = newAgent(p, executionMode = mode)
      a.config.structuredResponseRetries = 2
      a.config.responseSchema = %*{"type":"array","items":{"type":"object",
        "properties":{"x":{"type":"string","pattern":"private-expression"}}}}
      let r = a.runSync("External task")
      check r.status == rsBlocked
      check r.code == "unsupported_final_schema"
      check r.finalObject.status == fosRefused
      check "items" in r.message and "pattern" in r.message
      check "private-expression" notin r.message
      check p.seen.len == 0 and p.requestedSchemas.len == 0
      a.config.responseSchema = shape
      let recovered = waitFor a.runDirectResult("Valid task")
      check recovered.status == rsCompleted
      check p.seen.len == 1

  test "schema preflight uses the effective request and preserves provider defaults":
    let p = Script(turns: @[assistantMsg("""{"x":"ok"}""")])
    let a = newAgent(p, executionMode = emDirect)
    a.config.normalize = false
    p.options.responseSchema = %*{"type":"object", "required":[1]}
    check (waitFor a.runDirectResult("bad default")).code == "unsupported_final_schema"
    a.config.responseSchema = shape
    var opts = defaultGenerationOptions()
    opts.responseSchema = %*{"type":"object", "properties":{"x":{}}}
    check (waitFor a.runReActLoopResult("bad override", @[], false, nil, requestOptions = opts,
      hasRequestOptions = true)).code == "unsupported_final_schema"
    check (waitFor a.runPlanAndExecuteResult("bad plan", requestOptions = opts,
      hasRequestOptions = true)).code == "unsupported_final_schema"
    check p.seen.len == 0
    check a.runSync("config overrides default").status == rsCompleted
    check p.requestedSchemas == @[shape]
    check p.options.responseSchema{"required"}[0].getInt == 1

  test "schema preflight rejects malformed raw contracts without any provider call":
    let p = Script(turns: @[assistantMsg("""{"x":"ok"}""")])
    let a = newAgent(p, executionMode = emPlanAndExecute)
    for bad in [newJNull(), %*{}, %*{"type":[]}, %*{"type":["string","string"]},
        %*{"type":"object","properties":{"a":{"$ref":"#/missing"}}},
        %*{"type":"object","required":["a","a"]},
        %*{"type":"object","required":["a"],"additionalProperties":false},
        %*{"type":"array","items":{"type":"number","enum":[1,1]}},
        %*{"type":"string","enum":[]}, %*{"type":"integer","items":{}},
        %*{"type":"object","additionalProperties":{"type":"string"}}]:
      expect ValueError: discard waitFor a.runStructuredRaw("bad", bad)
    expect ValueError: discard waitFor a.runStructuredRaw("nil", nil)
    var deep = %*{"type":"string"}
    for i in 0..48: deep = %*{"type":"array","items":deep}
    expect ValueError: discard waitFor a.runStructuredRaw("too deep", deep)
    check p.seen.len == 0 and p.requestedSchemas.len == 0

  test "final schema refuses unsupported constraints and final refusals are not accepted":
    for schema in [%*{"type":"object","properties":{"x":{"type":"string","pattern":"^a"}}},
                   %*{"type":"object","properties":{"x":{}}}]:
      let a = newAgent(Script(turns: @[assistantMsg("""{"x":"a"}""")]))
      a.config.responseSchema = schema
      check a.runSync("External task").finalObject.code == "unsupported_final_schema"
    for invalid in ["""{"x":1}""", """{"x":"a","x":"b"}""", """{"x":"a","y":2}""",
                    """{"x":"ok"} trailing"""]:
      let a = newAgent(Script(turns: @[assistantMsg(invalid)]))
      a.config.responseSchema = shape
      let r = a.runSync("External task")
      check r.status == rsCompleted and r.finalObjectRefused
      check r.text == invalid
      check r.finalObject.text.len == 0
    let a = newAgent(Script(turns: @[assistantMsg("""{"x":"ok"}""")]))
    a.config.responseSchema = shape
    a.config.normalizationMaxBytes = 4
    check a.runSync("External task").finalObject.code == "normalization_size_limit"

  test "explicit structured retry requests an answer only, with full rejected evidence":
    let invalid = """{"x":1}"""
    let valid = """{"x":"ok"}"""
    for mode in [emReAct, emPlanAndExecute]:
      let responses = if mode == emPlanAndExecute:
        @[assistantMsg("plan"), assistantMsg(invalid), assistantMsg(valid)]
        else: @[assistantMsg(invalid), assistantMsg(valid)]
      let p = Script(turns:responses)
      let a = newAgent(p, executionMode=mode)
      a.config.responseSchema = shape
      a.config.structuredResponseRetries = 1
      a.tools.register(Tool(name:"lookup",description:"Read a value",schema:shape,permissions:{tpReadOnly,tpNoNetwork},
        action:proc(args:JsonNode):Future[string] {.async.} = return "unused"))
      let r = a.runSync("External task")
      check r.status == rsCompleted and not r.finalObjectRefused
      check r.presentedText == valid
      check p.seen.len == responses.len
      check p.schemas[^1] == nil
      check p.requestedSchemas[^1] == shape
      check p.retryCaps[^1] == 0
      check p.seen[^1][^1].role == Role.User
      check "SDK validation feedback" in p.seen[^1][^1].content
      var retries, terminals = 0
      for ev in a.journal.events:
        if ev.kind == jekPolicyDecision and ev.attributes{"policy"}.getStr == "nimagent/structured_retry/1":
          inc retries
          let full = eventToDiagnosticJson(ev,demFull)
          let meta = eventToDiagnosticJson(ev,demMetadata)
          check full["attributes"]["finalObjectBefore"].getStr == invalid
          check full["attributes"]["finalObjectAfter"].kind == JNull
          check not meta["attributes"].hasKey("finalObjectBefore")
          check meta["attributes"]["diagnosticCode"].getStr == "invalid_arguments"
        if ev.kind == jekRunCompleted: inc terminals
      check retries == 1 and terminals == 1

  test "structured retry honors explicit limits, opt-out and refusal boundaries":
    let invalid = """{"x":1}"""
    for configCase in ["default","disabled","steps","sends","posts","direct","size","schema","partial"]:
      var cfg = defaultConfig()
      cfg.responseSchema = shape
      if configCase != "default": cfg.structuredResponseRetries = 1
      var reply = assistantMsg(invalid)
      case configCase
      of "disabled": cfg.normalize = false
      of "steps": cfg.maxSteps = 1
      of "sends": cfg.maxProviderSends = 1
      of "posts": cfg.maxProviderPosts = 1
      of "size": cfg.normalizationMaxBytes = 4
      of "schema": cfg.responseSchema = %*{"type":"object","properties":{"x":{"type":"string","pattern":"^a"}}}
      of "partial": reply.finishReason = "length"
      else: discard
      let p = Script(turns: @[reply],countPhysicalPosts: configCase == "posts")
      let a = newAgent(p,config=cfg,executionMode=(if configCase == "direct": emDirect else: emReAct))
      let r = a.runSync("External task")
      if configCase == "schema":
        check p.seen.len == 0 and r.status == rsBlocked
        check r.code == "unsupported_final_schema"
        continue
      check p.seen.len == 1
      if configCase == "partial": check r.status == rsPartial
      else: check r.finalObjectRefused
    let p = Script(turns: @[assistantMsg(invalid),assistantMsg(invalid)])
    let a = newAgent(p,config=buildConfig(structuredResponseRetries=1))
    a.config.responseSchema = shape
    let r = a.runSync("External task")
    check r.finalObjectRefused and p.seen.len == 2
    var bad = defaultConfig()
    bad.structuredResponseRetries = 3
    expect ValueError: discard newAgent(offline=true,config=bad)

  test "typed structured retry and deterministically repairable replies":
    type Answer = object
      x: string
    let invalid = "not json"
    let valid = """{"x":"ok"}"""
    let p = Script(turns: @[assistantMsg(invalid),assistantMsg(valid),
      assistantMsg("```json\n" & valid & "\n```")])
    let a = newAgent(p)
    a.config.structuredResponseRetries = 1
    check (waitFor a.runStructured(Answer,"External task")).x == "ok"
    check p.seen.len == 2
    check (waitFor a.runStructured(Answer,"External task")).x == "ok"
    check p.seen.len == 3

  test "structured retry never promotes a budget report":
    let p = Script(turns: @[
      Message(role:Role.Assistant,toolCalls: @[request("""{"x":"ok"}""")]),
      assistantMsg("invalid report")])
    var cfg = defaultConfig()
    cfg.responseSchema = shape
    cfg.structuredResponseRetries = 2
    cfg.budgetAwareEffort = true
    cfg.maxSteps = 2
    let a = newAgent(p,config=cfg)
    a.tools.register(Tool(name:"lookup",description:"Read a value",schema:shape,
      permissions:{tpReadOnly,tpNoNetwork},action:proc(args:JsonNode):Future[string] {.async.} =
        return "observed"))
    let r = a.runSync("External task")
    check r.status == rsSuspended and r.code == RunCodeMaxSteps
    check p.seen.len == 2 and r.finalObject.status == fosNotRequested

  test "structured retry cannot execute a tool returned during answer-only recovery":
    let p = Script(turns: @[assistantMsg("""{"x":1}"""),
      Message(role:Role.Assistant,toolCalls: @[request("""{"x":"ok"}""")])])
    let a = newAgent(p)
    a.config.responseSchema = shape
    a.config.structuredResponseRetries = 1
    var effects = 0
    a.tools.register(Tool(name:"lookup",description:"Read a value",schema:shape,permissions:{tpReadOnly,tpNoNetwork},
      action:proc(args:JsonNode):Future[string] {.async.} =
        inc effects
        return "effect"))
    let r = a.runSync("External task")
    check p.seen.len == 2 and effects == 0
    check p.schemas[^1] == nil
    check r.status == rsSuspended and r.code == RunCodeFinalizationToolCall

  test "final contracts do not promote partial runs or change work organization":
    let raw = """{"x":"ok"}"""
    var truncated = assistantMsg(raw)
    truncated.finishReason = "length"
    let a = newAgent(Script(turns: @[truncated]))
    a.config.responseSchema = shape
    let partial = a.runSync("External task")
    check partial.status == rsPartial and partial.finalObject.status == fosNotRequested
    for mode in [emDirect, emPlanAndExecute, emReAct]:
      let fenced = "```json\n" & raw & "\n```"
      let turns = if mode == emPlanAndExecute: @[assistantMsg("plan"),assistantMsg(fenced)]
                  else: @[assistantMsg(fenced)]
      let p = Script(turns: turns)
      let b = newAgent(p, executionMode=mode)
      b.config.responseSchema = shape
      let r = b.runSync("External task")
      check r.status == rsCompleted and r.finalObject.status == fosNormalized
      check r.presentedText == raw
      check r.text == fenced
      check p.seen.len == turns.len
      var terminals = 0
      for ev in b.journal.events:
        if ev.kind == jekRunCompleted: inc terminals
      check terminals == 1

  test "direct config, reusable config, typed and raw boundaries use the same policy":
    type Answer = object
      x: string
    let raw = """{"x":"ok"}"""
    let framed = "```json\n" & raw & "\n```"
    let p = Script(turns: @[assistantMsg(framed),assistantMsg(framed),assistantMsg(framed),
                            assistantMsg(framed),assistantMsg(framed),assistantMsg("```json\n42\n```")])
    let a = newAgent(p)
    check a.config.normalize and a.config.normalizationLevel == nlEnvelope
    # The typed entry point already knows the schema; no declaration in the harness.
    check (waitFor a.runStructured(Answer,"External task")).x == "ok"
    a.config.normalize = false
    expect ValueError: discard waitFor a.runStructured(Answer,"External task")
    a.config.normalize = true
    a.config.normalizationLevel = nlWhitespace
    expect ValueError: discard waitFor a.runStructured(Answer,"External task")
    a.config.normalizationLevel = nlEnvelope
    check (waitFor a.runStructured(Answer,"External task")).x == "ok"
    # Raw API retains the exact model reply, but its full event records the corrected value.
    check (waitFor a.runStructuredRaw("External task",shape)) == framed
    check a.journal.events[^1].attributes["finalObjectAfter"].getStr == raw
    check (waitFor a.runStructured(int,"External task")) == 42
    check p.seen.len == 6
    var cfg = buildConfig(workspaceTools=false,normalize=false)
    let b = newAgent(Script(turns: @[assistantMsg(framed)]), config=cfg, forceJson=true)
    check b.runSync("External task").finalObjectRefused
    cfg.normalize = true
    let c = newAgent(Script(turns: @[assistantMsg(framed)]),config=cfg,forceJson=true)
    check c.runSync("External task").presentedText == raw
    check not b.config.normalize

  test "default tool normalization, lower levels and direct opt-out":
    let raw = """{"x":"ok"}"""
    let framed = "```json\n" & raw & "\n```"
    for policy in [(true,nlEnvelope),(true,nlWhitespace),(true,nlValidate),(false,nlEnvelope)]:
      let p = Script(turns: @[assistantMsg("",@[request(framed)]),assistantMsg("done")])
      let a = newAgent(p)
      a.config.normalize = policy[0]
      a.config.normalizationLevel = policy[1]
      var count = 0
      a.tools.register Tool(name:"lookup",schema:shape,permissions:defaultSafePermissions(),
        action:proc(args:JsonNode):Future[string] {.async.} = inc count; return args["x"].getStr)
      discard a.runSync("External task")
      check count == (if policy == (true,nlEnvelope): 1 else: 0)
      if count == 1:
        for entry in a.session.entries:
          if entry.message.toolCalls.len > 0:
            check entry.originalToolArguments[0].arguments == framed
            check entry.message.toolCalls[0].arguments == raw

  test "schema-derived correction hints contain no unknown keys, values or enum members":
    let schema = %*{"type":"object","required":["fragmentId"],"additionalProperties":false,
      "properties":{"fragmentId":{"type":"string"},"startLine":{"type":"integer","minimum":1},
        "maxLines":{"type":"integer","maximum":120},"choice":{"type":"string","enum":["PRIVATE_ENUM"]}}}
    let raw = """{"startLine":"PRIVATE_VALUE","maxLines":999,"choice":"PRIVATE_BAD","PRIVATE_KEY":42}"""
    let rules = defaultNormalization()
    for input in [raw,"```json\n" & raw & "\n```"]:
      let refused = rules.normalizeCall(request(input),schema)
      check refused.refusal == "invalid_arguments"
      check refused.arguments == input
      check "fragmentId" in refused.repairHint
      check "startLine" in refused.repairHint and "expected integer, got string" in refused.repairHint
      check "maxLines" in refused.repairHint and "numeric bounds" in refused.repairHint
      check "enumerated choice" in refused.repairHint
      check "Unexpected field" in refused.repairHint
      check "PRIVATE_" notin refused.repairHint
      check "999" notin refused.repairHint
      for kind in ["required","type","range","enum","additional"]:
        check kind in refused.contractCategories
    let invalid = rules.normalizeCall(request("""{"startLine":1,"startLine":2}"""),schema)
    check invalid.refusal == "duplicate_argument"
    check "only once" in invalid.repairHint
    let meta = projectDiagnosticAttributes(%*{"contractCategories":["type","PRIVATE_SENTINEL","type",42],
      "repairHint":"PRIVATE_SENTINEL"})
    check meta["contractCategories"] == %*["type"]
    check "PRIVATE_SENTINEL" notin $meta

  test "declared decimal representations are exact, all-or-nothing and never repair identities":
    let schema = %*{"type":"object","required":["fragmentId"],"additionalProperties":false,
      "properties":{"fragmentId":{"type":"string"},"revision":{"type":"string"},
        "startLine":{"type":"integer","minimum":1},"maxLines":{"type":"integer","minimum":1,"maximum":120}}}
    let fields = @["startLine","maxLines"]
    let raw = """{"fragmentId":"0123","revision":"000","startLine":"2","maxLines":"1"}"""
    let rules = defaultNormalization()
    check rules.normalizeCall(request(raw),schema).refusal == "invalid_arguments"
    for input in [raw,"```json\n" & raw & "\n```"]:
      let fixed = rules.normalizeCall(request(input),schema,integerStringFields=fields)
      check fixed.refusal == ""
      check parseJson(fixed.arguments) == %*{"fragmentId":"0123","revision":"000","startLine":2,"maxLines":1}
      check fixed.receipts[^1]["rule"].getStr == "arguments.canonical_integer"
      check fixed.receipts[^1]["status"].getStr == "validated"
      check rules.normalizeCall(request(fixed.arguments),schema,integerStringFields=fields).arguments == fixed.arguments
    for invalid in [raw.replace("\"2\"","\"02\""), raw.replace("\"2\"","\"+2\""),
                    raw.replace("\"2\"","\" 2\""), raw.replace("\"2\"","\"2.0\""),
                    raw.replace("\"2\"","\"0\""), raw.replace("\"2\"","\"999999999999999999999\""),
                    raw.replace("\"2\"","\"9223372036854775808\""),
                    raw.replace("\"1\"","\"121\""), raw.replace("\"0123\"","123"),
                    raw.replace("\"000\"","0"), raw[0..^2] & ",\"other\":1}"]:
      let rejected = rules.normalizeCall(request(invalid),schema,integerStringFields=fields)
      check rejected.refusal.len > 0 and rejected.arguments == invalid
    check rules.normalizeCall(request(raw),schema,integerStringFields = @["fragmentId"]).refusal.len > 0
    expect ValueError:
      newToolRegistry().register(Tool(name:"effect",schema:schema,integerStringFields:fields,
        permissions:{tpWriteOnly}))
    expect ValueError:
      newToolRegistry().register(Tool(name:"identity",schema:schema,integerStringFields: @["fragmentId"],
        permissions:{tpReadOnly}))

  test "real pagination preserves exact line, limits, private before/after and scopes":
    let raw = """{"fragmentId":"fixture","startLine":"2","maxLines":"1"}"""
    for policy in [(true,nlEnvelope),(true,nlWhitespace),(true,nlValidate),(false,nlEnvelope)]:
      let p = Script(turns: @[assistantMsg("",@[request(raw,ContextPaginationToolName)]),assistantMsg("done")])
      let a = newAgent(p,config=buildConfig(workspaceTools=false,interfaceEnabled=false))
      a.config.normalize = policy[0]
      a.config.normalizationLevel = policy[1]
      let store = newAutonomousContextStore()
      discard store.putContextSource("fixture.txt","first\nTARGET\nthird",fragmentId="fixture")
      a.tools.registerContextPaginationTool(store,proc():seq[string] = @["context"])
      check a.runSync("External task").status == rsCompleted
      var toolOutput = ""
      for entry in a.session.entries:
        if entry.message.role == Role.Tool: toolOutput = entry.message.content
        if entry.message.toolCalls.len > 0 and policy == (true,nlEnvelope):
          check entry.originalToolArguments[0].arguments == raw
          check parseJson(entry.message.toolCalls[0].arguments)["startLine"].getInt == 2
      if policy == (true,nlEnvelope):
        check "TARGET" in toolOutput
        check "first" notin toolOutput and "third" notin toolOutput
        var receipt = false
        for e in a.journal.events:
          if e.attributes{"rule"}.getStr == "arguments.canonical_integer":
            receipt = true
            let meta = eventToDiagnosticJson(e,demMetadata)
            check meta["attributes"]["rule"].getStr == "arguments.canonical_integer"
            check "inputSha256" notin $meta and "outputSha256" notin $meta
        check receipt
      else:
        check "expected integer" in toolOutput
        check "TARGET" notin toolOutput
    for args in [raw, """{"fragmentId":"fixture","startLine":2.0,"maxLines":1.0}"""]:
      let p = Script(turns: @[assistantMsg("",@[request(args,ContextPaginationToolName)]),assistantMsg("done")])
      let a = newAgent(p,config=buildConfig(workspaceTools=false,interfaceEnabled=false))
      let store = newAutonomousContextStore()
      discard store.putContextSource("fixture.txt","first\nTARGET\nthird",fragmentId="fixture")
      a.tools.registerContextPaginationTool(store,proc():seq[string] = @["context"])
      check a.runSync("External task").status == rsCompleted
      for entry in a.session.entries:
        if entry.message.role == Role.Tool:
          check "TARGET" in entry.message.content and "first" notin entry.message.content
    let p = Script(turns: @[assistantMsg("",@[request(raw,ContextPaginationToolName)]),assistantMsg("done")])
    let a = newAgent(p,config=buildConfig(workspaceTools=false,interfaceEnabled=false))
    let store = newAutonomousContextStore()
    discard store.putContextSource("fixture.txt","first\nPRIVATE_CONTENT\nthird",fragmentId="fixture",scope="private")
    a.tools.registerContextPaginationTool(store,proc():seq[string] = @["context"])
    discard a.runSync("Attempt restricted read")
    for entry in a.session.entries:
      if entry.message.role == Role.Tool:
        check "PRIVATE_CONTENT" notin entry.message.content
        check $frsForbiddenScope in entry.message.content

  test "a start beyond the actual fragment never yields a clamped last line":
    let raw = """{"fragmentId":"fixture","startLine":"99","maxLines":"1"}"""
    let p = Script(turns: @[assistantMsg("",@[request(raw,ContextPaginationToolName)]),assistantMsg("done")])
    let a = newAgent(p,config=buildConfig(workspaceTools=false,interfaceEnabled=false))
    let store = newAutonomousContextStore()
    discard store.putContextSource("fixture.txt","first\nLAST_LINE",fragmentId="fixture")
    a.tools.registerContextPaginationTool(store,proc():seq[string] = @["context"])
    discard a.runSync("Read line 99")
    for entry in a.session.entries:
      if entry.message.role == Role.Tool:
        check "invalid_line_range" in entry.message.content
        check "LAST_LINE" notin entry.message.content

  test "corrected arguments still pass through the original authorizer":
    let schema = %*{"type":"object","required":["n"],"properties":{"n":{"type":"integer"}}}
    let p = Script(turns: @[assistantMsg("",@[request("""{"n":"2"}""")]),assistantMsg("done")])
    let a = newAgent(p,config=buildConfig(workspaceTools=false,interfaceEnabled=false))
    var authorizations, effects = 0
    a.tools.register(Tool(name:"lookup",schema:schema,integerStringFields: @["n"],
      permissions:{tpReadOnly,tpNoNetwork},authorizeArgs:proc(args:JsonNode):string =
        inc authorizations
        check args["n"].kind == JInt and args["n"].getInt == 2
        return "host refused",
      action:proc(args:JsonNode):Future[string] {.async.} =
        inc effects
        return "unexpected"))
    discard a.runSync("External task")
    check authorizations == 1 and effects == 0
    var denied = false
    for e in a.journal.events:
      if e.kind == jekToolDenied and e.attributes{"denialStage"}.getStr == "argument_authorizer":
        denied = true
    check denied

  test "procedural structured decisions share the configured recovery threshold":
    let procedure = newProcedure("normalization","external",@[])
    let plain = """{"decision":"complete"}"""
    let fenced = "```json\n" & plain & "\n```"
    let view = TaskStateView()
    for level in NormalizationLevel:
      let cfg = buildConfig(normalizationLevel=level)
      check decodeLlmDecisionPayload(procedure,view,assistantMsg(plain),"step","policy",
        cfg.normalizationSettings).kind == lddkValid
      let recovered = decodeLlmDecisionPayload(procedure,view,assistantMsg(fenced),"step","policy",
        cfg.normalizationSettings)
      check (recovered.kind == lddkValid) == (level == nlEnvelope)
      let native = assistantMsg("",@[request("```json\n{\"x\":\"ok\"}\n```")])
      let nativeRecovered = decodeLlmDecisionPayload(procedure,view,native,"step","policy",
        cfg.normalizationSettings)
      check (nativeRecovered.kind == lddkValid) == (level == nlEnvelope)
    let off = buildConfig(normalize=false)
    check decodeLlmDecisionPayload(procedure,view,assistantMsg(fenced),"step","policy",
      off.normalizationSettings).kind != lddkValid
    var truncated = assistantMsg(plain)
    truncated.finishReason = "length"
    check decodeLlmDecisionPayload(procedure,view,truncated,"step","policy").kind == lddkTruncatedOutput

  test "legacy regex envelope preserves multiline bytes and treats metacharacters literally":
    let opening = "<[.]*(>"
    let closing = "<)$+|>"
    let payload = "{\r\n  \"x\": \"café\"\r\n}"
    var rules = defaultNormalization()
    rules.putRule(regexEnvelopeRule("host.literal", "1", opening, closing))
    check rules.normalizeCall(request(opening & payload & closing), shape).arguments == payload
    for raw in ["extra" & opening & payload & closing, opening & payload & closing & "\n"]:
      check rules.normalizeCall(request(raw), shape).refusal.len > 0

  test "standard-library JSON extensions cannot enter the dispatch":
    let schema = %*{"type":"object"}
    let rules = defaultNormalization()
    for raw in ["""{ "x":1, }""", """{"x":[1, ]}""", """{ /*hint*/ "x":1 }""",
                """{"x":01}""", """{"x":1.}""", """{"x":-.1}""", """{"x":1e+}""",
                """{"x":"\x61"}""", """{"x":"\uDC00"}""", "{\"x\":\"a\nb\"}", "{}\0tail"]:
      check rules.normalizeCall(request(raw),schema).refusal == "invalid_json"
    for raw in ["""{"x":-0.5e+2}""", """{"x":"\uD83D\uDE00"}""", """{"x":",] /* literal */"}"""]:
      check rules.normalizeCall(request(raw),schema).arguments == raw
      check rules.normalizeCall(request(raw),schema).refusal == ""

  test "text and tool-result payloads have no execution semantics":
    let jsonText = """{"name":"lookup","arguments":{"x":"secret"}}"""
    let p = Script(turns: @[assistantMsg(jsonText)])
    let agent = newAgent(p)
    var calls = 0
    agent.tools.register Tool(name:"lookup",schema:shape,permissions:defaultSafePermissions(),
      action:proc(args:JsonNode):Future[string] {.async.} = inc calls; return jsonText)
    agent.enableNormalization()
    check agent.runSync("Say hello").text == jsonText
    check calls == 0
    check p.seen.len == 1
    for event in agent.journal.events: check event.kind != jekToolRequested

  test "selecting skills and omitting their fragments changes the next provider request":
    let p = Script(turns: @[assistantMsg("one"),assistantMsg("two")])
    let agent = newAgent(p)
    agent.skills = newSkillManager()
    agent.skills.skills = @[Skill(name:"glossary",content:"original glossary"),Skill(name:"other",content:"hidden glossary")]
    agent.exposeSkills(@["glossary"])
    agent.customizePrompt("skills","skill.glossary",PromptChange(replacement:some("custom glossary")))
    discard agent.runSync("first")
    check "custom glossary" in p.seen[0][0].content
    check "hidden glossary" notin p.seen[0][0].content
    agent.customizePrompt("skills","skill.glossary",PromptChange(omit:true))
    discard agent.runSync("second")
    check "custom glossary" notin p.seen[1][0].content
    check agent.skills.skills.len == 2

  test "explicit opt-out survives guided defaults and idle guards protect both bindings":
    let provider = Script(turns: @[assistantMsg("done")])
    let agent = newAgent(provider)
    agent.disableNormalization()
    let profile = profileOf(provider)
    let task = TaskProfile(domain:"chat")
    check choosePreset(profile,task).preset == bpConversation
    check agent.configurePreset(task,profile,some(bpGuided)).preset == bpGuided
    check agent.normalizeArguments == nil
    check tryAcquireSessionRun(agent.session,"held")
    expect ValueError: agent.enableNormalization()
    expect ValueError: agent.exposeTools(@[])
    releaseSessionRun(agent.session,"held")
    var tested = profile
    tested.facts.add(CapabilityFact(name:"toolCalling",value:"true",source:csTested,evidence:"fixture"))
    check choosePreset(tested,TaskProfile(requiredAction:"lookup")).preset == bpStructured

  test "multiple structured calls retain identity and order":
    let p = Script(turns: @[assistantMsg("",@[request("<x>" & """{"x":"a"}""" & "</x>"),
      request("""{"x":"b"}""",id="b")]),assistantMsg("done")])
    let agent = newAgent(p)
    var order: seq[string]
    agent.tools.register Tool(name:"lookup",schema:shape,permissions:defaultSafePermissions(),
      action:proc(args:JsonNode):Future[string] {.async.} =
        order.add(args["x"].getStr)
        return """{"name":"lookup","arguments":{"x":"third"}}""")
    var rules = defaultNormalization()
    rules.putRule(envelopeRule("tag","1","<x>","</x>"))
    agent.enableNormalization(rules)
    check agent.runSync("look up").text == "done"
    check order == @["a","b"]
    var ids: seq[string]
    for m in p.seen[1]:
      if m.role == Role.Tool: ids.add(m.toolCallId)
    check ids == @["a","b"]
    for entry in agent.session.entries:
      if entry.message.toolCalls.len == 2:
        check entry.originalToolArguments == @[OriginalToolArguments(callIndex:0,arguments:"<x>{\"x\":\"a\"}</x>")]
        check entry.message.toolCalls[0].arguments == """{"x":"a"}"""
        check entry.message.toolCalls[1].arguments == """{"x":"b"}"""

  test "persistent options require the original registry after restart":
    let root = createTempDir("b3-restore-","")
    defer: removeDir(root)
    let first = newFileStorageBackend(root,"session")
    let a = newAgent(Script(turns: @[assistantMsg("one")]),storage=first)
    a.enableNormalization()
    a.exposeTools(@[])
    discard a.runSync("first")
    first.close()
    let second = newFileStorageBackend(root,"session")
    defer: second.close()
    let p = Script(turns: @[assistantMsg("two")])
    let b = newAgent(p,storage=second)
    check b.runSync("blocked").code == "presentation_reattach_required"
    b.exposeTools(@[])
    check b.runSync("blocked").code == "normalization_reattach_required"
    check p.seen.len == 0
    b.enableNormalization()
    check b.runSync("allowed").text == "two"

  test "protocols preserve text and finished tool calls, truncated decisions have no effect":
    let args = %*{"x":"ok"}
    let msg = %*{"role":"assistant","content":"note","tool_calls":[{"id":"first","type":"function","function":{"name":"lookup","arguments":args}}]}
    let a = parseOpenAIChatResponse(%*{"choices":[{"message":msg,"finish_reason":"tool_calls"}]})
    let b = parseOllamaChatResponse(%*{"message":msg,"done":true,"done_reason":"stop"})
    let c = parseAnthropicResponse(%*{"content":[{"type":"text","text":"note"},{"type":"tool_use","id":"first","name":"lookup","input":args}],"stop_reason":"max_tokens"})
    check a.toolCalls == b.toolCalls
    check b.toolCalls == c.toolCalls
    msg["tool_calls"][0]["type"] = %"other"
    expect ValueError: discard parseOpenAIChatResponse(%*{"choices":[{"message":msg}]})
    expect ValueError: discard parseOllamaChatResponse(%*{"message":msg,"done":true})
    check c.finishReason == "max_tokens"
    check not c.usage.isReported
    let agent = newAgent(Script(turns: @[c]))
    agent.enableNormalization()
    check agent.runSync("lookup").code == "output_truncated"
    for event in agent.journal.events: check event.kind != jekToolRequested

  test "ordered multimodal and tool blocks survive a session round trip":
    let blocks = %*[{"type":"text","text":"before"},{"type":"tool_use","id":"one","name":"lookup","input":{"x":"a"}},
      {"type":"image","source":{"type":"base64","media_type":"image/png","data":"AA=="}},
      {"type":"text","text":"after"}]
    let incoming = parseAnthropicResponse(%*{"content":blocks,"stop_reason":"end_turn","usage":{"input_tokens":0,"output_tokens":0}})
    let restored = messageFromJson(messageToJson(incoming))
    check restored == incoming
    check restored.usage.isReported
    let outBody = buildAnthropicRequestBody("fixture",@[restored])
    check outBody["messages"][0]["content"] == blocks
    expect ValueError: discard parseOpenAIChatResponse(%*{"choices":[{"message":{"role":"tool","content":"{}"}}]})
    var content, stop:string
    var calls:seq[ToolCall]
    var usage:TokenUsage
    discard applyAnthropicSseEvent("""{"type":"message_delta","delta":{"stop_reason":"max_tokens"}}""",content,calls,usage,addr stop)
    check stop == "max_tokens"
  test "host presentation survives adaptation and rejects an unexposed known tool":
    let p = Script(turns: @[assistantMsg("",@[request("{}","hidden")]),assistantMsg("done")])
    let agent = newAgent(p)
    var calls = 0
    for name in ["lookup","hidden"]:
      agent.tools.register Tool(owner:"lookupModule",name:name,description:"original",schema:shape,
        permissions:defaultSafePermissions(),action:proc(args:JsonNode):Future[string] {.async.} =
          inc calls
          return "ok")
    agent.exposeTools(@["lookup"])
    agent.customizePrompt("lookupModule","tool.lookup",PromptChange(replacement:some("Host contract")))
    agent.customizePrompt("lookupModule","module.instruction",PromptChange(before:"PREFIX",after:"SUFFIX"))
    agent.customizePrompt("adaptation","adaptation.instruction",PromptChange(replacement:some("host-specific")))
    agent.configurePreset(TaskProfile(relevantTools: @["lookup"]),profileOf(p),some(bpGuided))
    discard agent.runSync("lookup")
    check p.schemas[0].len == 1
    check p.schemas[0][0]["function"]["description"].getStr == "Host contract"
    check agent.tools.hasTool("hidden")
    check "host-specific" in p.seen[0][0].content
    check "PREFIX\nSUFFIX" in p.seen[0][0].content
    check "displayed argument schema" notin p.seen[0][0].content
    check calls == 0
    for event in agent.journal.events:
      if event.kind == jekPolicyDecision: check "host-specific" notin $event.attributes

suite "Exact preimage and workspace publication through the normal runtime":
  test "normalized patches are checked against actual file bytes":
    let parent = createTempDir("b3-normalization-","")
    defer: removeDir(parent)
    const header = "diff --git a/f b/f\n--- a/f\n+++ b/f\n"
    proc sample(index:int, original, hunk, expected:string, enabled=true, stale=false, path="f") =
      let root = parent / $index
      createDir(root)
      writeFile(root / "f",original)
      writeFile(root / "guard","protected\n")
      for cmd in [@["init","-q"],@["add","f","guard"],@["-c","user.email=fixture@invalid","-c","user.name=fixture","commit","-qm","base"]]:
        doAssert runGit(root,cmd).exitCode == 0
      let args = %*{"path":path,"expectedRevision":(if stale:"stale" else:sha256Hex(original)),"patch":header & hunk}
      let provider = Script(turns: @[assistantMsg("",@[request($args,"workEdit")]),assistantMsg("reported")])
      let agent = newAgent(provider)
      let editor = agent.bindWorkTools(root, @["f"],esPatch,stateDir=parent / ("state" & $index))
      if index == 1:
        editor.forceEditStrategy(agent,esPatch)
        let task = TaskProfile(domain:"editing",requiredAction:"workEdit")
        check agent.configureEditing(editor,AdaptivePolicy(mode:pmFixed),task).technique == "patch"
        expect ValueError:
          agent.configureEditing(editor,AdaptivePolicy(overrideTechnique:"hashline"),task)
        check editor.activeStrategy == esPatch
      agent.config.normalize = enabled
      discard agent.runSync("Edit f")
      check readFile(root / "f") == expected
      check readFile(root / "guard") == "protected\n"
      var attempts = 0
      for event in agent.journal.events:
        if event.kind == jekToolCompleted and event.attributes.hasKey("normalizedPatch"):
          let saved = parseJson($event.attributes)["normalizedPatch"]
          check saved.hasKey("revision")
          if expected == original: check saved["revision"].kind == JNull
        if event.kind == jekToolRequested: inc attempts
      check attempts == 1
    sample(0,"old\n","@@ -1 +1 @@\n-old\n+new","old\n",false)
    sample(1,"old\n","@@ -1 +1 @@\n-old\n+new","new\n")
    sample(2,"old\nold\n","@@ -1 +1 @@\n-old\n+new","old\nold\n")
    sample(3,"old\n","@@ -1 +1 @@\n-old\n+new","old\n",stale=true)
    sample(4,"old\n","@@ -1,2 +1 @@\n-old\n+new","old\n")
    sample(5,"old\n","@@ -1 +1 @@\n-old\n+new","old\n",path="../guard")
    sample(6,"old\n","@@ -1 +1 @@\n-other\n+new\n","old\n")
    sample(7,"é\r\n","@@ -1 +1 @@\n-é\r\n+à\r","à\r\n")
    sample(8,"","@@ -0,0 +1 @@\n+one","one\n")
    sample(9,"old\n","@@ -1 +1 @@\n-old\n+new","old\n",path="guard")

suite "Composition fidelity":
  test "object transports reject ambiguous history before sending":
    for raw in ["""{"x":1,}""", """{"x": /* comment */ 1}""", """{"x":"a","x":"b"}"""]:
      let history = @[assistantMsg("", @[request(raw)])]
      expect ValueError: discard buildAnthropicRequestBody("fixture",history)
      expect ValueError: discard buildOllamaChatRequestBody("fixture",history)
      check buildOpenAIRequestBody("fixture",history)["messages"][0]["tool_calls"][0]["function"]["arguments"].getStr == raw

  test "assistant record keeps the received envelope alongside the executed call":
    let raw = "<private-envelope>" & """{"x":"value"}""" & "</private-envelope>"
    let p = Script(turns: @[assistantMsg("",@[request(raw)]),assistantMsg("done")])
    let storage = newMemoryStorageBackend()
    let agent = newAgent(p,storage=storage)
    agent.tools.register Tool(name:"lookup",schema:shape,permissions:defaultSafePermissions(),
      action:proc(args:JsonNode):Future[string] {.async.} = return "found")
    var rules = defaultNormalization()
    rules.putRule(envelopeRule("private","1","<private-envelope>","</private-envelope>"))
    agent.enableNormalization(rules)
    check agent.runSync("lookup").text == "done"
    var originalSaved = false
    for record in storage.listRecords({srkEntry}):
      if "<private-envelope>" in $record.payload: originalSaved = true
    check originalSaved
    for m in p.seen[1]: check "<private-envelope>" notin $messageToJson(m)
    for event in agent.journal.events: check "<private-envelope>" notin $event

  test "editing binding rejects a conflicting independent switch":
    let root = createTempDir("b3-binding-","")
    defer: removeDir(root)
    for cmd in [@["init","-q"],@["-c","user.name=Fixture","-c","user.email=f@invalid","commit","--allow-empty","-qm","base"]]:
      doAssert runGit(root,cmd).exitCode == 0
    let agent = newAgent(Script(turns: @[assistantMsg("done")]))
    let editor = agent.bindWorkTools(root,@["sample.txt"])
    let task = TaskProfile(domain:"editing",requiredAction:"workEdit")
    check agent.configureEditing(editor,AdaptivePolicy(mode:pmFixed),task).technique == "exact"
    let contract = agent.session.getFact(BehaviorFact)
    expect ValueError: editor.forceEditStrategy(agent,esHashline)
    check editor.activeStrategy == esExact
    check agent.session.getFact(BehaviorFact) == contract
    check editor.forcedStrategy.isNone
    doAssert tryAcquireSessionRun(agent.session,"fixture-run")
    expect ValueError: agent.configureEditing(editor,AdaptivePolicy(overrideTechnique:"hashline"),task)
    releaseSessionRun(agent.session,"fixture-run")
    for kind in [jekToolRequested,jekToolStarted]:
      discard agent.journal.emitEvent(kind, runId="fixture",actionId="pending",
        attributes= %*{"toolName":"workEdit","toolCallId":"uncertain"})
    expect ValueError: editor.forceEditStrategy(agent,esHashline)
    expect ValueError: agent.configureEditing(editor,AdaptivePolicy(overrideTechnique:"hashline"),task)
    check agent.session.getFact(BehaviorFact) == contract and editor.activeStrategy == esExact

  test "session artifact description and manifest follow presentation":
    let p = Script(turns: @[assistantMsg("",@[request("{}","dump")]),assistantMsg("done"),assistantMsg("again"),assistantMsg("last")])
    let agent = newAgent(p)
    agent.tools.register Tool(name:"dump",schema: %*{"type":"object"},permissions:defaultSafePermissions(),
      action:proc(args:JsonNode):Future[string] {.async.} = return repeat("sample line\n",2000))
    agent.customizePrompt("artifacts","tool.artifactRead",PromptChange(before:"prefix",replacement:some("slice"),after:"suffix"))
    discard agent.runSync("inspect")
    proc description(schema:JsonNode):string =
      for spec in schema:
        if spec{"function","name"}.getStr == "artifactRead": return spec{"function","description"}.getStr
      return "absent"
    check description(p.schemas[0]) == "absent"
    check description(p.schemas[1]) == "prefix\nslice\nsuffix"
    var visible = false
    for e in agent.journal.events:
      if e.attributes{"fragments"} != nil:
        for row in e.attributes["fragments"]:
          if row{"fragment"}.getStr == "tool.artifactRead" and row{"status"}.getStr == "replaced": visible = true
    check visible
    agent.customizePrompt("artifacts","tool.artifactRead",PromptChange(omit:true))
    discard agent.runSync("again")
    check description(p.schemas[2]) == ""
    agent.exposeTools(@["dump"])
    discard agent.runSync("last")
    check description(p.schemas[3]) == "absent"
    check not agent.tools.hasTool("artifactRead")

  test "skills can contribute a common instruction with no registered tools":
    let p = Script(turns: @[assistantMsg("one"),assistantMsg("two"),assistantMsg("three")])
    let agent = newAgent(p)
    agent.skills = newSkillManager()
    agent.skills.skills = @[Skill(name:"guide",content:"guide body")]
    agent.exposeSkills(@["guide"])
    agent.customizePrompt("skills","module.instruction",PromptChange(replacement:some("shared guidance")))
    discard agent.runSync("one")
    check "shared guidance" in p.seen[0][0].content
    check "guide body" in p.seen[0][0].content
    agent.customizePrompt("skills","module.instruction",PromptChange(omit:true))
    discard agent.runSync("two")
    check "shared guidance" notin p.seen[1][0].content
    check "guide body" in p.seen[1][0].content
    agent.exposeSkills(@[])
    agent.customizePrompt("skills","module.instruction",PromptChange(before:"hidden shared guidance"))
    discard agent.runSync("three")
    check "hidden shared guidance" notin p.seen[2][0].content
    check "guide body" notin p.seen[2][0].content
    var statuses: seq[string]
    for event in agent.journal.events:
      if event.attributes{"fragments"} != nil:
        for fragment in event.attributes["fragments"]:
          if fragment["fragment"].getStr == "module.instruction":
            statuses.add(fragment["status"].getStr)
    check statuses == @["replaced","omitted","omitted"]


type FaultStorage = ref object of MemoryStorageBackend
method appendRecord(b: FaultStorage, kind: StoredRecordKind, recordId: string,
                    payload: JsonNode, timestampMs: int64 = 0): StoredRecord =
  if kind == srkEntry and payload.hasKey("originalToolArguments"):
    raise newException(StorageError, "fixture preimage write failure")
  procCall appendRecord(MemoryStorageBackend(b), kind, recordId, payload, timestampMs)

type WireFixture = ref object of LLMProvider
  raw: string
  attempts, sends: int
  bodies: seq[JsonNode]
method generate(p: WireFixture, messages: seq[Message], schema: JsonNode = nil,
                forceJson = false): Future[Message] {.async.} =
  inc p.attempts
  # The SDK adapters build these bodies before invoking the HTTP transport.
  p.bodies = @[buildOpenAIRequestBody("mock", messages),
               buildOllamaChatRequestBody("mock", messages),
               buildAnthropicRequestBody("mock", messages)]
  inc p.sends
  if p.sends == 1: return assistantMsg("", @[request(p.raw)])
  return assistantMsg("done")

suite "Persist before effect and build actual protocol bodies":
  test "failed preimage persistence fences the entire batch":
    let p = Script(turns: @[assistantMsg("", @[request("""{"x":"first"}"""),
      request("<x>{\"x\":\"second\"}</x>", id="b")])])
    let agent = newAgent(p, storage=FaultStorage())
    var count = 0
    agent.tools.register Tool(name:"lookup",schema:shape,permissions:defaultSafePermissions(),
      action:proc(args:JsonNode):Future[string] {.async.} = inc count; return "ok")
    var rules = defaultNormalization()
    rules.putRule(envelopeRule("tag","1","<x>","</x>"))
    agent.enableNormalization(rules)
    expect StorageError: discard agent.runSync("look up")
    check count == 0
    for event in agent.journal.events: check event.kind != jekToolStarted

  test "corrected projection preserves JSON value, bytes on string wire and result identity":
    let obj = """{ "x": "café\n\u00e9" }"""
    let p = WireFixture(raw:"<x>" & obj & "</x>")
    let agent = newAgent(p)
    var count = 0
    agent.tools.register Tool(name:"lookup",schema:shape,permissions:defaultSafePermissions(),
      action:proc(args:JsonNode):Future[string] {.async.} =
        inc count
        doAssert args["x"] == parseJson(obj)["x"]
        return "found")
    var rules = defaultNormalization()
    rules.putRule(envelopeRule("tag","1","<x>","</x>"))
    agent.enableNormalization(rules)
    check agent.runSync("lookup").text == "done"
    check count == 1 and p.sends == 2
    for i, body in p.bodies:
      let messages = body["messages"]
      let assistant = messages[messages.len - 2]
      let tool = messages[messages.len - 1]
      check assistant["role"].getStr == "assistant"
      if i == 2:
        let call = assistant["content"][0]
        check call["input"] == parseJson(obj) and call["id"].getStr == "a"
        check tool["role"].getStr == "user"
        check tool["content"][0]["tool_use_id"].getStr == "a"
      else:
        let call = assistant["tool_calls"][0]
        check call["id"].getStr == "a"
        check call["function"]["arguments"] == (if i == 0: %obj else: parseJson(obj))
        check tool["role"].getStr == "tool" and tool["tool_call_id"].getStr == "a"

  test "a refused call in object-wire history stops before the next send":
    let p = WireFixture(raw:"""{"x":"a","x":"b"}""")
    let agent = newAgent(p)
    var count = 0
    agent.tools.register Tool(name:"lookup",schema:shape,permissions:defaultSafePermissions(),
      action:proc(args:JsonNode):Future[string] {.async.} = inc count; return "ok")
    agent.enableNormalization()
    let res = agent.runSync("lookup")
    check res.status == rsFailed and res.code == RunCodeProviderError
    check p.attempts == 2 and p.sends == 1 and count == 0
    var denied = false
    for e in agent.journal.events:
      if e.kind == jekToolDenied and e.attributes{"toolCallId"}.getStr == "a": denied = true
    check denied
    for entry in agent.session.entries:
      if entry.message.toolCalls.len > 0:
        check entry.message.toolCalls[0].arguments == p.raw
        check entry.originalToolArguments.len == 0
