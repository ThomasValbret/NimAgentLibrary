## Shared constructor for full repair/revision journeys: explicit OpenAI-compatible API only.
## Local/Ollama and OpenRouter are refused here. Calibrated local sub-tasks use a separate recipe.
import std/[os, options, strutils]
import nimagent

proc requireApiJourneyProvider*(purpose: string): LLMProvider =
  ## Build the locked API provider for a complete journey, or quit with a readable error
  ## before any network call. Requires NIMAGENT_CAMPAIGN_PROVIDER=openai|api,
  ## OPENAI_API_KEY, NIMAGENT_API_MODEL, and a coherent OPENAI_BASE_URL (default
  ## https://api.openai.com/v1). No implicit model id.
  when not NimAgentWithOpenAI:
    quit(purpose & ": compile with -d:nimagentProfile=openai|standard|cli for full journeys", 2)
  let campaign = getEnv("NIMAGENT_CAMPAIGN_PROVIDER").strip().toLowerAscii()
  if campaign.len == 0:
    quit(purpose & ": set NIMAGENT_CAMPAIGN_PROVIDER=openai (or api). " &
      "Local/Ollama is not valid for this full journey; use a calibrated local sub-task recipe instead.", 2)
  if campaign in ["local", "ollama"]:
    quit(purpose & ": local/Ollama is not valid for this full journey; " &
      "use examples/example_local_calibrated.nim for bounded local sub-tasks.", 2)
  if campaign == "openrouter":
    quit(purpose & ": OpenRouter is outside the authorized campaign unless Quentin explicitly enables it.", 2)
  if campaign notin ["openai", "api"]:
    quit(purpose & ": unsupported NIMAGENT_CAMPAIGN_PROVIDER=" & campaign & "; use openai or api.", 2)

  let key = getEnv("OPENAI_API_KEY").strip()
  if key.len == 0:
    quit(purpose & ": OPENAI_API_KEY is required before any provider call.", 2)

  let model = getEnv("NIMAGENT_API_MODEL").strip()
  if model.len == 0:
    quit(purpose & ": NIMAGENT_API_MODEL is required (no implicit default).", 2)

  if getEnv("OPENROUTER_BASE_URL").strip().len > 0 and getEnv("OPENAI_BASE_URL").strip().len == 0:
    quit(purpose & ": OPENROUTER_BASE_URL is set without OPENAI_BASE_URL; " &
      "set an explicit OpenAI-compatible OPENAI_BASE_URL or clear the OpenRouter leftover.", 2)

  var baseUrl = getEnv("OPENAI_BASE_URL").strip()
  if baseUrl.len == 0:
    baseUrl = "https://api.openai.com/v1"
  if "openrouter.ai" in baseUrl.toLowerAscii():
    quit(purpose & ": OpenRouter endpoint is outside the authorized campaign unless Quentin explicitly enables it.", 2)

  try:
    validateModelId(model)
    validateBaseUrl(baseUrl)
    result = newOpenAIProvider(apiKey = key, model = model, baseUrl = baseUrl,
      lockProvider = true, lockModel = true)
  except ValueError as err:
    quit(purpose & ": invalid API provider configuration: " & err.msg, 2)
  # Optional sampling lock. Omit by default: gpt-4o-mini @ temperature=0 was observed to
  # emit malformed workEdit JSON then pad to max_tokens (finish_reason=length). Set
  # NIMAGENT_API_TEMPERATURE explicitly when a campaign requires a fixed value.
  let tempRaw = getEnv("NIMAGENT_API_TEMPERATURE").strip()
  if tempRaw.len > 0:
    try:
      result.options.temperature = some(parseFloat(tempRaw))
    except ValueError:
      quit(purpose & ": NIMAGENT_API_TEMPERATURE must be a float (got " & tempRaw & ")", 2)
