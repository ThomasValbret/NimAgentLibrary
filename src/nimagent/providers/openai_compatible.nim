## OpenAI & OpenAI-Compatible Provider
## Base implementation for OpenAI, Ollama (/v1), LM Studio, llama.cpp, vLLM, Groq, etc.

import ../utils/async_compat
import ../utils/json_compat
import ../utils/http_compat
import ./base
import ../messages
import ../core/config
import ../core/run_result
when NimAgentWithUsageCosts:
  import ../runtime/usage_costs
import std/[strformat, strutils, options, math]
import ../utils/digest

type
  AllModelsRouting* = object
    ## AllModels provider eligibility and routing; prices in USD / million tokens.
    order*, only*, ignore*: seq[string]
    allowFallbacks*: Option[bool] ## none = server default
    sortByPrice*: bool
    maxPromptPrice*, maxCompletionPrice*: Option[float]
    zdr*: Option[bool] ## true restricts all routes, including fallbacks

  OpenAIProvider* = ref object of LLMProvider
    chatAccounting*: proc(attemptId: string, request, response: JsonNode) {.closure.}
      ## A nil response reserves a single POST. A successful response settles it.
      ## Exceptions block progress. Transport errors retain the reservation.
    allModelsRoute: JsonNode ## Private, validated routing snapshot; nil for ordinary OpenAI adapters.
    standardServiceTier*: bool ## Request the standard text pricing tier explicitly.
    apiKey*: string
    model*: string
    baseUrl*: string
    endpointPrefix*: string  ## "" when baseUrl already ends with /v1, "/v1" otherwise
    embeddingModel*: string  ## Specific embedding model, or "" to use `model`
    when NimAgentWithUsageCosts:
      usageCosts*: UsageCostEmitter ## Optional runtime usage-cost telemetry emitter (TokenUsage path)

proc resolveEndpointUrl*(provider: OpenAIProvider, path: string): string =
  let cleanBase = provider.baseUrl.strip(chars = {'/'})
  return cleanBase & provider.endpointPrefix & path

proc newOpenAIProvider*(
  apiKey: string = getApiKeyOrDefault("openai"),
  model: string = "gpt-4o-mini",
  baseUrl: string = "https://api.openai.com/v1",
  lockProvider: bool = false,
  lockModel: bool = false
): OpenAIProvider =
  validateModelId(model)
  validateBaseUrl(baseUrl)
  noteProviderInstantiated()
  OpenAIProvider(
    lockProvider: lockProvider,
    lockModel: lockModel,
    apiKey: apiKey,
    model: model,
    baseUrl: baseUrl.strip(chars = {'/'}),
    endpointPrefix: "",
    embeddingModel: "text-embedding-3-small",
    options: defaultGenerationOptions()
  )

proc defaultAllModelsRouting*(): AllModelsRouting =
  ## Prefer privacy by default. Hosts can explicitly opt out.
  AllModelsRouting(zdr: some(true))

proc allModelsRoutingJson*(routing: AllModelsRouting): JsonNode =
  result = newJObject()
  for (key, ids) in [("order", routing.order), ("only", routing.only), ("ignore", routing.ignore)]:
    if ids.len > 0:
      var seen: seq[string]
      for id in ids:
        validateModelId(id)
        let canonical = id.toLowerAscii()
        if canonical in seen:
          raise newException(ValueError, "Duplicate AllModels provider ID in " & key)
        seen.add(canonical)
      result[key] = %ids
  if routing.allowFallbacks.isSome:
    result["allow_fallbacks"] = %routing.allowFallbacks.get()
  if routing.sortByPrice: result["sort"] = %"price"
  var prices = newJObject()
  for (key, price) in [("prompt", routing.maxPromptPrice), ("completion", routing.maxCompletionPrice)]:
    if price.isSome:
      let value = price.get()
      if value.classify in {fcNan, fcInf, fcNegInf} or value < 0:
        raise newException(ValueError, "AllModels price ceilings must be finite and non-negative")
      prices[key] = %value
  if prices.len > 0: result["max_price"] = prices
  if routing.zdr.isSome: result["zdr"] = %routing.zdr.get()

