## nimagent - Context Fragment Store Contract & Autonomous No-SQL Store
## ====================================================================
## Defines the shared contract (`ContextFragmentStore`) used by both storage profiles:
##   1. `AutonomousContextStore` (this module — zero SQL, backed by `MemoryStorageBackend`
##      or `FileStorageBackend` with a lightweight in-memory lexical index reconstructible
##      on restart via `rebuildIndex`).
##   2. `SqliteContextStore` (opt-in `nimagent/context/sql_store` — SQLite metadata/scope/
##      revision index + FTS5 full-text search with lexical fallback).
##
## Core guarantees shared across profiles:
##   - Single source of truth for payloads: references existing `StorageBackend` artifacts
##     when `artifactId` is supplied, or stores content once via `putArtifact`.
##   - Scope & data-subject authorization enforced BEFORE reading or searching payloads.
##   - Historical revisions preserved and readable by `(fragmentId, revision)` while
##     `latestRevision(sourceUri)` tracks freshness and invalidates dependent conclusions.
##   - Line-range reads, byte ceilings, focused log error-window extraction, and pagination.

{.warning[LockLevel]: off.}

import ../utils/digest
import std/[algorithm, json, math, options, sequtils, sets, strutils, tables]
import ../storage/backend
import ../memory/session
import ../tools/permissions
import ../tools/registry
import ./evidence
import ./relations

const
  ContextCatalogArtifactId* = "ctx_fragment_catalog_v1"
  ContextPaginationToolName* = "read_context_fragment"
  RetrievalToolName* = "searchRelevantPassages"

type
  FragmentReadStatus* = enum
    frsOk = "ok"
    frsNotFound = "not_found"
    frsRevisionMismatch = "revision_mismatch"
    frsForbiddenScope = "forbidden_scope"
    frsForbiddenDataSubject = "forbidden_data_subject"
    frsContentUnavailable = "content_unavailable"

  FragmentReadResult* = object
    status*: FragmentReadStatus
    meta*: EvidenceFragmentMeta
    content*: string
    returnedRange*: FragmentRange
    nextStartLine*: int
    denialReason*: string

  ContextReadRecall* = object
    ## A host-verified read, projected into the current query, not a new
    ## permission or a model claim. Revision may be refreshed after a change.
    fragmentId*, sourceUri*, revision*, observedRevision*: string
    actionId*: string
    startLine*, endLine*: int ## Zero on refresh: old coordinates are not reused.
    sameTurn*: bool

  ContextSearchQuery* = object
    citedFragmentIds*: seq[string]
    observedReads*: seq[ContextReadRecall]
    exactPaths*: seq[string]
    symbols*: seq[string]
    errorSignals*: seq[string]
    lexicalTerms*: string
    relevanceAware*: bool ## Opt-in: scoped rarity weighting and exact compound identifiers.
    referenceHops*: int ## Opt-in: bounded traversal of explicitly referenced, current sources.
    includeHistoricalRevisions*: bool
    limit*: int

  ContextCandidateHit* = object
    meta*: EvidenceFragmentMeta
    score*: float
    matchReason*: string
    matchedTerms*: seq[string]
    lexicalMatches*: seq[string] ## Internal ranking evidence, not additional authority.
    exactIdentifiers*: seq[string]
    isCurrentRevision*: bool
    recommendedStartLine*: int
    recommendedLineCount*: int
    observedRange*: bool ## Retain the verified current read range rather than re-windowing it.

  LogErrorWindow* = object
    excerpt*: string
    lastLineTruncated*: bool
    startLine*: int
    endLine*: int
    totalLines*: int
    nextStartLine*: int
    matchedErrorLine*: int

  ContextFragmentStore* = ref object of RootObj
    storage*: StorageBackend
    defaultSessionId*: string

  AutonomousContextStore* = ref object of ContextFragmentStore
    fragmentsByKey*: OrderedTable[string, EvidenceFragmentMeta]
    keysByFragmentId*: OrderedTable[string, seq[string]]
    latestKeyBySource*: OrderedTable[string, string]
    latestRevBySource*: OrderedTable[string, string]
    inlinePayloads*: Table[string, string]  ## Used ONLY when `storage == nil`
    invertedIndex*: Table[string, seq[string]]

proc computeContentSha256*(data: string): string =
  sha256Hex(data)

proc sanitizeArtifactSlug*(raw: string): string =
  result = newStringOfCap(raw.len)
  for ch in raw:
    if ch in {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '_', '-'}:
      result.add(ch)
    else:
      result.add('_')
  if result.len > 40:
    result = result[0 ..< 40]
  if result.len == 0:
    result = "frag"

proc tokenizeLexical*(text: string): seq[string] =
  ## Lightweight deterministic tokenizer shared across No-SQL and fallback lexical search.
  result = @[]
  var seen = initHashSet[string]()
  var cur = newStringOfCap(24)
  for ch in text:
    if ch in {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '_'}:
      cur.add(ch.toLowerAscii())
    else:
      if cur.len >= 2 and cur notin seen:
        seen.incl(cur)
        result.add(cur)
      cur.setLen(0)
  if cur.len >= 2 and cur notin seen:
    seen.incl(cur)
    result.add(cur)

proc compoundIdentifiers*(text: string): seq[string] =
  ## Preserve identifiers such as PROJECT-001 rather than conflating their
  ## parts. Require letters, digits and a separator: dates alone are not anchors.
  var seen = initHashSet[string]()
  var cur = ""
  template flushIdentifier() =
    if cur.len >= 4 and cur.len <= 128 and
        cur.anyIt(it in {'a'..'z'}) and cur.anyIt(it in {'0'..'9'}) and
        cur.anyIt(it in {'-', '_'}) and cur notin seen:
      seen.incl(cur)
      result.add(cur)
    cur.setLen(0)
  for ch in text:
    if ch in {'a'..'z', 'A'..'Z', '0'..'9', '-', '_'}:
      cur.add(ch.toLowerAscii())
    else:
      flushIdentifier()
  flushIdentifier()

proc isScopeAllowed*(
  fragmentScope: string,
  allowedScopes: openArray[string]
): bool =
  ## Empty `allowedScopes` denies everything except explicit `"*"` wildcard.
  if allowedScopes.len == 0:
    return false
  for sc in allowedScopes:
    if sc == "*" or sc == fragmentScope:
      return true
  return false

proc isDataSubjectForbidden*(
  dataSubject: string,
  forbiddenDataSubjects: openArray[string]
): bool =
  if dataSubject.len == 0 or forbiddenDataSubjects.len == 0:
    return false
  for subj in forbiddenDataSubjects:
    if subj == dataSubject or subj == "*":
      return true
  return false

