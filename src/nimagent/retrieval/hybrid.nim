## Independently rank the same live passage inventory, then intersect the fusion
## with discovery again before returning citable ranges. Cached vectors carry no text.
import std/[algorithm, json, options, strutils, tables, sets]
import ../discovery
import ../context/[passages, store_contract]
import ../core/[features, runtime]
import ../providers/base
import ../utils/async_compat
import ../memory/vector_memory

type
  RetrievalMode* = enum lexical, vector, hybrid
  EmbeddingPrefixes* = object
    query*, passage*: string
  PassageKey* = tuple[sourceUri, revision: string, startLine, endLine: int]
  PassageRank* = object
    lexicalRank*, vectorRank*: int ## One-based, zero means absent from that arm.
    score*: float
  RetrievalResult* = object of SearchResult
    requestedMode*, effectiveMode*: RetrievalMode
    vectorState*: VectorSearchStatus
    passagesExamined*, comparableVectors*, armDepth*: int
    lexicalTruncated*, vectorTruncated*: bool
    ranks*: Table[PassageKey, PassageRank]
  PassageRetriever* = ref object
    index: DiscoveryIndex
    agent: Agent
    encoder: LLMProvider
    prefixes: EmbeddingPrefixes
    embeddings: Table[PassageKey, seq[float]]
    refreshEmbeddingCalls: int ## Explicit per-search cap, zero disables automatic sends.
  ArmHit = tuple[index: int, score: float]

const
  FusionConstant* = 60
  DefaultArmDepth* = 8

proc passageKey*(p: DiscoveryReference): PassageKey =
  (p.meta.sourceUri, p.meta.revision, p.meta.range.startLine, p.meta.range.endLine)

proc newPassageRetriever*(agent: Agent, index: DiscoveryIndex, encoder: LLMProvider = nil,
                          prefixes = EmbeddingPrefixes(), refreshEmbeddingCalls = 0): PassageRetriever =
  if agent == nil or index == nil or not index.boundTo(agent.session):
    raise newException(ValueError, "Retrieval requires the discovery index bound to this session")
  if refreshEmbeddingCalls < 0 or (refreshEmbeddingCalls > 0 and
      (encoder == nil or agent.offline or NimAgentNoNetwork)):
    raise newException(ValueError, "Automatic passage embeddings require an explicit encoder and nonnegative budget")
  PassageRetriever(index: index, agent: agent, encoder: encoder, prefixes: prefixes,
    refreshEmbeddingCalls: refreshEmbeddingCalls)

proc owns*(r: PassageRetriever, agent: Agent): bool = r.agent == agent and r.index.boundTo(agent.session)
proc passageStore*(r: PassageRetriever): ContextFragmentStore = r.index.passageStore()
proc rootAuthorized*(r: PassageRetriever): bool = r.index.rootAuthorized()
proc embeddingsEnabled*(r: PassageRetriever): bool =
  not NimAgentNoNetwork and not r.agent.offline and r.encoder != nil

proc semanticText*(qualifiedName, passageText: string): string =
  ## Natural-language input to a passage encoder. Keep qualified identity and
  ## full declarations separately for citation, overloads and lexical ranking.
  let name = qualifiedName.split('.')[^1]
  var words = ""
  for i, c in name:
    if c == '_': words.add(' ')
    else:
      if i > 0 and name[i-1].isLowerAscii and c.isUpperAscii: words.add(' ')
      words.add(c.toLowerAscii)
  let doc = passageText.find("\n##")
  if doc < 0: return words & "\n" & passageText
  var lines: seq[string]
  for line in passageText[doc+1..^1].splitLines:
    lines.add(line.strip(chars = {'#', '[', ']', ' ', '\t'}))
  return lines.join(" ") & "\n" & words

proc mayUseNetwork*(r: PassageRetriever): bool = not NimAgentNoNetwork and r.encoder != nil

proc embed(r: PassageRetriever, text: string): Future[seq[float]] {.async.} =
  r.agent.reserveInference("", "", "retrieval_embedding", r.encoder)
  return await r.encoder.safeGetEmbedding(text, r.agent.sessionRequestOptions(r.encoder.options))

