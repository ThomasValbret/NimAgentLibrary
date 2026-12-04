## Opt-in documentary ingestion chain for host composition.
## Import `nimagent/context/documentary_ingestion`; never loaded by the facade.
## Extract at admission into a catalogue artifact; reading views never re-walk
## the corpus. Tracking reuses editable-memory observe / withdraw / revalidate.
## An explicit decoder may convert bounded binary sources before extraction.
import std/[json, os, sequtils, strutils, tables]
import ./[corpus_files, store_contract, citable_snapshot]
import ../memory/editable
import ../storage/backend
import ../runtime/errors

const
  DocumentarySessionId* = "documentary_ingestion"
  DocumentaryCatalogueArtifactId* = "documentary_catalogue_v1"
  DocumentaryNoticesArtifactId* = "documentary_revalidation_notices_v1"
  DocumentaryProducerPrefix* = "documentary_ingestion"
  DefaultMaxFiles* = 256

type
  DocumentaryClockProc* = proc(): int64 {.closure.}
    ## Injectable milliseconds clock for catalogue / notice timestamps.

  ExtractedPassage* = object
    ## One passage retained at admission, with inclusive 1-based line bounds.
    text*: string
    startLine*: int
    endLine*: int
    metadata*: JsonNode

  DocumentExtractor* = proc(relativePath, content: string): seq[ExtractedPassage] {.closure.}
    ## Pure replaceable extractor: decoded text → passages.

  DocumentDecoder* = proc(relativePath, rawContent: string): string {.closure.}
    ## Host-selected decoder; output is retained as the source text. No implicit engine.

  AdmittedDocument* = object
    relativePath*: string
    sourceUri*: string
    fragmentId*: string
    revision*: string
    contentSha256*: string
    sourceSha256*: string ## Input bytes hash (decoded text hash remains contentSha256).
    passages*: seq[ExtractedPassage]
    admittedAtMs*: int64

  RevalidationNoticeKind* = enum
    rnkModified = "modified"
    rnkDeleted = "deleted"

  RevalidationNotice* = object
    id*: string
    kind*: RevalidationNoticeKind
    relativePath*: string
    sourceUri*: string
    previousRevision*: string
    newRevision*: string
    reason*: string
    createdAtMs*: int64
    acknowledged*: bool

  DocumentarySyncResult* = object
    admitted*: seq[string]
    modified*: seq[string]
    deleted*: seq[string]
    unavailable*: seq[string] ## Present but not inspected; never infer deletion.

  DocumentaryIngestion* = ref object
    corpusDir: string
    storeDir: string
    memory: EditableMemory
    scope: MemoryScope
    extractor: DocumentExtractor
    clock: DocumentaryClockProc
    maxFiles: int
    decoder: DocumentDecoder
    maxSourceBytes: int

proc requireClock(clock: DocumentaryClockProc): int64 =
  if clock == nil:
    raise newException(ValueError,
      "documentary ingestion requires an injectable DocumentaryClockProc (no implicit wall clock)")
  clock()

proc defaultTextExtractor*(relativePath, content: string): seq[ExtractedPassage] =
  ## Default UTF-8 text extractor: blank-line paragraphs with line bounds. No OCR.
  let normalized = content.replace("\r\n", "\n")
  let lines = normalized.split('\n')
  if lines.len == 0 or (lines.len == 1 and lines[0].len == 0):
    return @[]
  var startLine = 1
  var buf: seq[string] = @[]
  proc flush(passages: var seq[ExtractedPassage], endLine: int) =
    if buf.len == 0:
      return
    let text = buf.join("\n").strip()
    if text.len > 0:
      passages.add(ExtractedPassage(
        text: text,
        startLine: startLine,
        endLine: endLine,
        metadata: %*{"kind": "paragraph", "path": relativePath}
      ))
    buf = @[]
  for i, line in lines:
    let lineNo = i + 1
    if line.strip().len == 0:
      if buf.len > 0:
        flush(result, lineNo - 1)
      startLine = lineNo + 1
    else:
      if buf.len == 0:
        startLine = lineNo
      buf.add(line)
  if buf.len > 0:
    flush(result, lines.len)

