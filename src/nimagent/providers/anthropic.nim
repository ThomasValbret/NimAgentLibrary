## LLM Provider for Anthropic (Claude 3 / 3.5 / 3.7 / 4)
## Native Messages API (`/v1/messages`) with tool calling, vision, SSE streaming,
## consecutive tool_result merging, and token usage tracking.

import ../utils/async_compat
import ../utils/json_compat
import ../utils/http_compat
import std/[strformat, strutils, options, sha1, tables]
import ./base
import ../messages
import ../core/config

type
  AnthropicProvider* = ref object of LLMProvider
    apiKey*: string
    model*: string
    baseUrl*: string

proc newAnthropicProvider*(
  apiKey: string = getApiKeyOrDefault("anthropic"),
  model: string = "claude-3-5-haiku-latest",
  baseUrl: string = "https://api.anthropic.com",
  lockProvider: bool = false,
  lockModel: bool = false
): AnthropicProvider =
  validateModelId(model)
  validateBaseUrl(baseUrl)
  noteProviderInstantiated()
  AnthropicProvider(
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

proc buildAnthropicRequestBody*(
  model: string,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false,
  stream: bool = false,
  opts: GenerationOptions = defaultGenerationOptions()
): JsonNode =
  var apiMessages = newJArray()
  var systemParts: seq[string] = @[]

  var i = 0
  while i < messages.len:
    let msg = messages[i]
    case msg.role
    of Role.System:
      if msg.content.strip().len > 0:
        systemParts.add(msg.content)
      inc i

    of Role.User:
      if msg.images.len > 0:
        var contentArr = newJArray()
        if msg.content.len > 0:
          contentArr.add(%*{"type": "text", "text": msg.content})
        for img in msg.images:
          var mediaType = "image/jpeg"
          var base64Data = img
          if img.startsWith("data:"):
            let parts = img.split(";")
            if parts.len >= 2:
              mediaType = parts[0].replace("data:", "")
              base64Data = parts[1].replace("base64,", "")
          contentArr.add(%*{
            "type": "image",
            "source": {
              "type": "base64",
              "media_type": mediaType,
              "data": base64Data
            }
          })
        apiMessages.add(%*{"role": "user", "content": contentArr})
      else:
        apiMessages.add(%*{"role": "user", "content": msg.content})
      inc i

    of Role.Assistant:
      if msg.parts.len > 0 and msg.protocol == "anthropic.messages":
        var blocks = newJArray()
        for part in msg.parts:
          case part.kind
          of pkText: blocks.add(%*{"type":"text","text":msg.textPart(part)})
          of pkTool:
            if part.offset notin 0..<msg.toolCalls.len: raise newException(ValueError,"Invalid tool part")
            let call = msg.toolCalls[part.offset]
            blocks.add(%*{"type":"tool_use","id":call.id,"name":call.name,"input":outgoingObjectArguments(call)})
          of pkImage:
            if part.offset notin 0..<msg.images.len: raise newException(ValueError,"Invalid image part")
            let image = msg.images[part.offset]
            let split = image.find(";base64,")
            let source = if image.startsWith("data:") and split >= 5:
                %*{"type":"base64","media_type":image[5..<split],"data":image[split+8..^1]}
              else: %*{"type":"url","url":image}
            blocks.add(%*{"type":"image","source":source})
        apiMessages.add(%*{"role":"assistant","content":blocks})
      elif msg.toolCalls.len > 0:
        var blocks = newJArray()
        if msg.content.len > 0:
          blocks.add(%*{"type": "text", "text": msg.content})
        for tc in msg.toolCalls:
          let parsedArgs = outgoingObjectArguments(tc)
          blocks.add(%*{
            "type": "tool_use",
            "id": tc.id,
            "name": tc.name,
            "input": parsedArgs
          })
        apiMessages.add(%*{"role": "assistant", "content": blocks})
      else:
        apiMessages.add(%*{"role": "assistant", "content": msg.content})
      inc i

    of Role.Tool:
      # Anthropic requires all consecutive tool results for a turn to be grouped
      # inside a single `user` message containing multiple `tool_result` blocks.
      var toolResults = newJArray()
      while i < messages.len and messages[i].role == Role.Tool:
        let tm = messages[i]
        toolResults.add(%*{
          "type": "tool_result",
          "tool_use_id": tm.toolCallId,
          "content": tm.content
        })
        inc i
      apiMessages.add(%*{"role": "user", "content": toolResults})

  if opts.responseSchema != nil:
    systemParts.add("Respond strictly with valid JSON matching this JSON Schema:\n" & $opts.responseSchema)
  elif forceJson:
    systemParts.add("Respond strictly with a valid JSON object and no surrounding markdown.")

  let maxTok = if opts.maxTokens.isSome: opts.maxTokens.get() else: 4096
  result = %*{
    "model": model,
    "max_tokens": maxTok,
    "messages": apiMessages
  }

  if stream:
    result["stream"] = %true

  if systemParts.len > 0:
    result["system"] = %systemParts.join("\n\n")

  if opts.temperature.isSome:
    result["temperature"] = %opts.temperature.get()
  if opts.topP.isSome:
    result["top_p"] = %opts.topP.get()
  if opts.stop.len > 0:
    result["stop_sequences"] = %opts.stop

  if not toolsSchema.isNil and toolsSchema.kind == JArray and toolsSchema.len > 0:
    var anthropicTools = newJArray()
    for t in toolsSchema:
      anthropicTools.add(%*{
        "name": t["function"]["name"],
        "description": t["function"]["description"],
        "input_schema": t["function"]["parameters"]
      })
    result["tools"] = anthropicTools

proc parseAnthropicResponse*(jsonResp: JsonNode): Message =
  checkAssistantRole(jsonResp)
  var usage = TokenUsage()
  if jsonResp.hasKey("usage") and jsonResp["usage"].kind == JObject:
    let u = jsonResp["usage"]
    let inTok = if u.hasKey("input_tokens"): u["input_tokens"].getInt() else: 0
    let outTok = if u.hasKey("output_tokens"): u["output_tokens"].getInt() else: 0
    usage = TokenUsage(isReported: u.hasKey("input_tokens") and u.hasKey("output_tokens"), promptTokens: inTok, completionTokens: outTok, totalTokens: inTok + outTok)

  result = Message(protocol:"anthropic.messages",role: Role.Assistant, content: "", usage: usage, finishReason: jsonResp{"stop_reason"}.getStr)

  if jsonResp.hasKey("content") and jsonResp["content"].kind == JArray:
    for blockNode in jsonResp["content"]:
      let bType = blockNode{"type"}.getStr("")
      if bType == "text":
        result.addTextPart(blockNode{"text"}.getStr(""))
      elif bType == "image":
        let source = blockNode["source"]
        if source{"type"}.getStr == "base64":
          result.addImagePart("data:" & source["media_type"].getStr & ";base64," & source["data"].getStr)
        elif source{"type"}.getStr == "url":
          result.addImagePart(source["url"].getStr)
        else: raise newException(ValueError,"Unsupported image source")
      elif bType == "tool_use":
        result.parts.add(MessagePart(kind:pkTool,offset:result.toolCalls.len))
        let argsStr = if blockNode.hasKey("input"): $blockNode["input"] else: "null"
        result.toolCalls.add(ToolCall(
          id: blockNode{"id"}.getStr(""),
          name: blockNode{"name"}.getStr(""),
          arguments: argsStr
        ))
      else: raise newException(ValueError,"Unsupported Anthropic assistant content block")

proc applyAnthropicSseEvent*(
  payload: string,
  accContent: var string,
  accTools: var seq[ToolCall],
  accUsage: var TokenUsage, finish: ptr string = nil,
  blocks: ptr Table[int,int] = nil
): string =
  result = ""
  if payload.len == 0:
    return

  let ev = parseJson(payload)
  let evType = ev{"type"}.getStr("")

  case evType
  of "message_start":
    if ev.hasKey("message") and ev["message"].hasKey("usage"):
      let u = ev["message"]["usage"]
      accUsage.isReported = u.hasKey("input_tokens") and u.hasKey("output_tokens")
      accUsage.promptTokens = u{"input_tokens"}.getInt(0)
      accUsage.completionTokens = u{"output_tokens"}.getInt(0)
      accUsage.totalTokens = accUsage.promptTokens + accUsage.completionTokens
  of "content_block_start":
    if ev.hasKey("content_block") and ev["content_block"]{"type"}.getStr("") == "tool_use":
      let cb = ev["content_block"]
      if blocks != nil:
        let index = ev{"index"}.getInt(-1)
        if index < 0 or blocks[].hasKey(index): raise newException(ValueError,"Invalid tool block index")
        blocks[][index] = accTools.len
      accTools.add(ToolCall(
        id: cb{"id"}.getStr(""),
        name: cb{"name"}.getStr(""),
        arguments: ""
      ))
  of "content_block_delta":
    if ev.hasKey("delta"):
      let d = ev["delta"]
      let dType = d{"type"}.getStr("")
      if dType == "text_delta":
        let chunk = d{"text"}.getStr("")
        accContent.add(chunk)
        result = chunk
      elif dType == "input_json_delta":
        let index = if blocks != nil: blocks[].getOrDefault(ev{"index"}.getInt(-1),-1) else: accTools.high
        if index notin 0..<accTools.len: raise newException(ValueError,"Fragment without matching tool block")
        accTools[index].arguments.add(d{"partial_json"}.getStr(""))
  of "message_delta":
    if finish != nil and ev{"delta","stop_reason"}.getStr.len > 0:
      finish[] = ev["delta"]["stop_reason"].getStr
    if ev.hasKey("usage"):
      let outTok = ev["usage"]{"output_tokens"}.getInt(accUsage.completionTokens)
      accUsage.completionTokens = outTok
      accUsage.totalTokens = accUsage.promptTokens + accUsage.completionTokens
  of "message_stop":
    # Terminal protocol event; callers may also require a non-empty stop_reason.
    if finish != nil and finish[].len == 0:
      # Distinguish "saw message_stop without stop_reason" from total absence by
      # leaving finish empty; generateStream tracks message_stop separately.
      discard
  of "error":
    let errMsg = ev{"error", "message"}.getStr(ev{"message"}.getStr("Anthropic stream error"))
    raise newException(ValueError, "Anthropic stream error: " & errMsg)
  else:
    discard

# =============================================================================
# Network Methods
# =============================================================================

proc anthropicHeaders(provider: AnthropicProvider): seq[(string, string)] =
  @[
    ("x-api-key", provider.apiKey),
    ("anthropic-version", "2023-06-01"),
    ("Content-Type", "application/json")
  ]

method resolvedModel*(provider: AnthropicProvider): string =
  provider.model

method providerKind*(provider: AnthropicProvider): string =
  "Anthropic"

method generate*(
  provider: AnthropicProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  let client = newHttpCompatClient()
  defer: client.close()

  let opts = snapshotGenerationOptions(requestOptions)
  let body = buildAnthropicRequestBody(provider.model, messages, toolsSchema, forceJson, stream = false, opts = opts)
  let apiUrl = provider.baseUrl.strip(chars = {'/'}) & "/v1/messages"

  let response = await client.postWithRetry(
    apiUrl,
    $body,
    headers = provider.anthropicHeaders(),
    timeoutMs = opts.timeoutMs,
    maxRetries = opts.maxRetries,
    attemptObserver = opts.attemptObserver,
    sendRegistry = (if opts.sendRegistry != nil: opts.sendRegistry else: provider.sendRegistry),
    sendId = newProviderSendId("anth")
  )

  if response.is2xx:
    return parseAnthropicResponse(parseJson(response.body))
  else:
    raise newException(ValueError, fmt"Anthropic Error: HTTP {response.code} - {response.body}")

method generate*(
  provider: AnthropicProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  let opts = snapshotGenerationOptions(provider.options)
  return await generate(provider, messages, toolsSchema, forceJson, opts)

method generateStream*(
  provider: AnthropicProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  let client = newHttpCompatClient()
  defer: client.close()

  let opts = snapshotGenerationOptions(requestOptions)
  let body = buildAnthropicRequestBody(provider.model, messages, toolsSchema, forceJson, stream = true, opts = opts)
  let apiUrl = provider.baseUrl.strip(chars = {'/'}) & "/v1/messages"

  var toolBlocks: Table[int,int]
  var stopReason = ""
  var accContent = ""
  var accTools: seq[ToolCall] = @[]
  var accUsage = TokenUsage()
  var openBlocks = 0
  var sawMessageStop = false

  proc handleEvent(dataPayload: string): Future[void] {.async.} =
    # Track block open/close and message_stop for protocol completeness.
    try:
      let ev = parseJson(dataPayload)
      case ev{"type"}.getStr("")
      of "content_block_start":
        inc openBlocks
      of "content_block_stop":
        if openBlocks > 0: dec openBlocks
      of "message_stop":
        sawMessageStop = true
      else:
        discard
    except CatchableError:
      discard
    let deltaText = applyAnthropicSseEvent(dataPayload, accContent, accTools, accUsage, addr stopReason,addr toolBlocks)
    if deltaText.len > 0 and onChunk != nil:
      await onChunk(deltaText)

  let streamRegistry = if opts.sendRegistry != nil: opts.sendRegistry else: provider.sendRegistry
  let response = await client.postSseStream(
    apiUrl,
    $body,
    onData = handleEvent,
    headers = provider.anthropicHeaders(),
    timeoutMs = opts.timeoutMs,
    attemptObserver = opts.attemptObserver,
    sendRegistry = streamRegistry,
    sendId = newProviderSendId("anth_sse")
  )

  if not response.is2xx:
    raise newException(ValueError, fmt"Anthropic Streaming Error: HTTP {response.code} - {response.body}")

  for i in 0 ..< accTools.len:
    if accTools[i].arguments.strip().len == 0:
      accTools[i].arguments = "{}"

  # Transport EOF is not an Anthropic message completion. Require stop_reason,
  # message_stop, and closed content blocks before authorizing tool effects.
  let protocolComplete = stopReason.len > 0 and sawMessageStop and openBlocks == 0
  if not protocolComplete:
    return Message(
      role: Role.Assistant,
      content: accContent,
      toolCalls: accTools,
      usage: accUsage,
      finishReason: "",
      protocol: "anthropic_sse_incomplete"
    )

  return Message(
    role: Role.Assistant,
    content: accContent,
    toolCalls: accTools,
    usage: accUsage, finishReason:stopReason, protocol:"anthropic.messages"
  )

method generateStream*(
  provider: AnthropicProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  let opts = snapshotGenerationOptions(provider.options)
  return await generateStream(provider, messages, onChunk, toolsSchema, forceJson, opts)

method getEmbedding*(provider: AnthropicProvider, text: string): Future[seq[float]] {.async.} =
  raise newException(ValueError, "Anthropic does not offer a native public embedding endpoint. Use OpenAI, Gemini, Ollama, or LlamaCpp for vector memory.")

method supportsVision*(provider: AnthropicProvider): bool =
  return true

method knownContextTokens*(provider: AnthropicProvider): int =
  return 200_000

method getMaxContextTokens*(provider: AnthropicProvider): Future[int] {.async.} =
  return provider.knownContextTokens()

method setBaseUrl*(provider: AnthropicProvider, url: string) =
  validateBaseUrl(url)
  if provider.lockModel and provider.baseUrl != url.strip(chars = {'/'}):
    raise newException(ValueError, "lockModel cannot establish model identity at a new endpoint; retain the server URL.")
  provider.baseUrl = url.strip(chars = {'/'})

method setApiKey*(provider: AnthropicProvider, key: string) =
  provider.apiKey = key

method setModel*(provider: AnthropicProvider, model: string) =
  validateModelId(model)
  if provider.lockModel and model != provider.model:
    raise newException(ValueError, "model choice is locked by lockModel; retain the active model.")
  provider.model = model

method copyWithModel*(provider: AnthropicProvider, model: string): LLMProvider =
  var candidate: AnthropicProvider
  new(candidate)
  candidate[] = provider[]
  candidate.options = snapshotGenerationOptions(provider.options)
  candidate.setModel(model)
  return candidate

method sameModelSelection*(provider: AnthropicProvider, candidate: LLMProvider): bool =
  candidate of AnthropicProvider and provider.providerKind() == candidate.providerKind() and
    provider.baseUrl == AnthropicProvider(candidate).baseUrl and
    provider.resolvedModel() == candidate.resolvedModel()

method modelSelectionId*(provider: AnthropicProvider): string =
  $secureHash(provider.providerKind() & "\0" & provider.baseUrl & "\0" & provider.resolvedModel())