proc cacheEmbedding*(r: PassageRetriever, passage: DiscoveryReference, embedding: seq[float]) =
  ## Host import. Use the same encoder space for the passage and query. The
  ## index supplies live text, scope and identity at lookup, never this cache.
  if embedding.len == 0 or passage.meta.contentSha256.len == 0:
    raise newException(ValueError, "Expected a versioned passage and a nonempty embedding")
  r.embeddings[passage.passageKey] = embedding

proc readLive(r: PassageRetriever, passage: DiscoveryReference): FragmentReadResult =
  let pin = passage.exactPin()
  return r.index.passageStore().getFragment(pin.fragmentId, pin.revision, @[passage.meta.scope],
    startLine = pin.startLine, maxLines = pin.maxLines)

proc prepareEmbeddings*(r: PassageRetriever, maxCalls: int): Future[int] {.async.} =
  ## Explicit host opt-in to sending authorized passage text to its encoder.
  ## This also permits loading precomputed vectors instead, via cacheEmbedding.
  if maxCalls < 0: raise newException(ValueError, "Negative embedding budget")
  if not r.embeddingsEnabled or maxCalls == 0: return 0
  let inventory = r.index.authorizedPassages()
  # A complete live inventory is an eviction witness. Partial coverage is not
  # proof of deletion. Never reuse a vector for a different source revision.
  if inventory.state == ready and not inventory.resultsTruncated:
    var live = initHashSet[PassageKey]()
    for p in inventory.hits: live.incl(p.passageKey)
    var obsolete: seq[PassageKey]
    for key in r.embeddings.keys:
      if key notin live: obsolete.add(key)
    for key in obsolete: r.embeddings.del(key)
  var calls = 0
  for p in inventory.hits:
    if calls == maxCalls: break
    if p.passageKey in r.embeddings or r.readLive(p).status != frsOk: continue
    inc calls
    let encoded = await r.embed(r.prefixes.passage & semanticText(p.qualifiedName, p.passageText))
    if encoded.len > 0 and r.readLive(p).status == frsOk:
      r.cacheEmbedding(p, encoded)
      inc result

proc order(p, q: DiscoveryReference): int =
  result = cmp(p.meta.sourceUri, q.meta.sourceUri)
  if result == 0: result = cmp(p.meta.range.startLine, q.meta.range.startLine)
  if result == 0: result = cmp(p.meta.range.endLine, q.meta.range.endLine)

proc ranked(arm: var seq[ArmHit], candidates: seq[DiscoveryReference], depth: int) =
  arm.sort(proc(a, b: ArmHit): int =
    result = cmp(b.score, a.score)
    if result == 0: result = order(candidates[a.index], candidates[b.index]))
  if arm.len > depth: arm.setLen(depth)

proc lexicalArm(candidates: seq[DiscoveryReference], query: string, depth: int, truncated: var bool): seq[ArmHit] =
  let request = ContextSearchQuery(lexicalTerms: contentTerms(query).join(" "), symbols: identifierSignals(query))
  for i, p in candidates:
    # Host mount/temporary directory names are not evidence of relevance.
    var scoringMeta = p.meta
    scoringMeta.fragmentId = p.relativePath
    scoringMeta.sourceUri = p.relativePath
    let hit = scoreFragmentAgainstQuery(scoringMeta, p.passageText, request, true)
    if hit.isSome: result.add((i, hit.get.score))
  truncated = result.len > depth
  result.ranked(candidates, depth)

proc vectorArm(r: PassageRetriever, candidates: seq[DiscoveryReference], query: seq[float],
               depth: int, report: var RetrievalResult): seq[ArmHit] =
  if not usableEmbedding(query): return
  let vm = newVectorMemory()
  for i, p in candidates:
    let signal = r.embeddings.getOrDefault(p.passageKey)
    if signal.len != query.len or not usableEmbedding(signal): continue
    # Only discovery-authorized, current references can enter rankDocuments.
    vm.documents.add(VectorDocument(id: $i, embedding: signal, metadata: %*{"scope": p.meta.scope,
      "dataSubject": p.meta.dataSubject}))
  report.comparableVectors = vm.documents.len
  if vm.documents.len == 0: return
  let ranking = vm.rankDocuments(query, topK = vm.documents.len)
  report.vectorState = ranking.status
  for hit in ranking.hits: result.add((parseInt(hit.document.id), hit.score))
  report.vectorTruncated = result.len > depth
  result.ranked(candidates, depth)

