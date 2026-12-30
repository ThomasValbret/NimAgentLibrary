## LLM Provider for Ollama (Local & Ollama Cloud)
## Uses native `/api/chat` for non-streaming chat/tool generation so `options.num_ctx`
## matches `getMaxContextTokens()` (preventing silent 4096-token front truncation on `/v1`),
## while preserving `OpenAIProvider` inheritance for embeddings, `/v1` resolution, and SSE streaming.
##
## Scope of `numCtx` (default `DEFAULT_OLLAMA_NUM_CTX` = 8192):
##   - Applied ONLY to non-streaming `generate`, sent as `"options": {"num_ctx": numCtx}` with
##     `"stream": false` on the native `/api/chat` route; `done_reason` is exposed as
##     `Message.finishReason`.
##   - NOT applied to the inherited streaming path (`generateStream`) nor to embeddings: those use the
##     OpenAI-compatible `/v1` routes, which ignore `options.num_ctx`; the server-side context
##     (4096 by default) then applies and may truncate the front of a long prompt silently. Do not
##     rely on `numCtx` for streamed calls (`getMaxContextTokens()` still reports `numCtx`).

import ../utils/async_compat
import ../utils/json_compat
import ../utils/http_compat
import std/[options, sets, strformat, strutils]
import ../messages
import ../core/config
import ./base
import ./openai_compatible
import ./ollama_metadata
export ollama_metadata

type
  OllamaProvider* = ref object of OpenAIProvider
    temperature*: float
    maxRetries*: int
    numCtx*: int
    numThreads*: int ## Positive values limit native chat inference threads.
    nativeThink*: OllamaThink ## Explicit native override. The host chooses a compatible endpoint.
    transportObserver*: OllamaTransportObserver ## Optional payload-free telemetry for native chat.

const
  OLLAMA_CLOUD_URL* = "https://ollama.com/api"
  OLLAMA_CLOUD_KEY* = ""
  DEFAULT_OLLAMA_NUM_CTX* = 8192

proc newOllamaProvider*(
  baseUrl: string = getOllamaHost(),
  model: string = "llama3.2",
  apiKey: string = "",
  temperature: float = 0.7,
  numCtx: int = DEFAULT_OLLAMA_NUM_CTX,
  lockProvider: bool = false,
  lockModel: bool = false
): OllamaProvider =
  validateModelId(model)
  validateBaseUrl(baseUrl)
  let cleanUrl = baseUrl.strip(chars = {'/'})
  let prefix = if cleanUrl.endsWith("/v1"): "" else: "/v1"
  var opts = defaultGenerationOptions()
  opts.temperature = some(temperature)
  opts.maxRetries = 3
  noteProviderInstantiated()

  OllamaProvider(
    lockProvider: lockProvider,
    lockModel: lockModel,
    baseUrl: cleanUrl,
    model: model,
    apiKey: apiKey,
    endpointPrefix: prefix,
    embeddingModel: "",
    options: opts,
    temperature: temperature,
    maxRetries: 3,
    numCtx: (if numCtx > 0: numCtx else: DEFAULT_OLLAMA_NUM_CTX)
  )

proc resolveOllamaApiUrl*(provider: OllamaProvider, apiPath: string): string =
  var root = provider.baseUrl.strip(chars = {'/'})
  if root.endsWith("/v1"):
    root = root[0 ..< root.len - 3]
  elif root.endsWith("/api"):
    root = root[0 ..< root.len - 4]
  let suffix = if apiPath.startsWith("/"): apiPath else: "/" & apiPath
  return root & suffix

proc stripDataUriPrefix(rawImg: string): string =
  let marker = ";base64,"
  let pos = rawImg.find(marker)
  if pos >= 0:
    return rawImg[pos + marker.len .. ^1]
  return rawImg

