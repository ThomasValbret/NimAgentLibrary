## Manual real-model qualification. Public API; the effect is one local receipt.
import std/[os, options, json, strutils, sequtils]
import nimagent
let folder = getEnv("NIMAGENT_QUALIFICATION_DATA")
let receipt = folder / "tool-receipt.txt"
createDir(folder)
llmTool "Adds two integers and returns their sum":
  proc add(a, b: int): int =
    let f = open(receipt, fmAppend)
    f.writeLine($a & "+" & $b & "=" & $(a + b))
    f.close()
    a + b
let mode = paramStr(1)
let store = newFileStorageBackend(folder / "storage", "real-qualification")
let provider: LLMProvider = if mode == "resume":
  newOpenAIProvider(apiKey = "local", baseUrl = getEnv("NIMAGENT_QUALIFICATION_URL") & "/v1", model = "qwen2.5-coder:3b")
else: nil # The actual documented default Ollama / llama3.2.
let agent = newAgent(provider, tools = [addTool()], storage = store,
  config = AgentConfig(enableTracing: false, maxContextTokens: 4096, maxSteps: 4,
    maxProviderSends: 8, maxProviderPosts: 8))
agent.provider.options.maxTokens = some(128)
agent.provider.options.maxRetries = 0
agent.provider.options.timeoutMs = 180_000
agent.provider.options.temperature = some(0.0)
let capture = newExchangeCaptureStore(folder / "exchanges.jsonl")
agent.journal.attachExchangeCapture(capture)
setProviderExchangeCapture(proc(attemptId, requestBody, responseBody: string,
    httpCode: int, outcome: ExchangeCaptureOutcome) =
  capture.recordExchangeCapture(providerCaptureRunId(), attemptId, requestBody, responseBody,
    httpCode, sessionId = providerCaptureSessionId(), outcome = (if outcome == ecoUnknown: "unknown" else: "sent")))
let before = agent.session.providerPosts.reservedCount
var runs = newJArray()
proc check(reply: RunResult) =
  var actions = newJArray()
  for action in agent.toolActions(reply): actions.add(%*{"tool": action.toolName, "state": $action.state})
  runs.add(%*{"run_id": reply.runId, "status": $reply.status, "text": reply.text,
    "message": reply.message, "code": reply.code, "actions": actions,
    "usage_reported": reply.usage.isReported, "input_tokens": reply.usage.promptTokens,
    "output_tokens": reply.usage.completionTokens})
  echo "RUN ", runs[^1]
  doAssert reply.status == rsCompleted, $reply.status & " " & reply.message
  doAssert "42" in reply.text, reply.text
if mode == "seed":
  check(agent.runSync("Use add to calculate 20 + 22. Call the tool, then give its actual result."))
  doAssert fileExists(receipt) and readFile(receipt).splitLines().filterIt(it.len > 0).len == 1
  let entries = agent.session.entries.len
  agent.setModel("qwen2.5-coder:3b")
  doAssert agent.session.entries.len == entries
  check(agent.runSync("Do not call any tool. State the result of the earlier add tool response."))
  let compatible = newOpenAIProvider(apiKey = "local", baseUrl = getEnv("NIMAGENT_QUALIFICATION_URL") & "/v1", model = "qwen2.5-coder:3b")
  compatible.options = snapshotGenerationOptions(agent.provider.options)
  agent.setProvider(compatible) # Same real Ollama service; adapter/protocol change only.
  check(agent.runSync("Do not call any tool. Recall the actual earlier tool result, as a number."))
else:
  doAssert before >= 4, "Session allowance was reset"
  check(agent.runSync("Do not call any tool. Recall the actual earlier tool result, as a number."))
var results = newJArray()
for message in agent.memory.messages:
  if message.role == Role.Tool:
    doAssert message.content == "42"
    results.add(%*{"name": message.toolName, "result": message.content})
doAssert results.len == 1
let effects = readFile(receipt).splitLines().filterIt(it.len > 0).len
doAssert effects == 1, "Completed tool was repeated"
echo "QUALIFICATION ", $(%*{"mode": mode, "session_id": agent.session.sessionId,
  "runs": runs, "tools": results, "effects": effects, "reserved_before": before,
  "reserved_after": agent.session.providerPosts.reservedCount, "post_ceiling": agent.config.maxProviderPosts})
clearProviderExchangeCapture()
store.close()
