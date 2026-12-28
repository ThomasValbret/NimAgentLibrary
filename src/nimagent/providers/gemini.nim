## LLM Provider for Google Gemini (Native Generative Language API v1beta)
## Supports tool calling, multimodal vision, embeddings, SSE streaming,
## structured outputs, and header-based API key authentication.

import ../utils/async_compat
import ../utils/json_compat
import ../utils/http_compat
import std/[strformat, strutils, tables, options]
import ./base
import ../messages
import ../core/config
import ../utils/digest

type
  GeminiProvider* = ref object of LLMProvider
    apiKey*: string
    model*: string
    baseUrl*: string

proc newGeminiProvider*(
  apiKey: string = getApiKeyOrDefault("gemini"),
  model: string = "gemini-2.0-flash",
  baseUrl: string = "https://generativelanguage.googleapis.com/v1beta",
  lockProvider: bool = false,
  lockModel: bool = false
): GeminiProvider =
  validateModelId(model)
  validateBaseUrl(baseUrl)
  noteProviderInstantiated()
  GeminiProvider(
    lockProvider: lockProvider,
    lockModel: lockModel,
    apiKey: apiKey,
    model: model,
    baseUrl: baseUrl.strip(chars = {'/'}),
    options: defaultGenerationOptions()
  )

# =============================================================================
# Pure Protocol Builders & Parsers (Offline-Testable)
# =============================================================================

proc buildGeminiRequestBody*(
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false,
  opts: GenerationOptions = defaultGenerationOptions()
): JsonNode =
  var contents = newJArray()
  var sysTexts: seq[string] = @[]
  var toolIdToName = initTable[string, string]()

  for msg in messages:
    if msg.role == Role.Assistant:
      for tc in msg.toolCalls:
        if tc.id.len > 0 and tc.name.len > 0:
          toolIdToName[tc.id] = tc.name

  var i = 0
  while i < messages.len:
    let msg = messages[i]
    case msg.role
    of Role.System:
      if msg.content.strip().len > 0:
        sysTexts.add(msg.content)
      inc i

    of Role.User:
      var parts = newJArray()
      parts.add(%*{"text": msg.content})
      for img in msg.images:
        var mimeType = "image/jpeg"
        var b64 = img
        if img.startsWith("data:"):
          let sParts = img.split(";")
          if sParts.len >= 2:
            mimeType = sParts[0].replace("data:", "")
            b64 = sParts[1].replace("base64,", "")
        parts.add(%*{"inlineData": {"mimeType": mimeType, "data": b64}})
      contents.add(%*{"role": "user", "parts": parts})
      inc i

    of Role.Assistant:
      var parts = newJArray()
      if msg.content.len > 0:
        parts.add(%*{"text": msg.content})
      for tc in msg.toolCalls:
        parts.add(%*{"functionCall": {"name": tc.name, "args": outgoingObjectArguments(tc)}})
      contents.add(%*{"role": "model", "parts": parts})
      inc i

    of Role.Tool:
      # Group consecutive tool responses into a single `user` turn with matching function names
      var parts = newJArray()
      while i < messages.len and messages[i].role == Role.Tool:
        let tm = messages[i]
        let resolvedName =
          if tm.toolName.len > 0: tm.toolName
          elif toolIdToName.hasKey(tm.toolCallId): toolIdToName[tm.toolCallId]
          else: "tool"
        parts.add(%*{
          "functionResponse": {
            "name": resolvedName,
            "response": {"content": tm.content}
          }
        })
        inc i
      contents.add(%*{"role": "user", "parts": parts})

  result = %*{"contents": contents}

  if sysTexts.len > 0:
    result["systemInstruction"] = %*{
      "parts": [{"text": sysTexts.join("\n\n")}]
    }

  var genConfig = newJObject()
  if opts.responseSchema != nil:
    genConfig["responseMimeType"] = %"application/json"
    genConfig["responseSchema"] = opts.responseSchema
  elif forceJson:
    genConfig["responseMimeType"] = %"application/json"

  if opts.temperature.isSome:
    genConfig["temperature"] = %opts.temperature.get()
  if opts.maxTokens.isSome:
    genConfig["maxOutputTokens"] = %opts.maxTokens.get()
  if opts.topP.isSome:
    genConfig["topP"] = %opts.topP.get()
  if opts.stop.len > 0:
    genConfig["stopSequences"] = %opts.stop

  if genConfig.len > 0:
    result["generationConfig"] = genConfig

  # Gemini API expects `tools` to be a JSON ARRAY of tool declaration bundles
  if not toolsSchema.isNil and toolsSchema.kind == JArray and toolsSchema.len > 0:
    var funcDecls = newJArray()
    for t in toolsSchema:
      funcDecls.add(%*{
        "name": t["function"]["name"],
        "description": t["function"]["description"],
        "parameters": t["function"]["parameters"]
      })
    result["tools"] = %*[{"functionDeclarations": funcDecls}]