proc openDocumentaryIngestion*(
  corpusDir, storeDir: string,
  memory: EditableMemory,
  scope: MemoryScope,
  clock: DocumentaryClockProc,
  extractor: DocumentExtractor = defaultTextExtractor,
  maxFiles: int = DefaultMaxFiles,
  decoder: DocumentDecoder = nil,
  maxSourceBytes = 0
): DocumentaryIngestion =
  ## Host composition handle. `storeDir` holds catalogue + notice artifacts.
  if corpusDir.strip().len == 0:
    raise newException(ValueError, "openDocumentaryIngestion requires a corpus directory")
  if storeDir.strip().len == 0:
    raise newException(ValueError, "openDocumentaryIngestion requires a store directory")
  if memory == nil:
    raise newException(ValueError, "openDocumentaryIngestion requires EditableMemory")
  if extractor == nil:
    raise newException(ValueError, "openDocumentaryIngestion requires a DocumentExtractor")
  if maxFiles < 1:
    raise newException(ValueError, "maxFiles must be >= 1")
  if maxSourceBytes < 0 or (decoder != nil and maxSourceBytes <= 0):
    raise newException(ValueError, "Decoder requires a positive source byte bound")
  discard requireClock(clock)
  DocumentaryIngestion(
    corpusDir: absolutePath(corpusDir),
    storeDir: absolutePath(storeDir),
    memory: memory,
    scope: scope,
    extractor: extractor,
    clock: clock,
    maxFiles: maxFiles, decoder: decoder, maxSourceBytes: maxSourceBytes
  )

proc openStore(ing: DocumentaryIngestion): FileStorageBackend =
  newFileStorageBackend(ing.storeDir, DocumentarySessionId)

proc passageToJson(p: ExtractedPassage): JsonNode =
  let meta = if p.metadata == nil: newJObject() else: p.metadata
  %*{
    "text": p.text,
    "startLine": p.startLine,
    "endLine": p.endLine,
    "metadata": meta
  }

proc passageFromJson(n: JsonNode): ExtractedPassage =
  ExtractedPassage(
    text: n{"text"}.getStr(""),
    startLine: n{"startLine"}.getInt(0),
    endLine: n{"endLine"}.getInt(0),
    metadata: (if n.hasKey("metadata"): n["metadata"] else: newJObject())
  )

proc docToJson(d: AdmittedDocument): JsonNode =
  var passages = newJArray()
  for p in d.passages:
    passages.add(passageToJson(p))
  %*{
    "relativePath": d.relativePath,
    "sourceUri": d.sourceUri,
    "fragmentId": d.fragmentId,
    "revision": d.revision,
    "contentSha256": d.contentSha256,
    "sourceSha256": d.sourceSha256,
    "passages": passages,
    "admittedAtMs": d.admittedAtMs
  }

proc docFromJson(n: JsonNode): AdmittedDocument =
  result = AdmittedDocument(
    relativePath: n{"relativePath"}.getStr(""),
    sourceUri: n{"sourceUri"}.getStr(""),
    fragmentId: n{"fragmentId"}.getStr(""),
    revision: n{"revision"}.getStr(""),
    contentSha256: n{"contentSha256"}.getStr(""),
    sourceSha256: n{"sourceSha256"}.getStr(n{"contentSha256"}.getStr("")),
    admittedAtMs: n{"admittedAtMs"}.getBiggestInt(0)
  )
  if n.hasKey("passages") and n["passages"].kind == JArray:
    for p in n["passages"]:
      result.passages.add(passageFromJson(p))

proc noticeToJson(n: RevalidationNotice): JsonNode =
  %*{
    "id": n.id,
    "kind": $n.kind,
    "relativePath": n.relativePath,
    "sourceUri": n.sourceUri,
    "previousRevision": n.previousRevision,
    "newRevision": n.newRevision,
    "reason": n.reason,
    "createdAtMs": n.createdAtMs,
    "acknowledged": n.acknowledged
  }

proc noticeFromJson(n: JsonNode): RevalidationNotice =
  RevalidationNotice(
    id: n{"id"}.getStr(""),
    kind: parseEnum[RevalidationNoticeKind](n{"kind"}.getStr("modified")),
    relativePath: n{"relativePath"}.getStr(""),
    sourceUri: n{"sourceUri"}.getStr(""),
    previousRevision: n{"previousRevision"}.getStr(""),
    newRevision: n{"newRevision"}.getStr(""),
    reason: n{"reason"}.getStr(""),
    createdAtMs: n{"createdAtMs"}.getBiggestInt(0),
    acknowledged: n{"acknowledged"}.getBool(false)
  )

