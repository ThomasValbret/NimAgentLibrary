## Public SDK client used by the loopback transport and session recovery tests.
import std/[asyncdispatch, json, os]
import nimagent

let providerName = paramStr(1)
let mode = case paramStr(2)
  of "stream": emStream
  of "direct": emDirect
  of "react": emReAct
  else: raise newException(ValueError, "unknown mode")
let endpoint = paramStr(3)
let storage = newFileStorageBackend(paramStr(4), "turn")
let operation = paramStr(5)
var config = defaultConfig()
config.enableTracing = false
config.maxSteps = 3
let provider: LLMProvider =
  if providerName == "gemini": newGeminiProvider("fixture", "fixture", endpoint)
  else: newAnthropicProvider("fixture", "fixture", endpoint)
let agent = newAgent(provider = provider, executionMode = mode, storage = storage, config = config)
var executions = 0
agent.tools.register Tool(name: "record", schema: %*{"type": "object", "properties": {}},
  permissions: defaultSafePermissions(),
  action: proc(args: JsonNode): Future[string] {.async.} =
    inc executions
    return "observed")
case operation
of "inspect-usage":
  var receipt: JsonNode
  for event in agent.journal.events:
    if event.kind == jekInferenceCompleted:
      receipt = tokenUsageToCostsJson(event.usage)
  doAssert receipt != nil
  echo %*{"session": tokenUsageToCostsJson(agent.session.entries[^1].message.usage),
          "journal": receipt}
of "legacy", "ambiguous":
  discard agent.session.appendMessage(userMsg("Earlier request"))
  if operation == "legacy":
    discard agent.session.appendMessage(assistantMsg("Earlier answer"))
  else:
    let call = ToolCall(id: "old-call", name: "record", arguments: """{"x":1,"x":2}""")
    discard agent.session.appendMessage(assistantMsg("", @[call]))
    discard agent.session.appendMessage(toolMsg("Refused", call.id, call.name))
else:
  let outcome = agent.runSync(operation)
  echo %*{"status": $outcome.status, "code": outcome.code, "message": outcome.message,
          "text": outcome.text, "executions": executions,
          "usage": {"reported": outcome.usage.isReported, "input": outcome.usage.promptTokens,
                    "output": outcome.usage.completionTokens, "total": outcome.usage.totalTokens},
          "costs": tokenUsageToCostsJson(outcome.usage)}
