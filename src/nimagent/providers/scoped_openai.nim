## Explicit optional OpenAI-compatible adapter using fixed scoped broker bindings.
## Reuses the existing wire codec. No persistent apiKey field or legacy fallback.
import ../utils/[async_compat, json_compat, digest]
import ../runtime/errors
import ../messages
import ../secrets/scoped_http
import ./[base, openai_compatible]

type ScopedOpenAIProvider* = ref object of LLMProvider
  chat, embedding: ScopedSecretHttp
  model, embeddingModel: string
  contextTokens: int

const ScopedOpenAIFamily* = "OpenAICompatibleScoped"

proc newScopedOpenAIProvider*(chat: ScopedSecretHttp, model: string,
    contextTokens: int, embedding: ScopedSecretHttp = nil,
    embeddingModel = "text-embedding-3-small"): ScopedOpenAIProvider =
  validateModelId(model)
  if contextTokens <= 0: raise newException(ValueError,"Declare positive context capacity")
  let scope = chat.boundScope()
  if scope.provider != ScopedOpenAIFamily or scope.operation != "chat":
    raise newException(ValueError,"Expected scoped chat binding")
  if embedding != nil:
    validateModelId(embeddingModel)
    let em = embedding.boundScope()
    if em.provider != ScopedOpenAIFamily or em.operation != "embedding" or
        em.sessionId != scope.sessionId:
      raise newException(ValueError,"Expected separately scoped embedding binding")
  var opts = defaultGenerationOptions()
  opts.maxRetries = 0
  noteProviderInstantiated()
  ScopedOpenAIProvider(chat:chat, embedding:embedding, model:model,
    embeddingModel:embeddingModel, contextTokens:contextTokens, options:opts,
    lockProvider:true,lockModel:true)

method resolvedModel*(p: ScopedOpenAIProvider): string = p.model
method providerKind*(p: ScopedOpenAIProvider): string = ScopedOpenAIFamily
method knownContextTokens*(p: ScopedOpenAIProvider): int = p.contextTokens
method getMaxContextTokens*(p: ScopedOpenAIProvider): Future[int] {.async.} =
  return p.contextTokens
method supportsProgressiveTransmission*(p: ScopedOpenAIProvider): bool = false
method progressiveRefusalReason*(p: ScopedOpenAIProvider): string =
  "scoped_secret_stream_not_qualified"
method reasoningEfforts*(p: ScopedOpenAIProvider): seq[string] = @["low","medium","high"]

method modelSelectionId*(p: ScopedOpenAIProvider): string =
  let s = p.chat.boundScope()
  sha256Hex(ScopedOpenAIFamily & "\0" & s.destination & "\0" & s.sessionId & "\0" & p.model)

method sameModelSelection*(p: ScopedOpenAIProvider, candidate: LLMProvider): bool =
  candidate of ScopedOpenAIProvider and p.model == ScopedOpenAIProvider(candidate).model and
    p.chat.sameBinding(ScopedOpenAIProvider(candidate).chat) and
    p.embedding.sameBinding(ScopedOpenAIProvider(candidate).embedding) and
    p.embeddingModel == ScopedOpenAIProvider(candidate).embeddingModel and
    p.contextTokens == ScopedOpenAIProvider(candidate).contextTokens

method copyWithModel*(p: ScopedOpenAIProvider, model: string): LLMProvider =
  if model != p.model: raise newException(ValueError,"Scoped model is fixed by host")
  var candidate: ScopedOpenAIProvider
  new(candidate)
  candidate[] = p[]
  candidate.options = snapshotGenerationOptions(p.options)
  candidate

method setBaseUrl*(p: ScopedOpenAIProvider, url: string) =
  raise newException(ValueError,"Scoped endpoint is fixed by host")
method setApiKey*(p: ScopedOpenAIProvider, key: string) =
  raise newException(ValueError,"Use the host-owned secret binding")
method setModel*(p: ScopedOpenAIProvider, model: string) =
  if model != p.model: raise newException(ValueError,"Scoped model is fixed by host")

proc checkedOptions(p: ScopedOpenAIProvider, opts: GenerationOptions): GenerationOptions =
  result = snapshotGenerationOptions(opts)
  if result.hostSessionId != p.chat.boundScope().sessionId or result.maxRetries != 0 or
      result.timeoutMs <= 0:
    raise newException(ValueError,"Scoped provider requires matching host session, bounded timeout and zero retries")

method generate*(p: ScopedOpenAIProvider, messages: seq[Message],
    toolsSchema: JsonNode, forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  let opts = p.checkedOptions(requestOptions)
  let body = buildOpenAIRequestBody(p.model,messages,toolsSchema,forceJson,stream=false,opts=opts)
  let response = await p.chat.postScopedJson(opts.hostSessionId,ScopedOpenAIFamily,
    "chat",p.chat.boundScope().destination,$body,timeoutMs=opts.timeoutMs,
    registry=(if opts.sendRegistry != nil: opts.sendRegistry else: p.sendRegistry),
    observer=opts.attemptObserver,cancellation=opts.cancellation)
  try: return parseOpenAIChatResponse(response)
  except CatchableError: raise newException(ValueError,"Scoped provider invalid chat response")

method generate*(p: ScopedOpenAIProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  return await p.generate(messages,toolsSchema,forceJson,p.options)

method getEmbedding*(p: ScopedOpenAIProvider, text: string,
    requestOptions: GenerationOptions): Future[seq[float]] {.async.} =
  let opts = p.checkedOptions(requestOptions)
  if p.embedding == nil: raise newException(ValueError,"No scoped embedding grant")
  let body = %*{"model":p.embeddingModel,"input":text}
  let response = await p.embedding.postScopedJson(opts.hostSessionId,ScopedOpenAIFamily,
    "embedding",p.embedding.boundScope().destination,$body,timeoutMs=opts.timeoutMs,
    registry=(if opts.sendRegistry != nil: opts.sendRegistry else: p.sendRegistry),
    observer=opts.attemptObserver,cancellation=opts.cancellation)
  try:
    for item in response["data"][0]["embedding"]: result.add(item.getFloat())
  except CatchableError:
    raise newException(ValueError,"Scoped provider invalid embedding response")

method getEmbedding*(p: ScopedOpenAIProvider, text: string): Future[seq[float]] {.async.} =
  return await p.getEmbedding(text,p.options)

method isAlive*(p: ScopedOpenAIProvider): Future[bool] {.async.} =
  # No implicit /models probe with a chat credential.
  return false