proc loadCatalogue(backend: FileStorageBackend): OrderedTable[string, AdmittedDocument] =
  result = initOrderedTable[string, AdmittedDocument]()
  if not backend.hasArtifact(DocumentaryCatalogueArtifactId):
    return
  let raw = backend.getArtifactRaw(DocumentaryCatalogueArtifactId)
  let root = parseJson(raw)
  if root{"schemaVersion"}.getInt() != 1:
    raise newException(StorageError, "Unsupported documentary catalogue schema")
  if root.hasKey("documents") and root["documents"].kind == JArray:
    for item in root["documents"]:
      let doc = docFromJson(item)
      if doc.relativePath.len > 0:
        result[doc.relativePath] = doc

proc saveCatalogue(backend: FileStorageBackend, docs: OrderedTable[string, AdmittedDocument]) =
  var arr = newJArray()
  for _, doc in docs.pairs:
    arr.add(docToJson(doc))
  let payload = %*{"schemaVersion": 1, "documents": arr}
  discard backend.putArtifact(
    sessionId = DocumentarySessionId,
    runId = "catalogue",
    actionId = "save_catalogue",
    toolName = "documentary_ingestion",
    rawContent = $payload,
    status = "ok",
    preferredArtifactId = DocumentaryCatalogueArtifactId
  )

proc loadNotices(backend: FileStorageBackend): seq[RevalidationNotice] =
  result = @[]
  if not backend.hasArtifact(DocumentaryNoticesArtifactId):
    return
  let raw = backend.getArtifactRaw(DocumentaryNoticesArtifactId)
  let root = parseJson(raw)
  if root{"schemaVersion"}.getInt() != 1:
    raise newException(StorageError, "Unsupported documentary notices schema")
  if root.hasKey("notices") and root["notices"].kind == JArray:
    for item in root["notices"]:
      result.add(noticeFromJson(item))

proc saveNotices(backend: FileStorageBackend, notices: seq[RevalidationNotice]) =
  var arr = newJArray()
  for n in notices:
    arr.add(noticeToJson(n))
  let payload = %*{"schemaVersion": 1, "notices": arr}
  discard backend.putArtifact(
    sessionId = DocumentarySessionId,
    runId = "notices",
    actionId = "save_notices",
    toolName = "documentary_ingestion",
    rawContent = $payload,
    status = "ok",
    preferredArtifactId = DocumentaryNoticesArtifactId
  )

proc enqueueNotice(
  backend: FileStorageBackend,
  kind: RevalidationNoticeKind,
  relativePath, sourceUri, previousRevision, newRevision, reason: string,
  createdAtMs: int64
) =
  var notices = loadNotices(backend)
  let id = "notice:" & computeContentSha256(
    $kind & "\n" & relativePath & "\n" & previousRevision & "\n" & newRevision & "\n" & $createdAtMs
  )[0 ..< 16]
  for n in notices:
    if n.id == id:
      return
  notices.add(RevalidationNotice(
    id: id,
    kind: kind,
    relativePath: relativePath,
    sourceUri: sourceUri,
    previousRevision: previousRevision,
    newRevision: newRevision,
    reason: reason,
    createdAtMs: createdAtMs,
    acknowledged: false
  ))
  saveNotices(backend, notices)

proc admitOne(
  ing: DocumentaryIngestion,
  relativePath, content: string,
  atMs: int64
): AdmittedDocument =
  let rawDigest = computeContentSha256(content)
  let decoded = if ing.decoder == nil: content else: ing.decoder(relativePath, content)
  let normalized = decoded.replace("\r\n", "\n")
  let passages = ing.extractor(relativePath, normalized)
  let producer = DocumentaryProducerPrefix & ":admit"
  let meta = ing.memory.observeMemorySource(
    ing.scope, relativePath, normalized, producerActionId = producer
  )
  AdmittedDocument(
    relativePath: relativePath,
    sourceUri: meta.sourceUri,
    fragmentId: meta.fragmentId,
    revision: meta.revision,
    contentSha256: meta.contentSha256, sourceSha256: rawDigest,
    passages: passages,
    admittedAtMs: atMs
  )

proc withdrawDependents(ing: DocumentaryIngestion, sourceUri, reason: string) =
  ## Withdraw current cards whose provenance names the deleted source.
  let cards = ing.memory.searchMemory(limit = 1000)
  for card in cards:
    var depends = false
    for dep in card.provenance:
      if dep.sourceUri == sourceUri:
        depends = true
        break
    if depends and card.state == mcsCurrent:
      discard ing.memory.withdrawMemory(ing.scope, card.id, card.revision, reason)

