## nimagent - Lightweight Local Vector Memory (RAG)
## Zero-dependency in-memory & JSON-persisted vector store with text chunking
## and cosine similarity retrieval powered by `LLMProvider.getEmbedding`.

import ../utils/async_compat
import ../utils/json_compat
import ../providers/base
import std/[math, os, strutils, algorithm]

type
  VectorDocument* = object
    id*: string
    text*: string
    metadata*: JsonNode
    embedding*: seq[float]

  VectorSearchResult* = object
    document*: VectorDocument
    score*: float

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

proc addPrecomputed*(
  vm: VectorMemory,
  id: string,
  text: string,
  embedding: seq[float],
  metadata: JsonNode = nil
) =
  let docId = if id.len > 0: id else: "doc_" & $vm.documents.len
  let meta = if metadata != nil: metadata else: newJObject()
  vm.documents.add(VectorDocument(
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
  let chunks = chunkText(text, vm.chunkSize, vm.chunkOverlap)
  for idx, chunk in chunks:
    var chunkMeta = if metadata != nil: copy(metadata) else: newJObject()
    chunkMeta["source"] = %sourceId
    chunkMeta["chunkIndex"] = %idx
    await vm.addDocument(provider, chunk, id = sourceId & "#" & $idx, metadata = chunkMeta)
  return chunks.len

proc searchByVector*(
  vm: VectorMemory,
  queryEmbedding: seq[float],
  topK: int = 3,
  minScore: float = 0.15
): seq[VectorSearchResult] =
  result = @[]
  if vm == nil or vm.documents.len == 0 or queryEmbedding.len == 0 or topK <= 0:
    return

  for doc in vm.documents:
    if doc.embedding.len == queryEmbedding.len:
      let sc = cosineSimilarity(queryEmbedding, doc.embedding)
      if sc >= minScore:
        result.add(VectorSearchResult(document: doc, score: sc))

  result.sort(proc(a, b: VectorSearchResult): int = cmp(b.score, a.score))
  if result.len > topK:
    result.setLen(topK)

proc search*(
  vm: VectorMemory,
  provider: LLMProvider,
  query: string,
  topK: int = 3,
  minScore: float = 0.15,
  requestOptions: GenerationOptions = defaultGenerationOptions()
): Future[seq[VectorSearchResult]] {.async.} =
  if vm == nil or vm.documents.len == 0 or query.strip().len == 0:
    return @[]
  let qVec = await provider.safeGetEmbedding(query, requestOptions)
  if qVec.len == 0:
    return @[]
  return vm.searchByVector(qVec, topK = topK, minScore = minScore)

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
    for item in payload["documents"]:
      var emb: seq[float] = @[]
      if item.hasKey("embedding") and item["embedding"].kind == JArray:
        for val in item["embedding"]:
          emb.add(val.getFloat())
      result.documents.add(VectorDocument(
        id: item{"id"}.getStr(""),
        text: item{"text"}.getStr(""),
        metadata: (if item.hasKey("metadata"): item["metadata"] else: newJObject()),
        embedding: emb
      ))
