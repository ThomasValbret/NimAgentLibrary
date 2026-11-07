## LLM Provider for Ollama (Local & Ollama Cloud)
## Inherits full OpenAI-compatible chat, tool-calling, streaming, and retry capabilities.

import ../utils/async_compat
import ../utils/json_compat
import std/[strutils, options]
import ../messages
import ../core/config
import ./base
import ./openai_compatible

type
  OllamaProvider* = ref object of OpenAIProvider
    temperature*: float
    maxRetries*: int

const
  OLLAMA_CLOUD_URL* = "https://ollama.com/api"
  OLLAMA_CLOUD_KEY* = ""

proc newOllamaProvider*(
  baseUrl: string = getOllamaHost(),
  model: string = "llama3.2",
  apiKey: string = "",
  temperature: float = 0.7
): OllamaProvider =
  let cleanUrl = baseUrl.strip(chars = {'/'})
  let prefix = if cleanUrl.endsWith("/v1"): "" else: "/v1"
  var opts = defaultGenerationOptions()
  opts.temperature = some(temperature)
  opts.maxRetries = 3
  noteProviderInstantiated()

  OllamaProvider(
    baseUrl: cleanUrl,
    model: model,
    apiKey: apiKey,
    endpointPrefix: prefix,
    embeddingModel: "",
    options: opts,
    temperature: temperature,
    maxRetries: 3
  )

proc syncOllamaOptions(provider: OllamaProvider) =
  provider.options.temperature = some(provider.temperature)
  provider.options.maxRetries = max(0, provider.maxRetries - 1)
  provider.endpointPrefix = if provider.baseUrl.endsWith("/v1"): "" else: "/v1"

method generate*(
  provider: OllamaProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  provider.syncOllamaOptions()
  return await procCall generate(OpenAIProvider(provider), messages, toolsSchema, forceJson)

method generateStream*(
  provider: OllamaProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  provider.syncOllamaOptions()
  return await procCall generateStream(OpenAIProvider(provider), messages, onChunk, toolsSchema, forceJson)

method supportsVision*(provider: OllamaProvider): bool =
  let m = provider.model.toLowerAscii()
  return m.contains("llava") or m.contains("vision") or m.contains("vl") or
         m.contains("moondream") or m.contains("minicpm-v") or m.contains("bakllava")

method getMaxContextTokens*(provider: OllamaProvider): Future[int] {.async.} =
  return 8192

method setBaseUrl*(provider: OllamaProvider, url: string) =
  provider.baseUrl = url.strip(chars = {'/'})
  provider.endpointPrefix = if provider.baseUrl.endsWith("/v1"): "" else: "/v1"
