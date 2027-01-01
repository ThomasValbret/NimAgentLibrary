## Current public text rates. No metering transport, credentials or background network.
import std/[json, options, os, strutils]
import ../messages
import ../core/runtime
import ../runtime/journal

type
  PriceBook* = object
    date*: string
    models, aliases: JsonNode
  Quote* = object
    source*: string
    input*, output*: float
    cache*: Option[float]
  UsageEstimate* = object
    usd*: float
    priced*, unpriced*, failed*: int
    input*, output*, cache*, reasoning*, total*: int64
    counts*: array[UsageCounter, int]

proc validRate(node: JsonNode): bool =
  node != nil and node.kind in {JInt, JFloat} and node.getFloat(-1) in 0.0..1_000_000.0

proc parsePrices*(raw: string): PriceBook =
  let data = parseJson(raw)
  result.date = data{"date"}.getStr()
  result.models = data{"models"}
  result.aliases = data{"aliases"}
  if result.aliases != nil and result.aliases.kind != JObject: raise newException(ValueError, "Invalid aliases")
  if data{"schema"}.getInt != 1 or data{"unit"}.getStr != "USD/1M" or
      result.date.len != 10 or not result.date.allCharsInSet(Digits + {'-'}) or
      result.models == nil or result.models.kind != JObject or result.models.len == 0:
    raise newException(ValueError, "Invalid price book")
  for family, rows in result.models:
    if rows.kind != JObject or rows.len == 0: raise newException(ValueError, "Missing models")
    for name, row in rows:
      if row.kind != JArray or row.len < 2 or row[0].getStr notin ["models.dev","litellm","allmodels","host"]:
        raise newException(ValueError, "Invalid model")
      var prior = -1
      for i in 1..<row.len:
        let tier = row[i]
        if tier.kind != JArray or tier.len != 4 or tier[0].kind != JInt or
            tier[0].getBiggestInt notin 0'i64..1_000_000_000'i64 or
            tier[0].getInt <= prior or (i == 1 and tier[0].getInt != 0) or
            not validRate(tier[1]) or not validRate(tier[2]) or
            (tier[3].kind != JNull and not validRate(tier[3])):
          raise newException(ValueError, "Invalid price tier")
        prior = tier[0].getInt

proc defaultPricePath*(): string = getConfigDir() / "nimagent" / "prices.json"
const embeddedRates = staticRead("prices.json")
proc bundledPrices*(): PriceBook = parsePrices(embeddedRates)

proc refreshPrices*(book: var PriceBook, path = defaultPricePath()): bool =
  ## A companion job writes atomically. Reject stale, oversized or malformed replacements.
  try:
    if not fileExists(path) or symlinkExists(path) or getFileSize(path) notin 1..4_194_304: return
    let fresh = parsePrices(readFile(path))
    if fresh.date < book.date: return
    book = fresh
    return true
  except CatchableError: discard

proc priceKey(book: PriceBook, family, served: string): string =
  if family != "allmodels": return family
  if served.len == 0: return ""
  let tag = book.aliases{served.toLowerAscii()}.getStr
  if tag.len > 0: return family & "/" & tag

proc quote*(book: PriceBook, family, model: string, input = 0, served = ""): Option[Quote] =
  let key = book.priceKey(family, served)
  if key.len == 0: return
  var row = book.models{key, model}
  # AllModels publishes routing aliases for the same provider endpoints.
  if row == nil and family == "allmodels" and (model.endsWith(":floor") or model.endsWith(":nitro")):
    row = book.models{key, model[0..^7]}
  if row == nil: return
  var tier = row[1]
  for i in 2..<row.len:
    if input > row[i][0].getInt: tier = row[i]
  var q = Quote(source: row[0].getStr, input: tier[1].getFloat, output: tier[2].getFloat)
  if tier[3].kind != JNull: q.cache = some(tier[3].getFloat)
  some(q)

proc estimateUsd*(book: PriceBook, family, model: string, usage: TokenUsage, served = ""): Option[float] =
  ## Anthropic's reported input excludes cache reads. Gemini's candidate count
  ## excludes thinking. Other adapters already include these in input/output.
  if not usage.hasCounter(ucInput) or not usage.hasCounter(ucOutput): return
  let cache = if usage.hasCounter(ucCache): usage.cacheTokens else: 0
  let extra = if family == "gemini" and usage.hasCounter(ucReasoning): usage.reasoningTokens else: 0
  let prompt = usage.promptTokens
  if min(min(prompt, usage.completionTokens), min(cache, extra)) < 0: return
  if family != "anthropic" and cache > prompt: return
  if family == "anthropic" and prompt > high(int) - cache: return
  let input = if family == "anthropic": prompt + cache else: prompt
  let rate = book.quote(family, model, input, served)
  if rate.isNone or (cache > 0 and rate.get.cache.isNone): return
  let usd = ((input-cache).float * rate.get.input + cache.float * rate.get.cache.get(0.0) +
    (usage.completionTokens.float + extra.float) * rate.get.output) / 1_000_000
  some(usd)

proc trackPrices*(a: Agent, book: PriceBook) =
  ## Freeze the rates and computed estimate on each operational receipt.
  ## Use at idle boundaries. No trace export or connection is opened.
  a.requireModuleIdle()
  a.priceSnapshot = proc(family, model, served: string, u: TokenUsage, attrs: JsonNode) =
    attrs["priceDate"] = %book.date
    let amount = book.estimateUsd(family, model, u, served)
    if amount.isNone:
      attrs["priceStatus"] = %"unknown"
      return
    let input = u.promptTokens + (if family == "anthropic" and u.hasCounter(ucCache): u.cacheTokens else: 0)
    let rate = book.quote(family, model, input, served).get()
    attrs["priceStatus"] = %"estimated"
    attrs["priceSource"] = %rate.source
    attrs["inputUsdPerMillion"] = %rate.input
    attrs["outputUsdPerMillion"] = %rate.output
    if rate.cache.isSome: attrs["cacheUsdPerMillion"] = %rate.cache.get
    attrs["estimatedUsd"] = %amount.get

proc usageEstimate*(book: PriceBook, journal: ExecutionJournal, runId = ""): UsageEstimate =
  ## Exclude terminal totals, reservations and attempts, which overlap the receipts.
  for ev in journal.events:
    if runId.len > 0 and ev.runId != runId: continue
    if ev.kind == jekInferenceFailed: inc result.failed
    if ev.kind notin {jekInferenceCompleted, jekCompactionCompleted} and
        not (ev.kind == jekCompactionFallback and ev.usage.isReported): continue
    let u = ev.usage
    template count(counter: UsageCounter, src, dest: untyped) =
      if u.hasCounter(counter) and src >= 0 and dest <= high(int64) - src:
        dest += src
        inc result.counts[counter]
    count(ucInput, u.promptTokens, result.input)
    count(ucOutput, u.completionTokens, result.output)
    count(ucTotal, u.totalTokens, result.total)
    count(ucReasoning, u.reasoningTokens, result.reasoning)
    count(ucCache, u.cacheTokens, result.cache)
    let attrs = ev.attributes
    var price = none(float)
    if attrs{"priceStatus"}.getStr == "estimated" and attrs{"estimatedUsd"}.getFloat(-1) >= 0:
      price = some(attrs{"estimatedUsd"}.getFloat)
    elif attrs{"priceStatus"} == nil:
      price = book.estimateUsd(attrs{"priceFamily"}.getStr, attrs{"model"}.getStr, u,
        attrs{"servedProvider"}.getStr)
    if price.isSome:
      inc result.priced
      result.usd += price.get
    else:
      inc result.unpriced
