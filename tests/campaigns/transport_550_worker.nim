## One native SDK generation. Fixtures, episode oracle and tool effects belong to the host.
import std/[json, jsonutils, options, strutils, uri]
import nimagent/messages
import nimagent/providers/[base, ollama]
import nimagent/utils/async_compat

let input = parseJson(stdin.readAll())
let endpoint = input["endpoint"].getStr
let local = parseUri(endpoint)
let port = parseInt(local.port)
doAssert port in 1..65535 and endpoint == "http://127.0.0.1:" & $port & "/api"
let provider = newOllamaProvider(baseUrl = endpoint, model = input["model"].getStr,
  apiKey = input["token"].getStr, temperature = 0, numCtx = 32768)
provider.maxRetries = 1
provider.options.timeoutMs = 121_000
provider.options.maxTokens = some(16384)
if input["noThinking"].getBool:
  provider.options.reasoningEffort = "none"

var history: seq[Message]
for node in input["history"]:
  var msg = Message(role: parseEnum[Role](node["role"].getStr.capitalizeAscii),
    content: node["content"].getStr, toolName: node{"tool_name"}.getStr,
    toolCallId: node{"tool_call_id"}.getStr)
  if node.hasKey("tool_calls"):
    for call in node["tool_calls"]:
      msg.toolCalls.add ToolCall(id: call["id"].getStr, name: call["function"]["name"].getStr,
        arguments: $call["function"]["arguments"])
  history.add(msg)

var telemetry: seq[OllamaTransportEvent]
if input["observe"].getBool:
  provider.transportObserver = proc(event: OllamaTransportEvent) = telemetry.add(event)

var summary = %*{"ok": false}
try:
  let schema = if input["tools"].kind == JNull: nil else: input["tools"]
  let reply = waitFor provider.generate(history, toolsSchema = schema)
  var calls = newJArray()
  for call in reply.toolCalls:
    calls.add(%*{"id": call.id, "type": "function",
      "function": {"name": call.name, "arguments": parseJson(call.arguments)}})
  summary = %*{"ok": true, "content": reply.content, "finish": reply.finishReason, "calls": calls}
except CatchableError:
  discard # HTTP, decode and model text are never written to stderr or persisted.
summary["telemetry"] = toJson(telemetry, ToJsonOptions(enumMode: joptEnumString))
echo $summary
