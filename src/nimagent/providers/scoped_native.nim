## Optional native JSON adapters for Anthropic and Gemini.
## Explicit composition, shared scoped HTTP boundary, no persistent API keys.
import std/strutils
import ../utils/[async_compat, json_compat, digest]
import ../messages
import ../secrets/scoped_http
import ./[base, anthropic, gemini]

type
  ScopedNativeProtocol* = enum snpAnthropic, snpGemini
  ScopedNativeProvider* = ref object of LLMProvider
    chat: ScopedSecretHttp
    protocol: ScopedNativeProtocol
    model: string
    contextTokens: int

const
  ScopedAnthropicFamily* = "AnthropicScoped"
  ScopedGeminiFamily* = "GeminiScoped"

proc family(protocol: ScopedNativeProtocol): string =
  case protocol
  of snpAnthropic: ScopedAnthropicFamily
  of snpGemini: ScopedGeminiFamily

proc newScopedNativeProvider(chat: ScopedSecretHttp, model:string, contextTokens:int,
    protocol: ScopedNativeProtocol): ScopedNativeProvider =
  validateModelId(model)
  if contextTokens <= 0: raise newException(ValueError,"Declare positive context capacity")
  let scope = chat.boundScope()
  let expected = if protocol == snpAnthropic: sakAnthropic else: sakGemini
  if scope.provider != protocol.family() or scope.operation != "chat" or
      chat.authenticationKind() != expected:
    raise newException(ValueError,"Expected matching native scoped chat binding")
  if protocol == snpGemini:
    for c in model:
      if c notin {'a'..'z','A'..'Z','0'..'9','-','_','.'}:
        raise newException(ValueError,"Invalid scoped Gemini model")
    if not scope.destination.endsWith("/models/" & model & ":generateContent"):
      raise newException(ValueError,"Gemini endpoint must match the fixed model")
  elif not scope.destination.endsWith("/v1/messages"):
    raise newException(ValueError,"Expected Anthropic messages endpoint")
  var opts = defaultGenerationOptions()
  opts.maxRetries = 0
  noteProviderInstantiated()
  ScopedNativeProvider(chat:chat,protocol:protocol,model:model,
    contextTokens:contextTokens,options:opts,lockProvider:true,lockModel:true)

proc newScopedAnthropicProvider*(chat: ScopedSecretHttp, model:string, contextTokens:int): ScopedNativeProvider =
  newScopedNativeProvider(chat,model,contextTokens,snpAnthropic)
proc newScopedGeminiProvider*(chat: ScopedSecretHttp, model:string, contextTokens:int): ScopedNativeProvider =
  newScopedNativeProvider(chat,model,contextTokens,snpGemini)

method resolvedModel*(p: ScopedNativeProvider): string = p.model
method providerKind*(p: ScopedNativeProvider): string = p.protocol.family()
method knownContextTokens*(p: ScopedNativeProvider): int = p.contextTokens
method getMaxContextTokens*(p: ScopedNativeProvider): Future[int] {.async.} =
  return p.contextTokens
method supportsProgressiveTransmission*(p: ScopedNativeProvider): bool = false
method progressiveRefusalReason*(p: ScopedNativeProvider): string =
  "scoped_native_stream_not_qualified"
method modelSelectionId*(p: ScopedNativeProvider): string =
  let s = p.chat.boundScope()
  sha256Hex(p.providerKind() & "\0" & s.destination & "\0" & s.sessionId & "\0" & p.model)
method sameModelSelection*(p: ScopedNativeProvider, candidate: LLMProvider): bool =
  candidate of ScopedNativeProvider and p.protocol == ScopedNativeProvider(candidate).protocol and
    p.model == ScopedNativeProvider(candidate).model and
    p.chat.sameBinding(ScopedNativeProvider(candidate).chat) and
    p.contextTokens == ScopedNativeProvider(candidate).contextTokens
method copyWithModel*(p: ScopedNativeProvider, model:string): LLMProvider =
  if model != p.model: raise newException(ValueError,"Scoped model is fixed by host")
  var candidate: ScopedNativeProvider
  new(candidate)
  candidate[] = p[]
  candidate.options = snapshotGenerationOptions(p.options)
  candidate
method setBaseUrl*(p: ScopedNativeProvider, url:string) =
  raise newException(ValueError,"Scoped endpoint is fixed by host")
method setApiKey*(p: ScopedNativeProvider, key:string) =
  raise newException(ValueError,"Use the host-owned secret binding")
method setModel*(p: ScopedNativeProvider, model:string) =
  if model != p.model: raise newException(ValueError,"Scoped model is fixed by host")
method isAlive*(p: ScopedNativeProvider): Future[bool] {.async.} =
  return false

method generate*(p: ScopedNativeProvider, messages:seq[Message],
    toolsSchema:JsonNode, forceJson:bool, requestOptions:GenerationOptions): Future[Message] {.async.} =
  let opts = snapshotGenerationOptions(requestOptions)
  if opts.hostSessionId != p.chat.boundScope().sessionId or opts.maxRetries != 0 or opts.timeoutMs <= 0:
    raise newException(ValueError,"Scoped provider requires matching host session, bounded timeout and zero retries")
  let body = case p.protocol
    of snpAnthropic: buildAnthropicRequestBody(p.model,messages,toolsSchema,forceJson,stream=false,opts=opts)
    of snpGemini: buildGeminiRequestBody(messages,toolsSchema,forceJson,opts=opts)
  let response = await p.chat.postScopedJson(opts.hostSessionId,p.providerKind(),"chat",
    p.chat.boundScope().destination,$body,timeoutMs=opts.timeoutMs,
    registry=(if opts.sendRegistry != nil: opts.sendRegistry else: p.sendRegistry),
    observer=opts.attemptObserver,cancellation=opts.cancellation)
  try:
    if response.kind != JObject or response.hasKey("error"):
      raise newException(ValueError,"Invalid native response")
    case p.protocol
    of snpAnthropic:
      if response{"content"} == nil or response["content"].kind != JArray:
        raise newException(ValueError,"Missing native content")
      return parseAnthropicResponse(response)
    of snpGemini:
      if response{"candidates"} == nil or response["candidates"].kind != JArray:
        raise newException(ValueError,"Missing native candidates")
      return parseGeminiResponse(response)
  except CatchableError:
    raise newException(ValueError,"Scoped provider invalid native response")
method generate*(p: ScopedNativeProvider, messages:seq[Message],
    toolsSchema:JsonNode = nil, forceJson:bool = false): Future[Message] {.async.} =
  return await p.generate(messages,toolsSchema,forceJson,p.options)
