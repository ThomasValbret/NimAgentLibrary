## LLM Provider for llama.cpp (`llama-server`)
## Enables 100% offline local inference over llama.cpp's OpenAI-compatible endpoint
## plus native `/health` and `/props` introspection.

import ../utils/async_compat
import ../utils/json_compat
import ../utils/http_compat
import std/strutils
import ../core/config
import ./base
import ./openai_compatible

type
  LlamaCppProvider* = ref object of OpenAIProvider
    visionEnabled*: bool

proc newLlamaCppProvider*(
  baseUrl: string = getLlamaCppHost(),
  model: string = "local-model",
  apiKey: string = "",
  visionEnabled: bool = false,
  lockProvider: bool = false,
  lockModel: bool = false
): LlamaCppProvider =
  validateModelId(model)
  validateBaseUrl(baseUrl)
  let cleanUrl = baseUrl.strip(chars = {'/'})
  let prefix = if cleanUrl.endsWith("/v1"): "" else: "/v1"
  noteProviderInstantiated()
  LlamaCppProvider(
    lockProvider: lockProvider,
    lockModel: lockModel,
    baseUrl: cleanUrl,
    model: model,
    apiKey: apiKey,
    endpointPrefix: prefix,
    embeddingModel: "",
    visionEnabled: visionEnabled,
    options: defaultGenerationOptions()
  )

method isAlive*(provider: LlamaCppProvider): Future[bool] {.async.} =
  let client = newHttpCompatClient()
  defer: client.close()
  try:
    let rootUrl = if provider.baseUrl.endsWith("/v1"): provider.baseUrl[0 .. ^4] else: provider.baseUrl
    let response = await client.get(rootUrl & "/health", timeoutMs = 5_000)
    return response.is2xx
  except Exception:
    return false

method getMaxContextTokens*(provider: LlamaCppProvider): Future[int] {.async.} =
  let client = newHttpCompatClient()
  defer: client.close()
  try:
    let rootUrl = if provider.baseUrl.endsWith("/v1"): provider.baseUrl[0 .. ^4] else: provider.baseUrl
    let response = await client.get(rootUrl & "/props", timeoutMs = 5_000)
    if not response.is2xx:
      return 8192
    let respJson = parseJson(response.body)
    if respJson.hasKey("default_generation_settings") and
       respJson["default_generation_settings"].hasKey("n_ctx"):
      return respJson["default_generation_settings"]["n_ctx"].getInt()
    return 8192
  except Exception:
    return 8192

method supportsVision*(provider: LlamaCppProvider): bool =
  return provider.visionEnabled

method setBaseUrl*(provider: LlamaCppProvider, url: string) =
  validateBaseUrl(url)
  if provider.lockModel and provider.baseUrl != url.strip(chars = {'/'}):
    raise newException(ValueError, "lockModel cannot establish model identity at a new endpoint; retain the server URL.")
  provider.baseUrl = url.strip(chars = {'/'})
  provider.endpointPrefix = if provider.baseUrl.endsWith("/v1"): "" else: "/v1"

method providerKind*(provider: LlamaCppProvider): string = "llamacpp"

method knownContextTokens*(provider: LlamaCppProvider): int = 0

method copyWithModel*(provider: LlamaCppProvider, model: string): LLMProvider =
  var candidate: LlamaCppProvider
  new(candidate)
  candidate[] = provider[]
  candidate.options = snapshotGenerationOptions(provider.options)
  candidate.setModel(model)
  return candidate
