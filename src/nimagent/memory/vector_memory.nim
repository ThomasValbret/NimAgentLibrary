## nimagent - Lightweight Local Vector Memory (RAG)
## Zero-dependency in-memory & JSON-persisted vector store with text chunking
## and cosine similarity retrieval powered by `LLMProvider.getEmbedding`.

import ../utils/async_compat
import ../utils/json_compat
import ../providers/base
import ../context/[store_contract, task_assembler, evidence]
import std/[math, os, strutils, algorithm, options, tables]

type
  VectorDocument* = object
    id*: string
    text*: string
    metadata*: JsonNode
    embedding*: seq[float]
    retired: bool
    sourceRevision: string

  VectorSearchResult* = object
    document*: VectorDocument
    score*: float

  VectorSearchStatus* = enum
    vssMatched = "matched", vssEmpty = "empty", vssUnavailable = "unavailable"

  VectorSearchOutcome* = object
    status*: VectorSearchStatus
    hits*: seq[VectorSearchResult]

  VectorMemory* = ref object
    documents*: seq[VectorDocument]
    chunkSize*: int
    chunkOverlap*: int

proc newVectorMemory*(chunkSize: int = 800, chunkOverlap: int = 120): VectorMemory =
  VectorMemory(
    documents: @[],
    chunkSize: max(64, chunkSize),
    chunkOverlap: max(0, min(chunkOverlap, max(64, chunkSize) div 2))
  )

proc cosineSimilarity*(a, b: seq[float]): float =
  ## Computes exact cosine similarity in [-1.0, 1.0] between two float vectors.
  if a.len == 0 or a.len != b.len:
    return 0.0
  var dot = 0.0
  var normA = 0.0
  var normB = 0.0
  for i in 0 ..< a.len:
    dot += a[i] * b[i]
    normA += a[i] * a[i]
    normB += b[i] * b[i]
  let denom = sqrt(normA) * sqrt(normB)
  if denom <= 1e-12:
    return 0.0
  return dot / denom

proc chunkText*(text: string, chunkSize: int = 800, chunkOverlap: int = 120): seq[string] =
  ## Splits text into overlapping character chunks aligned to word/newline boundaries where possible.
  result = @[]
  let clean = text.strip()
  if clean.len == 0:
    return
  let size = max(32, chunkSize)
  let overlap = max(0, min(chunkOverlap, size - 1))
  if clean.len <= size:
    result.add(clean)
    return

  var startIdx = 0
  while startIdx < clean.len:
    var endIdx = min(startIdx + size, clean.len)
    if endIdx < clean.len:
      # Prefer breaking at a newline or space in the last 25% of the window
      let minBreak = startIdx + (size * 3) div 4
      var breakAt = -1
      for k in countdown(endIdx - 1, minBreak):
        if clean[k] in {'\n', ' ', '\t'}:
          breakAt = k
          break
      if breakAt > startIdx:
        endIdx = breakAt

    let piece = clean[startIdx ..< endIdx].strip()
    if piece.len > 0:
      result.add(piece)

    if endIdx >= clean.len:
      break
    let nextStart = endIdx - overlap
    startIdx = if nextStart > startIdx: nextStart else: endIdx

proc documentRevision*(doc: VectorDocument): string =
  ## Citable revision of this passage, in the same namespace as putContextSource.
  if doc.sourceRevision.len > 0: doc.sourceRevision else: computeContentSha256(doc.text)

proc getDocument*(vm: VectorMemory, id: string, revision = ""): Option[VectorDocument] =
  ## Omit revision for the current passage. An explicit digest also admits history.
  for i in countdown(vm.documents.high, 0):
    let doc = vm.documents[i]
    if doc.id == id and (if revision.len == 0: not doc.retired else: doc.documentRevision == revision):
      return some(doc)

proc appendEdition(vm: VectorMemory, doc: VectorDocument) =
  for i in countdown(vm.documents.high, 0):
    if vm.documents[i].id == doc.id and not vm.documents[i].retired:
      vm.documents[i].retired = true
      break
  vm.documents.add(doc)

proc addPrecomputed*(
  vm: VectorMemory,
  id: string,
  text: string,
  embedding: seq[float],
  metadata: JsonNode = nil
) =
  ## Insert a new ID, or replace its current edition while retaining history.
  let docId = if id.len > 0: id else: "doc_" & $vm.documents.len
  let meta = if metadata != nil: copy(metadata) else: newJObject()
  vm.appendEdition(VectorDocument(
    id: docId,
    text: text,
    metadata: meta,
    embedding: embedding
  ))