proc splitNormalizedLines*(text: string): seq[string] =
  if text.len == 0:
    return @[]
  let norm = text.replace("\r\n", "\n").replace("\r", "\n")
  result = norm.split('\n')
  if result.len > 1 and result[^1].len == 0 and norm.endsWith("\n"):
    result.setLen(result.len - 1)

proc sliceLinesBounded*(
  fullText: string,
  startLine: int = 1,
  maxLines: int = 0,
  maxBytes: int = 0
): tuple[text: string, sliceRange: FragmentRange, nextStartLine: int] =
  let lines = splitNormalizedLines(fullText)
  let totalLines = lines.len
  let totalBytes = fullText.len
  if totalLines == 0:
    return (
      "",
      FragmentRange(startLine: 0, endLine: 0, totalLines: 0, byteOffset: 0, byteLen: 0, totalBytes: 0, hasMore: false),
      0
    )

  let safeStart = clamp(max(1, startLine), 1, totalLines)
  let limitLines = if maxLines > 0: maxLines else: totalLines
  let limitBytes = if maxBytes > 0: max(64, maxBytes) else: high(int)

  var byteOffset = 0
  for idx in 0 ..< (safeStart - 1):
    byteOffset += lines[idx].len + 1

  var outLines: seq[string] = @[]
  var usedBytes = 0
  var lastLine = safeStart - 1
  var truncatedLine = false

  for idx in (safeStart - 1) ..< totalLines:
    if outLines.len >= limitLines:
      break
    let ln = lines[idx]
    let sep = if outLines.len > 0: 1 else: 0
    if usedBytes + sep + ln.len > limitBytes:
      if outLines.len == 0:
        let keep = max(16, limitBytes - 28)
        let clipped = ln[0 ..< min(ln.len, keep)] & " ...[line truncated]"
        outLines.add(clipped)
        usedBytes = clipped.len
        lastLine = idx + 1
        truncatedLine = true
      break
    outLines.add(ln)
    usedBytes += sep + ln.len
    lastLine = idx + 1

  let joined = outLines.join("\n")
  let hasMore = (lastLine < totalLines) or truncatedLine
  let nextStart = if lastLine < totalLines: lastLine + 1 else: 0
  let r = FragmentRange(
    startLine: safeStart,
    endLine: max(safeStart, lastLine),
    totalLines: totalLines,
    byteOffset: byteOffset,
    byteLen: joined.len,
    totalBytes: totalBytes,
    hasMore: hasMore, lastLineTruncated: truncatedLine
  )
  return (joined, r, nextStart)

proc extractLogErrorWindow*(
  fullText: string,
  errorHints: openArray[string] = [],
  contextBefore: int = 8,
  contextAfter: int = 12,
  maxWindowLines: int = 36,
  maxBytes: int = 3200
): LogErrorWindow =
  ## Locates the most diagnostic error/failure line inside a potentially large log and
  ## returns a bounded window `[startLine..endLine]` with 1-based line numbers + `nextStartLine`.
  let lines = splitNormalizedLines(fullText)
  let total = lines.len
  if total == 0:
    return LogErrorWindow()

  const defaultSignals = [
    "error:", "failed", "[fail]", "assertiondefect", "exception",
    "traceback", "panic:", "fatal:", "segmentation fault", "mismatch"
  ]

  var bestIdx = -1
  for i, ln in lines:
    let low = ln.toLowerAscii()
    for h in errorHints:
      if h.strip().len > 0 and low.contains(h.strip().toLowerAscii()):
        bestIdx = i
        break
    if bestIdx >= 0:
      break

  if bestIdx < 0:
    for i, ln in lines:
      let low = ln.toLowerAscii()
      for sig in defaultSignals:
        if low.contains(sig):
          bestIdx = i
          break
      if bestIdx >= 0:
        break

  let anchorLine = if bestIdx >= 0: bestIdx + 1 else: max(1, total - maxWindowLines + 1)
  let winStart = max(1, anchorLine - max(0, contextBefore))
  let desiredCount = min(max(4, maxWindowLines), contextBefore + contextAfter + 1)
  let sliced = sliceLinesBounded(
    fullText = fullText,
    startLine = winStart,
    maxLines = desiredCount,
    maxBytes = maxBytes
  )
  return LogErrorWindow(
    excerpt: sliced.text,
    lastLineTruncated: sliced.sliceRange.lastLineTruncated,
    startLine: sliced.sliceRange.startLine,
    endLine: sliced.sliceRange.endLine,
    totalLines: total,
    nextStartLine: sliced.nextStartLine,
    matchedErrorLine: (if bestIdx >= 0: bestIdx + 1 else: 0)
  )

# ── Base Polymorphic Contract (`ContextFragmentStore`) ──

method storeProfileName*(store: ContextFragmentStore): string {.base.} =
  "abstract"

method putFragment*(
  store: ContextFragmentStore,
  fragmentId: string,
  sourceUri: string,
  revision: string,
  scope: string,
  content: string,
  sourceKind: EvidenceSourceKind = eskFile,
  producerActionId: string = "",
  artifactId: string = "",
  dataSubject: string = "",
  symbols: seq[string] = @[],
  subjectRevision: string = "",
  sessionId: string = "",
  ledger: EvidenceLedger = nil,
  session: Session = nil
): EvidenceFragmentMeta {.base.} =
  raise newException(Defect, "putFragment not implemented on abstract ContextFragmentStore")

method getFragment*(
  store: ContextFragmentStore,
  fragmentId: string,
  revision: string = "",
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  startLine: int = 1,
  maxLines: int = 0,
  maxBytes: int = 0
): FragmentReadResult {.base.} =
  raise newException(Defect, "getFragment not implemented on abstract ContextFragmentStore")

method latestRevision*(store: ContextFragmentStore, sourceUri: string): Option[string] {.base.} =
  return none(string)

method listAllFragments*(store: ContextFragmentStore): seq[EvidenceFragmentMeta] {.base.} =
  return @[]

method searchCandidates*(
  store: ContextFragmentStore,
  query: ContextSearchQuery,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[]
): seq[ContextCandidateHit] {.base.} =
  return @[]

method rebuildIndex*(store: ContextFragmentStore) {.base.} =
  discard

# ── Autonomous No-SQL Context Store Implementation (`AutonomousContextStore`) ──

proc newAutonomousContextStore*(
  storage: StorageBackend = nil,
  defaultSessionId: string = ""
): AutonomousContextStore =
  let backend = if storage != nil: storage else: newMemoryStorageBackend()
  let sid =
    if defaultSessionId.strip().len > 0: defaultSessionId.strip()
    elif backend != nil and backend.fixedSessionId().len > 0: backend.fixedSessionId()
    else: ""
  AutonomousContextStore(
    storage: backend,
    defaultSessionId: sid,
    fragmentsByKey: initOrderedTable[string, EvidenceFragmentMeta](),
    keysByFragmentId: initOrderedTable[string, seq[string]](),
    latestKeyBySource: initOrderedTable[string, string](),
    latestRevBySource: initOrderedTable[string, string](),
    inlinePayloads: initTable[string, string](),
    invertedIndex: initTable[string, seq[string]]()
  )

