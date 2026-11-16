## LLM Provider for LM Studio
## LM Studio exposes an OpenAI-compatible API (typically on http://localhost:1234/v1).

import std/strutils
import ../core/config
import ./base
import ./openai_compatible

type
  LMStudioProvider* = ref object of OpenAIProvider

proc newLMStudioProvider*(
  baseUrl: string = getLMStudioHost(),
  model: string = "local-model",
  apiKey: string = "",
  lockProvider: bool = false,
  lockModel: bool = false
): LMStudioProvider =
  validateModelId(model)
  validateBaseUrl(baseUrl)
  let cleanUrl = baseUrl.strip(chars = {'/'})
  let prefix = if cleanUrl.endsWith("/v1"): "" else: "/v1"
  noteProviderInstantiated()
  LMStudioProvider(
    lockProvider: lockProvider,
    lockModel: lockModel,
    baseUrl: cleanUrl,
    model: model,
    apiKey: apiKey,
    endpointPrefix: prefix,
    embeddingModel: "",
    options: defaultGenerationOptions()
  )

method setBaseUrl*(provider: LMStudioProvider, url: string) =
  validateBaseUrl(url)
  if provider.lockModel and provider.baseUrl != url.strip(chars = {'/'}):
    raise newException(ValueError, "lockModel cannot establish model identity at a new endpoint; retain the server URL.")
  provider.baseUrl = url.strip(chars = {'/'})
  provider.endpointPrefix = if provider.baseUrl.endsWith("/v1"): "" else: "/v1"

method providerKind*(provider: LMStudioProvider): string = "lmstudio"

method knownContextTokens*(provider: LMStudioProvider): int = 0

method copyWithModel*(provider: LMStudioProvider, model: string): LLMProvider =
  var candidate: LMStudioProvider
  new(candidate)
  candidate[] = provider[]
  candidate.options = snapshotGenerationOptions(provider.options)
  candidate.setModel(model)
  return candidate