proc addDocument*(
  vm: VectorMemory,
  provider: LLMProvider,
  text: string,
  id: string = "",
  metadata: JsonNode = nil
): Future[void] {.async.} =
  ## Computes the embedding for `text` via `provider` and adds it to `vm`.
  let emb = await provider.getEmbedding(text)
  if emb.len == 0: raise newException(ValueError, "Cannot index a passage without an embedding")
  vm.addPrecomputed(id, text, emb, metadata)

proc ingestText*(
  vm: VectorMemory,
  provider: LLMProvider,
  text: string,
  sourceId: string = "doc",
  metadata: JsonNode = nil
): Future[int] {.async.} =
  ## Splits `text` into overlapping chunks, embeds each chunk, and stores them in `vm`.
  ## Returns the number of indexed chunks.
  if sourceId.strip().len == 0: raise newException(ValueError, "A chunked source needs an ID")
  let chunks = chunkText(text, vm.chunkSize, vm.chunkOverlap)
  # Prepare every embedding before retiring any part of the previous edition.
  var prepared: seq[VectorDocument]
  let revision = computeContentSha256(text)
  for idx, chunk in chunks:
    var chunkMeta = if metadata != nil: copy(metadata) else: newJObject()
    chunkMeta["source"] = %sourceId
    chunkMeta["chunkIndex"] = %idx
    let embedding = await provider.getEmbedding(chunk)
    if embedding.len == 0:
      raise newException(ValueError, "Cannot index a passage without an embedding")
    prepared.add(VectorDocument(id: sourceId & "#" & $idx, text: chunk,
      embedding: embedding, metadata: chunkMeta, sourceRevision: revision))
  for doc in vm.documents.mitems:
    if doc.metadata{"source"}.getStr() == sourceId and doc.metadata{"chunkIndex"} != nil:
      doc.retired = true
  for doc in prepared: vm.appendEdition(doc)
  return chunks.len

proc usableEmbedding*(vector: seq[float]): bool =
  var nonzero = false
  for value in vector:
    if classify(value) in {fcNan, fcInf, fcNegInf}: return false
    if value != 0: nonzero = true
  nonzero

proc rankDocuments*(vm: VectorMemory, queryEmbedding: seq[float], topK = 3,
                    minScore = 0.15, allowedScopes: seq[string] = @["*"],
                    forbiddenDataSubjects: seq[string] = @[]): VectorSearchOutcome =
  ## Empty means a completed search with no admitted match. Missing or incompatible
  ## query embeddings make the search unavailable. Access filters precede top-K.
  if vm == nil or topK <= 0:
    return VectorSearchOutcome(status: vssUnavailable)
  let queryUsable = usableEmbedding(queryEmbedding)
  var eligible, comparable: int
  for doc in vm.documents:
    if doc.retired or not isScopeAllowed(doc.metadata{"scope"}.getStr("context"), allowedScopes) or
        isDataSubjectForbidden(doc.metadata{"dataSubject"}.getStr(), forbiddenDataSubjects):
      continue
    inc eligible
    if not queryUsable or doc.embedding.len != queryEmbedding.len or not usableEmbedding(doc.embedding): continue
    inc comparable
    let score = cosineSimilarity(queryEmbedding, doc.embedding)
    if score >= minScore: result.hits.add(VectorSearchResult(document: doc, score: score))
  if eligible > 0 and comparable == 0:
    return VectorSearchOutcome(status: vssUnavailable)
  result.hits.sort(proc(a, b: VectorSearchResult): int =
    result = cmp(b.score, a.score)
    if result == 0: result = cmp(a.document.id, b.document.id))
  if result.hits.len > topK: result.hits.setLen(topK)
  result.status = if result.hits.len > 0: vssMatched else: vssEmpty

proc searchByVector*(vm: VectorMemory, queryEmbedding: seq[float], topK = 3,
                     minScore = 0.15): seq[VectorSearchResult] =
  vm.rankDocuments(queryEmbedding, topK, minScore).hits