type
  PreparedFragmentCandidate* = object
    vKey*: string
    effectiveSessionId*: string
    explicitArtifactId*: string
    effectiveContent*: string
    candidateMeta*: EvidenceFragmentMeta

proc buildFragmentArtifactId*(fragmentId, revision: string): string =
  let vKey = fragmentVersionKey(fragmentId, revision)
  let keyHash = computeContentSha256(vKey)[0 ..< 16]
  let idSlug = sanitizeArtifactSlug(fragmentId)
  let revSlug = sanitizeArtifactSlug(revision)
  "ctx_" &
    idSlug[0 ..< min(24, idSlug.len)] & "_" &
    revSlug[0 ..< min(12, revSlug.len)] & "_" &
    keyHash

proc tryReadRawPayload*(
  storage: StorageBackend,
  meta: EvidenceFragmentMeta,
  hasInlinePayload: bool,
  inlinePayload: string
): tuple[ok: bool, content: string, reason: string] =
  ## Distinguishes a genuinely empty fragment (`ok = true, content = ""`, verified by SHA-256)
  ## from a missing, unreadable, or corrupted backing artifact (`ok = false` -> `frsContentUnavailable`).
  if meta.artifactId.len > 0:
    if storage == nil:
      return (false, "", "Backing storage is unavailable for artifact '" & meta.artifactId & "'.")
    if not storage.hasArtifact(meta.artifactId):
      return (false, "", "Referenced artifact '" & meta.artifactId & "' is missing from storage.")
    var raw = ""
    try:
      raw = storage.getArtifactRaw(meta.artifactId)
    except CatchableError as e:
      return (false, "", "Referenced artifact '" & meta.artifactId & "' could not be read: " & e.msg)
    if meta.contentSha256.len > 0 and computeContentSha256(raw) != meta.contentSha256:
      return (false, "", "Referenced artifact '" & meta.artifactId & "' failed SHA-256 integrity verification.")
    return (true, raw, "")

  if not hasInlinePayload:
    return (
      false,
      "",
      "Inline payload is unavailable for fragment '" & meta.fragmentId & "@" & meta.revision & "'."
    )
  if meta.contentSha256.len > 0 and computeContentSha256(inlinePayload) != meta.contentSha256:
    return (
      false,
      "",
      "Inline payload failed SHA-256 integrity verification for '" & meta.fragmentId & "@" & meta.revision & "'."
    )
  return (true, inlinePayload, "")

proc prepareFragmentPutCandidate*(
  store: ContextFragmentStore,
  fragmentId: string,
  sourceUri: string,
  revision: string,
  scope: string,
  content: string,
  sourceKind: EvidenceSourceKind,
  producerActionId: string,
  artifactId: string,
  dataSubject: string,
  symbols: seq[string],
  subjectRevision: string,
  sessionId: string,
  ledger: EvidenceLedger,
  session: Session
): PreparedFragmentCandidate =
  ## Performs all pre-mutation identity, session-coherence, and existing-artifact validations
  ## shared across `AutonomousContextStore` and `SqliteContextStore`.
  let cleanFragId = fragmentId.strip()
  let cleanSource = sourceUri.strip()
  let cleanScope = scope.strip()
  let cleanDataSubject = dataSubject.strip()
  let cleanSubjRev = subjectRevision.strip()
  let cleanProducer = producerActionId.strip()
  let explicitArtId = artifactId.strip()
  let reqRev = revision.strip()

  if cleanFragId.len == 0 or cleanSource.len == 0 or cleanScope.len == 0:
    raiseEvidenceConflict(
      eckInvalidIdentity,
      cleanFragId,
      reqRev,
      cleanSource,
      "Fragment registration requires non-empty fragmentId, sourceUri, and scope."
    )

  let reqSid = sessionId.strip()
  if session != nil and session.sessionId.strip().len > 0 and reqSid.len > 0 and
     reqSid != session.sessionId.strip():
    raiseEvidenceConflict(
      eckSessionMismatch,
      cleanFragId,
      reqRev,
      cleanSource,
      "Session mismatch between sessionId '" & reqSid & "' and Session '" & session.sessionId & "'."
    )

  let effSid =
    if reqSid.len > 0: reqSid
    elif session != nil and session.sessionId.strip().len > 0: session.sessionId.strip()
    elif store.defaultSessionId.len > 0: store.defaultSessionId
    elif store.storage != nil and store.storage.fixedSessionId().len > 0: store.storage.fixedSessionId()
    else: "ctx_session"

  if store.defaultSessionId.len > 0 and effSid != store.defaultSessionId:
    raiseEvidenceConflict(
      eckSessionMismatch,
      cleanFragId,
      reqRev,
      cleanSource,
      "Session '" & effSid & "' conflicts with ContextFragmentStore defaultSessionId '" & store.defaultSessionId & "'."
    )

  if store.storage != nil:
    let fixedSid = store.storage.fixedSessionId()
    if fixedSid.len > 0 and effSid.len > 0 and fixedSid != effSid:
      raiseEvidenceConflict(
        eckSessionMismatch,
        cleanFragId,
        reqRev,
        cleanSource,
        "Session '" & effSid & "' conflicts with StorageBackend session '" & fixedSid & "'."
      )

  var effectiveContent = content
  if explicitArtId.len > 0:
    if store.storage == nil or not store.storage.hasArtifact(explicitArtId):
      raiseEvidenceConflict(
        eckArtifactMissing,
        cleanFragId,
        reqRev,
        cleanSource,
        "Referenced artifact '" & explicitArtId & "' does not exist in StorageBackend."
      )
    let artMetaOpt = store.storage.getArtifactMeta(explicitArtId)
    if artMetaOpt.isSome:
      let artSid = artMetaOpt.get().sessionId.strip()
      if artSid.len > 0 and effSid.len > 0 and artSid != effSid:
        raiseEvidenceConflict(
          eckSessionMismatch,
          cleanFragId,
          reqRev,
          cleanSource,
          "Referenced artifact '" & explicitArtId & "' belongs to session '" &
          artSid & "' (expected '" & effSid & "')."
        )
    var artBytes = ""
    try:
      artBytes = store.storage.getArtifactRaw(explicitArtId)
    except CatchableError as e:
      raiseEvidenceConflict(
        eckArtifactMissing,
        cleanFragId,
        reqRev,
        cleanSource,
        "Referenced artifact '" & explicitArtId & "' could not be read: " & e.msg
      )
    if content.len > 0 and content != artBytes:
      raiseEvidenceConflict(
        eckArtifactContentMismatch,
        cleanFragId,
        reqRev,
        cleanSource,
        "Inline content mismatches bytes of referenced artifact '" & explicitArtId & "'."
      )
    effectiveContent = artBytes

  let digest = computeContentSha256(effectiveContent)
  let effRev = if reqRev.len > 0: reqRev else: digest[0 ..< 16]
  let lines = splitNormalizedLines(effectiveContent)
  let candidateMeta = EvidenceFragmentMeta(
    fragmentId: cleanFragId,
    sourceUri: cleanSource,
    sourceKind: sourceKind,
    revision: effRev,
    scope: cleanScope,
    dataSubject: cleanDataSubject,
    producerActionId: cleanProducer,
    artifactId: explicitArtId,
    range: FragmentRange(
      startLine: (if lines.len > 0: 1 else: 0),
      endLine: lines.len,
      totalLines: lines.len,
      byteOffset: 0,
      byteLen: effectiveContent.len,
      totalBytes: effectiveContent.len,
      hasMore: false
    ),
    contentSha256: digest,
    symbols: symbols,
    subjectRevision: cleanSubjRev,
    supersededByRevision: "",
    createdAtMs: nowUnixMs()
  )

  let vKey = fragmentVersionKey(cleanFragId, effRev)
  if ledger != nil and ledger.fragmentsByKey.hasKey(vKey):
    validateFragmentIdentityCompatible(
      ledger.fragmentsByKey[vKey],
      candidateMeta,
      checkExplicitArtifactId = (explicitArtId.len > 0)
    )

  return PreparedFragmentCandidate(
    vKey: vKey,
    effectiveSessionId: effSid,
    explicitArtifactId: explicitArtId,
    effectiveContent: effectiveContent,
    candidateMeta: candidateMeta
  )

