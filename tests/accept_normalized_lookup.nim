import std/[asyncdispatch, json]
import nimagent
import normalized_lookup

type Fixture = ref object of LLMProvider
  turns: int

method generate(p:Fixture, messages:seq[Message], schema:JsonNode=nil,
                forceJson=false):Future[Message] {.async.} =
  inc p.turns
  doAssert schema.len == 1 and schema[0]{"function","name"}.getStr == "toMinutes"
  if p.turns == 1:
    let args = "```json\n" & $(%*{"hours":2}) & "\n```"
    return assistantMsg("", @[ToolCall(name:"toMinutes",id:"minutes",arguments:args)])
  doAssert messages[^1].role == Role.Tool and messages[^1].toolCallId == "minutes"
  doAssert messages[^1].content == "120"
  return assistantMsg("120")

let p = Fixture()
let agent = lookupAgent(p)
doAssert agent.runSync("Convert two hours").text == "120"
doAssert p.turns == 2

# Replacing an envelope by id changes only that rule and its audit version.
import nimagent/normalization/normalizer
let shape = %*{"type":"object","properties":{"hours":{"type":"integer"}},"required":["hours"]}
var rules = defaultNormalization()
proc checkRule(tag, version: string, accepted: bool) =
  let call = ToolCall(name:"toMinutes",id:"registry",arguments:"<" & tag & ">{\"hours\":2}</" & tag & ">")
  let result = rules.normalizeCall(call,shape)
  doAssert (result.refusal.len == 0) == accepted
  let receipt = result.receipts[^1]
  doAssert receipt["callId"].getStr == call.id
  if accepted:
    doAssert result.arguments == """{"hours":2}"""
    doAssert receipt["rule"].getStr == "host.hours" and receipt["version"].getStr == version
    doAssert receipt["status"].getStr == "validated" and receipt["validator"].getStr == "exact_capture+json_schema"
  else: doAssert receipt["status"].getStr == "refused"
rules.putRule(envelopeRule("host.hours","1","<h>","</h>"))
checkRule("h","1",true)
rules.putRule(envelopeRule("host.hours","2","<hours>","</hours>"))
checkRule("h","",false)
checkRule("hours","2",true)
rules.removeRule("host.hours")
checkRule("hours","",false)