proc addRanks(ranks: var Table[int, PassageRank], arm: seq[ArmHit], mode: RetrievalMode) =
  for i, hit in arm:
    let position = i + 1
    var rank = ranks.getOrDefault(hit.index)
    if mode == lexical: rank.lexicalRank = position
    else: rank.vectorRank = position
    rank.score += 1.0 / float(FusionConstant + position)
    ranks[hit.index] = rank

proc rankInventory(r: PassageRetriever, query: string, mode: RetrievalMode, topK, armDepth: int,
                   queryVector: seq[float], lostAuthority: var bool): RetrievalResult =
  result.armDepth = armDepth
  result.requestedMode = mode
  result.effectiveMode = lexical
  result.vectorState = vssUnavailable
  result.state = unavailable
  result.outcome = impossible
  if not r.rootAuthorized: return
  # No await between discovery authorization and the final intersection.
  let inventory = r.index.authorizedPassages()
  result.coverage = inventory.coverage
  result.state = inventory.state
  result.passagesExamined = inventory.hits.len
  result.resultsTruncated = inventory.resultsTruncated
  if inventory.outcome == impossible: return
  var ranks: Table[int, PassageRank]
  if mode != lexical:
    let hits = r.vectorArm(inventory.hits, queryVector, armDepth, result)
    if result.vectorState != vssUnavailable:
      result.effectiveMode = mode
      ranks.addRanks(hits, vector)
      if result.comparableVectors < result.passagesExamined: result.state = partial
  if result.effectiveMode != vector:
    ranks.addRanks(lexicalArm(inventory.hits, query, armDepth, result.lexicalTruncated), lexical)
  result.resultsTruncated = result.resultsTruncated or result.lexicalTruncated or result.vectorTruncated
  var fused: seq[ArmHit]
  for i, rank in ranks: fused.add((i, rank.score))
  fused.ranked(inventory.hits, fused.len)
  for candidate in fused:
    let passage = inventory.hits[candidate.index]
    if r.readLive(passage).status != frsOk:
      lostAuthority = true
      return
    if result.hits.len == topK:
      result.resultsTruncated = true
      break
    result.hits.add(passage)
    result.ranks[passage.passageKey] = ranks[candidate.index]
  result.outcome = if result.hits.len > 0: found else: noMatchInCoverage

proc searchRelevantPassages*(r: PassageRetriever, query: string, mode = hybrid,
                             topK = 3, armDepth = DefaultArmDepth): Future[RetrievalResult] {.async.} =
  if query.strip.len notin 1..512 or '\0' in query or topK notin 1..64 or armDepth notin topK..256:
    raise newException(ValueError, "Invalid passage query or ranking bounds")
  if not r.rootAuthorized:
    return RetrievalResult(requestedMode: mode, effectiveMode: lexical, armDepth: armDepth,
      state: unavailable, outcome: impossible, vectorState: vssUnavailable)
  if mode != lexical and r.refreshEmbeddingCalls > 0:
    discard await r.prepareEmbeddings(r.refreshEmbeddingCalls)
  var queryVector: seq[float]
  if mode != lexical and r.embeddingsEnabled and r.embeddings.len > 0:
    queryVector = await r.embed(r.prefixes.query & query)
  # If a live read fails after fusion, recompute ranks and counters once.
  # Previously eligible passages must not surface through positions or totals.
  for attempt in 0..1:
    var changed = false
    let report = r.rankInventory(query, mode, topK, armDepth, queryVector, changed)
    if not changed: return report
  return RetrievalResult(requestedMode: mode, effectiveMode: lexical, armDepth: armDepth,
    state: unavailable, outcome: impossible, vectorState: vssUnavailable)
