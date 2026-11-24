import std/[unittest, json, options]
import nimagent/messages
import nimagent/adaptation/[profiles, protocol]

suite "Qualification of a prepared tool exchange":
  let schema = %*[{"type":"function","function":{"name":"lookup","parameters":{
    "type":"object","required":["id"],"properties":{"id":{"type":"integer"}}}}}]
  let request = %*{"model":"fixture","tools":schema}
  var profile = ModelProfile(identity: ModelIdentity(model:"fixture",protocol:"ollama_chat",
    engine:"test",settingsDigest:"settings"))
  test "textual JSON is never dispatched and proves only text delivery":
    let msg = assistantMsg("""{"name":"lookup","arguments":{"id":1}}""")
    let q = qualifyToolExchange(profile,request,schema,some(msg))
    check q.outcome == pqText and q.callShapedText and q.structuredCalls == 0
    profile.recordQualification(q,"fixture/text")
    check profile.capability("toolProtocolObservation",csTested) == "pqText"
    check profile.capability("toolCalling",csTested) == ""
  test "structured calls require the presented tool and valid arguments":
    for item in [("lookup","{}",pqInvalidArguments),("lookup","bad",pqInvalidArguments),
        ("other","{}",pqWrongTool),("lookup","""{"id":1}""",pqStructured)]:
      let reply = some(assistantMsg("", @[ToolCall(name:item[0],arguments:item[1])]))
      check qualifyToolExchange(profile,request,schema,reply).outcome == item[2]
    check qualifyToolExchange(profile,%*{"model":"fixture"},schema,none(Message)).outcome == pqMissingSchema
    check qualifyToolExchange(profile,request,schema,none(Message),true).outcome == pqTransportError
    check qualifyToolExchange(profile,request,schema,none(Message)).outcome == pqUnknown
    check qualifyToolExchange(profile,request,schema,some(Message(role:Role.Assistant,finishReason:"length"))).outcome == pqInconclusive
