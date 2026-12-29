## Opt-in native chat telemetry. No request or response payloads are exported.
import std/[options, strutils]
import ../utils/json_compat
import ../utils/provider_send_registry

type
  OllamaThink* = enum
    otDefault, otFalse, otTrue, otLow, otMedium, otHigh

  OllamaFieldKind* = enum
    ofAbsent, ofNull, ofBoolean, ofInteger, ofString, ofOther

  OllamaField* = object
    kind*: OllamaFieldKind
    bytes*: int ## UTF-8 bytes for a string, including a possible zero.

  OllamaFinish* = enum
    ofrAbsent, ofrStop, ofrLength, ofrMaxTokens, ofrContextWindow,
    ofrToolCalls, ofrOther

  OllamaTransportStage* = enum
    otsRequest, otsAttempt, otsResponse

  OllamaTransportEvent* = object
    sendId*: string
    case kind*: OllamaTransportStage
    of otsRequest:
      think*: OllamaThink
      messageCount*, toolCount*, contextLimit*: int
      predictionLimit*: Option[int]
      stream*: bool
    of otsAttempt:
      retry*, httpStatus*: int
      phase*: AttemptPhase
    of otsResponse:
      native*: bool
      done*, modelMatches*: Option[bool]
      finish*: OllamaFinish
      content*, thinking*, reasoningContent*: OllamaField
      toolCalls*, suppliedIds*: int
      fieldInput*, fieldOutput*: OllamaFieldKind
      input*, output*, derivedTotal*: Option[int]

  OllamaTransportObserver* = proc(event: OllamaTransportEvent) {.closure.}

proc observe(observer: OllamaTransportObserver, event: OllamaTransportEvent) =
  try:
    observer(event)
  except CatchableError:
    discard

proc kindOf(node: JsonNode): OllamaFieldKind =
  if node == nil: return ofAbsent
  case node.kind
  of JNull: ofNull
  of JBool: ofBoolean
  of JInt: ofInteger
  of JString: ofString
  else: ofOther

proc field(node: JsonNode): OllamaField =
  result.kind = kindOf(node)
  if result.kind == ofString: result.bytes = node.getStr.len

proc finish(node: JsonNode): OllamaFinish =
  if node == nil: return ofrAbsent
  case node.getStr.strip.toLowerAscii
  of "stop": ofrStop
  of "length": ofrLength
  of "max_tokens": ofrMaxTokens
  of "model_context_window_exceeded": ofrContextWindow
  of "tool_calls": ofrToolCalls
  else: ofrOther

proc nativeCounter*(node: JsonNode): Option[int] =
  if node != nil and node.kind == JInt and node.getBiggestInt >= 0 and
      node.getBiggestInt <= high(int):
    some(node.getInt)
  else:
    none(int)

proc arrayLength(node: JsonNode): int =
  if node != nil and node.kind == JArray: node.len else: 0

proc observeOllamaRequest*(observer: OllamaTransportObserver, sendId: string,
    body: JsonNode) =
  if observer == nil: return
  let node = body{"think"}
  let think = if node == nil: otDefault
    elif node.kind == JBool: (if node.getBool: otTrue else: otFalse)
    else:
      case node.getStr
      of "low": otLow
      of "medium": otMedium
      of "high": otHigh
      else: otDefault
  let prediction = body{"options", "num_predict"}
  observer.observe(OllamaTransportEvent(sendId: sendId, kind: otsRequest,
    think: think, messageCount: body{"messages"}.len, toolCount: arrayLength(body{"tools"}),
    stream: body{"stream"}.getBool, contextLimit: body{"options", "num_ctx"}.getInt,
    predictionLimit: (if kindOf(prediction) == ofInteger: some(prediction.getInt) else: none(int))))

proc ollamaAttemptObserver*(observer: OllamaTransportObserver, sendId: string,
    prior: AttemptObserver): AttemptObserver =
  if observer == nil: return prior
  result = proc(receiptId, reservationId: string, retry: int,
                phase: AttemptPhase, httpCode: int) =
    if prior != nil: prior(receiptId, reservationId, retry, phase, httpCode)
    observer.observe(OllamaTransportEvent(sendId: sendId, kind: otsAttempt,
      retry: retry, phase: phase, httpStatus: httpCode))

proc observeOllamaResponse*(observer: OllamaTransportObserver, sendId, model: string,
    body: JsonNode) =
  if observer == nil: return
  let message = body{"message"}
  let done = body{"done"}
  let reportedModel = body{"model"}
  let rawInput = body{"prompt_eval_count"}
  let rawOutput = body{"eval_count"}
  let input = nativeCounter(rawInput)
  let output = nativeCounter(rawOutput)
  let total = if input.isSome and output.isSome and input.get <= high(int) - output.get:
    some(input.get + output.get)
  else: none(int)
  let calls = message{"tool_calls"}
  var supplied = 0
  if calls != nil and calls.kind == JArray:
    for call in calls:
      if call{"id"}.getStr.len > 0: inc supplied
  observer.observe(OllamaTransportEvent(sendId: sendId, kind: otsResponse,
    native: body{"choices"} == nil, finish: finish(body{"done_reason"}),
    done: (if kindOf(done) == ofBoolean: some(done.getBool) else: none(bool)),
    modelMatches: (if kindOf(reportedModel) == ofString:
      some(reportedModel.getStr == model) else: none(bool)),
    content: field(message{"content"}), thinking: field(message{"thinking"}),
    reasoningContent: field(message{"reasoning_content"}),
    toolCalls: arrayLength(calls),
    suppliedIds: supplied, fieldInput: kindOf(rawInput), fieldOutput: kindOf(rawOutput),
    input: input, output: output, derivedTotal: total))
