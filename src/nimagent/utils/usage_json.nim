## Optional counter-presence metadata in durable SDK records. Older records
## keep their existing isReported interpretation.
import std/[json, options]
import ../messages

proc storeCounterPresence*(node: JsonNode, usage: TokenUsage) =
  if usage.counterPresence.isSome:
    let fields = newJArray()
    for counter in usage.counterPresence.get: fields.add(%($counter))
    node["reportedCounters"] = fields

proc restoreCounterPresence*(node: JsonNode, usage: var TokenUsage) =
  if node.hasKey("reportedCounters"):
    var present: set[UsageCounter]
    let counters = node["reportedCounters"]
    if counters.kind != JArray:
      raise newException(ValueError, "Invalid usage counter presence")
    for value in counters:
      for counter in UsageCounter:
        if value.getStr == $counter:
          present.incl(counter)
    usage.counterPresence = some(present)

proc storedUsage*(usage: TokenUsage): JsonNode =
  result = %*{"promptTokens": usage.promptTokens, "completionTokens": usage.completionTokens,
              "totalTokens": usage.totalTokens}
  if usage.isReported: result["isReported"] = %true
  if usage.cacheTokens != 0: result["cacheTokens"] = %usage.cacheTokens
  if usage.reasoningTokens != 0: result["reasoningTokens"] = %usage.reasoningTokens
  storeCounterPresence(result, usage)

proc readStoredUsage*(u: JsonNode): TokenUsage =
  if u == nil or u.kind != JObject: return
  result = TokenUsage(promptTokens: u{"promptTokens"}.getInt, completionTokens: u{"completionTokens"}.getInt,
    totalTokens: u{"totalTokens"}.getInt, cacheTokens: u{"cacheTokens"}.getInt,
    reasoningTokens: u{"reasoningTokens"}.getInt, isReported: u{"isReported"}.getBool)
  restoreCounterPresence(u, result)