proc tryReadAutonomousPayload(
  store: AutonomousContextStore,
  meta: EvidenceFragmentMeta
): tuple[ok: bool, content: string, reason: string] =
  let key = fragmentVersionKey(meta.fragmentId, meta.revision)
  let hasInline = store.inlinePayloads.hasKey(key)
  let inlineVal = if hasInline: store.inlinePayloads[key] else: ""
  tryReadRawPayload(store.storage, meta, hasInline, inlineVal)

proc indexFragmentTokensInternal(
  store: AutonomousContextStore,
  meta: EvidenceFragmentMeta,
  content: string
) =
  let key = fragmentVersionKey(meta.fragmentId, meta.revision)
  let combined =
    meta.fragmentId & " " & meta.sourceUri & " " & meta.symbols.join(" ") & "\n" & content
  for tok in tokenizeLexical(combined):
    var bucket = store.invertedIndex.getOrDefault(tok, @[])
    if key notin bucket:
      bucket.add(key)
    store.invertedIndex[tok] = bucket

proc persistCatalogInternal(store: AutonomousContextStore, catalogSessionId: string = "") =
  if store.storage == nil:
    return
  let catSid =
    if catalogSessionId.len > 0: catalogSessionId
    elif store.defaultSessionId.len > 0: store.defaultSessionId
    elif store.storage.fixedSessionId().len > 0: store.storage.fixedSessionId()
    else: "ctx_session"
  var jFrags = newJArray()
  for _, m in store.fragmentsByKey.pairs:
    jFrags.add(fragmentMetaToJson(m))
  var jLatestRev = newJObject()
  for src, rev in store.latestRevBySource.pairs:
    jLatestRev[src] = %rev
  var jLatestKey = newJObject()
  for src, k in store.latestKeyBySource.pairs:
    jLatestKey[src] = %k
  let catalogJson = %*{
    "schemaVersion": 1,
    "fragments": jFrags,
    "latestRevBySource": jLatestRev,
    "latestKeyBySource": jLatestKey
  }
  discard store.storage.putArtifact(
    sessionId = catSid,
    runId = "ctx_catalog",
    actionId = "ctx_catalog_sync",
    toolName = "context_catalog",
    rawContent = $catalogJson,
    status = "ok",
    preferredArtifactId = ContextCatalogArtifactId
  )

method storeProfileName*(store: AutonomousContextStore): string =
  "autonomous_nosql"

method putFragment*(
  store: AutonomousContextStore,
  fragmentId: string,
  sourceUri: string,
  revision: string,
  scope: string,
  content: string,
  sourceKind: EvidenceSourceKind = eskFile,
  producerActionId: string = "",
  artifactId: string = "",
  dataSubject: string = "",
  symbols: seq[string] = @[],
  subjectRevision: string = "",
  sessionId: string = "",
  ledger: EvidenceLedger = nil,
  session: Session = nil
): EvidenceFragmentMeta =
  let prep = prepareFragmentPutCandidate(
    store = store,
    fragmentId = fragmentId,
    sourceUri = sourceUri,
    revision = revision,
    scope = scope,
    content = content,
    sourceKind = sourceKind,
    producerActionId = producerActionId,
    artifactId = artifactId,
    dataSubject = dataSubject,
    symbols = symbols,
    subjectRevision = subjectRevision,
    sessionId = sessionId,
    ledger = ledger,
    session = session
  )

  if store.fragmentsByKey.hasKey(prep.vKey):
    let existingMeta = store.fragmentsByKey[prep.vKey]
    validateFragmentIdentityCompatible(
      existingMeta,
      prep.candidateMeta,
      checkExplicitArtifactId = (prep.explicitArtifactId.len > 0)
    )
    let existingPayload = store.tryReadAutonomousPayload(existingMeta)
    if existingPayload.ok and existingPayload.content != prep.effectiveContent:
      raiseEvidenceConflict(
        eckContentMismatch,
        existingMeta.fragmentId,
        existingMeta.revision,
        existingMeta.sourceUri,
        "Evidence conflict on '" & prep.vKey & "': stored payload bytes differ from candidate."
      )
    if ledger != nil and not ledger.fragmentsByKey.hasKey(prep.vKey):
      let curLatest = store.latestRevBySource.getOrDefault(existingMeta.sourceUri, "")
      if curLatest.len == 0 or curLatest == existingMeta.revision:
        discard ledger.observeSourceRevision(existingMeta, session = session)
    return existingMeta

  var meta = prep.candidateMeta
  if meta.artifactId.len == 0 and store.storage != nil:
    let prefId = buildFragmentArtifactId(meta.fragmentId, meta.revision)
    let artMeta = store.storage.putArtifact(
      sessionId = prep.effectiveSessionId,
      runId = "ctx_store",
      actionId = (if meta.producerActionId.len > 0: meta.producerActionId else: "ctx_put"),
      toolName = "context_fragment",
      rawContent = prep.effectiveContent,
      status = "ok",
      preferredArtifactId = prefId
    )
    meta.artifactId = artMeta.artifactId
    if session != nil:
      session.registerArtifact(meta.artifactId)
  elif meta.artifactId.len > 0 and session != nil:
    session.registerArtifact(meta.artifactId)

  let cleanSource = meta.sourceUri
  let effRev = meta.revision
  let prevRev = store.latestRevBySource.getOrDefault(cleanSource, "")
  if prevRev.len > 0 and prevRev != effRev:
    var existingKeys: seq[string] = @[]
    for k in store.fragmentsByKey.keys:
      existingKeys.add(k)
    for k in existingKeys:
      var oldM = store.fragmentsByKey[k]
      if oldM.sourceUri == cleanSource and oldM.revision != effRev and oldM.supersededByRevision.len == 0:
        oldM.supersededByRevision = effRev
        store.fragmentsByKey[k] = oldM

  store.fragmentsByKey[prep.vKey] = meta
  if store.storage == nil:
    store.inlinePayloads[prep.vKey] = prep.effectiveContent

  var fKeys = store.keysByFragmentId.getOrDefault(meta.fragmentId, @[])
  if prep.vKey notin fKeys:
    fKeys.add(prep.vKey)
  store.keysByFragmentId[meta.fragmentId] = fKeys

  store.latestRevBySource[cleanSource] = effRev
  store.latestKeyBySource[cleanSource] = prep.vKey

  if store.defaultSessionId.len == 0:
    store.defaultSessionId = prep.effectiveSessionId
  store.indexFragmentTokensInternal(meta, prep.effectiveContent)
  store.persistCatalogInternal(prep.effectiveSessionId)

  if ledger != nil:
    discard ledger.observeSourceRevision(meta, session = session)
  elif session != nil and prevRev.len > 0 and prevRev != effRev:
    discard session.invalidateSummariesForSource(cleanSource, effRev)

  return meta

