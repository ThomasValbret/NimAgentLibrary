## Opt-in agent tool for scoped lexical and vector passage retrieval.
import std/[json, strutils]
import ./retrieval/hybrid
import ./core/runtime
import ./tools/registry
import ./discovery
export hybrid

const RetrievalToolName* = "searchRelevantPassages"

proc retrievalJson*(r: RetrievalResult): JsonNode =
  result = toolResult(r)
  result["armDepth"] = %r.armDepth
  result["fusionConstant"] = %FusionConstant
  result["lexicalTruncated"] = %r.lexicalTruncated
  result["vectorTruncated"] = %r.vectorTruncated
  result["requestedMode"] = %($r.requestedMode)
  result["effectiveMode"] = %($r.effectiveMode)
  result["vectorState"] = %($r.vectorState)
  result["passagesExamined"] = %r.passagesExamined
  result["comparableVectors"] = %r.comparableVectors
  for i, hit in r.hits:
    let rank = r.ranks[hit.passageKey]
    let row = result["hits"][i]
    row["passage"] = %hit.passageText
    row["lexicalRank"] = %rank.lexicalRank
    row["vectorRank"] = %rank.vectorRank
    row["score"] = %rank.score
    row["arms"] = newJArray()
    if rank.lexicalRank > 0: row["arms"].add(%"lexical")
    if rank.vectorRank > 0: row["arms"].add(%"vector")

proc installRetrieval*(agent: Agent, retriever: PassageRetriever) =
  if not retriever.owns(agent) or agent.tools.hasTool(RetrievalToolName):
    raise newException(ValueError, "Retrieval requires its bound session and a free tool name")
  proc authorize(args: JsonNode): string =
    if not retriever.rootAuthorized: return "Discovery root unavailable"
  proc search(args: JsonNode): Future[string] {.async.} =
    let mode = parseEnum[RetrievalMode](args{"mode"}.getStr("hybrid"))
    return $(retrievalJson(await retriever.searchRelevantPassages(args["query"].getStr, mode)))
  agent.tools.register(Tool(name: RetrievalToolName, owner: "retrieval", securityLevel: secStandard,
    permissions: {tpReadOnly, (if retriever.mayUseNetwork: tpNetwork else: tpNoNetwork)},
    authorizeArgs: authorize, action: search,
    description: "Find current authorized routine passages by question or symbol. Inspect effectiveMode, coverage, " &
      "arm ranks and truncation. Empty results only describe examined coverage. Use the returned exact line range.",
    schema: %*{"type":"object", "properties":{"query":{"type":"string","minLength":1,"maxLength":512},
      "mode":{"type":"string","enum":["lexical","vector","hybrid"]}}, "required":["query"], "additionalProperties":false}))
