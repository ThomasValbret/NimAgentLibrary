## LLM Provider for LM Studio
## LM Studio exposes an OpenAI-compatible API (typically on http://localhost:1234/v1).

import std/strutils
import ./base
import ./openai_compatible

type
  LMStudioProvider* = ref object of OpenAIProvider

proc newLMStudioProvider*(
  baseUrl: string = "http://localhost:1234/v1",
  model: string = "local-model",
  apiKey: string = ""
): LMStudioProvider =
  let cleanUrl = baseUrl.strip(chars = {'/'})
  let prefix = if cleanUrl.endsWith("/v1"): "" else: "/v1"
  LMStudioProvider(
    baseUrl: cleanUrl,
    model: model,
    apiKey: apiKey,
    endpointPrefix: prefix,
    embeddingModel: "",
    options: defaultGenerationOptions()
  )

method setBaseUrl*(provider: LMStudioProvider, url: string) =
  provider.baseUrl = url.strip(chars = {'/'})
  provider.endpointPrefix = if provider.baseUrl.endsWith("/v1"): "" else: "/v1"