method latestRevision*(store: AutonomousContextStore, sourceUri: string): Option[string] =
  if store != nil and store.latestRevBySource.hasKey(sourceUri.strip()):
    return some(store.latestRevBySource[sourceUri.strip()])
  return none(string)

method listAllFragments*(store: AutonomousContextStore): seq[EvidenceFragmentMeta] =
  result = @[]
  if store == nil:
    return
  for _, m in store.fragmentsByKey.pairs:
    result.add(m)

method getFragment*(
  store: AutonomousContextStore,
  fragmentId: string,
  revision: string = "",
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  startLine: int = 1,
  maxLines: int = 0,
  maxBytes: int = 0
): FragmentReadResult =
  let cleanId = fragmentId.strip()
  let cleanRev = revision.strip()
  if store == nil or not store.keysByFragmentId.hasKey(cleanId):
    return FragmentReadResult(
      status: frsNotFound,
      denialReason: "Fragment '" & cleanId & "' not found."
    )

  var targetKey = ""
  if cleanRev.len > 0:
    let candidateKey = fragmentVersionKey(cleanId, cleanRev)
    if not store.fragmentsByKey.hasKey(candidateKey):
      return FragmentReadResult(
        status: frsRevisionMismatch,
        denialReason: "Fragment '" & cleanId & "' has no revision '" & cleanRev & "'."
      )
    targetKey = candidateKey
  else:
    let allKeys = store.keysByFragmentId[cleanId]
    targetKey = allKeys[^1]

  let meta = store.fragmentsByKey[targetKey]

  # Enforce data-subject prohibition & read-scope authorization BEFORE reading payload!
  if isDataSubjectForbidden(meta.dataSubject, forbiddenDataSubjects):
    return FragmentReadResult(
      status: frsForbiddenDataSubject,
      meta: meta,
      denialReason: "Data subject '" & meta.dataSubject & "' is prohibited by mandate."
    )

  if not isScopeAllowed(meta.scope, allowedScopes):
    return FragmentReadResult(
      status: frsForbiddenScope,
      meta: meta,
      denialReason: "Scope '" & meta.scope & "' for '" & meta.sourceUri & "' is outside allowed scopes."
    )

  let payloadRes = store.tryReadAutonomousPayload(meta)
  if not payloadRes.ok:
    return FragmentReadResult(
      status: frsContentUnavailable,
      meta: meta,
      denialReason: payloadRes.reason
    )

  let sliced = sliceLinesBounded(
    fullText = payloadRes.content,
    startLine = startLine,
    maxLines = maxLines,
    maxBytes = maxBytes
  )
  return FragmentReadResult(
    status: frsOk,
    meta: meta,
    content: sliced.text,
    returnedRange: sliced.sliceRange,
    nextStartLine: sliced.nextStartLine
  )