proc parseGeminiUsage*(jsonResp: JsonNode): TokenUsage =
  let metadata = jsonResp{"usageMetadata"}
  if metadata == nil or metadata.kind != JObject:
    return
  var present: set[UsageCounter]
  template readCount(key: string, counter: UsageCounter, field: untyped) =
    let value = metadata{key}
    if value != nil and value.kind == JInt and value.getBiggestInt in 0'i64 .. int.high.int64:
      result.field = value.getInt
      present.incl(counter)
  readCount("promptTokenCount", ucInput, promptTokens)
  readCount("candidatesTokenCount", ucOutput, completionTokens)
  readCount("totalTokenCount", ucTotal, totalTokens)
  readCount("cachedContentTokenCount", ucCache, cacheTokens)
  readCount("thoughtsTokenCount", ucReasoning, reasoningTokens)
  if present != {}:
    result.isReported = true
    result.counterPresence = some(present)

proc parseGeminiResponse*(jsonResp: JsonNode, toolIndexOffset: int = 0): Message =
  result = Message(
    role: Role.Assistant,
    content: "",
    usage: parseGeminiUsage(jsonResp)
  )

  var tcIdx = toolIndexOffset
  if jsonResp.hasKey("candidates") and jsonResp["candidates"].kind == JArray and jsonResp["candidates"].len > 0:
    let cand = jsonResp["candidates"][0]
    result.finishReason = cand{"finishReason"}.getStr()
    if cand.hasKey("content") and cand["content"].hasKey("parts") and cand["content"]["parts"].kind == JArray:
      for p in cand["content"]["parts"]:
        if p.hasKey("text") and p["text"].kind == JString:
          result.content.add(p["text"].getStr())
        if p.hasKey("functionCall") and p["functionCall"].kind == JObject:
          let fc = p["functionCall"]
          let fnName = fc{"name"}.getStr("")
          let fnArgs = if fc.hasKey("args"): $fc["args"] else: "{}"
          result.toolCalls.add(ToolCall(
            id: "gemini_" & $tcIdx & "_" & fnName,
            name: fnName,
            arguments: fnArgs
          ))
          inc tcIdx

# =============================================================================
# Network Methods
# =============================================================================

proc geminiHeaders(provider: GeminiProvider): seq[(string, string)] =
  @[
    ("Content-Type", "application/json"),
    ("x-goog-api-key", provider.apiKey)
  ]

method resolvedModel*(provider: GeminiProvider): string =
  provider.model

method nativeSchemaIssue*(provider: GeminiProvider, schema: JsonNode, streaming = false): string =
  # Conservative subset of the responseSchema encoding used by this adapter.
  if schema{"type"}.kind != JString or schema{"type"}.getStr == "null":
    return "gemini_single_type_required"
  if schema.hasKey("additionalProperties"): return "gemini_closed_schema_unsupported"
  if schema.hasKey("enum"):
    for member in schema["enum"]:
      if member.kind != JString: return "gemini_string_enum_required"
  if schema.hasKey("properties"):
    for _, child in schema["properties"]:
      let issue = provider.nativeSchemaIssue(child)
      if issue.len > 0: return issue
  if schema.hasKey("items"): return provider.nativeSchemaIssue(schema["items"])
  ""

method providerKind*(provider: GeminiProvider): string =
  "Gemini"

