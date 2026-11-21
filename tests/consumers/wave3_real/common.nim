## Real qualification consumer; no checkout/internal imports.
## Full journeys require an explicit OpenAI-compatible API campaign
## (NIMAGENT_CAMPAIGN_PROVIDER=openai|api, OPENAI_API_KEY, NIMAGENT_API_MODEL).
## Local/Ollama and OpenRouter are refused; no silent fallback.
import std/[json, options, os, sequtils, strutils]
import nimagent

let mode = paramStr(1)
let root = absolutePath(paramStr(2))
let reportPath = paramStr(3)

proc provider(): LLMProvider =
  when not NimAgentWithOpenAI:
    quit("campaign: compile with -d:nimagentProfile=openai|standard|cli for full journeys", 2)
  else:
    let campaign = getEnv("NIMAGENT_CAMPAIGN_PROVIDER").strip().toLowerAscii()
    if campaign.len == 0:
      quit("campaign: set NIMAGENT_CAMPAIGN_PROVIDER=openai (or api). " &
        "Local/Ollama is not valid for this full journey.", 2)
    if campaign in ["local", "ollama"]:
      quit("campaign: local/Ollama is not valid for this full journey; " &
        "use a calibrated local sub-task recipe instead.", 2)
    if campaign == "openrouter":
      quit("campaign: OpenRouter is outside the authorized campaign unless Quentin explicitly enables it.", 2)
    if campaign notin ["openai", "api"]:
      quit("campaign: unsupported NIMAGENT_CAMPAIGN_PROVIDER=" & campaign & "; use openai or api.", 2)

    let key = getEnv("OPENAI_API_KEY").strip()
    if key.len == 0:
      quit("campaign: OPENAI_API_KEY is required before any provider call.", 2)
    let model = getEnv("NIMAGENT_API_MODEL").strip()
    if model.len == 0:
      quit("campaign: NIMAGENT_API_MODEL is required (no implicit default).", 2)
    if getEnv("OPENROUTER_BASE_URL").strip().len > 0 and getEnv("OPENAI_BASE_URL").strip().len == 0:
      quit("campaign: OPENROUTER_BASE_URL is set without OPENAI_BASE_URL; " &
        "set an explicit OpenAI-compatible OPENAI_BASE_URL or clear the OpenRouter leftover.", 2)
    var baseUrl = getEnv("OPENAI_BASE_URL").strip()
    if baseUrl.len == 0:
      baseUrl = "https://api.openai.com/v1"
    if "openrouter.ai" in baseUrl.toLowerAscii():
      quit("campaign: OpenRouter endpoint is outside the authorized campaign unless Quentin explicitly enables it.", 2)

    try:
      validateModelId(model)
      validateBaseUrl(baseUrl)
      result = newOpenAIProvider(apiKey = key, model = model, baseUrl = baseUrl,
        lockProvider = true, lockModel = true)
    except ValueError as err:
      quit("campaign: invalid API provider configuration: " & err.msg, 2)
    result.options.maxRetries = 0
    result.options.maxTokens = some(parseInt(getEnv("NIMAGENT_API_MAX_TOKENS", "2048")))
    result.options.timeoutMs = parseInt(getEnv("NIMAGENT_API_TIMEOUT_MS", "120000"))
    # Temperature opt-in only (same policy as journey_api_provider).
    let tempRaw = getEnv("NIMAGENT_API_TEMPERATURE").strip()
    if tempRaw.len > 0:
      try:
        result.options.temperature = some(parseFloat(tempRaw))
      except ValueError:
        quit("campaign: NIMAGENT_API_TEMPERATURE must be a float (got " & tempRaw & ")", 2)

proc output(agent: Agent, reply: RunResult): JsonNode =
  result = %*{"status": $reply.status, "text": reply.text, "code": reply.code,
    "message": reply.message, "runId": reply.runId,
    "sessionId": agent.session.sessionId, "pid": getCurrentProcessId(),
    "campaignProvider": getEnv("NIMAGENT_CAMPAIGN_PROVIDER"),
    "resolvedModel": agent.provider.resolvedModel(),
    "reservedPosts": agent.session.providerPosts.reservedCount,
    "reservedInferences": agent.session.providerSends.reservedCount,
    "usageReported": reply.usage.isReported, "inputTokens": reply.usage.promptTokens,
    "outputTokens": reply.usage.completionTokens, "actions": []}
  for action in agent.toolActions(reply):
    result["actions"].add(%*{"tool": action.toolName, "state": $action.state,
      "id": action.actionId, "arguments": action.arguments, "detail": action.detail, "artifactId": action.artifactId})
  if agent.lastContextManifest.isSome:
    result["manifest"] = manifestToJson(agent.lastContextManifest.get())

proc save(node: JsonNode) =
  writeFile(reportPath, pretty(node) & "\n")
  echo "WAVE3 ", node