proc buildOllamaMessages*(messages: seq[Message]): JsonNode =
  result = newJArray()
  for msg in messages:
    let roleStr = case msg.role
      of Role.System: "system"
      of Role.User: "user"
      of Role.Assistant: "assistant"
      of Role.Tool: "tool"

    var msgJson = newJObject()
    msgJson["role"] = %roleStr
    msgJson["content"] = %msg.content

    if msg.images.len > 0:
      var imgArr = newJArray()
      for img in msg.images:
        imgArr.add(%stripDataUriPrefix(img))
      msgJson["images"] = imgArr

    if msg.role == Role.Tool:
      if msg.toolName.len > 0:
        msgJson["tool_name"] = %msg.toolName
      if msg.toolCallId.len > 0:
        msgJson["tool_call_id"] = %msg.toolCallId

    if msg.toolCalls.len > 0:
      var tcArr = newJArray()
      for tc in msg.toolCalls:
        let argsObj = outgoingObjectArguments(tc)
        var tcNode = %*{
          "type": "function",
          "function": {
            "name": tc.name,
            "arguments": argsObj
          }
        }
        if tc.id.len > 0:
          tcNode["id"] = %tc.id
        tcArr.add(tcNode)
      msgJson["tool_calls"] = tcArr

    result.add(msgJson)

proc buildOllamaChatRequestBody*(
  model: string,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false,
  stream: bool = false,
  numCtx: int = DEFAULT_OLLAMA_NUM_CTX,
  opts: GenerationOptions = defaultGenerationOptions(),
  numThreads = 0,
  think = otDefault
): JsonNode =
  let effCtx = if numCtx > 0: numCtx else: DEFAULT_OLLAMA_NUM_CTX
  var ollamaOpts = %*{
    "num_ctx": effCtx
  }
  if numThreads < 0: raise newException(ValueError, "numThreads must be nonnegative")
  if numThreads > 0: ollamaOpts["num_thread"] = %numThreads
  if opts.temperature.isSome:
    ollamaOpts["temperature"] = %opts.temperature.get()
  if opts.maxTokens.isSome:
    ollamaOpts["num_predict"] = %opts.maxTokens.get()
  if opts.topP.isSome:
    ollamaOpts["top_p"] = %opts.topP.get()
  if opts.stop.len > 0:
    ollamaOpts["stop"] = %opts.stop

  result = %*{
    "model": model,
    "stream": stream,
    "messages": buildOllamaMessages(messages),
    "options": ollamaOpts
  }

  if opts.reasoningEffort == "none" and think notin {otDefault, otFalse}:
    raise newException(ValueError, "Conflicting native think and reasoningEffort options")
  case think
  of otDefault:
    if opts.reasoningEffort == "none": result["think"] = %false
  of otFalse: result["think"] = %false
  of otTrue: result["think"] = %true
  of otLow: result["think"] = %"low"
  of otMedium: result["think"] = %"medium"
  of otHigh: result["think"] = %"high"

  if opts.responseSchema != nil:
    result["format"] = opts.responseSchema
  elif forceJson:
    result["format"] = %"json"

  if not toolsSchema.isNil and toolsSchema.kind == JArray and toolsSchema.len > 0:
    result["tools"] = toolsSchema

