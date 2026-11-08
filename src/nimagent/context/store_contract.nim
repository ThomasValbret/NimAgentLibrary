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

import std/[algorithm, json, options, sets, strutils, tables]
import ../storage/backend
import ../memory/session
import ../tools/permissions
import ../tools/registry
import ./evidence

const
  ContextCatalogArtifactId* = "ctx_fragment_catalog_v1"
  ContextPaginationToolName* = "read_context_fragment"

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

  ContextSearchQuery* = object
    citedFragmentIds*: seq[string]
    exactPaths*: seq[string]
    symbols*: seq[string]
    errorSignals*: seq[string]
    lexicalTerms*: string
    includeHistoricalRevisions*: bool
    limit*: int

  ContextCandidateHit* = object
    meta*: EvidenceFragmentMeta
    score*: float
    matchReason*: string
    matchedTerms*: seq[string]
    isCurrentRevision*: bool
    recommendedStartLine*: int
    recommendedLineCount*: int

  LogErrorWindow* = object
    excerpt*: string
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

const CtxSha256K: array[64, uint32] = [
  0x428a2f98'u32, 0x71374491'u32, 0xb5c0fbcf'u32, 0xe9b5dba5'u32,
  0x3956c25b'u32, 0x59f111f1'u32, 0x923f82a4'u32, 0xab1c5ed5'u32,
  0xd807aa98'u32, 0x12835b01'u32, 0x243185be'u32, 0x550c7dc3'u32,
  0x72be5d74'u32, 0x80deb1fe'u32, 0x9bdc06a7'u32, 0xc19bf174'u32,
  0xe49b69c1'u32, 0xefbe4786'u32, 0x0fc19dc6'u32, 0x240ca1cc'u32,
  0x2de92c6f'u32, 0x4a7484aa'u32, 0x5cb0a9dc'u32, 0x76f988da'u32,
  0x983e5152'u32, 0xa831c66d'u32, 0xb00327c8'u32, 0xbf597fc7'u32,
  0xc6e00bf3'u32, 0xd5a79147'u32, 0x06ca6351'u32, 0x14292967'u32,
  0x27b70a85'u32, 0x2e1b2138'u32, 0x4d2c6dfc'u32, 0x53380d13'u32,
  0x650a7354'u32, 0x766a0abb'u32, 0x81c2c92e'u32, 0x92722c85'u32,
  0xa2bfe8a1'u32, 0xa81a664b'u32, 0xc24b8b70'u32, 0xc76c51a3'u32,
  0xd192e819'u32, 0xd6990624'u32, 0xf40e3585'u32, 0x106aa070'u32,
  0x19a4c116'u32, 0x1e376c08'u32, 0x2748774c'u32, 0x34b0bcb5'u32,
  0x391c0cb3'u32, 0x4ed8aa4a'u32, 0x5b9cca4f'u32, 0x682e6ff3'u32,
  0x748f82ee'u32, 0x78a5636f'u32, 0x84c87814'u32, 0x8cc70208'u32,
  0x90befffa'u32, 0xa4506ceb'u32, 0xbef9a3f7'u32, 0xc67178f2'u32
]

