## Offline qualification of one prepared tool exchange. Never executes an action.
import std/[json, options]
import ./profiles
import ../messages
import ../validation/json_schema
import ../utils/digest

type
  ProtocolOutcome* = enum pqUnknown, pqTransportError, pqMissingSchema, pqText,
    pqWrongTool, pqInvalidArguments, pqStructured, pqInconclusive
  ToolQualification* = object
    identityKey*, protocol*, engine*, settingsDigest*, schemaDigest*: string
    outcome*: ProtocolOutcome
    structuredCalls*: int
    callShapedText*: bool

proc qualifyToolExchange*(profile: ModelProfile, request, expectedTools: JsonNode,
    reply: Option[Message], transportError = false): ToolQualification =
  let id = profile.identity
  result = ToolQualification(identityKey:id.identityKey, protocol:id.protocol,
    engine:id.engine, settingsDigest:id.settingsDigest)
  if transportError:
    result.outcome = pqTransportError
    return
  if id.protocol notin ["ollama_chat","chat_completions"] or request == nil or
      request{"model"}.getStr != id.model or id.model.len == 0: return
  let tools = request{"tools"}
  if tools == nil or tools.kind != JArray or tools.len == 0 or tools != expectedTools:
    result.outcome = pqMissingSchema
    return
  for spec in tools:
    if spec{"type"}.getStr != "function" or spec{"function","name"}.getStr.len == 0 or
        spec{"function","parameters","type"}.getStr != "object":
      result.outcome = pqInconclusive
      return
  result.schemaDigest = sha256Hex($tools)
  if reply.isNone: return
  let msg = reply.get()
  if msg.role != Role.Assistant or msg.finishReason in ["length","max_tokens"]:
    result.outcome = pqInconclusive
    return
  result.structuredCalls = msg.toolCalls.len
  if msg.toolCalls.len == 0:
    result.outcome = pqText
    try:
      let obj = parseJson(msg.content)
      result.callShapedText = obj.kind == JObject and obj.hasKey("name") and obj.hasKey("arguments")
    except ValueError: discard
    return
  for call in msg.toolCalls:
    var schema: JsonNode
    for spec in tools:
      if spec{"function","name"}.getStr == call.name: schema = spec{"function","parameters"}
    if schema == nil:
      result.outcome = pqWrongTool
      return
    try:
      let args = parseJson(call.arguments)
      if args.kind != JObject or validateToolArguments(args,schema).len != 0:
        result.outcome = pqInvalidArguments
        return
    except ValueError:
      result.outcome = pqInvalidArguments
      return
  result.outcome = pqStructured

proc recordQualification*(profile: var ModelProfile, exchange: ToolQualification, evidenceId: string) =
  if evidenceId.len == 0 or profile.identity.identityKey != exchange.identityKey:
    raise newException(ValueError,"Qualification requires matching identity and evidence")
  profile.facts.add CapabilityFact(name:"toolProtocolObservation", value: $exchange.outcome,
    source:csTested, evidence:evidenceId)