proc parseNativeResponse(jsonResp: JsonNode, history: openArray[Message]): Message =
  if jsonResp.kind == JObject and jsonResp.hasKey("error"):
    let errNode = jsonResp["error"]
    let errMsg =
      if errNode.kind == JString: errNode.getStr()
      elif errNode.kind == JObject: errNode{"message"}.getStr($errNode)
      else: $errNode
    raise newException(ValueError, "Ollama API error: " & errMsg)

  if jsonResp.kind == JObject and jsonResp.hasKey("choices"):
    return parseOpenAIChatResponse(jsonResp)

  let done = jsonResp{"done"}
  if done != nil and (done.kind != JBool or not done.getBool):
    raise newException(ValueError, "Ollama native chat response is not terminal")
  let input = nativeCounter(jsonResp{"prompt_eval_count"})
  let output = nativeCounter(jsonResp{"eval_count"})
  var present: set[UsageCounter]
  if input.isSome: present.incl(ucInput)
  if output.isSome: present.incl(ucOutput)
  let pTok = input.get(0)
  let cTok = output.get(0)
  if pTok > high(int) - cTok:
    raise newException(ValueError, "Ollama native chat usage exceeds integer range")
  let doneReason = jsonResp{"done_reason"}.getStr("")

  result = Message(protocol:"ollama.chat",
    role: Role.Assistant,
    content: "",
    usage: TokenUsage(
      promptTokens: pTok,
      completionTokens: cTok,
      totalTokens: pTok + cTok,
      isReported: present != {}, counterPresence: some(present)
    ),
    finishReason: doneReason
  )

  if jsonResp.hasKey("message") and jsonResp["message"].kind == JObject:
    let replyMsg = jsonResp["message"]
    checkAssistantRole(replyMsg)
    if replyMsg{"images"} != nil:
      for img in replyMsg["images"].getElems: result.images.add(img.getStr)
    if replyMsg.hasKey("content") and replyMsg["content"].kind == JString:
      result.content = replyMsg["content"].getStr()
    if replyMsg.hasKey("tool_calls") and replyMsg["tool_calls"].kind == JArray:
      let calls = replyMsg["tool_calls"]
      var reserved, explicitIds: HashSet[string]
      for msg in history:
        if msg.toolCallId.len > 0: reserved.incl(msg.toolCallId)
        for previous in msg.toolCalls:
          if previous.id.len > 0: reserved.incl(previous.id)
      for tc in calls:
        let id = tc{"id"}.getStr("")
        if id.len > 0:
          if id in explicitIds:
            raise newException(ValueError, "Duplicate tool call identifier in Ollama response")
          explicitIds.incl(id)
          reserved.incl(id)
      for idx, tc in calls.elems:
        if tc.kind != JObject or (tc.hasKey("type") and tc["type"].getStr != "function"):
          raise newException(ValueError,"Unsupported Ollama tool call")
        let fnNode =
          if tc.hasKey("function") and tc["function"].kind == JObject: tc["function"]
          else: tc
        let rawId = tc{"id"}.getStr("")
        var effId = rawId
        if effId.len == 0:
          let stem = "ollama_tc_" & $(idx + 1)
          effId = stem
          var suffix = 1
          while effId in reserved:
            effId = stem & "_" & $suffix
            inc suffix
          reserved.incl(effId)
        result.toolCalls.add(ToolCall(
          id: effId,
          name: fnNode{"name"}.getStr(""),
          arguments: extractToolArgString(fnNode{"arguments"})
        ))

proc parseOllamaChatResponse*(jsonResp: JsonNode): Message =
  parseNativeResponse(jsonResp, [])

proc syncOllamaOptions(provider: OllamaProvider) =
  provider.options.temperature = some(provider.temperature)
  provider.options.maxRetries = max(0, provider.maxRetries - 1)
  provider.endpointPrefix = if provider.baseUrl.endsWith("/v1"): "" else: "/v1"
  if provider.numCtx <= 0:
    provider.numCtx = DEFAULT_OLLAMA_NUM_CTX

method behaviorSettings*(provider: OllamaProvider): JsonNode =
  result = procCall behaviorSettings(LLMProvider(provider))
  result["temperature"] = %provider.temperature
  result["context"] = %provider.numCtx
  result["threads"] = %provider.numThreads
  result["retries"] = %max(0,provider.maxRetries - 1)
  # Preserve the old fingerprint for the default profile, but include an
  # explicit native override in reproducibility / behavior compatibility.
  if provider.nativeThink != otDefault:
    result["nativeThink"] = %($provider.nativeThink)