proc scoreFragmentAgainstQuery*(
  meta: EvidenceFragmentMeta,
  rawContent: string,
  query: ContextSearchQuery,
  isCurrentRev: bool
): Option[ContextCandidateHit] =
  var score = 0.0
  var reasons: seq[string] = @[]
  var matchedTerms: seq[string] = @[]
  var lexicalMatches: seq[string] = @[]
  var exactIdentifiers: seq[string] = @[]
  var recStart = 1
  var recLines = 0
  var observedRange = false

  if isCurrentRev:
    for observation in query.observedReads:
      if observation.fragmentId != meta.fragmentId or
          observation.sourceUri != meta.sourceUri or observation.revision != meta.revision:
        continue
      score += (if observation.sameTurn: 90.0 else: 55.0)
      if observation.observedRevision == meta.revision:
        reasons.add("observed_read")
        if observation.sameTurn and observation.startLine > 0 and observation.endLine >= observation.startLine and
            observation.endLine <= meta.range.totalLines and
            observation.endLine - observation.startLine < 120:
          recStart = observation.startLine
          recLines = observation.endLine - observation.startLine + 1
          observedRange = true
      else:
        reasons.add("observed_revision_changed")
      break

  if meta.fragmentId in query.citedFragmentIds:
    score += 100.0
    reasons.add("cited_ref")
    matchedTerms.add(meta.fragmentId)

  for p in query.exactPaths:
    let cleanP = p.strip()
    if cleanP.len > 0 and (meta.sourceUri == cleanP or meta.sourceUri.endsWith("/" & cleanP) or cleanP.endsWith("/" & meta.sourceUri)):
      score += 85.0
      if "exact_path" notin reasons:
        reasons.add("exact_path")
      matchedTerms.add(cleanP)

  let lowContent = rawContent.toLowerAscii()
  for sym in query.symbols:
    let cleanSym = sym.strip()
    if cleanSym.len == 0:
      continue
    let lowSym = cleanSym.toLowerAscii()
    if cleanSym in meta.symbols or lowContent.contains(lowSym):
      score += 55.0
      if "symbol_match" notin reasons:
        reasons.add("symbol_match")
      matchedTerms.add(cleanSym)

  for sig in query.errorSignals:
    let cleanSig = sig.strip()
    if cleanSig.len == 0:
      continue
    if lowContent.contains(cleanSig.toLowerAscii()):
      score += 70.0
      if "error_signal" notin reasons:
        reasons.add("error_signal")
      matchedTerms.add(cleanSig)
      let win = extractLogErrorWindow(rawContent, [cleanSig])
      if win.matchedErrorLine > 0 and not observedRange:
        recStart = win.startLine
        recLines = win.endLine - win.startLine + 1

  let qTokens = tokenizeLexical(query.lexicalTerms)
  if qTokens.len > 0:
    let docTokens = tokenizeLexical(meta.fragmentId & " " & meta.sourceUri & " " & meta.symbols.join(" ") & " " & rawContent)
    var docSet = initHashSet[string]()
    for dt in docTokens:
      docSet.incl(dt)
    var lexHits = 0
    for qt in qTokens:
      if qt in docSet:
        inc lexHits
        matchedTerms.add(qt)
        lexicalMatches.add(qt)
    if lexHits > 0:
      score += float(lexHits) * 15.0
      reasons.add("lexical_tokens")

  if query.relevanceAware:
    let ids = compoundIdentifiers(query.lexicalTerms)
    if ids.len > 0:
      let docIds = compoundIdentifiers(meta.fragmentId & " " & meta.sourceUri &
        " " & meta.symbols.join(" ") & "\n" & rawContent)
      for id in ids:
        if id in docIds:
          exactIdentifiers.add(id)
          matchedTerms.add(id)
      if exactIdentifiers.len > 0:
        reasons.add("exact_identifier")
  if score <= 0.0 and exactIdentifiers.len == 0:
    return none(ContextCandidateHit)

  if isCurrentRev:
    score += 10.0

  if not observedRange and recStart == 1 and matchedTerms.len > 0 and meta.range.totalLines > 40:
    let lines = splitNormalizedLines(rawContent)
    let needle = matchedTerms[0].toLowerAscii()
    for idx, ln in lines:
      if ln.toLowerAscii().contains(needle):
        recStart = max(1, (idx + 1) - 6)
        recLines = 24
        break

  return some(ContextCandidateHit(
    meta: meta,
    score: score,
    matchReason: reasons.join("+"),
    matchedTerms: matchedTerms,
    lexicalMatches: lexicalMatches,
    exactIdentifiers: exactIdentifiers,
    isCurrentRevision: isCurrentRev,
    recommendedStartLine: recStart,
    recommendedLineCount: recLines,
    observedRange: observedRange
  ))

