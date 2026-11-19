## Real qualification consumer; no checkout/internal imports.
## Full journeys use NIMAGENT_CAMPAIGN_PROVIDER=openai|api with the intended API
## model. Local/ollama is only for explicit calibrated local campaigns. There is
## no automatic fallback from an unavailable API to a local model.
import std/[json, options, os, sequtils, strutils]
import nimagent

let mode = paramStr(1)
let root = absolutePath(paramStr(2))
let reportPath = paramStr(3)

proc provider(): LLMProvider =
  let campaign = getEnv("NIMAGENT_CAMPAIGN_PROVIDER", "ollama").strip().toLowerAscii()
  case campaign
  of "", "ollama", "local":
    when NimAgentWithOllama:
      # Explicit local campaign only; never a silent substitute for a missing API.
      result = newOllamaProvider(baseUrl = getEnv("WAVE3_URL", "http://127.0.0.1:11434"),
        model = getEnv("NIMAGENT_LOCAL_MODEL", "llama3.2:latest"), temperature = 0.0, numCtx = 8192)
      result.options.maxRetries = 0
      result.options.maxTokens = some(768)
      result.options.timeoutMs = 88_000
      result.options.temperature = some(0.0)
    else:
      quit("local/ollama campaign requires -d:nimagentProfile=ollama|standard|cli", 2)
  of "openai", "api", "openrouter":
    when NimAgentWithOpenAI:
      let key = getEnv("OPENAI_API_KEY").strip()
      if key.len == 0:
        quit("API campaign requires OPENAI_API_KEY; refusing local fallback", 2)
      let model = getEnv("NIMAGENT_API_MODEL", "gpt-4o-mini").strip()
      if model.len == 0:
        quit("API campaign requires NIMAGENT_API_MODEL", 2)
      let baseUrl = getEnv("OPENAI_BASE_URL",
        getEnv("OPENROUTER_BASE_URL", "https://api.openai.com/v1")).strip()
      result = newOpenAIProvider(apiKey = key, model = model, baseUrl = baseUrl,
        lockProvider = true, lockModel = true)
      result.options.maxRetries = 0
      result.options.maxTokens = some(parseInt(getEnv("NIMAGENT_API_MAX_TOKENS", "2048")))
      result.options.timeoutMs = parseInt(getEnv("NIMAGENT_API_TIMEOUT_MS", "120000"))
      result.options.temperature = some(0.0)
    else:
      quit("API campaign requires -d:nimagentProfile=openai|standard|cli", 2)
  else:
    quit("unsupported NIMAGENT_CAMPAIGN_PROVIDER=" & campaign, 2)

proc output(agent: Agent, reply: RunResult): JsonNode =
  result = %*{"status": $reply.status, "text": reply.text, "code": reply.code,
    "message": reply.message, "runId": reply.runId,
    "sessionId": agent.session.sessionId, "pid": getCurrentProcessId(),
    "campaignProvider": getEnv("NIMAGENT_CAMPAIGN_PROVIDER", "ollama"),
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
