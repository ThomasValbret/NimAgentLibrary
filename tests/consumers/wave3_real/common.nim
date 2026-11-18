## Real local qualification consumer; no checkout/internal imports.
import std/[json, options, os, sequtils, strutils]
import nimagent

let mode = paramStr(1)
let root = absolutePath(paramStr(2))
let reportPath = paramStr(3)

proc provider(): OllamaProvider =
  result = newOllamaProvider(baseUrl = getEnv("WAVE3_URL"), model = "llama3.2:latest", temperature = 0.0, numCtx = 8192)
  result.options.maxRetries = 0
  result.options.maxTokens = some(768)
  result.options.timeoutMs = 88_000
  result.options.temperature = some(0.0)

proc output(agent: Agent, reply: RunResult): JsonNode =
  result = %*{"status": $reply.status, "text": reply.text, "code": reply.code,
    "message": reply.message, "runId": reply.runId,
    "sessionId": agent.session.sessionId, "pid": getCurrentProcessId(),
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