proc newAllModelsProvider*(model: string,
    apiKey: string = getApiKeyOrDefault("allmodels"),
    routing: AllModelsRouting = defaultAllModelsRouting(),
    baseUrl: string = "https://api.allmodels.io/oai",
    lockProvider: bool = false, lockModel: bool = false): OpenAIProvider =
  ## Dedicated Chat Completions adapter over the shared OpenAI transport.
  ## No default model, no inference at construction, no automatic fallback to another service.
  let route = allModelsRoutingJson(routing)
  result = newOpenAIProvider(apiKey, model, baseUrl, lockProvider, lockModel)
  result.allModelsRoute = route
  result.embeddingModel = ""
  result.options.maxRetries = 0 # router itself manages eligible upstream retries

# =============================================================================
# Pure Protocol Serialization & Parsing (Offline-Testable)
# =============================================================================

proc buildOpenAIMessages*(messages: seq[Message]): JsonNode =
  result = newJArray()
  for msg in messages:
    let roleStr = case msg.role
      of Role.System: "system"
      of Role.User: "user"
      of Role.Assistant: "assistant"
      of Role.Tool: "tool"

    var msgJson = newJObject()
    msgJson["role"] = %roleStr

    if msg.parts.len > 0 and msg.protocol == "openai.chat":
      var content = newJArray()
      for part in msg.parts:
        case part.kind
        of pkText: content.add(%*{"type":"text","text":msg.textPart(part)})
        of pkImage:
          if part.offset notin 0..<msg.images.len: raise newException(ValueError,"Invalid image part")
          content.add(%*{"type":"image_url","image_url":{"url":msg.images[part.offset]}})
        of pkTool: discard
      msgJson["content"] = content
    elif msg.images.len > 0:
      var contentArr = newJArray()
      contentArr.add(%*{"type": "text", "text": msg.content})
      for img in msg.images:
        let imgUrl = if img.startsWith("http") or img.startsWith("data:image"): img
                     else: "data:image/jpeg;base64," & img
        contentArr.add(%*{
          "type": "image_url",
          "image_url": {"url": imgUrl}
        })
      msgJson["content"] = contentArr
    else:
      if msg.role == Role.Assistant and msg.content.len == 0 and msg.toolCalls.len > 0:
        msgJson["content"] = newJNull()
      else:
        msgJson["content"] = %msg.content

    if msg.role == Role.Tool:
      msgJson["tool_call_id"] = %msg.toolCallId

    if msg.toolCalls.len > 0:
      var tcArray = newJArray()
      for tc in msg.toolCalls:
        tcArray.add(%*{
          "id": tc.id,
          "type": "function",
          "function": {
            "name": tc.name,
            "arguments": tc.arguments
          }
        })
      msgJson["tool_calls"] = tcArray

    result.add(msgJson)

proc buildOpenAIRequestBody*(
  model: string,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false,
  stream: bool = false,
  opts: GenerationOptions = defaultGenerationOptions(),
  standardServiceTier = false
): JsonNode =
  result = %*{
    "model": model,
    "messages": buildOpenAIMessages(messages)
  }

  if standardServiceTier: result["service_tier"] = %"default"
  if stream:
    result["stream"] = %true

  if opts.temperature.isSome:
    result["temperature"] = %opts.temperature.get()
  if opts.maxTokens.isSome:
    if opts.useMaxCompletionTokens:
      result["max_completion_tokens"] = %opts.maxTokens.get()
    else:
      result["max_tokens"] = %opts.maxTokens.get()
  if opts.topP.isSome:
    result["top_p"] = %opts.topP.get()
  if opts.stop.len > 0:
    result["stop"] = %opts.stop
  let sendsTools = not toolsSchema.isNil and toolsSchema.kind == JArray and toolsSchema.len > 0
  let effort = if sendsTools and opts.openAIToolReasoningEffort.len>0:
    opts.openAIToolReasoningEffort else: opts.reasoningEffort
  if effort.len > 0:
    result["reasoning_effort"] = %effort

  if opts.responseSchema != nil:
    result["response_format"] = %*{
      "type": "json_schema",
      "json_schema": {
        "name": (if opts.schemaName.len > 0: opts.schemaName else: "structured_output"),
        "strict": true,
        "schema": opts.responseSchema
      }
    }
  elif forceJson:
    result["response_format"] = %*{"type": "json_object"}

  if sendsTools:
    result["tools"] = toolsSchema
    result["tool_choice"] = %"auto"