method generate*(
  provider: GeminiProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  let client = newHttpCompatClient()
  defer: client.close()

  let opts = snapshotGenerationOptions(requestOptions)
  let body = buildGeminiRequestBody(messages, toolsSchema, forceJson, opts)
  let cleanBase = provider.baseUrl.strip(chars = {'/'})
  let apiUrl = fmt"{cleanBase}/models/{provider.model}:generateContent"

  let response = await client.postWithRetry(
    apiUrl,
    $body,
    headers = provider.geminiHeaders(),
    timeoutMs = opts.timeoutMs,
    maxRetries = opts.maxRetries,
    attemptObserver = opts.attemptObserver,
    sendRegistry = (if opts.sendRegistry != nil: opts.sendRegistry else: provider.sendRegistry),
    sendId = newProviderSendId("gem")
  )

  if response.is2xx:
    return parseGeminiResponse(parseJson(response.body))
  else:
    raise newException(ValueError, fmt"Gemini Error: HTTP {response.code} - {response.body}")

method generate*(
  provider: GeminiProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  let opts = snapshotGenerationOptions(provider.options)
  return await generate(provider, messages, toolsSchema, forceJson, opts)

method generateStream*(
  provider: GeminiProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  let client = newHttpCompatClient()
  defer: client.close()

  let opts = snapshotGenerationOptions(requestOptions)
  let body = buildGeminiRequestBody(messages, toolsSchema, forceJson, opts)
  let cleanBase = provider.baseUrl.strip(chars = {'/'})
  let apiUrl = fmt"{cleanBase}/models/{provider.model}:streamGenerateContent?alt=sse"

  var accContent = ""
  var accTools: seq[ToolCall] = @[]
  var accUsage = TokenUsage()
  var finishReason = ""

  proc handleEvent(dataPayload: string): Future[void] {.async.} =
    let partial = parseGeminiResponse(parseJson(dataPayload), toolIndexOffset = accTools.len)
    if partial.finishReason.len > 0:
      finishReason = partial.finishReason
    # Usage metadata describes this request cumulatively, including a reported zero.
    if partial.usage.isReported:
      accUsage = partial.usage
    if partial.content.len > 0:
      accContent.add(partial.content)
      if onChunk != nil:
        await onChunk(partial.content)
    for tc in partial.toolCalls:
      accTools.add(tc)

  let streamRegistry = if opts.sendRegistry != nil: opts.sendRegistry else: provider.sendRegistry
  let response = await client.postSseStream(
    apiUrl,
    $body,
    onData = handleEvent,
    headers = provider.geminiHeaders(),
    timeoutMs = opts.timeoutMs,
    attemptObserver = opts.attemptObserver,
    cancellation = opts.cancellation,
    sendRegistry = streamRegistry,
    sendId = newProviderSendId("gem_sse")
  )

  if not response.is2xx:
    raise newException(ValueError, fmt"Gemini Streaming Error: HTTP {response.code} - {response.body}")

  # Transport EOF is not a Gemini candidate completion. A missing finishReason
  # after a 2xx SSE body means the progressive turn is incomplete.
  if finishReason.strip().len == 0:
    return Message(
      role: Role.Assistant,
      content: accContent,
      toolCalls: accTools,
      usage: accUsage,
      finishReason: "",
      protocol: "gemini_sse_incomplete"
    )

  return Message(
    role: Role.Assistant,
    content: accContent,
    toolCalls: accTools,
    usage: accUsage,
    finishReason: finishReason,
    protocol: "gemini.generateContent"
  )

method generateStream*(
  provider: GeminiProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  let opts = snapshotGenerationOptions(provider.options)
  return await generateStream(provider, messages, onChunk, toolsSchema, forceJson, opts)

method getEmbedding*(provider: GeminiProvider, text: string, requestOptions: GenerationOptions): Future[seq[float]] {.async.} =
  let client = newHttpCompatClient()
  defer: client.close()

  let opts = snapshotGenerationOptions(requestOptions)
  let body = %*{
    "model": "models/text-embedding-004",
    "content": {"parts": [{"text": text}]}
  }
  let cleanBase = provider.baseUrl.strip(chars = {'/'})
  let apiUrl = fmt"{cleanBase}/models/text-embedding-004:embedContent"

  let response = await client.postWithRetry(
    apiUrl,
    $body,
    headers = provider.geminiHeaders(),
    timeoutMs = opts.timeoutMs,
    maxRetries = opts.maxRetries,
    attemptObserver = opts.attemptObserver,
    sendRegistry = (if opts.sendRegistry != nil: opts.sendRegistry else: provider.sendRegistry),
    sendId = newProviderSendId("gem")
  )

  if response.is2xx:
    let jsonResp = parseJson(response.body)
    var embedding: seq[float] = @[]
    for val in jsonResp["embedding"]["values"]:
      embedding.add(val.getFloat())
    return embedding
  else:
    raise newException(ValueError, fmt"Gemini Embedding API Error: HTTP {response.code} - {response.body}")

method getEmbedding*(provider: GeminiProvider, text: string): Future[seq[float]] {.async.} =
  return await provider.getEmbedding(text, snapshotGenerationOptions(provider.options))

method supportsVision*(provider: GeminiProvider): bool =
  return true

method knownContextTokens*(provider: GeminiProvider): int =
  return 1_000_000

method getMaxContextTokens*(provider: GeminiProvider): Future[int] {.async.} =
  return provider.knownContextTokens()

method setBaseUrl*(provider: GeminiProvider, url: string) =
  validateBaseUrl(url)
  if provider.lockModel and provider.baseUrl != url.strip(chars = {'/'}):
    raise newException(ValueError, "lockModel cannot establish model identity at a new endpoint; retain the server URL.")
  provider.baseUrl = url.strip(chars = {'/'})

method setApiKey*(provider: GeminiProvider, key: string) =
  provider.apiKey = key

method setModel*(provider: GeminiProvider, model: string) =
  validateModelId(model)
  if provider.lockModel and model != provider.model:
    raise newException(ValueError, "model choice is locked by lockModel; retain the active model.")
  provider.model = model

method copyWithModel*(provider: GeminiProvider, model: string): LLMProvider =
  var candidate: GeminiProvider
  new(candidate)
  candidate[] = provider[]
  candidate.options = snapshotGenerationOptions(provider.options)
  candidate.setModel(model)
  return candidate

method sameModelSelection*(provider: GeminiProvider, candidate: LLMProvider): bool =
  candidate of GeminiProvider and provider.providerKind() == candidate.providerKind() and
    provider.baseUrl == GeminiProvider(candidate).baseUrl and
    provider.resolvedModel() == candidate.resolvedModel()

method modelSelectionId*(provider: GeminiProvider): string =
  sha256Hex(provider.providerKind() & "\0" & provider.baseUrl & "\0" & provider.resolvedModel())