proc admitCorpus*(ing: DocumentaryIngestion): seq[AdmittedDocument] =
  ## Bounded discovery + extract-at-admission + register with provenance/revision.
  if ing == nil:
    raise newException(ValueError, "DocumentaryIngestion handle is required")
  let enumRes = enumerateAuthorizedCorpusFiles(ing.corpusDir)
  if not enumRes.ok:
    raise newException(ValueError, enumRes.code & ": " & enumRes.reason)
  var backend = ing.openStore()
  defer: backend.close()
  var catalogue = loadCatalogue(backend)
  let atMs = requireClock(ing.clock)
  var count = 0
  for rel in enumRes.relativeFiles:
    if count >= ing.maxFiles:
      break
    if catalogue.hasKey(rel):
      continue
    let authRead = readAuthorizedCorpusFile(ing.corpusDir, rel,
      preserveBytes = ing.decoder != nil, maxBytes = ing.maxSourceBytes)
    if not authRead.ok:
      continue
    let doc = ing.admitOne(authRead.normalizedUri, authRead.content, atMs)
    catalogue[doc.relativePath] = doc
    result.add(doc)
    inc count
  saveCatalogue(backend, catalogue)

proc listAdmittedDocuments*(ing: DocumentaryIngestion): seq[AdmittedDocument] =
  ## Reading view: catalogue only — never re-walks the corpus.
  if ing == nil:
    raise newException(ValueError, "DocumentaryIngestion handle is required")
  var backend = ing.openStore()
  defer: backend.close()
  let catalogue = loadCatalogue(backend)
  for _, doc in catalogue.pairs:
    result.add(doc)

proc listAdmittedPassages*(ing: DocumentaryIngestion, relativePath: string): seq[ExtractedPassage] =
  ## Reading view for one document's passages from the admission catalogue.
  if ing == nil:
    raise newException(ValueError, "DocumentaryIngestion handle is required")
  let key = relativePath.strip()
  var backend = ing.openStore()
  defer: backend.close()
  let catalogue = loadCatalogue(backend)
  if catalogue.hasKey(key):
    return catalogue[key].passages
  @[]

proc syncDocumentaryCorpus*(ing: DocumentaryIngestion): DocumentarySyncResult =
  ## Detect modification (fingerprint/revision) and deletion; propagate to cards;
  ## enqueue revalidation notices; admit new files within the bound.
  if ing == nil:
    raise newException(ValueError, "DocumentaryIngestion handle is required")
  let enumRes = enumerateAuthorizedCorpusFiles(ing.corpusDir)
  if not enumRes.ok:
    raise newException(ValueError, enumRes.code & ": " & enumRes.reason)
  var onDisk = initOrderedTable[string, string]()
  var count = 0
  for rel in enumRes.relativeFiles:
    if count >= ing.maxFiles:
      break
    let authRead = readAuthorizedCorpusFile(ing.corpusDir, rel,
      preserveBytes = ing.decoder != nil, maxBytes = ing.maxSourceBytes)
    if not authRead.ok:
      continue
    onDisk[authRead.normalizedUri] = authRead.content
    inc count
  var backend = ing.openStore()
  defer: backend.close()
  var catalogue = loadCatalogue(backend)
  let atMs = requireClock(ing.clock)
  # Deletions first.
  for path in toSeq(catalogue.keys):
    if path notin onDisk and path in enumRes.relativeFiles:
      result.unavailable.add(path)
      continue
    if path notin enumRes.relativeFiles:
      let old = catalogue[path]
      ing.withdrawDependents(old.sourceUri, "documentary source deleted: " & path)
      discard ing.memory.observeMemorySource(ing.scope, path,
        "[documentary source removed: " & old.revision & "]",
        producerActionId = DocumentaryProducerPrefix & ":deleted")
      enqueueNotice(
        backend, rnkDeleted, path, old.sourceUri, old.revision, "",
        "Source deleted from authorized corpus", atMs
      )
      catalogue.del(path)
      result.deleted.add(path)
  # Modifications and new admissions.
  for path, content in onDisk.pairs:
    let digest = computeContentSha256(content)
    if catalogue.hasKey(path):
      let old = catalogue[path]
      if old.sourceSha256 == digest:
        continue
      let doc = ing.admitOne(path, content, atMs)
      enqueueNotice(
        backend, rnkModified, path, doc.sourceUri, old.revision, doc.revision,
        "Source fingerprint changed; dependents need revalidation", atMs
      )
      catalogue[path] = doc
      result.modified.add(path)
    else:
      let doc = ing.admitOne(path, content, atMs)
      catalogue[path] = doc
      result.admitted.add(path)
  saveCatalogue(backend, catalogue)