proc buildProviderChatBody*(provider: OpenAIProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson = false, stream = false,
    opts: GenerationOptions = defaultGenerationOptions()): JsonNode =
  result = buildOpenAIRequestBody(provider.model, messages, toolsSchema, forceJson, stream, opts,
    standardServiceTier = provider.standardServiceTier)
  if provider.allModelsRoute != nil:
    result["provider"] = provider.allModelsRoute.copy()
    if stream: result["stream_options"] = %*{"include_usage": true}

proc allModelsServedProvider(provider: OpenAIProvider, response: JsonNode): string =
  if provider.allModelsRoute == nil: return ""
  result = response{"provider"}.getStr()
  if result.len == 0: return # Unknown, never infer from order or only.
  let actual = result.toLowerAscii()
  let route = provider.allModelsRoute
  if route.hasKey("only"):
    var allowed = false
    for id in route["only"]:
      if id.getStr().toLowerAscii() == actual: allowed = true
    if not allowed: raise newException(ValueError, "AllModels reported a provider outside the allowlist")
  if route.hasKey("ignore"):
    for id in route["ignore"]:
      if id.getStr().toLowerAscii() == actual:
        raise newException(ValueError, "AllModels reported an excluded provider")
  if route{"allow_fallbacks"}.getBool(true) == false and route.hasKey("order"):
    var allowed = false
    for id in route["order"]:
      if id.getStr().toLowerAscii() == actual: allowed = true
    if not allowed: raise newException(ValueError, "AllModels reported a provider outside the fixed routing order")

proc parseOpenAIUsage*(jsonResp: JsonNode): TokenUsage =
  if jsonResp.kind == JObject and jsonResp.hasKey("usage") and jsonResp["usage"].kind == JObject:
    let u = jsonResp["usage"]
    let pTok = if u.hasKey("prompt_tokens"): u["prompt_tokens"].getInt() else: 0
    let cTok = if u.hasKey("completion_tokens"): u["completion_tokens"].getInt() else: 0
    let tTok = if u.hasKey("total_tokens"): u["total_tokens"].getInt() else: pTok + cTok
    var cacheTok = 0
    var reasoningTok = 0
    if u.hasKey("prompt_tokens_details") and u["prompt_tokens_details"].kind == JObject:
      cacheTok = u["prompt_tokens_details"]{"cached_tokens"}.getInt(0)
    if u.hasKey("completion_tokens_details") and u["completion_tokens_details"].kind == JObject:
      reasoningTok = u["completion_tokens_details"]{"reasoning_tokens"}.getInt(0)
    if u.hasKey("cache_tokens"):
      cacheTok = u["cache_tokens"].getInt(cacheTok)
    if u.hasKey("reasoning_tokens"):
      reasoningTok = u["reasoning_tokens"].getInt(reasoningTok)
    var present: set[UsageCounter]
    for (field, counter) in [("prompt_tokens", ucInput), ("completion_tokens", ucOutput),
        ("total_tokens", ucTotal), ("cache_tokens", ucCache), ("reasoning_tokens", ucReasoning)]:
      if u{field} != nil and u{field}.kind == JInt: present.incl(counter)
    let cached = u{"prompt_tokens_details", "cached_tokens"}
    if cached != nil and cached.kind == JInt: present.incl(ucCache)
    let reasoning = u{"completion_tokens_details", "reasoning_tokens"}
    if reasoning != nil and reasoning.kind == JInt: present.incl(ucReasoning)
    return TokenUsage(
      promptTokens: pTok,
      completionTokens: cTok,
      totalTokens: tTok,
      cacheTokens: cacheTok,
      reasoningTokens: reasoningTok,
      counterPresence: some(present), isReported: present != {}
    )

proc parseOpenAIRequestId*(jsonResp: JsonNode): string =
  if jsonResp.kind == JObject:
    return jsonResp{"id"}.getStr("")
  return ""

proc parseOpenAIEffectiveModel*(jsonResp: JsonNode, fallback: string): string =
  if jsonResp.kind == JObject:
    let m = jsonResp{"model"}.getStr("")
    if m.len > 0:
      return m
  return fallback

