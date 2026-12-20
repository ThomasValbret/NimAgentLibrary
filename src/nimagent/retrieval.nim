## Opt-in agent tool for scoped lexical and vector passage retrieval.
import std/[json, strutils, tables]
import ./context/[task_assembler, store_contract]
import ./messages
import ./retrieval/hybrid
import ./core/runtime
import ./tools/registry
import ./discovery
export hybrid

const RetrievalToolName* = "searchRelevantPassages"

proc retrievalJson*(r: RetrievalResult, includeText = true): JsonNode =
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
    if not includeText:
      let meta = hit.meta
      result["hits"].elems[i] = %*{"fragmentId": meta.fragmentId, "sourceUri": meta.sourceUri,
        "revision": meta.revision, "scope": meta.scope, "qualifiedName": hit.qualifiedName,
        "freshness": hit.contentFreshness, "preparedByTaskId": hit.preparedByTaskId,
        "range": {"startLine": meta.range.startLine, "endLine": meta.range.endLine}}
    let row = result["hits"][i]
    if includeText: row["passage"] = %hit.passageText
    row["lexicalRank"] = %rank.lexicalRank
    row["vectorRank"] = %rank.vectorRank
    row["score"] = %rank.score
    row["arms"] = newJArray()
    if rank.lexicalRank > 0: row["arms"].add(%"lexical")
    if rank.vectorRank > 0: row["arms"].add(%"vector")

proc installRetrieval*(agent: Agent, retriever: PassageRetriever, admitPassages = false,
                       maxAdmissionTokens = 0) =
  ## Opt in to live, ranked admission for this agent's decisions. A zero ceiling
  ## lets the assembler use its remaining window after higher-priority evidence.
  if agent == nil or retriever == nil or not retriever.owns(agent) or agent.tools.hasTool(RetrievalToolName):
    raise newException(ValueError, "Retrieval requires its bound session and a free tool name")
  if maxAdmissionTokens < 0 or (maxAdmissionTokens > 0 and not admitPassages):
    raise newException(ValueError, "An admission ceiling requires enabled passage admission")

  # Only references are retained; the scoped discovery store reads their current edition.
  var turn: tuple[run: uint64, userMessage: string]
  var candidates: OrderedTable[PassageKey, RankedFragmentCandidate]
  var scopes: seq[string]
  proc currentTurn(): tuple[run: uint64, userMessage: string] =
    result.run = agent.session.runGeneration
    for i in countdown(agent.session.entries.high, 0):
      let entry = agent.session.entries[i]
      if entry.message.role == Role.User:
        result.userMessage = entry.messageId
        break

  proc remember(report: RetrievalResult) =
    let active = currentTurn()
    if active != turn:
      candidates.clear()
      scopes.setLen(0)
      turn = active
    for i, hit in report.hits:
      let key = hit.passageKey
      let rank = i + 1
      if key notin candidates or rank < candidates[key].rank:
        candidates[key] = RankedFragmentCandidate(sourceUri: key.sourceUri, pin: hit.exactPin(), rank: rank)
      if hit.meta.scope notin scopes: scopes.add(hit.meta.scope)

  if admitPassages:
    let store = retriever.passageStore()
    agent.attachContributor(ContextContributor(id: "retrieval", permanent: true,
      collect: proc(active: Agent): FragmentContribution =
        result = FragmentContribution(store: store, maxTokens: maxAdmissionTokens)
        if candidates.len > 0 and retriever.owns(active) and currentTurn() == turn:
          result.allowedScopes = scopes
          for candidate in candidates.values: result.candidates.add(candidate)))
    proc liveScopes(): seq[string] =
      if retriever.owns(agent) and currentTurn() == turn: return scopes
    proc handlesFragment(id: string): bool =
      if currentTurn() == turn:
        for candidate in candidates.values:
          if id == candidate.pin.fragmentId: return true
    agent.tools.registerContextPaginationTool(store, liveScopes, handlesFragment = handlesFragment)

  proc authorize(args: JsonNode): string =
    if not retriever.owns(agent) or not retriever.rootAuthorized: return "Discovery root unavailable"
  proc search(args: JsonNode): Future[string] {.async.} =
    let mode = parseEnum[RetrievalMode](args{"mode"}.getStr("hybrid"))
    let report = await retriever.searchRelevantPassages(args["query"].getStr, mode)
    if admitPassages: remember(report)
    return $retrievalJson(report, includeText = not admitPassages)
  agent.tools.register(Tool(name: RetrievalToolName, owner: "retrieval", securityLevel: secStandard,
    permissions: {tpReadOnly, (if retriever.mayUseNetwork: tpNetwork else: tpNoNetwork)},
    authorizeArgs: authorize, action: search,
    description: "Find current authorized routine passages with JSON {\"query\":\"dispatch\"}; optional mode lexical, vector or hybrid. Inspect effectiveMode, coverage, " &
      "arm ranks and truncation. Empty results only describe examined coverage. Use the returned exact line range." &
      (if admitPassages: " Text is selected at inference. Read an omitted range with read_context_fragment using the returned fragmentId, revision and startLine; increase maxLines for implementation beyond a signature." else: ""),
    schema: %*{"type":"object", "properties":{"query":{"type":"string","minLength":1,"maxLength":512},
      "mode":{"type":"string","enum":["lexical","vector","hybrid"]}}, "required":["query"], "additionalProperties":false}))
