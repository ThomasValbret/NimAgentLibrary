import std/[json, unittest, options, strutils, os, tempfiles, asyncdispatch, times]
import nimagent
import nimagent/[composition, normalization, normalization/regex, worktools, adaptation/presets]
import nimagent/providers/[anthropic, ollama, openai_compatible]
import nimagent/adaptation/editing
import nimagent/workspace/fingerprint

type Script = ref object of LLMProvider
  turns: seq[Message]
  seen: seq[seq[Message]]
  schemas: seq[JsonNode]

method generate(p: Script, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  p.schemas.add(toolsSchema)
  p.seen.add(messages)
  doAssert p.seen.len <= p.turns.len
  return p.turns[p.seen.high]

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
      if enabled: agent.enableNormalization()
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