proc assistantMessageToUsageCostsJson(msg: Message): JsonNode =
  result = %*{
    "role": "assistant",
    "content": msg.content,
    "finish_reason": msg.finishReason
  }
  if msg.servedProvider.len > 0: result["provider"] = %msg.servedProvider
  if msg.toolCalls.len > 0:
    var tcs = newJArray()
    for tc in msg.toolCalls:
      tcs.add(%*{
        "id": tc.id,
        "type": "function",
        "function": {"name": tc.name, "arguments": tc.arguments}
      })
    result["tool_calls"] = tcs

proc emitOpenAIUsageCostAttempt(
  provider: OpenAIProvider,
  opts: GenerationOptions,
  status: string,
  usage: TokenUsage,
  providerRequestId: string,
  effectiveModel: string,
  prompt: JsonNode = nil,
  response: JsonNode = nil
) =
  when NimAgentWithUsageCosts:
    if provider == nil or provider.usageCosts == nil:
      return
    let mode = effectiveProviderMode(
      opts.reasoningEffort,
      opts.useMaxCompletionTokens
    )
    discard recordUsageCostAttempt(
      provider.usageCosts,
      provider = (if provider.allModelsRoute != nil: "allmodels" else: "openai-compatible"),
      model = effectiveModel,
      mode = mode,
      status = status,
      providerRequestId = providerRequestId,
      usage = usage,
      prompt = prompt,
      response = response
    )
  else:
    discard provider
    discard opts
    discard status
    discard usage
    discard providerRequestId
    discard effectiveModel
    discard prompt
    discard response

proc extractToolArgString*(argNode: JsonNode): string =
  ## Safely extracts tool arguments whether the server returned a JSON string (OpenAI spec)
  ## or an inline JSON object (certain local servers).
  if argNode == nil or argNode.kind == JNull:
    return "null"
  elif argNode.kind == JString:
    return argNode.getStr()
  else:
    return $argNode

proc parseOpenAIChatResponse*(jsonResp: JsonNode): Message =
  if jsonResp.hasKey("error") and jsonResp["error"].kind == JObject:
    let errMsg = jsonResp["error"]{"message"}.getStr($jsonResp["error"])
    raise newException(ValueError, "OpenAI-compatible API error: " & errMsg)

  let choice0 = jsonResp["choices"][0]
  let replyMsg = choice0["message"]
  checkAssistantRole(replyMsg)
  result = Message(protocol:"openai.chat",
    role: Role.Assistant,
    content: "",
    usage: parseOpenAIUsage(jsonResp),
    finishReason: choice0{"finish_reason"}.getStr("")
  )

  if replyMsg.hasKey("content") and replyMsg["content"].kind == JString:
    result.content = replyMsg["content"].getStr()
  elif replyMsg{"content"} != nil and replyMsg["content"].kind == JArray:
    for part in replyMsg["content"]:
      case part{"type"}.getStr
      of "text": result.addTextPart(part["text"].getStr)
      of "image_url": result.addImagePart(part["image_url"]["url"].getStr)
      else: raise newException(ValueError,"Unsupported assistant content block")

  if replyMsg.hasKey("tool_calls") and replyMsg["tool_calls"].kind == JArray:
    for tc in replyMsg["tool_calls"]:
      if tc.kind != JObject or (tc.hasKey("type") and tc["type"].getStr != "function") or
          tc{"function"} == nil or tc["function"].kind != JObject:
        raise newException(ValueError,"Unsupported Chat Completions tool call")
      let fnNode = tc["function"]
      result.toolCalls.add(ToolCall(
        id: tc{"id"}.getStr(""),
        name: fnNode{"name"}.getStr(""),
        arguments: extractToolArgString(fnNode{"arguments"})
      ))

