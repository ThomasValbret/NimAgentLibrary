## Optional real LOCAL campaign; credentials and remote endpoints are never used.
import std/[os, options, json, strutils]
import nimagent
var effects = 0
llmTool "Adds two integers and returns their sum":
  proc add(a, b: int): int =
    inc effects
    return a + b

let mode = paramStr(1)
let baseUrl = getEnv("NIMAGENT_LOCAL_CAMPAIGN_URL")
let dataDir = getEnv("NIMAGENT_LOCAL_CAMPAIGN_DATA")
let store = newFileStorageBackend(dataDir, "local-campaign")
let firstModel = "qwen2.5-coder:7b"
let nextModel = "qwen2.5-coder:3b"
var p: LLMProvider
if mode == "seed":
  p = newOpenAIProvider(apiKey = "local", baseUrl = baseUrl & "/v1", model = firstModel)
else:
  p = newOllamaProvider(baseUrl = baseUrl, model = nextModel, numCtx = 4096)
p.options.maxTokens = some(128)
p.options.maxRetries = 0
p.options.timeoutMs = 60_000
p.options.temperature = some(0.0)
let a = newAgent(p, tools = [addTool()], storage = store,
  config = AgentConfig(enableTracing: false, maxContextTokens: 4096, maxSteps: 3,
    maxProviderSends: 8, maxProviderPosts: 8))
let captures = newExchangeCaptureStore(getEnv("NIMAGENT_LOCAL_CAMPAIGN_CAPTURE"))
a.journal.attachExchangeCapture(captures)
setProviderExchangeCapture(proc(attemptId, requestBody, responseBody: string,
    httpCode: int, outcome: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), attemptId, requestBody,
    responseBody, httpCode, sessionId = providerCaptureSessionId(),
    outcome = (if outcome == ecoUnknown: "unknown" else: "sent")))
let before = a.session.providerPosts.reservedCount
var replies = newJArray()
proc inspect(reply: RunResult) =
  var actions = newJArray()
  for action in a.toolActions(reply):
    actions.add(%*{"tool": action.toolName, "state": $action.state})
  replies.add(%*{"run_id": reply.runId, "status": $reply.status, "text": reply.text,
    "code": reply.code, "message": reply.message, "actions": actions,
    "usage_reported": reply.usage.isReported, "prompt_tokens": reply.usage.promptTokens,
    "completion_tokens": reply.usage.completionTokens})
  doAssert reply.status == rsCompleted, $reply.status & " " & reply.code & " " & reply.message

if mode == "seed":
  let reply = a.runSync("No tool has run yet. Invoke the add API function with a=20 and b=22; do not describe a call in text. Then report the actual tool result.")
  inspect(reply)
  doAssert effects == 1, "The real model did not execute exactly one add tool"
  doAssert a.toolActions(reply).len == 1 and a.toolActions(reply)[0].state == asCompleted
  let sessionId = a.session.sessionId
  let entries = a.session.entries.len
  let next = newOllamaProvider(baseUrl = baseUrl, model = nextModel, numCtx = 4096)
  next.options = snapshotGenerationOptions(p.options)
  a.setProvider(next)
  doAssert a.session.sessionId == sessionId and a.session.entries.len == entries
  inspect(a.runSync("Without calling any tool, repeat the numerical result of the previous add call."))
  doAssert effects == 1, "Unexpected additional tool execution after switching"
else:
  doAssert before >= 3, "Session request allowance was reset"
  inspect(a.runSync("Without calling any tool, recall the earlier add result. Answer only the number."))
  doAssert effects == 0, "Completed tool was executed again after process resume"
var tools = newJArray()
for message in a.memory.messages:
  if message.role == Role.Tool:
    doAssert message.content == "42"
    tools.add(%*{"name": message.toolName, "result": message.content})
doAssert tools.len == 1
clearProviderExchangeCapture()
echo "CAMPAIGN ", $(%*{"mode": mode, "session_id": a.session.sessionId,
  "replies": replies, "tools": tools, "effects_in_process": effects,
  "reserved_before": before, "reserved_after": a.session.providerPosts.reservedCount,
  "effective_model": a.config.model, "post_ceiling": a.config.maxProviderPosts})
store.close()
