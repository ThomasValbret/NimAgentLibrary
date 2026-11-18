## Deterministic acceptance fixture; these choices are NOT model reasoning evidence.
import std/[strutils, options]
import nimagent

type UsageFixture = ref object of LLMProvider
  mode: string
  step: int
  captured: string

method getMaxContextTokens(p: UsageFixture): Future[int] {.async.} = return 8192
method generate(p: UsageFixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("usage-fixture"))
  inc p.step
  p.captured = ""
  for message in messages: p.captured.add(message.content & "\n")
  let usage = TokenUsage(totalTokens: 2, isReported: true)
  if p.mode != "repair":
    doAssert toolsSchema == nil or toolsSchema.len == 0,
      "completed host MCP read must not leave disconnected tools available to the model"
    let answer = if p.mode == "observe": "Retention is 30 days [authority]." else: "Retention is 7 days [authority]; previous 30 days is superseded."
    doAssert (if p.mode == "observe": "retention_days = 30" else: "retention_days = 7") in p.captured
    return assistantMsg(answer, usage = usage)
  var last: JsonNode
  for message in messages:
    if message.role == Role.Tool: last = parseJson(message.content)
  case p.step
  of 1:
    return assistantMsg("", @[ToolCall(id: "search", name: "workSearch", arguments: "{\"query\":\"def total\"}")], usage)
  of 2:
    doAssert last["hits"][0]["path"].getStr() == "calc.py"
    return assistantMsg("", @[ToolCall(id: "read", name: "workRead", arguments: "{\"path\":\"calc.py\"}")], usage)
  of 3:
    doAssert last["content"].getStr().contains("return a - b")
    return assistantMsg("", @[ToolCall(id: "edit", name: "workEdit", arguments: $(%*{
      "path": "calc.py", "expectedRevision": last["revision"].getStr(),
      "oldText": "return a - b", "newText": "return a + b"}))], usage)
  of 4:
    doAssert last["status"].getStr() == "ok" and last["applied"].getBool()
    return assistantMsg("", @[ToolCall(id: "verify", name: "workCommand", arguments: "{\"commandId\":\"verify\"}")], usage)
  else:
    doAssert last["status"].getStr() == "ok" and last["exitCode"].getInt() == 0
    doAssert "VERIFIED sums" in last["stdout"].getStr()
    return assistantMsg("Changed calc.py addition; verify passed: VERIFIED sums.", usage = usage)

proc usageProvider*(mode: string): LLMProvider =
  var options = defaultGenerationOptions()
  options.maxTokens = some(384)
  UsageFixture(mode: mode, options: options)