proc finishContextSearch*(store: ContextFragmentStore,
    hits: var seq[ContextCandidateHit], query: ContextSearchQuery,
    allowedScopes, forbiddenDataSubjects: seq[string]) =
  ## Both storage profiles use the same reranking and bounded explicit-reference
  ## expansion. Frequency statistics only see already authorized hits under
  ## the selected revision policy (current revisions by default).
  if query.relevanceAware and hits.len > 0:
    var df = initTable[string, int]()
    for hit in hits:
      for term in hit.lexicalMatches:
        df[term] = df.getOrDefault(term) + 1
    let n = float(hits.len)
    var weights = initTable[string, float]()
    var totalWeight = 0.0
    for term in tokenizeLexical(query.lexicalTerms):
      let weight = 1.0 + ln((n + 1.0) / (float(df.getOrDefault(term)) + 1.0))
      weights[term] = weight
      totalWeight += weight
    for hit in hits.mitems:
      var lexicalWeight = 0.0
      for term in hit.lexicalMatches:
        lexicalWeight += weights.getOrDefault(term)
      let freshness = if hit.isCurrentRevision: 10.0 else: 0.0
      let explicitScore = max(0.0, hit.score - freshness -
        15.0 * float(hit.lexicalMatches.len))
      # Keep explicit host references above ordinary matches; bound lexical
      # scores so many generic words cannot outrank an exact identifier.
      hit.score = freshness + 2.0 * explicitScore +
        40.0 * lexicalWeight / max(1.0, totalWeight)
      if hit.exactIdentifiers.len > 0:
        hit.score += 80.0
  template sortHits() =
    hits.sort(proc(a, b: ContextCandidateHit): int =
      let sc = cmp(b.score, a.score)
      if sc != 0: return sc
      let id = cmp(a.meta.fragmentId, b.meta.fragmentId)
      if id != 0 or not query.relevanceAware: return id
      return cmp(a.meta.revision, b.meta.revision))
  sortHits()

  let hops = min(MaxLinkHops, query.referenceHops)
  if query.relevanceAware and hops > 0 and hits.len > 0:
    # Select only strong, current anchors; never traverse arbitrary lexical hits.
    let seedLimit = if query.limit > 0: min(3, query.limit) else: 3
    var seeds: seq[tuple[fragmentId, revision: string]]
    for hit in hits:
      if seeds.len >= seedLimit: break
      if hit.isCurrentRevision and (hit.exactIdentifiers.len > 0 or
          "cited_ref" in hit.matchReason or "exact_path" in hit.matchReason or
          "observed_read" in hit.matchReason or "observed_revision_changed" in hit.matchReason):
        seeds.add((hit.meta.fragmentId, hit.meta.revision))
    let maxItems = if query.limit > 0:
      min(DefaultMaxLinkedItems, max(0, query.limit - seeds.len))
    else: DefaultMaxLinkedItems
    if seeds.len > 0 and maxItems > 0:
      var byId = initTable[string, EvidenceFragmentMeta]()
      var ambiguous = initHashSet[string]()
      var known = initTable[string, string]()
      for meta in store.listAllFragments():
        if not isScopeAllowed(meta.scope, allowedScopes) or
            isDataSubjectForbidden(meta.dataSubject, forbiddenDataSubjects):
          continue
        let latest = store.latestRevision(meta.sourceUri)
        if latest.isSome and latest.get != meta.revision: continue
        if byId.hasKey(meta.fragmentId) and
            (byId[meta.fragmentId].sourceUri != meta.sourceUri or
             byId[meta.fragmentId].revision != meta.revision):
          ambiguous.incl(meta.fragmentId)
        else:
          byId[meta.fragmentId] = meta
      for id in ambiguous: byId.del(id)
      # A URI mapping is used only when it is unambiguous in the admitted store.
      var ambiguousUris = initHashSet[string]()
      for id, meta in byId.pairs:
        if known.hasKey(meta.sourceUri) and known[meta.sourceUri] != id:
          ambiguousUris.incl(meta.sourceUri)
        else:
          known[meta.sourceUri] = id
      for uri in ambiguousUris: known.del(uri)

      var reads = initTable[string, FragmentReadResult]()
      # Limit actual additional reads even when referenced targets are unavailable.
      let readLimit = seeds.len + 2 * maxItems
      proc readCurrent(id: string): FragmentReadResult =
        if reads.hasKey(id): return reads[id]
        if reads.len >= readLimit or not byId.hasKey(id):
          return FragmentReadResult(status: frsNotFound)
        let meta = byId[id]
        let latest = store.latestRevision(meta.sourceUri)
        if latest.isSome and latest.get != meta.revision:
          reads[id] = FragmentReadResult(status: frsRevisionMismatch)
          return reads[id]
        var startLine = 1
        var lineCount = 120
        # Discover links from a page that was actually read, even when it lies
        # beyond the first page. Never reuse coordinates of an older revision.
        for observation in query.observedReads:
          if observation.fragmentId == id and observation.sourceUri == meta.sourceUri and
              observation.revision == meta.revision and observation.observedRevision == meta.revision and
              observation.startLine > 0 and observation.endLine >= observation.startLine and
              observation.endLine <= meta.range.totalLines and
              observation.endLine - observation.startLine < 120:
            startLine = observation.startLine
            lineCount = observation.endLine - observation.startLine + 1
            break
        result = store.getFragment(id, revision = meta.revision,
          allowedScopes = allowedScopes, forbiddenDataSubjects = forbiddenDataSubjects,
          startLine = startLine, maxLines = lineCount, maxBytes = 4096)
        if result.status == frsOk and (result.meta.sourceUri != meta.sourceUri or
            result.meta.revision != meta.revision or
            not isScopeAllowed(result.meta.scope, allowedScopes) or
            isDataSubjectForbidden(result.meta.dataSubject, forbiddenDataSubjects)):
          result = FragmentReadResult(status: frsRevisionMismatch)
        reads[id] = result

      let graph = newLinkRegistry()
      var collected = initHashSet[string]()
      proc collect(id, revision: string) =
        if id in collected: return
        collected.incl(id)
        let read = readCurrent(id)
        if read.status == frsOk and read.meta.revision == revision:
          discard graph.extractReferenceLinks(id, revision, read.content, known,
            includeFragmentIds = true, startLine = read.returnedRange.startLine)
      var validSeeds: seq[tuple[fragmentId, revision: string]]
      for seed in seeds:
        let read = readCurrent(seed.fragmentId)
        if read.status == frsOk and read.meta.revision == seed.revision:
          validSeeds.add(seed)
          collect(seed.fragmentId, seed.revision)
      let admissible: LinkTargetAdmissibilityProc = proc(
          fromId, fromRev: string, link: ContextLink, depth: int):
          tuple[admissible: bool, resolvedRevision: string] =
        let origin = readCurrent(fromId)
        let target = readCurrent(link.toFragmentId)
        if origin.status != frsOk or origin.meta.revision != fromRev or
            target.status != frsOk or target.meta.sourceUri != link.toSourceUri:
          return (false, "")
        if link.toRevision.len > 0 and link.toRevision != target.meta.revision:
          return (false, "")
        (true, target.meta.revision)
      # Build only the bounded reachable graph; reuse the SDK BFS and its
      # admissibility hook instead of a separate relation traversal.
      for depth in 1..<hops:
        let frontier = expandLinks(graph, validSeeds, depth, maxItems,
          checkTarget = admissible)
        for hop in frontier:
          let target = readCurrent(hop.link.toFragmentId)
          if target.status == frsOk:
            collect(target.meta.fragmentId, target.meta.revision)
      for hop in expandLinks(graph, validSeeds, hops, maxItems,
          checkTarget = admissible):
        let target = readCurrent(hop.link.toFragmentId)
        if target.status != frsOk: continue
        let score = 70.0 - float(hop.hop)
        var found = false
        for hit in hits.mitems:
          if hit.meta.fragmentId == target.meta.fragmentId and
              hit.meta.revision == target.meta.revision:
            hit.score = max(hit.score, score)
            hit.matchReason.add("+linked_reference:hop" & $hop.hop)
            if not hit.observedRange:
              hit.recommendedStartLine = 1
              hit.recommendedLineCount = 0
            found = true
            break
        if not found:
          hits.add(ContextCandidateHit(meta: target.meta, score: score,
            matchReason: "linked_reference:hop" & $hop.hop,
            isCurrentRevision: true, recommendedStartLine: 1))
      sortHits()
  if query.limit > 0 and hits.len > query.limit:
    hits.setLen(query.limit)

method searchCandidates*(
  store: AutonomousContextStore,
  query: ContextSearchQuery,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[]
): seq[ContextCandidateHit] =
  result = @[]
  if store == nil:
    return

  # Fast candidate pre-selection via inverted lexical index when only lexical terms are supplied,
  # combined with exact metadata scan for paths/cited IDs/error signals.
  var candidateKeys = initHashSet[string]()
  let qTokens = tokenizeLexical(query.lexicalTerms)
  for qt in qTokens:
    if store.invertedIndex.hasKey(qt):
      for k in store.invertedIndex[qt]:
        candidateKeys.incl(k)

  if query.citedFragmentIds.len > 0 or query.exactPaths.len > 0 or
     query.symbols.len > 0 or query.errorSignals.len > 0 or candidateKeys.len == 0:
    for k in store.fragmentsByKey.keys:
      candidateKeys.incl(k)

  for observation in query.observedReads:
    candidateKeys.incl(fragmentVersionKey(observation.fragmentId, observation.revision))

  for k, meta in store.fragmentsByKey.pairs:
    if k notin candidateKeys:
      continue
    if isDataSubjectForbidden(meta.dataSubject, forbiddenDataSubjects):
      continue
    if not isScopeAllowed(meta.scope, allowedScopes):
      continue
    let latestRev = store.latestRevBySource.getOrDefault(meta.sourceUri, meta.revision)
    let isCurrent = (meta.revision == latestRev)
    if not isCurrent and not query.includeHistoricalRevisions:
      continue
    let payloadRes = store.tryReadAutonomousPayload(meta)
    if not payloadRes.ok:
      continue
    let hitOpt = scoreFragmentAgainstQuery(meta, payloadRes.content, query, isCurrent)
    if hitOpt.isSome:
      result.add(hitOpt.get())

  finishContextSearch(store, result, query, allowedScopes, forbiddenDataSubjects)