proc listRevalidationNotices*(
  ing: DocumentaryIngestion,
  includeAcknowledged: bool = false
): seq[RevalidationNotice] =
  ## Host-consumable persisted notice queue (dedicated store artifact).
  if ing == nil:
    raise newException(ValueError, "DocumentaryIngestion handle is required")
  var backend = ing.openStore()
  defer: backend.close()
  for n in loadNotices(backend):
    if includeAcknowledged or not n.acknowledged:
      result.add(n)

proc acknowledgeRevalidationNotice*(ing: DocumentaryIngestion, noticeId: string): bool =
  ## Mark a notice acknowledged. Returns false if the id is unknown.
  if ing == nil:
    raise newException(ValueError, "DocumentaryIngestion handle is required")
  let id = noticeId.strip()
  if id.len == 0:
    raise newException(ValueError, "notice id is required")
  var backend = ing.openStore()
  defer: backend.close()
  var notices = loadNotices(backend)
  var found = false
  for i in 0 ..< notices.len:
    if notices[i].id == id:
      notices[i].acknowledged = true
      found = true
      break
  if found:
    saveNotices(backend, notices)
  found



proc documentaryContextStore*(ing: DocumentaryIngestion): ContextFragmentStore =
  ## Explicit opt-in view over admitted source fragments in the chosen memory scope.
  if ing == nil: raise newException(ValueError, "Documentary ingestion required")
  ing.memory.memorySourceContextStore(ing.scope)

proc verifyDocumentarySnapshot*(ing: DocumentaryIngestion,
    snap: CitableSnapshot): SnapshotCitationResult =
  ## F6 verifier on the actual existing memory fragment, plus live source freshness.
  if ing == nil: return SnapshotCitationResult(code: "corpus_inaccessible")
  for doc in ing.listAdmittedDocuments():
    if doc.sourceUri != snap.source: continue
    if doc.revision != snap.revision:
      return SnapshotCitationResult(code: "stale_revision", reason: "Documentary revision superseded")
    if doc.fragmentId != snap.fragmentId or doc.contentSha256 != snap.contentSha256 or
        snap.scope != memoryScopeName(ing.scope):
      return SnapshotCitationResult(code: "citation_identity_mismatch", reason: "Snapshot identity does not match admission")
    let live = readAuthorizedCorpusFile(ing.corpusDir, doc.relativePath,
      preserveBytes = ing.decoder != nil, maxBytes = ing.maxSourceBytes)
    if not live.ok:
      return SnapshotCitationResult(code: "corpus_inaccessible", reason: live.code)
    if computeContentSha256(live.content) != doc.sourceSha256:
      return SnapshotCitationResult(code: "stale_revision", reason: "Source bytes changed since admission")
    return verifySnapshotCitation(ing.documentaryContextStore(), snap, @[memoryScopeName(ing.scope)])
  SnapshotCitationResult(code: "stale_revision", reason: "Source no longer admitted")

proc documentarySnapshot*(ing: DocumentaryIngestion, relativePath: string,
    passageIndex: int): CitableSnapshot =
  ## No second write: construct F6 receipt from the admitted revision and range.
  if ing == nil: raise newException(ValueError, "Documentary ingestion required")
  let scopeName = memoryScopeName(ing.scope)
  for doc in ing.listAdmittedDocuments():
    if doc.relativePath != relativePath: continue
    if passageIndex < 0 or passageIndex >= doc.passages.len:
      raise newException(ValueError, "Unknown documentary passage")
    let p = doc.passages[passageIndex]
    let rd = ing.documentaryContextStore().getFragment(doc.fragmentId, doc.revision,
      @[scopeName], startLine = p.startLine, maxLines = p.endLine - p.startLine + 1)
    if rd.status != frsOk: raise newException(ValueError, "Documentary fragment unavailable")
    result = CitableSnapshot(source: doc.sourceUri, acquiredAtMs: doc.admittedAtMs,
      contentSha256: doc.contentSha256, revision: doc.revision, fragmentId: doc.fragmentId,
      provenance: rd.meta.producerActionId, scope: scopeName, range: rd.returnedRange,
      passage: CitedPassage(excerpt: p.text, startLine: p.startLine, endLine: p.endLine))
    let check = ing.verifyDocumentarySnapshot(result)
    if not check.ok: raise newException(ValueError, check.code & ": " & check.reason)
    return
  raise newException(ValueError, "Source not admitted")
