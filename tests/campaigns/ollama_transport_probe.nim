## Synthetic, loopback-only SDK consumer for the C08a qualification.
import std/[json, jsonutils, options, os, strutils]
import nimagent
import nimagent/providers/ollama
import nimagent/runtime/journal

let url = paramStr(1)
doAssert url.startsWith("http://127.0.0.1:")
let provider = newOllamaProvider(baseUrl = url, model = "fixture:latest",
  apiKey = paramStr(2), temperature = 0, numCtx = 768)
provider.maxRetries = 1
provider.options.timeoutMs = 3_000
provider.options.maxTokens = some(100)

let probe = parseJson(stdin.readAll())
provider.nativeThink = parseEnum[OllamaThink](probe{"think"}.getStr("otDefault"))
if probe{"effortNone"}.getBool: provider.options.reasoningEffort = "none"
var observations: seq[OllamaTransportEvent]
if probe{"observe"}.getBool:
  provider.transportObserver = proc(event: OllamaTransportEvent) =
    observations.add(event)
    if probe{"observerThrows"}.getBool:
      raise newException(ValueError, "Fixture observer error")

proc projectedUsage(usage: TokenUsage): JsonNode =
  result = %*{"derived_total": usage.totalTokens}
  for (key, counter, value) in [("input", ucInput, usage.promptTokens),
      ("output", ucOutput, usage.completionTokens), ("total", ucTotal, usage.totalTokens),
      ("reasoning", ucReasoning, usage.reasoningTokens), ("cache", ucCache, usage.cacheTokens)]:
    result[key] = if usage.hasCounter(counter): %value else: newJNull()

var summary = %*{}
try:
  case probe{"mode"}.getStr
  of "agent":
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.autoSaveMemory = false
    cfg.truncatedResponseRetries = probe{"retries"}.getInt
    cfg.maxSteps = probe{"steps"}.getInt(8)
    if probe{"reserve"}.getBool: cfg.effortComponents = {ecReserveReport}
    let agent = newAgent(provider, config = cfg, executionMode = emReAct)
    defer: agent.storage.close()
    var effects: seq[string]
    agent.tools.register(Tool(name: "lookup", description: "Read a fixture value",
      schema: %*{"type":"object","properties":{"key":{"type":"string"}},
                "required":["key"],"additionalProperties":false},
      permissions: {tpReadOnly, tpNoNetwork},
      action: proc(args: JsonNode): Future[string] {.async.} =
        let key = args["key"].getStr
        effects.add(key)
        return "observed-" & key))
    let run = agent.runSync("Qualify synthetic transport")
    var toolRequests = 0
    var markerInJournal = false
    for event in agent.journal.events:
      if event.kind == jekToolRequested: inc toolRequests
      if "c08a-fixture-reason" in $event.eventToJson: markerInJournal = true
    summary = %*{"state": $run.status, "code":run.code, "effects": effects,
                 "requests": toolRequests, "reason_leak": markerInJournal}
  else:
    var history = @[userMsg("fixture question")]
    let turns = probe{"turns"}.getInt(1)
    var replies = newJArray()
    for turn in 1..turns:
      let reply = waitFor provider.generate(history)
      replies.add(%*{"finish": reply.finishReason, "content": reply.content,
                     "usage": projectedUsage(reply.usage), "calls": reply.toolCalls})
      history.add(reply)
      if probe{"permuted"}.getBool:
        for i in countdown(reply.toolCalls.high, 0):
          let call = reply.toolCalls[i]
          history.add(toolMsg("observed-" & parseJson(call.arguments)["key"].getStr, call.id, call.name))
      else:
        for call in reply.toolCalls:
          history.add(toolMsg("observed-" & parseJson(call.arguments)["key"].getStr, call.id, call.name))
    summary["replies"] = replies
except CatchableError:
  summary["rejected"] = %true
summary["metadata"] = toJson(observations, ToJsonOptions(enumMode: joptEnumString))
echo $summary