method rebuildIndex*(store: AutonomousContextStore) =
  ## Reconstructs metadata tables and the in-memory lexical inverted index from
  ## `store.storage` (`ContextCatalogArtifactId` + underlying content artifacts).
  if store == nil:
    return
  store.invertedIndex = initTable[string, seq[string]]()

  if store.storage != nil and store.storage.hasArtifact(ContextCatalogArtifactId):
    store.fragmentsByKey = initOrderedTable[string, EvidenceFragmentMeta]()
    store.keysByFragmentId = initOrderedTable[string, seq[string]]()
    store.latestRevBySource = initOrderedTable[string, string]()
    store.latestKeyBySource = initOrderedTable[string, string]()

    let rawCatalog = store.storage.getArtifactRaw(ContextCatalogArtifactId)
    let node = parseJson(rawCatalog)
    if node.hasKey("latestRevBySource") and node["latestRevBySource"].kind == JObject:
      for src, rev in node["latestRevBySource"].pairs:
        store.latestRevBySource[src] = rev.getStr()
    if node.hasKey("latestKeyBySource") and node["latestKeyBySource"].kind == JObject:
      for src, k in node["latestKeyBySource"].pairs:
        store.latestKeyBySource[src] = k.getStr()
    if node.hasKey("fragments") and node["fragments"].kind == JArray:
      for item in node["fragments"]:
        let m = fragmentMetaFromJson(item)
        if m.fragmentId.len > 0:
          let vKey = fragmentVersionKey(m.fragmentId, m.revision)
          store.fragmentsByKey[vKey] = m
          var fKeys = store.keysByFragmentId.getOrDefault(m.fragmentId, @[])
          if vKey notin fKeys:
            fKeys.add(vKey)
          store.keysByFragmentId[m.fragmentId] = fKeys

  for _, meta in store.fragmentsByKey.pairs:
    let payloadRes = store.tryReadAutonomousPayload(meta)
    if payloadRes.ok:
      store.indexFragmentTokensInternal(meta, payloadRes.content)

# ── Reusable Pagination Tool Registration (`read_context_fragment`) ──

proc registerContextPaginationTool*(
  tools: ToolRegistry,
  store: ContextFragmentStore,
  allowedScopesGetter: proc(): seq[string] {.closure.},
  forbiddenSubjectsGetter: proc(): seq[string] {.closure.} = nil,
  handlesFragment: proc(fragmentId: string): bool {.closure.} = nil
) =
  ## Registers `read_context_fragment` so a model can request the next line range
  ## or specific `(fragmentId, revision)` slice when an excerpt is truncated under budget.
  if tools == nil or store == nil:
    return
  let schema = %*{
    "type": "object",
    "properties": {
      "fragmentId": {"type": "string", "description": "Exact fragment identifier or published compact readRef/ref (not filename)."},
      "revision": {"type": "string", "description": "Optional exact revision; compact references remain bound to their issued edition."},
      "startLine": {"type": "integer", "description": "Absolute 1-based source start line.", "minimum": 1, "maximum": 2147483647},
      "maxLines": {"type": "integer", "description": "Maximum lines to read (1..120).", "minimum": 1, "maximum": 120}
    },
    "required": ["fragmentId"],
    "additionalProperties": false
  }
  let pager = Tool(
    name: ContextPaginationToolName,
    description: "Read an authorized fragment. Pass the exact issued readRef/ref as fragmentId (not a filename). Optional revision must be exact; omit if unknown. startLine and maxLines are JSON integers (maxLines 1..120); no other fields. Page using nextStartLine.",
    schema: schema,
    integerStringFields: @["startLine","maxLines"],
    securityLevel: secStandard,
    permissions: {tpSafe, tpNoNetwork, tpReadOnly, tpWorkspaceOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let fragId = args{"fragmentId"}.getStr("")
      let rev = args{"revision"}.getStr("")
      # JSON Schema accepts integral JSON numbers such as 2.0. Nim getInt
      # would silently fall back to 1/60 instead; use the exact requested line.
      proc lineArg(name: string, fallback, ceiling: int): int =
        let v = args{name}
        if v == nil: return fallback
        if v.kind notin {JInt,JFloat}: return 0
        let n = v.getFloat
        if n.classify in {fcNan,fcInf,fcNegInf} or n < 1 or n > float(ceiling) or n != floor(n):
          return 0
        int(n)
      let sLine = lineArg("startLine",1,2147483647)
      let mLines = lineArg("maxLines",60,120)
      if sLine == 0 or mLines == 0:
        return $(%*{"ok":false,"status":"invalid_line_range"})
      let scopes = if allowedScopesGetter != nil: allowedScopesGetter() else: @[]
      let forbidden = if forbiddenSubjectsGetter != nil: forbiddenSubjectsGetter() else: @[]
      let res = store.getFragment(
        fragmentId = fragId,
        revision = rev,
        allowedScopes = scopes,
        forbiddenDataSubjects = forbidden,
        startLine = sLine,
        maxLines = mLines,
        maxBytes = 4096
      )
      if res.status != frsOk:
        return $(%*{
          "ok": false,
          "status": $res.status,
          "error": res.denialReason
        })
      # Stores may clamp out-of-document range requests for host callers.
      # Never present the last line to the model as evidence for another line.
      if (res.returnedRange.totalLines > 0 and res.returnedRange.startLine != sLine) or
          (res.returnedRange.totalLines == 0 and sLine != 1):
        return $(%*{"ok":false,"status":"invalid_line_range","totalLines":res.returnedRange.totalLines})
      return $(%*{
        "ok": true,
        "fragmentId": res.meta.fragmentId,
        "sourceUri": res.meta.sourceUri,
        "revision": res.meta.revision,
        "startLine": res.returnedRange.startLine,
        "endLine": res.returnedRange.endLine,
        "totalLines": res.returnedRange.totalLines,
        "lastLineTruncated": res.returnedRange.lastLineTruncated,
        "nextStartLine": res.nextStartLine,
        "content": res.content
      })
  )
  if handlesFragment == nil or not tools.hasTool(ContextPaginationToolName):
    tools.register(pager)
    return

  # Keep the host schema, dispatch guards, configured security level and reader.
  # Explicit not-found is the only response that delegates to the extra source.
  let hostRead = tools.getTool(ContextPaginationToolName).action
  tools.tools[ContextPaginationToolName].action = proc(args: JsonNode): Future[string] {.async.} =
    if not handlesFragment(args{"fragmentId"}.getStr):
      return await hostRead(args)
    let live = await pager.action(args)
    let checked = parseJson(live)
    if not checked{"ok"}.getBool: return live
    let existing = await hostRead(args)
    var answer: JsonNode
    try: answer = parseJson(existing)
    except ValueError: return existing
    if answer{"ok"} != nil and answer{"ok"}.kind == JBool and not answer["ok"].getBool and
        answer{"status"}.getStr == $frsNotFound:
      return live
    if answer{"ok"}.getBool and answer{"revision"}.getStr != checked["revision"].getStr:
      return $(%*{"ok": false, "status": $frsRevisionMismatch})
    return existing