proc applyOpenAISseDelta*(
  payload: string,
  accContent: var string,
  accTools: var seq[ToolCall],
  accUsage: var TokenUsage,
  accFinishReason: var string
): string =
  ## Parses one SSE `data:` JSON payload, updates accumulators, and returns any text delta.
  ## Propagates the latest non-empty `finish_reason` from choices (including the terminal event).
  result = ""
  if payload.len == 0 or payload == "[DONE]":
    return

  let ev = parseJson(payload)
  let u = parseOpenAIUsage(ev)
  if u.isReported:
    accUsage = u

  if not ev.hasKey("choices") or ev["choices"].kind != JArray or ev["choices"].len == 0:
    return

  let choice = ev["choices"][0]
  if choice.hasKey("finish_reason") and choice["finish_reason"].kind == JString:
    let fr = choice["finish_reason"].getStr()
    if fr.len > 0:
      accFinishReason = fr

  if not choice.hasKey("delta") or choice["delta"].kind != JObject:
    return

  let delta = choice["delta"]
  if delta.hasKey("content") and delta["content"].kind == JString:
    let chunk = delta["content"].getStr()
    accContent.add(chunk)
    result = chunk

  if delta.hasKey("tool_calls") and delta["tool_calls"].kind == JArray:
    for tcDelta in delta["tool_calls"]:
      let idx = if tcDelta.hasKey("index"): tcDelta["index"].getInt() else: 0
      while accTools.len <= idx:
        accTools.add(ToolCall(id: "", name: "", arguments: ""))

      if tcDelta.hasKey("id") and tcDelta["id"].kind == JString:
        accTools[idx].id = tcDelta["id"].getStr()

      if tcDelta.hasKey("function") and tcDelta["function"].kind == JObject:
        let fn = tcDelta["function"]
        if fn.hasKey("name") and fn["name"].kind == JString:
          accTools[idx].name.add(fn["name"].getStr())
        if fn.hasKey("arguments") and fn["arguments"].kind == JString:
          accTools[idx].arguments.add(fn["arguments"].getStr())

proc applyOpenAISseDelta*(
  payload: string,
  accContent: var string,
  accTools: var seq[ToolCall],
  accUsage: var TokenUsage
): string =
  ## Backward-compatible overload (finish reason discarded).
  var ignored = ""
  result = applyOpenAISseDelta(payload, accContent, accTools, accUsage, ignored)

# =============================================================================
# Network Methods
# =============================================================================

proc authHeaders(provider: OpenAIProvider): seq[(string, string)] =
  result = @[("Content-Type", "application/json")]
  if provider.apiKey.len > 0:
    result.add(("Authorization", "Bearer " & provider.apiKey))

method resolvedModel*(provider: OpenAIProvider): string =
  provider.model

method reasoningEfforts*(provider: OpenAIProvider): seq[string] = @["low", "medium", "high"]

method nativeSchemaIssue*(provider: OpenAIProvider, schema: JsonNode, streaming = false): string =
  if schema{"type"}.getStr != "object": return "strict_object_root_required"
  proc check(node: JsonNode): string =
    let kind = node{"type"}
    var objectType = kind.getStr == "object"
    var arrayType = kind.getStr == "array"
    if kind.kind == JArray:
      for t in kind:
        objectType = objectType or t.getStr == "object"
        arrayType = arrayType or t.getStr == "array"
    if objectType:
      let props = node{"properties"}
      if props == nil or node{"additionalProperties"}.getBool(true):
        return "strict_closed_object_required"
      let required = node{"required"}
      # Structural preflight already proves uniqueness and membership.
      if required == nil or props.len != required.len:
        return "strict_all_properties_required"
      for _, child in props:
        let issue = check(child)
        if issue.len > 0: return issue
    if arrayType:
      if node{"items"} == nil: return "strict_items_required"
      return check(node["items"])
  check(schema)

method providerKind*(provider: OpenAIProvider): string =
  if provider.allModelsRoute != nil: "AllModels" else: "OpenAICompatible"

method supportsProgressiveTransmission*(provider: OpenAIProvider): bool =
  ## Accounted Chat Completions cover non-streaming POSTs only.
  provider.chatAccounting == nil

method progressiveRefusalReason*(provider: OpenAIProvider): string =
  if provider.chatAccounting != nil:
    "openai_chat_accounting_non_streaming"
  else:
    ""

