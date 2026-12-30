## Offline Protocol Serialization & SSE Streaming Parser Tests
## Verifies OpenAI-compatible (Ollama/LMStudio/LlamaCpp), Anthropic, and Gemini wire payloads.

import std/[unittest, json, options]
import ../src/nimagent/utils/async_compat
import ../src/nimagent/messages
import ../src/nimagent/utils/http_compat
import ../src/nimagent/providers/[base, openai_compatible, ollama, lmstudio, llamacpp, anthropic, gemini]

suite "Provider Wire Protocols & SSE Parsing (Offline)":

  test "native usage retains explicit zero and absent counters":
    let native = parseOllamaChatResponse(%*{"eval_count": 0, "message": {"content": "ok"}})
    check native.usage.hasCounter(ucOutput)
    check not native.usage.hasCounter(ucInput)
    check not native.usage.hasCounter(ucTotal)
    let partial = parseAnthropicResponse(%*{"usage": {"cache_read_input_tokens": 0}, "content": []})
    check partial.usage.hasCounter(ucCache) and partial.usage.cacheTokens == 0
    check not partial.usage.hasCounter(ucOutput)
    var usage: TokenUsage
    var content: string
    var calls: seq[ToolCall]
    discard applyAnthropicSseEvent("""{"type":"message_start","message":{"usage":{"input_tokens":7,"cache_read_input_tokens":3}}}""", content, calls, usage)
    discard applyAnthropicSseEvent("""{"type":"message_delta","usage":{"output_tokens":0}}""", content, calls, usage)
    check usage.hasCounter(ucInput) and usage.promptTokens == 7
    check usage.hasCounter(ucCache) and usage.cacheTokens == 3
    check usage.hasCounter(ucOutput) and usage.completionTokens == 0
    check not usage.hasCounter(ucTotal)

  test "Ollama forwards schema and only native calls become actions":
    let schema = %*[{"type":"function","function":{"name":"inspect","parameters":{"type":"object"}}}]
    check buildOllamaChatRequestBody("fixture", @[userMsg("inspect")], schema)["tools"] == schema
    let proposal = %*{"name":"inspect","arguments":{}}
    let textReply = parseOllamaChatResponse(%*{"message":{"content": $proposal}})
    check textReply.toolCalls.len == 0
    let native = parseOllamaChatResponse(%*{"message":{"tool_calls":[{"function":proposal}]}})
    check native.toolCalls.len == 1
    check native.toolCalls[0].name == "inspect"

  test "Ollama CPU threads and disabled thinking are opt-in wire options":
    let messages = @[userMsg("offline")]
    let ordinary = buildOllamaChatRequestBody("test",messages)
    check not ordinary.hasKey("think")
    check not ordinary["options"].hasKey("num_thread")
    var options = defaultGenerationOptions()
    options.reasoningEffort = "none"
    let capped = buildOllamaChatRequestBody("test",messages,opts=options,numThreads=1)
    check capped["options"]["num_thread"].getInt == 1
    check capped["think"].kind == JBool and not capped["think"].getBool
    expect ValueError: discard buildOllamaChatRequestBody("test",messages,numThreads= -1)

  test "AllModels route is explicit, validated and preserved across model copies":
    var routing = defaultAllModelsRouting()
    routing.only = @["fixture"]
    routing.order = @["fixture"]
    routing.ignore = @["other"]
    routing.allowFallbacks = some(false)
    routing.sortByPrice = true
    routing.maxPromptPrice = some(1.0)
    routing.maxCompletionPrice = some(3.0)
    let p = newAllModelsProvider(model = "author/model", apiKey = "fixture", routing = routing)
    check p.providerKind() == "AllModels"
    check p.resolveEndpointUrl("/chat/completions") == "https://api.allmodels.io/oai/chat/completions"
    let request = p.buildProviderChatBody(@[userMsg("hello")], stream = true)
    check request["provider"] == %*{"order":["fixture"],"only":["fixture"],"ignore":["other"],
      "allow_fallbacks":false,"sort":"price","max_price":{"prompt":1.0,"completion":3.0},"zdr":true}
    check request["stream_options"]["include_usage"].getBool
    request["provider"]["zdr"] = %false
    routing.only[0] = "changed"
    let copy = OpenAIProvider(p.copyWithModel("author/other"))
    check copy.buildProviderChatBody(@[userMsg("hello")])["provider"]["zdr"].getBool
    check copy.buildProviderChatBody(@[userMsg("hello")])["provider"]["only"][0].getStr == "fixture"
    let weak = newAllModelsProvider(model = p.model, apiKey = "fixture",
      routing = AllModelsRouting(zdr: some(false)))
    check not p.sameModelSelection(weak)
    check p.modelSelectionId() != weak.modelSelectionId()
    check not newOpenAIProvider(apiKey = "fixture").buildProviderChatBody(@[userMsg("hello")]).hasKey("provider")
    expect ValueError: discard waitFor p.getEmbedding("no unsupported request")
    routing.maxPromptPrice = some(-1.0)
    expect ValueError: discard allModelsRoutingJson(routing)
    routing.maxPromptPrice = some(0.0)
    routing.only = @["a", "A"]
    expect ValueError: discard allModelsRoutingJson(routing)

  test "Ollama native think participates in explicit behavior settings":
    let p = newOllamaProvider(baseUrl = "http://127.0.0.1:11434", model = "fixture")
    let defaultSettings = p.behaviorSettings()
    check not defaultSettings.hasKey("nativeThink")
    for mode in [otFalse, otTrue, otLow, otMedium, otHigh]:
      p.nativeThink = mode
      check p.behaviorSettings()["nativeThink"].getStr == $mode
      let copy = OllamaProvider(p.copyWithModel("other-fixture"))
      check copy.nativeThink == mode
      check copy.behaviorSettings()["nativeThink"].getStr == $mode
    p.nativeThink = otDefault
    check p.behaviorSettings() == defaultSettings

  test "standard service tier is opt-in on the OpenAI wire":
    let messages = @[userMsg("hello")]
    check not buildOpenAIRequestBody("fixture", messages).hasKey("service_tier")
    check buildOpenAIRequestBody("fixture", messages, standardServiceTier = true)["service_tier"].getStr == "default"

  test "a refused chat reservation and unsupported operations never reach transport":
    let p = newOpenAIProvider(apiKey = "offline", model = "fixture", baseUrl = "http://127.0.0.1:1")
    var reservations = 0
    p.chatAccounting = proc(id: string, req, resp: JsonNode) =
      inc reservations
      check id.len > 0 and resp == nil and req["model"].getStr == "fixture"
      raise newException(ValueError, "budget exhausted")
    let messages = @[userMsg("fixture")]
    expect ValueError: discard waitFor p.generate(messages)
    check reservations == 0 # default retries are incompatible with a per-request hold
    p.options.maxRetries = 0
    expect ValueError: discard waitFor p.generate(messages)
    check reservations == 1
    expect ValueError: discard waitFor p.getEmbedding("fixture")
    expect ValueError: discard waitFor p.generateStream(messages, nil)
    check reservations == 1

  test "SSE chunk splitter handles arbitrary TCP frame boundaries and CRLF":
    var buf = ""
    let p1 = extractSseDataPayloads(buf, "event: message\r\ndata: {\"part\":1}\r\nda")
    check p1 == @["{\"part\":1}"]
    check buf == "da"

    let p2 = extractSseDataPayloads(buf, "ta: {\"part\":2}\n\ndata: [DONE]\n")
    check p2 == @["{\"part\":2}", "[DONE]"]
    check buf == ""

  test "Local providers inherit OpenAIProvider and resolve /v1 endpoints cleanly":
    let ol = newOllamaProvider(baseUrl = "http://127.0.0.1:11434/", model = "qwen2.5:7b")
    check ol of OpenAIProvider
    check ol.resolveEndpointUrl("/chat/completions") == "http://127.0.0.1:11434/v1/chat/completions"

    let lms = newLMStudioProvider(baseUrl = "http://localhost:1234/v1/", model = "local-model")
    check lms of OpenAIProvider
    check lms.resolveEndpointUrl("/chat/completions") == "http://localhost:1234/v1/chat/completions"

    let lcpp = newLlamaCppProvider(baseUrl = "http://localhost:8080", model = "gguf-model")
    check lcpp of OpenAIProvider
    check lcpp.resolveEndpointUrl("/embeddings") == "http://localhost:8080/v1/embeddings"

  test "explicit OpenAI tool-only effort override applies to both wire modes without mutation":
    let messages = @[userMsg("inspect")]
    let tools = %*[{"type":"function","function":{"name":"inspect","parameters":{"type":"object"}}}]
    var opts = defaultGenerationOptions()
    opts.reasoningEffort = "high"
    opts.useMaxCompletionTokens = true
    opts.maxTokens = some(512)
    for stream in [false,true]:
      check buildOpenAIRequestBody("fixture",messages,tools,stream=stream,opts=opts)["reasoning_effort"].getStr()=="high"
    opts.openAIToolReasoningEffort = "none"
    for stream in [false,true]:
      let body=buildOpenAIRequestBody("fixture",messages,tools,stream=stream,opts=opts)
      check body["reasoning_effort"].getStr()=="none"
      check body["tools"]==tools
      check body["max_completion_tokens"].getInt()==512
      check not body.hasKey("max_tokens")
      check buildOpenAIRequestBody("fixture",messages,stream=stream,opts=opts)["reasoning_effort"].getStr()=="high"
      check buildOpenAIRequestBody("fixture",messages,newJArray(),stream=stream,opts=opts)["reasoning_effort"].getStr()=="high"
    check opts.reasoningEffort=="high"
    check snapshotGenerationOptions(opts).openAIToolReasoningEffort=="none"
    opts.reasoningEffort=""
    check not buildOpenAIRequestBody("fixture",messages,opts=opts).hasKey("reasoning_effort")
    check buildOpenAIRequestBody("fixture",messages,tools,opts=opts)["reasoning_effort"].getStr()=="none"

  test "OpenAI request builder, response parser (inline & string tool args), and SSE delta accumulator":
    var opts = defaultGenerationOptions()
    opts.temperature = some(0.2)
    opts.responseSchema = %*{"type": "object", "properties": {"ok": {"type": "boolean"}}}
    opts.schemaName = "check_schema"

    let msgs = @[
      systemMsg("System rule"),
      userMsg("Hello"),
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[ToolCall(id: "call_1", name: "echo", arguments: """{"message":"hi"}""")]
      ),
      toolMsg("hi", "call_1", "echo")
    ]

    let reqBody = buildOpenAIRequestBody("gpt-4o-mini", msgs, stream = true, opts = opts)
    check reqBody["stream"].getBool() == true
    check reqBody["temperature"].getFloat() == 0.2
    check reqBody["response_format"]["type"].getStr() == "json_schema"
    check reqBody["messages"][2]["content"].kind == JNull
    check reqBody["messages"][3]["tool_call_id"].getStr() == "call_1"

    # Parse response where local server returned object arguments vs string arguments (no double-encoding!)
    let rawInlineResp = parseJson("""{
      "choices": [{
        "message": {
          "role": "assistant",
          "content": null,
          "tool_calls": [{
            "id": "call_99",
            "type": "function",
            "function": {"name": "calculator", "arguments": {"expression": "2+2"}}
          }]
        }
      }],
      "usage": {"prompt_tokens": 12, "completion_tokens": 8, "total_tokens": 20}
    }""")
    let parsedMsg = parseOpenAIChatResponse(rawInlineResp)
    check parsedMsg.toolCalls.len == 1
    check parseJson(parsedMsg.toolCalls[0].arguments)["expression"].getStr() == "2+2"
    check parsedMsg.usage.totalTokens == 20

    # Streamed tool call + content deltas
    var accContent = ""
    var accTools: seq[ToolCall] = @[]
    var accUsage = TokenUsage()

    let d1 = applyOpenAISseDelta("""{"choices":[{"delta":{"content":"Hel"}}]}""", accContent, accTools, accUsage)
    let d2 = applyOpenAISseDelta("""{"choices":[{"delta":{"content":"lo"}}]}""", accContent, accTools, accUsage)
    discard applyOpenAISseDelta("""{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"tc_0","function":{"name":"echo","arguments":"{\"mes"}}]}}]}""", accContent, accTools, accUsage)
    discard applyOpenAISseDelta("""{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"sage\":\"yo\"}"}}]}}],"usage":{"prompt_tokens":5,"completion_tokens":4,"total_tokens":9}}""", accContent, accTools, accUsage)

    check d1 == "Hel" and d2 == "lo"
    check accContent == "Hello"
    check accTools.len == 1
    check accTools[0].id == "tc_0"
    check accTools[0].name == "echo"
    check parseJson(accTools[0].arguments)["message"].getStr() == "yo"
    check accUsage.totalTokens == 9

  test "Anthropic request builder preserves assistant text with tool_use and merges consecutive tool_result":
    let anth = newAnthropicProvider("sk-ant-test")
    check anth.baseUrl == "https://api.anthropic.com"

    let msgs = @[
      systemMsg("Part A"),
      systemMsg("Part B"),
      userMsg("Compute two things"),
      Message(
        role: Role.Assistant,
        content: "Let me calculate both.",
        toolCalls: @[
          ToolCall(id: "tu_1", name: "calc", arguments: """{"expression":"1+1"}"""),
          ToolCall(id: "tu_2", name: "calc", arguments: """{"expression":"2+2"}""")
        ]
      ),
      toolMsg("2", "tu_1", "calc"),
      toolMsg("4", "tu_2", "calc")
    ]

    let body = buildAnthropicRequestBody("claude-3-5-sonnet-latest", msgs)
    check body["system"].getStr() == "Part A\n\nPart B"
    # Expect exactly 3 API messages: user, assistant (text + 2 tool_use), single merged user (2 tool_result)
    check body["messages"].len == 3
    check body["messages"][1]["content"].len == 3
    check body["messages"][1]["content"][0]["type"].getStr() == "text"
    check body["messages"][1]["content"][1]["type"].getStr() == "tool_use"
    check body["messages"][2]["role"].getStr() == "user"
    check body["messages"][2]["content"].len == 2
    check body["messages"][2]["content"][0]["tool_use_id"].getStr() == "tu_1"
    check body["messages"][2]["content"][1]["tool_use_id"].getStr() == "tu_2"

    # Anthropic SSE delta parsing
    var accText = ""
    var accTools: seq[ToolCall] = @[]
    var accUsage = TokenUsage()
    discard applyAnthropicSseEvent("""{"type":"message_start","message":{"usage":{"input_tokens":25,"output_tokens":1}}}""", accText, accTools, accUsage)
    let chunk = applyAnthropicSseEvent("""{"type":"content_block_delta","delta":{"type":"text_delta","text":"Bonjour"}}""", accText, accTools, accUsage)
    discard applyAnthropicSseEvent("""{"type":"content_block_start","content_block":{"type":"tool_use","id":"tu_9","name":"echo"}}""", accText, accTools, accUsage)
    discard applyAnthropicSseEvent("""{"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{\"message\":\"ok\"}"}}""", accText, accTools, accUsage)
    discard applyAnthropicSseEvent("""{"type":"message_delta","usage":{"output_tokens":15}}""", accText, accTools, accUsage)

    check chunk == "Bonjour"
    check accText == "Bonjour"
    check accTools.len == 1 and accTools[0].name == "echo"
    check parseJson(accTools[0].arguments)["message"].getStr() == "ok"
    check accUsage.promptTokens == 25 and accUsage.completionTokens == 15 and accUsage.totalTokens == 40

  test "Gemini request builder wraps tools in JArray, resolves real functionResponse name, and concatenates System":
    let toolsSchema = %*[{
      "type": "function",
      "function": {
        "name": "weatherLookup",
        "description": "Get weather",
        "parameters": {"type": "object", "properties": {"city": {"type": "string"}}}
      }
    }]

    let msgs = @[
      systemMsg("Rule 1"),
      systemMsg("Rule 2"),
      userMsg("Weather in Paris?"),
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[ToolCall(id: "gem_call_0", name: "weatherLookup", arguments: """{"city":"Paris"}""")]
      ),
      # Even if toolName is omitted, buildGeminiRequestBody resolves it via toolCallId map!
      Message(role: Role.Tool, content: "Sunny 22C", toolCallId: "gem_call_0")
    ]

    let body = buildGeminiRequestBody(msgs, toolsSchema = toolsSchema, forceJson = true)
    check body["tools"].kind == JArray
    check body["tools"][0]["functionDeclarations"][0]["name"].getStr() == "weatherLookup"
    check body["systemInstruction"]["parts"][0]["text"].getStr() == "Rule 1\n\nRule 2"
    check body["generationConfig"]["responseMimeType"].getStr() == "application/json"

    let toolTurn = body["contents"][2]
    check toolTurn["role"].getStr() == "user"
    check toolTurn["parts"][0]["functionResponse"]["name"].getStr() == "weatherLookup"

    # Multiple functionCalls in Gemini response get distinct IDs
    let gemRaw = parseJson("""{
      "candidates": [{
        "content": {
          "parts": [
            {"functionCall": {"name": "weatherLookup", "args": {"city": "Paris"}}},
            {"functionCall": {"name": "weatherLookup", "args": {"city": "Lyon"}}}
          ]
        }
      }],
      "usageMetadata": {"promptTokenCount": 10, "candidatesTokenCount": 6, "totalTokenCount": 16}
    }""")
    let parsedGem = parseGeminiResponse(gemRaw)
    check parsedGem.toolCalls.len == 2
    check parsedGem.toolCalls[0].id != parsedGem.toolCalls[1].id
    check parsedGem.usage.totalTokens == 16

  test "Gemini sends only faithfully representable object arguments":
    proc argsOnWire(raw: string): JsonNode =
      let call = ToolCall(id: "call", name: "lookup", arguments: raw)
      let body = buildGeminiRequestBody(@[assistantMsg("", @[call])])
      return body["contents"][0]["parts"][0]["functionCall"]["args"]

    check argsOnWire("{}") == newJObject()
    check argsOnWire("""{"keys":["a","b"]}""") == %*{"keys":["a","b"]}
    for ambiguous in ["", "{", "[]", "null", """{"x":1,"x":2}""", """{"x":1,}"""]:
      expect ValueError: discard argsOnWire(ambiguous)