proc searchOutcome*(vm: VectorMemory, provider: LLMProvider, query: string, topK = 3,
                    minScore = 0.15, requestOptions = defaultGenerationOptions()): Future[VectorSearchOutcome] {.async.} =
  if vm == nil or query.strip.len == 0 or topK <= 0:
    return VectorSearchOutcome(status: vssUnavailable)
  if vm.documents.len == 0: return VectorSearchOutcome(status: vssEmpty)
  if provider == nil: return VectorSearchOutcome(status: vssUnavailable)
  let vector = await provider.safeGetEmbedding(query, requestOptions)
  return vm.rankDocuments(vector, topK, minScore)

proc search*(vm: VectorMemory, provider: LLMProvider, query: string, topK = 3,
             minScore = 0.15, requestOptions = defaultGenerationOptions()): Future[seq[VectorSearchResult]] {.async.} =
  ## Compatibility projection. Use searchOutcome when unavailability matters.
  return (await vm.searchOutcome(provider, query, topK, minScore, requestOptions)).hits

proc vectorContribution*(search: VectorSearchOutcome, allowedScopes: seq[string]): FragmentContribution =
  result = FragmentContribution(preparation: $search.status, allowedScopes: allowedScopes)
  if search.hits.len == 0: return
  result.store = newAutonomousContextStore()
  for hit in search.hits:
    let doc = hit.document
    let meta = result.store.putFragment(fragmentId = "source:" & doc.id, sourceUri = doc.id,
      revision = doc.documentRevision, scope = doc.metadata{"scope"}.getStr("context"),
      sourceKind = eskDocument, content = doc.text, dataSubject = doc.metadata{"dataSubject"}.getStr())
    result.pins.add(PinnedFragmentRequest(fragmentId: meta.fragmentId, revision: meta.revision))

proc buildRagContext*(
  vm: VectorMemory,
  provider: LLMProvider,
  query: string,
  topK: int = 3,
  minScore: float = 0.15
): Future[string] {.async.} =
  let hits = await vm.search(provider, query, topK = topK, minScore = minScore)
  if hits.len == 0:
    return ""
  var parts: seq[string] = @[]
  for idx, hit in hits:
    parts.add("[" & $(idx + 1) & "] (" & hit.document.id & ") " & hit.document.text)
  return parts.join("\n\n")

proc saveToDisk*(vm: VectorMemory, filepath: string) =
  var docsArr = newJArray()
  for doc in vm.documents:
    var embArr = newJArray()
    for v in doc.embedding:
      embArr.add(%v)
    docsArr.add(%*{
      "id": doc.id,
      "text": doc.text,
      "metadata": (if doc.metadata != nil: doc.metadata else: newJObject()),
      "retired": doc.retired,
      "sourceRevision": doc.sourceRevision,
      "embedding": embArr
    })
  let payload = %*{
    "chunkSize": vm.chunkSize,
    "chunkOverlap": vm.chunkOverlap,
    "documents": docsArr
  }
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  writeFile(filepath, payload.pretty())

proc loadVectorMemoryFromDisk*(filepath: string): VectorMemory =
  if not fileExists(filepath):
    return newVectorMemory()
  let payload = parseFile(filepath)
  let cSize = payload{"chunkSize"}.getInt(800)
  let cOverlap = payload{"chunkOverlap"}.getInt(120)
  result = newVectorMemory(cSize, cOverlap)
  if payload.hasKey("documents") and payload["documents"].kind == JArray:
    var latest = initTable[string, int]()
    var legacyChunks = initTable[string, seq[int]]()
    for item in payload["documents"]:
      var emb: seq[float] = @[]
      if item.hasKey("embedding") and item["embedding"].kind == JArray:
        for val in item["embedding"]:
          emb.add(val.getFloat())
      let id = item{"id"}.getStr("")
      # Older exports appended duplicate IDs in insertion order.
      let metadata = item{"metadata"}
      if not item.hasKey("retired") and metadata{"chunkIndex"} != nil and metadata{"source"} != nil:
        let source = metadata{"source"}.getStr()
        if metadata{"chunkIndex"}.getInt() == 0:
          for index in legacyChunks.getOrDefault(source): result.documents[index].retired = true
          legacyChunks.del(source)
        legacyChunks.mgetOrPut(source, @[]).add(result.documents.len)
      if id in latest: result.documents[latest[id]].retired = true
      latest[id] = result.documents.len
      result.documents.add(VectorDocument(retired: item{"retired"}.getBool(false),
        sourceRevision: item{"sourceRevision"}.getStr(),
        id: id,
        text: item{"text"}.getStr(""),
        metadata: (if item.hasKey("metadata"): item["metadata"] else: newJObject()),
        embedding: emb
      ))