method generate*(
  provider: OpenAIProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  let client = newHttpCompatClient(followRedirects = provider.chatAccounting == nil and provider.allModelsRoute == nil)
  defer: client.close()

  let opts = snapshotGenerationOptions(requestOptions)
  let headers = provider.authHeaders()
  let body = provider.buildProviderChatBody(messages, toolsSchema, forceJson, stream = false, opts = opts)
  let apiUrl = provider.resolveEndpointUrl("/chat/completions")
  let promptNode =
    if body.hasKey("messages"): body["messages"]
    else: newJNull()

  let sendId = newProviderSendId("oai")
  var recorded = false
  try:
    if provider.chatAccounting != nil:
      if opts.maxRetries != 0:
        raise newException(ValueError, "Accounted Chat Completions requires zero retries")
      provider.chatAccounting(sendId, body, nil)
    let response = await client.postWithRetry(
      apiUrl,
      $body,
      headers = headers,
      timeoutMs = opts.timeoutMs,
      maxRetries = opts.maxRetries,
      attemptObserver = opts.attemptObserver,
      sendRegistry = (if opts.sendRegistry != nil: opts.sendRegistry else: provider.sendRegistry),
      sendId = sendId
    )

    if response.is2xx:
      let jsonResp = parseJson(response.body)
      if provider.chatAccounting != nil:
        provider.chatAccounting(sendId, body, jsonResp)
      var msg = parseOpenAIChatResponse(jsonResp)
      msg.servedProvider = provider.allModelsServedProvider(jsonResp)
      emitOpenAIUsageCostAttempt(
        provider,
        opts = opts,
        status = "ok",
        usage = msg.usage,
        providerRequestId = parseOpenAIRequestId(jsonResp),
        effectiveModel = parseOpenAIEffectiveModel(jsonResp, provider.model),
        prompt = promptNode,
        response = assistantMessageToUsageCostsJson(msg)
      )
      recorded = true
      return msg
    else:
      emitOpenAIUsageCostAttempt(
        provider,
        opts = opts,
        status = "error",
        usage = TokenUsage(),
        providerRequestId = "",
        effectiveModel = provider.model,
        prompt = promptNode,
        response = %*{"error": "http_error", "code": response.code}
      )
      recorded = true
      if provider.chatAccounting != nil:
        raise newException(ValueError, fmt"Accounted API request failed with HTTP {response.code}")
      raise newException(ValueError, fmt"API Error: HTTP {response.code} - {response.body}")
  except ProviderSendExhaustedError:
    raise
  except CatchableError:
    if not recorded:
      emitOpenAIUsageCostAttempt(
        provider,
        opts = opts,
        status = "error",
        usage = TokenUsage(),
        providerRequestId = "",
        effectiveModel = provider.model,
        prompt = promptNode,
        response = %*{"error": "exception"}
      )
    raise

method generate*(
  provider: OpenAIProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  let opts = snapshotGenerationOptions(provider.options)
  return await generate(provider, messages, toolsSchema, forceJson, opts)

method generateStream*(
  provider: OpenAIProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  if provider.chatAccounting != nil:
    raise newException(ValueError, "This provider budget covers non-streaming chat only")
  let client = newHttpCompatClient(followRedirects = provider.allModelsRoute == nil)
  defer: client.close()

  let opts = snapshotGenerationOptions(requestOptions)
  let headers = provider.authHeaders()
  let body = provider.buildProviderChatBody(messages, toolsSchema, forceJson, stream = true, opts = opts)
  let apiUrl = provider.resolveEndpointUrl("/chat/completions")

  var accContent = ""
  var accTools: seq[ToolCall] = @[]
  var accUsage = TokenUsage()
  var accFinishReason = ""
  var servedProvider = ""

  proc handleEvent(dataPayload: string): Future[void] {.async.} =
    if provider.allModelsRoute != nil and dataPayload.len > 0 and dataPayload != "[DONE]":
      let reported = provider.allModelsServedProvider(parseJson(dataPayload))
      if reported.len > 0:
        if servedProvider.len > 0 and servedProvider.toLowerAscii() != reported.toLowerAscii():
          raise newException(ValueError, "AllModels changed reported provider within one stream")
        servedProvider = reported
    let textDelta = applyOpenAISseDelta(dataPayload, accContent, accTools, accUsage, accFinishReason)
    if textDelta.len > 0 and onChunk != nil:
      await onChunk(textDelta)

  let streamRegistry = if opts.sendRegistry != nil: opts.sendRegistry else: provider.sendRegistry
  let promptNode =
    if body.hasKey("messages"): body["messages"]
    else: newJNull()
  var recorded = false
  try:
    let response = await client.postSseStream(
      apiUrl,
      $body,
      onData = handleEvent,
      headers = headers,
      timeoutMs = opts.timeoutMs,
      attemptObserver = opts.attemptObserver,
      cancellation = opts.cancellation,
      sendRegistry = streamRegistry,
      sendId = newProviderSendId("oai_sse")
    )

    if not response.is2xx:
      emitOpenAIUsageCostAttempt(
        provider,
        opts = opts,
        status = "error",
        usage = TokenUsage(),
        providerRequestId = "",
        effectiveModel = provider.model,
        prompt = promptNode,
        response = %*{"error": "http_error", "code": response.code}
      )
      recorded = true
      raise newException(ValueError, fmt"Streaming API Error: HTTP {response.code} - {response.body}")

    # Transport EOF is not an OpenAI turn completion. Missing finish_reason means
    # the progressive turn is incomplete — callers must not execute tool calls.
    if not isOpenAiStreamTurnComplete(accFinishReason):
      emitOpenAIUsageCostAttempt(
        provider,
        opts = opts,
        status = "error",
        usage = accUsage,
        providerRequestId = "",
        effectiveModel = provider.model,
        prompt = promptNode,
        response = %*{"error": "incomplete_stream", "finish_reason": accFinishReason}
      )
      recorded = true
      return Message(
        role: Role.Assistant,
        content: accContent,
        toolCalls: accTools,
        usage: accUsage,
        finishReason: "",
        servedProvider: servedProvider,
        protocol: "openai_sse_incomplete"
      )

    let msg = Message(
      role: Role.Assistant,
      content: accContent,
      toolCalls: accTools,
      usage: accUsage,
      finishReason: accFinishReason,
      servedProvider: servedProvider,
      protocol: "openai_chat_completions_sse"
    )
    emitOpenAIUsageCostAttempt(
      provider,
      opts = opts,
      status = "ok",
      usage = accUsage,
      providerRequestId = "",
      effectiveModel = provider.model,
      prompt = promptNode,
      response = assistantMessageToUsageCostsJson(msg)
    )
    recorded = true
    return msg
  except ProviderSendExhaustedError:
    raise
  except CatchableError:
    if not recorded:
      emitOpenAIUsageCostAttempt(
        provider,
        opts = opts,
        status = "error",
        usage = TokenUsage(),
        providerRequestId = "",
        effectiveModel = provider.model,
        prompt = promptNode,
        response = %*{"error": "exception"}
      )
    raise

method generateStream*(
  provider: OpenAIProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  let opts = snapshotGenerationOptions(provider.options)
  return await generateStream(provider, messages, onChunk, toolsSchema, forceJson, opts)

method getEmbedding*(provider: OpenAIProvider, text: string, requestOptions: GenerationOptions): Future[seq[float]] {.async.} =
  if provider.allModelsRoute != nil:
    raise newException(ValueError, "AllModels LLM adapter does not expose embeddings; attach a separate embedding provider")
  if provider.chatAccounting != nil:
    raise newException(ValueError, "This provider budget covers non-streaming chat only")
  let client = newHttpCompatClient()
  defer: client.close()

  let headers = provider.authHeaders()
  let opts = snapshotGenerationOptions(requestOptions)
  let embModel = if provider.embeddingModel.len > 0: provider.embeddingModel else: provider.model
  let body = %*{
    "model": embModel,
    "input": text
  }
  let apiUrl = provider.resolveEndpointUrl("/embeddings")

  let response = await client.postWithRetry(
    apiUrl,
    $body,
    headers = headers,
    timeoutMs = opts.timeoutMs,
    maxRetries = opts.maxRetries,
    attemptObserver = opts.attemptObserver,
    sendRegistry = (if opts.sendRegistry != nil: opts.sendRegistry else: provider.sendRegistry),
    sendId = newProviderSendId("oai_emb")
  )

  if response.is2xx:
    let jsonResp = parseJson(response.body)
    var embedding: seq[float] = @[]
    for val in jsonResp["data"][0]["embedding"]:
      embedding.add(val.getFloat())
    return embedding
  else:
    raise newException(ValueError, fmt"Embedding API Error: HTTP {response.code} - {response.body}")

# =============================================================================
# Polymorphic Introspection & Runtime Setters
# =============================================================================

method getEmbedding*(provider: OpenAIProvider, text: string): Future[seq[float]] {.async.} =
  return await provider.getEmbedding(text, snapshotGenerationOptions(provider.options))

method isAlive*(provider: OpenAIProvider): Future[bool] {.async.} =
  let client = newHttpCompatClient(followRedirects = provider.allModelsRoute == nil)
  defer: client.close()
  try:
    let response = await client.get(
      provider.resolveEndpointUrl("/models"),
      headers = provider.authHeaders(),
      timeoutMs = 10_000
    )
    return response.is2xx
  except Exception:
    return false

method getAvailableModels*(provider: OpenAIProvider): Future[seq[string]] {.async.} =
  let client = newHttpCompatClient(followRedirects = provider.allModelsRoute == nil)
  defer: client.close()
  try:
    let response = await client.get(
      provider.resolveEndpointUrl("/models"),
      headers = provider.authHeaders(),
      timeoutMs = 15_000
    )
    if not response.is2xx:
      return @[]
    let respJson = parseJson(response.body)
    var models: seq[string] = @[]
    for m in respJson["data"]:
      models.add(m["id"].getStr())
    return models
  except Exception:
    return @[]

method behaviorSettings*(provider: OpenAIProvider): JsonNode =
  result = procCall behaviorSettings(LLMProvider(provider))
  result["standardTier"] = %provider.standardServiceTier
  if provider.allModelsRoute != nil: result["routing"] = provider.allModelsRoute.copy()

method knownContextTokens*(provider: OpenAIProvider): int =
  if provider.allModelsRoute != nil: return 0 # Catalog routes may have different windows.
  let m = provider.model.toLowerAscii()
  if m.contains("gpt-4.1") or m.contains("o3") or m.contains("o4"): return 200_000
  if m.contains("gpt-4o") or m.contains("gpt-4-turbo") or m.contains("o1"): return 128_000
  if m.contains("gpt-4"): return 8192
  if m.contains("gpt-3.5-turbo"): return 16384
  return 0

method getMaxContextTokens*(provider: OpenAIProvider): Future[int] {.async.} =
  let capacity = provider.knownContextTokens()
  return (if capacity > 0: capacity else: 8192) # Legacy operational budget.

method supportsVision*(provider: OpenAIProvider): bool =
  if provider.allModelsRoute != nil: return false # Until explicit route capability is attested.
  let m = provider.model.toLowerAscii()
  return m.contains("gpt-4o") or m.contains("gpt-4.1") or m.contains("vision") or m.contains("o1") or m.contains("o3")

method setBaseUrl*(provider: OpenAIProvider, url: string) =
  validateBaseUrl(url)
  if provider.lockModel and provider.baseUrl != url.strip(chars = {'/'}):
    raise newException(ValueError, "lockModel cannot establish model identity at a new endpoint; retain the server URL.")
  provider.baseUrl = url.strip(chars = {'/'})

method setApiKey*(provider: OpenAIProvider, key: string) =
  provider.apiKey = key

method setModel*(provider: OpenAIProvider, model: string) =
  validateModelId(model)
  if provider.lockModel and model != provider.model:
    raise newException(ValueError, "model choice is locked by lockModel; retain the active model.")
  provider.model = model

method copyWithModel*(provider: OpenAIProvider, model: string): LLMProvider =
  var candidate: OpenAIProvider
  new(candidate)
  candidate[] = provider[]
  candidate.options = snapshotGenerationOptions(provider.options)
  candidate.setModel(model)
  return candidate

method sameModelSelection*(provider: OpenAIProvider, candidate: LLMProvider): bool =
  candidate of OpenAIProvider and provider.providerKind() == candidate.providerKind() and
    provider.baseUrl == OpenAIProvider(candidate).baseUrl and
    provider.resolvedModel() == candidate.resolvedModel() and
    (provider.allModelsRoute == OpenAIProvider(candidate).allModelsRoute)

method modelSelectionId*(provider: OpenAIProvider): string =
  let identity = provider.providerKind() & "\0" & provider.baseUrl & "\0" & provider.resolvedModel()
  if provider.allModelsRoute != nil: sha256Hex(identity & "\0" & $provider.allModelsRoute)
  else: sha256Hex(identity)