proc ctxRotr32(x: uint32, n: uint32): uint32 {.inline.} =
  (x shr n) or (x shl (32'u32 - n))

proc computeContentSha256*(data: string): string =
  var h0 = 0x6a09e667'u32
  var h1 = 0xbb67ae85'u32
  var h2 = 0x3c6ef372'u32
  var h3 = 0xa54ff53a'u32
  var h4 = 0x510e527f'u32
  var h5 = 0x9b05688c'u32
  var h6 = 0x1f83d9ab'u32
  var h7 = 0x5be0cd19'u32

  let bitLen = uint64(data.len) * 8'u64
  var msg = newSeq[byte](data.len + 1)
  for i in 0 ..< data.len:
    msg[i] = byte(ord(data[i]))
  msg[data.len] = 0x80'u8
  while (msg.len mod 64) != 56:
    msg.add(0'u8)
  for shift in countdown(56, 0, 8):
    msg.add(byte((bitLen shr uint64(shift)) and 0xff'u64))

  var w: array[64, uint32]
  var chunkIdx = 0
  while chunkIdx < msg.len:
    for i in 0 ..< 16:
      let base = chunkIdx + i * 4
      w[i] = (uint32(msg[base]) shl 24) or
             (uint32(msg[base + 1]) shl 16) or
             (uint32(msg[base + 2]) shl 8) or
             uint32(msg[base + 3])
    for i in 16 ..< 64:
      let s0 = ctxRotr32(w[i - 15], 7) xor ctxRotr32(w[i - 15], 18) xor (w[i - 15] shr 3)
      let s1 = ctxRotr32(w[i - 2], 17) xor ctxRotr32(w[i - 2], 19) xor (w[i - 2] shr 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1

    var a = h0; var b = h1; var c = h2; var d = h3
    var e = h4; var f = h5; var g = h6; var h = h7
    for i in 0 ..< 64:
      let s1 = ctxRotr32(e, 6) xor ctxRotr32(e, 11) xor ctxRotr32(e, 25)
      let ch = (e and f) xor ((not e) and g)
      let temp1 = h + s1 + ch + CtxSha256K[i] + w[i]
      let s0 = ctxRotr32(a, 2) xor ctxRotr32(a, 13) xor ctxRotr32(a, 22)
      let maj = (a and b) xor (a and c) xor (b and c)
      let temp2 = s0 + maj
      h = g; g = f; f = e; e = d + temp1
      d = c; c = b; b = a; a = temp1 + temp2

    h0 += a; h1 += b; h2 += c; h3 += d
    h4 += e; h5 += f; h6 += g; h7 += h
    chunkIdx += 64

  result = newStringOfCap(64)
  for word in [h0, h1, h2, h3, h4, h5, h6, h7]:
    result.add(toHex(BiggestInt(word), 8).toLowerAscii())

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
    hasMore: hasMore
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
  var recStart = 1
  var recLines = 0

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
      if win.matchedErrorLine > 0:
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
    if lexHits > 0:
      score += float(lexHits) * 15.0
      reasons.add("lexical_tokens")

  if score <= 0.0:
    return none(ContextCandidateHit)

  if isCurrentRev:
    score += 10.0

  if recStart == 1 and matchedTerms.len > 0 and meta.range.totalLines > 40:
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
    isCurrentRevision: isCurrentRev,
    recommendedStartLine: recStart,
    recommendedLineCount: recLines
  ))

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

  result.sort(proc(a, b: ContextCandidateHit): int =
    let sc = cmp(b.score, a.score)
    if sc != 0: return sc
    return cmp(a.meta.fragmentId, b.meta.fragmentId)
  )
  if query.limit > 0 and result.len > query.limit:
    result.setLen(query.limit)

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
  forbiddenSubjectsGetter: proc(): seq[string] {.closure.} = nil
) =
  ## Registers `read_context_fragment` so a model can request the next line range
  ## or specific `(fragmentId, revision)` slice when an excerpt is truncated under budget.
  if tools == nil or store == nil:
    return
  let schema = %*{
    "type": "object",
    "properties": {
      "fragmentId": {"type": "string", "description": "Fragment identifier to read."},
      "revision": {"type": "string", "description": "Optional exact revision (defaults to latest)."},
      "startLine": {"type": "integer", "description": "1-based start line.", "minimum": 1},
      "maxLines": {"type": "integer", "description": "Maximum lines to read (1..120).", "minimum": 1, "maximum": 120}
    },
    "required": ["fragmentId"],
    "additionalProperties": false
  }
  tools.register(Tool(
    name: ContextPaginationToolName,
    description: "Read a line-bounded slice of an authorized context fragment by fragmentId and optional revision.",
    schema: schema,
    securityLevel: secStandard,
    permissions: {tpSafe, tpNoNetwork, tpReadOnly, tpWorkspaceOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let fragId = args{"fragmentId"}.getStr("")
      let rev = args{"revision"}.getStr("")
      let sLine = max(1, args{"startLine"}.getInt(1))
      let mLines = clamp(args{"maxLines"}.getInt(60), 1, 120)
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
      return $(%*{
        "ok": true,
        "fragmentId": res.meta.fragmentId,
        "sourceUri": res.meta.sourceUri,
        "revision": res.meta.revision,
        "startLine": res.returnedRange.startLine,
        "endLine": res.returnedRange.endLine,
        "totalLines": res.returnedRange.totalLines,
        "nextStartLine": res.nextStartLine,
        "content": res.content
      })
  ))
