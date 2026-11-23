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