proc ollamaAuthHeaders(provider: OllamaProvider): seq[(string, string)] =
  result = @[("Content-Type", "application/json")]
  if provider.apiKey.len > 0:
    result.add(("Authorization", "Bearer " & provider.apiKey))

method resolvedModel*(provider: OllamaProvider): string =
  provider.model

method reasoningEfforts*(provider: OllamaProvider): seq[string] = @["none"]

method providerKind*(provider: OllamaProvider): string =
  "Ollama"

method generate*(
  provider: OllamaProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  provider.syncOllamaOptions()
  let client = newHttpCompatClient()
  defer: client.close()

  let opts = snapshotGenerationOptions(requestOptions)
  let observer = provider.transportObserver
  let model = provider.model
  let body = buildOllamaChatRequestBody(
    model = model,
    messages = messages,
    toolsSchema = toolsSchema,
    forceJson = forceJson,
    stream = false,
    numCtx = provider.numCtx,
    numThreads = provider.numThreads,
    opts = opts,
    think = provider.nativeThink
  )
  let apiUrl = provider.resolveOllamaApiUrl("/api/chat")
  let sendId = newProviderSendId("ollama")
  observer.observeOllamaRequest(sendId, body)
  let response = await client.postWithRetry(
    apiUrl,
    $body,
    headers = provider.ollamaAuthHeaders(),
    timeoutMs = opts.timeoutMs,
    maxRetries = opts.maxRetries,
    attemptObserver = observer.ollamaAttemptObserver(sendId, opts.attemptObserver),
    sendRegistry = (if opts.sendRegistry != nil: opts.sendRegistry else: provider.sendRegistry),
    sendId = sendId
  )
  if response.is2xx:
    let jsonResp = parseJson(response.body)
    observer.observeOllamaResponse(sendId, model, jsonResp)
    return parseNativeResponse(jsonResp, messages)
  else:
    raise newException(ValueError, fmt"API Error: HTTP {response.code} - {response.body}")

method generate*(
  provider: OllamaProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  provider.syncOllamaOptions()
  let opts = snapshotGenerationOptions(provider.options)
  return await generate(provider, messages, toolsSchema, forceJson, opts)

method generateStream*(
  provider: OllamaProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  provider.syncOllamaOptions()
  return await procCall generateStream(OpenAIProvider(provider), messages, onChunk, toolsSchema, forceJson, requestOptions)

method generateStream*(
  provider: OllamaProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  provider.syncOllamaOptions()
  let opts = snapshotGenerationOptions(provider.options)
  return await generateStream(provider, messages, onChunk, toolsSchema, forceJson, opts)

method supportsVision*(provider: OllamaProvider): bool =
  let m = provider.model.toLowerAscii()
  return m.contains("llava") or m.contains("vision") or m.contains("vl") or
         m.contains("moondream") or m.contains("minicpm-v") or m.contains("bakllava")

method knownContextTokens*(provider: OllamaProvider): int =
  return (if provider.numCtx > 0: provider.numCtx else: DEFAULT_OLLAMA_NUM_CTX)

method getMaxContextTokens*(provider: OllamaProvider): Future[int] {.async.} =
  return provider.knownContextTokens()

method setBaseUrl*(provider: OllamaProvider, url: string) =
  validateBaseUrl(url)
  if provider.lockModel and provider.baseUrl != url.strip(chars = {'/'}):
    raise newException(ValueError, "lockModel cannot establish model identity at a new endpoint; retain the server URL.")
  provider.baseUrl = url.strip(chars = {'/'})
  provider.endpointPrefix = if provider.baseUrl.endsWith("/v1"): "" else: "/v1"

method copyWithModel*(provider: OllamaProvider, model: string): LLMProvider =
  var candidate: OllamaProvider
  new(candidate)
  candidate[] = provider[]
  candidate.options = snapshotGenerationOptions(provider.options)
  candidate.setModel(model)
  return candidate
