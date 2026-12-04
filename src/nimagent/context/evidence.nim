## nimagent - Task Continuity View, Versioned Evidence & Conclusion Ledger
## ========================================================================
## Separates two foundational layers required to build decision-grade inference contexts:
##
## 1. **Task Continuity State (`TaskContinuitySlice`)**:
##    Goal, mandate/constraints, remaining budgets, open questions, verified steps,
##    and actions with indeterminate external effect (`asStartedIndeterminate`).
##
## 2. **Observations & Versioned Evidence (`EvidenceLedger`)**:
##    - Every observation/proof (`EvidenceFragmentMeta`) retains its `sourceUri`,
##      `revision` (or content SHA-256 fingerprint), optional line/byte `range`,
##      access `scope`, optional `dataSubject`, and `producerActionId`, while referencing
##      `StorageBackend` artifacts as single source of truth when stored externally.
##    - Every `EvidenceConclusion` cites explicit `EvidenceDependency(fragmentId, sourceUri, requiredRevision)`
##      items. When any source changes revision, prior fragment versions remain in history
##      and dependent conclusions are deterministically marked `csNeedsReverification`
##      (and dependent `Session` summaries are marked `stale`).
##    - Contradictory observations (`ContradictionEntry`) keep both sides visible as long
##      as `isOpen == true`.

{.warning[LockLevel]: off.}

import std/[json, strutils, tables]
import ../runtime/errors
import ../storage/backend
import ../memory/session

type
  EvidenceConflictKind* = enum
    eckContentMismatch = "content_mismatch"
    eckMetadataMismatch = "metadata_mismatch"
    eckArtifactMissing = "artifact_missing"
    eckArtifactContentMismatch = "artifact_content_mismatch"
    eckSessionMismatch = "session_mismatch"
    eckInvalidIdentity = "invalid_identity"

  EvidenceConflictError* = object of StorageError
    kind*: EvidenceConflictKind
    fragmentId*: string
    revision*: string
    sourceUri*: string

  EvidenceSourceKind* = enum
    eskFile = "file"
    eskToolOutput = "tool_output"
    eskDiagnosticLog = "diagnostic_log"
    eskTestResult = "test_result"
    eskDocument = "document"
    eskSummary = "summary"

  FragmentRange* = object
    startLine*: int
    endLine*: int
    totalLines*: int
    byteOffset*: int
    byteLen*: int
    totalBytes*: int
    hasMore*: bool
    lastLineTruncated*: bool ## The last reported line contains only a byte-limited preview.

  EvidenceFragmentMeta* = object
    fragmentId*: string
    sourceUri*: string
    sourceKind*: EvidenceSourceKind
    revision*: string
    scope*: string
    dataSubject*: string
    producerActionId*: string
    artifactId*: string
    range*: FragmentRange
    contentSha256*: string
    symbols*: seq[string]
    subjectRevision*: string
    supersededByRevision*: string
    createdAtMs*: int64

  EvidenceDependency* = object
    fragmentId*: string
    sourceUri*: string
    requiredRevision*: string

  ConclusionStatus* = enum
    csSupported = "supported"
    csNeedsReverification = "needs_reverification"
    csContradicted = "contradicted"
    csInsufficientEvidence = "insufficient_evidence"

  EvidenceConclusion* = object
    conclusionId*: string
    criterion*: string
    statement*: string
    status*: ConclusionStatus
    dependencies*: seq[EvidenceDependency]
    contradictionIds*: seq[string]
    producerStep*: string
    producerActionId*: string
    invalidationReason*: string
    updatedAtMs*: int64

  ContradictionEntry* = object
    contradictionId*: string
    topic*: string
    leftFragmentId*: string
    leftSourceUri*: string
    leftRevision*: string
    rightFragmentId*: string
    rightSourceUri*: string
    rightRevision*: string
    summary*: string
    isOpen*: bool
    resolutionNote*: string
    resolvedByFragmentId*: string
    detectedAtMs*: int64

  OpenQuestionRecord* = object
    questionId*: string
    question*: string
    targetStep*: string
    requiredRefs*: seq[string]
    resolved*: bool
    resolutionRef*: string

  IndeterminateActionSummary* = object
    actionId*: string
    stepName*: string
    toolName*: string
    detail*: string

  TaskContinuitySlice* = object
    taskId*: string
    goal*: string
    mandateSummary*: string
    constraints*: seq[string]
    budgetSummary*: string
    verifiedSteps*: seq[string]
    openQuestions*: seq[OpenQuestionRecord]
    indeterminateActions*: seq[IndeterminateActionSummary]
    blockingErrors*: seq[string]

  EvidenceLedger* = ref object
    latestRevisions*: OrderedTable[string, string]
    unavailableSources*: OrderedTable[string, string] ## Source freshness unproven, not a fabricated revision.
    fragmentsByKey*: OrderedTable[string, EvidenceFragmentMeta]
    fragmentHistoryBySource*: OrderedTable[string, seq[string]]
    conclusions*: OrderedTable[string, EvidenceConclusion]
    contradictions*: OrderedTable[string, ContradictionEntry]
    openQuestions*: OrderedTable[string, OpenQuestionRecord]

proc fragmentVersionKey*(fragmentId, revision: string): string {.inline.} =
  fragmentId.strip() & "@" & revision.strip()

proc newEvidenceLedger*(): EvidenceLedger =
  EvidenceLedger(
    latestRevisions: initOrderedTable[string, string](),
    unavailableSources: initOrderedTable[string, string](),
    fragmentsByKey: initOrderedTable[string, EvidenceFragmentMeta](),
    fragmentHistoryBySource: initOrderedTable[string, seq[string]](),
    conclusions: initOrderedTable[string, EvidenceConclusion](),
    contradictions: initOrderedTable[string, ContradictionEntry](),
    openQuestions: initOrderedTable[string, OpenQuestionRecord]()
  )

proc parseEvidenceSourceKind*(raw: string): EvidenceSourceKind =
  for k in EvidenceSourceKind:
    if $k == raw:
      return k
  return eskFile

proc parseConclusionStatus*(raw: string): ConclusionStatus =
  for st in ConclusionStatus:
    if $st == raw:
      return st
  return csNeedsReverification

proc raiseEvidenceConflict*(
  kind: EvidenceConflictKind,
  fragmentId, revision, sourceUri, message: string
) {.noreturn.} =
  var err = newException(EvidenceConflictError, message)
  err.kind = kind
  err.fragmentId = fragmentId
  err.revision = revision
  err.sourceUri = sourceUri
  raise err

proc validateFragmentIdentityCompatible*(
  existing: EvidenceFragmentMeta,
  candidate: EvidenceFragmentMeta,
  checkExplicitArtifactId: bool = true
) =
  ## Enforces strict immutability of `(fragmentId, revision)` proof references before any mutation:
  ## - Identical bytes and identity metadata (`sourceUri`, `sourceKind`, `scope`, `dataSubject`,
  ##   `subjectRevision`, `symbols`, and explicit `artifactId` when supplied) are idempotent.
  ## - Any byte/hash difference or incompatible identity metadata raises `EvidenceConflictError`.
  let vKey = fragmentVersionKey(existing.fragmentId, existing.revision)
  if existing.sourceUri != candidate.sourceUri:
    raiseEvidenceConflict(
      eckMetadataMismatch,
      existing.fragmentId,
      existing.revision,
      candidate.sourceUri,
      "Evidence conflict on '" & vKey & "': sourceUri '" & candidate.sourceUri &
      "' mismatches existing '" & existing.sourceUri & "'."
    )
  if existing.sourceKind != candidate.sourceKind:
    raiseEvidenceConflict(
      eckMetadataMismatch,
      existing.fragmentId,
      existing.revision,
      existing.sourceUri,
      "Evidence conflict on '" & vKey & "': sourceKind '" & $candidate.sourceKind &
      "' mismatches existing '" & $existing.sourceKind & "'."
    )
  if existing.scope != candidate.scope:
    raiseEvidenceConflict(
      eckMetadataMismatch,
      existing.fragmentId,
      existing.revision,
      existing.sourceUri,
      "Evidence conflict on '" & vKey & "': scope '" & candidate.scope &
      "' mismatches existing '" & existing.scope & "'."
    )
  if existing.dataSubject != candidate.dataSubject:
    raiseEvidenceConflict(
      eckMetadataMismatch,
      existing.fragmentId,
      existing.revision,
      existing.sourceUri,
      "Evidence conflict on '" & vKey & "': dataSubject '" & candidate.dataSubject &
      "' mismatches existing '" & existing.dataSubject & "'."
    )
  if existing.subjectRevision != candidate.subjectRevision:
    raiseEvidenceConflict(
      eckMetadataMismatch,
      existing.fragmentId,
      existing.revision,
      existing.sourceUri,
      "Evidence conflict on '" & vKey & "': subjectRevision '" & candidate.subjectRevision &
      "' mismatches existing '" & existing.subjectRevision & "'."
    )
  if existing.symbols != candidate.symbols:
    raiseEvidenceConflict(
      eckMetadataMismatch,
      existing.fragmentId,
      existing.revision,
      existing.sourceUri,
      "Evidence conflict on '" & vKey & "': symbols mismatch existing proof metadata."
    )
  if checkExplicitArtifactId and candidate.artifactId.len > 0 and existing.artifactId.len > 0 and
     existing.artifactId != candidate.artifactId:
    raiseEvidenceConflict(
      eckMetadataMismatch,
      existing.fragmentId,
      existing.revision,
      existing.sourceUri,
      "Evidence conflict on '" & vKey & "': artifactId '" & candidate.artifactId &
      "' mismatches existing '" & existing.artifactId & "'."
    )
  if existing.contentSha256 != candidate.contentSha256:
    raiseEvidenceConflict(
      eckContentMismatch,
      existing.fragmentId,
      existing.revision,
      existing.sourceUri,
      "Evidence conflict on '" & vKey & "': contentSha256 '" & candidate.contentSha256 &
      "' mismatches existing '" & existing.contentSha256 & "'."
    )
  if (existing.range.totalBytes > 0 or candidate.range.totalBytes > 0) and
     existing.range.totalBytes != candidate.range.totalBytes:
    raiseEvidenceConflict(
      eckContentMismatch,
      existing.fragmentId,
      existing.revision,
      existing.sourceUri,
      "Evidence conflict on '" & vKey & "': byte length " & $candidate.range.totalBytes &
      " mismatches existing " & $existing.range.totalBytes & "."
    )

proc isRevisionCurrent*(ledger: EvidenceLedger, sourceUri, revision: string): bool =
  if ledger == nil or sourceUri.len == 0 or revision.len == 0:
    return true
  if ledger.unavailableSources.hasKey(sourceUri): return false
  if not ledger.latestRevisions.hasKey(sourceUri):
    return true
  return ledger.latestRevisions[sourceUri] == revision

proc observeSourceRevision*(
  ledger: EvidenceLedger,
  meta: EvidenceFragmentMeta,
  session: Session = nil
): tuple[
  changed: bool,
  invalidatedConclusionIds: seq[string],
  invalidatedSummaryIds: seq[string]
] =
  ## Registers `meta` in `ledger`, enforces `(fragmentId, revision)` immutability before
  ## any mutation, preserves all previous revisions in history, and marks dependent
  ## conclusions (`csNeedsReverification`) and `Session` summaries (`stale`) when
  ## `meta.sourceUri` advances to a new revision.
  result = (false, @[], @[])
  if ledger == nil:
    return

  var storedMeta = meta
  storedMeta.fragmentId = storedMeta.fragmentId.strip()
  storedMeta.sourceUri = storedMeta.sourceUri.strip()
  storedMeta.revision = storedMeta.revision.strip()
  storedMeta.scope = storedMeta.scope.strip()
  storedMeta.dataSubject = storedMeta.dataSubject.strip()
  storedMeta.subjectRevision = storedMeta.subjectRevision.strip()
  storedMeta.artifactId = storedMeta.artifactId.strip()
  storedMeta.contentSha256 = storedMeta.contentSha256.strip()

  if storedMeta.fragmentId.len == 0 or storedMeta.sourceUri.len == 0 or storedMeta.revision.len == 0:
    raiseEvidenceConflict(
      eckInvalidIdentity,
      storedMeta.fragmentId,
      storedMeta.revision,
      storedMeta.sourceUri,
      "Evidence fragment requires non-empty fragmentId, sourceUri, and revision."
    )

  let key = fragmentVersionKey(storedMeta.fragmentId, storedMeta.revision)
  if ledger.fragmentsByKey.hasKey(key):
    validateFragmentIdentityCompatible(
      ledger.fragmentsByKey[key],
      storedMeta,
      checkExplicitArtifactId = (storedMeta.artifactId.len > 0)
    )
    # Idempotent observation of an already-registered `(fragmentId, revision)` proof:
    # never overwrite metadata, never move `latestRevisions` backward, and never replay transitions.
    return (false, @[], @[])

  let prevRev = ledger.latestRevisions.getOrDefault(storedMeta.sourceUri, "")
  let revChanged = prevRev.len > 0 and prevRev != storedMeta.revision
  result.changed = revChanged

  if storedMeta.createdAtMs <= 0:
    storedMeta.createdAtMs = nowUnixMs()

  if revChanged and ledger.fragmentHistoryBySource.hasKey(storedMeta.sourceUri):
    for histKey in ledger.fragmentHistoryBySource[storedMeta.sourceUri]:
      if ledger.fragmentsByKey.hasKey(histKey):
        var oldMeta = ledger.fragmentsByKey[histKey]
        if oldMeta.revision != storedMeta.revision and oldMeta.supersededByRevision.len == 0:
          oldMeta.supersededByRevision = storedMeta.revision
          ledger.fragmentsByKey[histKey] = oldMeta

  ledger.latestRevisions[storedMeta.sourceUri] = storedMeta.revision
  ledger.fragmentsByKey[key] = storedMeta

  var hist = ledger.fragmentHistoryBySource.getOrDefault(storedMeta.sourceUri, @[])
  if key notin hist:
    hist.add(key)
  ledger.fragmentHistoryBySource[storedMeta.sourceUri] = hist

  if revChanged:
    let nowMs = nowUnixMs()
    var conclusionIds: seq[string] = @[]
    for cid in ledger.conclusions.keys:
      conclusionIds.add(cid)

    for cid in conclusionIds:
      var c = ledger.conclusions[cid]
      var affected = false
      var oldDepRev = ""
      for dep in c.dependencies:
        if dep.sourceUri == storedMeta.sourceUri and dep.requiredRevision != storedMeta.revision:
          affected = true
          oldDepRev = dep.requiredRevision
          break
      if affected:
        c.status = csNeedsReverification
        c.invalidationReason =
          "Dependent source '" & storedMeta.sourceUri & "' changed revision from '" &
          oldDepRev & "' to '" & storedMeta.revision & "'."
        c.updatedAtMs = nowMs
        ledger.conclusions[cid] = c
        result.invalidatedConclusionIds.add(cid)

    if session != nil:
      result.invalidatedSummaryIds = session.invalidateSummariesForSource(
        storedMeta.sourceUri,
        storedMeta.revision
      )

proc markEvidenceUnavailable*(ledger: EvidenceLedger, sourceUri, reason: string,
    session: Session = nil) =
  ## No conclusion or summary may remain current on an unavailable source.
  ## Retain immutable evidence history; no tombstone content is invented.
  if sourceUri.len == 0: return
  if ledger != nil:
    ledger.unavailableSources[sourceUri] = reason
    for _, c in ledger.conclusions.mpairs:
      for dep in c.dependencies:
        if dep.sourceUri == sourceUri:
          if c.status == csSupported:
            c.status = csNeedsReverification
            c.invalidationReason = reason
            c.updatedAtMs = nowUnixMs()
          break
  if session != nil: discard session.invalidateSummariesForSource(sourceUri, "")

proc markEvidenceAvailable*(ledger: EvidenceLedger, meta: EvidenceFragmentMeta,
    session: Session = nil) =
  ## Refresh only after independent current-source inspection. Existing stale
  ## conclusions remain stale until explicitly reverified.
  if ledger != nil:
    discard ledger.observeSourceRevision(meta, session)
    if ledger.latestRevisions.getOrDefault(meta.sourceUri) == meta.revision:
      ledger.unavailableSources.del(meta.sourceUri)
    else:
      ledger.markEvidenceUnavailable(meta.sourceUri, "Current source does not match ledger revision", session)
  if session != nil: discard session.invalidateSummariesForSource(meta.sourceUri, meta.revision)

proc recordConclusion*(
  ledger: EvidenceLedger,
  conclusion: EvidenceConclusion
): EvidenceConclusion =
  ## Stores a conclusion linked to explicit `(fragmentId, sourceUri, requiredRevision)` proofs.
  ## Before accepting `csSupported`:
  ##   1. Requires at least one dependency and verifies that every dependency exists in
  ##      `ledger.fragmentsByKey` at `requiredRevision` and matches `storedMeta.sourceUri == dep.sourceUri`;
  ##      missing or mismatched proof references downgrade status to `csInsufficientEvidence`.
  ##   2. Real superseded dependencies downgrade status to `csNeedsReverification`.
  ##   3. Open contradictions targeting any dependency downgrade `csSupported` to `csContradicted`.
  if ledger == nil:
    return conclusion

  var c = conclusion
  if c.updatedAtMs <= 0:
    c.updatedAtMs = nowUnixMs()

  if c.status == csSupported:
    if c.dependencies.len == 0:
      c.status = csInsufficientEvidence
      c.invalidationReason = "Supported conclusion requires at least one evidence dependency."
    else:
      for dep in c.dependencies:
        if dep.fragmentId.strip().len == 0 or
           dep.sourceUri.strip().len == 0 or
           dep.requiredRevision.strip().len == 0:
          c.status = csInsufficientEvidence
          c.invalidationReason =
            "Invalid evidence dependency: fragmentId ('" & dep.fragmentId &
            "'), sourceUri ('" & dep.sourceUri & "'), and requiredRevision ('" &
            dep.requiredRevision & "') must all be non-empty."
          break

        let vKey = fragmentVersionKey(dep.fragmentId, dep.requiredRevision)
        if not ledger.fragmentsByKey.hasKey(vKey):
          c.status = csInsufficientEvidence
          c.invalidationReason =
            "Missing evidence fragment '" & vKey & "' declared for source '" & dep.sourceUri & "'."
          break

        let storedMeta = ledger.fragmentsByKey[vKey]
        if storedMeta.sourceUri != dep.sourceUri:
          c.status = csInsufficientEvidence
          c.invalidationReason =
            "Evidence source mismatch on '" & vKey & "': fragment belongs to source '" &
            storedMeta.sourceUri & "', but dependency declares '" & dep.sourceUri & "'."
          break

  if c.status == csSupported:
    for dep in c.dependencies:
      let vKey = fragmentVersionKey(dep.fragmentId, dep.requiredRevision)
      let storedMeta = ledger.fragmentsByKey[vKey]
      let latest = ledger.latestRevisions.getOrDefault(dep.sourceUri, "")
      if ledger.unavailableSources.hasKey(dep.sourceUri):
        c.status = csNeedsReverification
        c.invalidationReason = ledger.unavailableSources[dep.sourceUri]
        break
      if (latest.len > 0 and dep.requiredRevision.len > 0 and latest != dep.requiredRevision) or
         storedMeta.supersededByRevision.len > 0:
        let currentRev = if latest.len > 0: latest else: storedMeta.supersededByRevision
        c.status = csNeedsReverification
        c.invalidationReason =
          "Dependency '" & dep.sourceUri & "' is at revision '" & currentRev &
          "' (conclusion cites '" & dep.requiredRevision & "')."
        break

  for _, contra in ledger.contradictions.pairs:
    if not contra.isOpen:
      continue
    for dep in c.dependencies:
      let matchesLeft =
        dep.fragmentId == contra.leftFragmentId and dep.requiredRevision == contra.leftRevision
      let matchesRight =
        dep.fragmentId == contra.rightFragmentId and dep.requiredRevision == contra.rightRevision
      if matchesLeft or matchesRight:
        if contra.contradictionId notin c.contradictionIds:
          c.contradictionIds.add(contra.contradictionId)
        if c.status == csSupported:
          c.status = csContradicted
          c.invalidationReason =
            "Open contradiction '" & contra.contradictionId & "' on topic '" & contra.topic & "'."

  ledger.conclusions[c.conclusionId] = c
  return c

proc openContradiction*(
  ledger: EvidenceLedger,
  entry: ContradictionEntry
): seq[string] =
  ## Registers an open contradiction between two versioned fragments and marks any
  ## currently supported conclusion relying on either side as `csContradicted`.
  result = @[]
  if ledger == nil:
    return

  var cEntry = entry
  cEntry.isOpen = true
  if cEntry.detectedAtMs <= 0:
    cEntry.detectedAtMs = nowUnixMs()
  ledger.contradictions[cEntry.contradictionId] = cEntry

  let nowMs = nowUnixMs()
  var cids: seq[string] = @[]
  for cid in ledger.conclusions.keys:
    cids.add(cid)

  for cid in cids:
    var c = ledger.conclusions[cid]
    var hits = false
    for dep in c.dependencies:
      if (dep.fragmentId == cEntry.leftFragmentId and dep.requiredRevision == cEntry.leftRevision) or
         (dep.fragmentId == cEntry.rightFragmentId and dep.requiredRevision == cEntry.rightRevision) or
         (c.criterion.len > 0 and c.criterion == cEntry.topic):
        hits = true
        break
    if hits:
      if cEntry.contradictionId notin c.contradictionIds:
        c.contradictionIds.add(cEntry.contradictionId)
      if c.status == csSupported:
        c.status = csContradicted
        c.invalidationReason =
          "Open contradiction '" & cEntry.contradictionId & "': " & cEntry.summary
        c.updatedAtMs = nowMs
      ledger.conclusions[cid] = c
      result.add(cid)

proc resolveContradiction*(
  ledger: EvidenceLedger,
  contradictionId: string,
  resolutionNote: string,
  resolvedByFragmentId: string = ""
) =
  if ledger == nil or not ledger.contradictions.hasKey(contradictionId):
    return
  var entry = ledger.contradictions[contradictionId]
  entry.isOpen = false
  entry.resolutionNote = resolutionNote
  entry.resolvedByFragmentId = resolvedByFragmentId
  ledger.contradictions[contradictionId] = entry

proc upsertOpenQuestion*(ledger: EvidenceLedger, q: OpenQuestionRecord) =
  if ledger == nil or q.questionId.strip().len == 0:
    return
  ledger.openQuestions[q.questionId] = q

proc markQuestionResolved*(ledger: EvidenceLedger, questionId: string, resolutionRef: string = "") =
  if ledger == nil or not ledger.openQuestions.hasKey(questionId):
    return
  var q = ledger.openQuestions[questionId]
  q.resolved = true
  q.resolutionRef = resolutionRef
  ledger.openQuestions[questionId] = q

proc activeOpenQuestions*(ledger: EvidenceLedger): seq[OpenQuestionRecord] =
  result = @[]
  if ledger == nil:
    return
  for _, q in ledger.openQuestions.pairs:
    if not q.resolved:
      result.add(q)

proc activeContradictions*(ledger: EvidenceLedger): seq[ContradictionEntry] =
  result = @[]
  if ledger == nil:
    return
  for _, c in ledger.contradictions.pairs:
    if c.isOpen:
      result.add(c)

proc staleOrContradictedConclusions*(ledger: EvidenceLedger): seq[EvidenceConclusion] =
  result = @[]
  if ledger == nil:
    return
  for _, c in ledger.conclusions.pairs:
    if c.status in {csNeedsReverification, csContradicted}:
      result.add(c)

# ── JSON Serialization for Checkpoints & Durable Task Observations ──

proc rangeToJson*(r: FragmentRange): JsonNode =
  result = %*{
    "startLine": r.startLine,
    "endLine": r.endLine,
    "totalLines": r.totalLines,
    "byteOffset": r.byteOffset,
    "byteLen": r.byteLen,
    "totalBytes": r.totalBytes,
    "hasMore": r.hasMore
  }
  if r.lastLineTruncated: result["lastLineTruncated"] = %true

proc rangeFromJson*(node: JsonNode): FragmentRange =
  if node == nil or node.kind != JObject:
    return FragmentRange()
  FragmentRange(
    startLine: node{"startLine"}.getInt(0),
    endLine: node{"endLine"}.getInt(0),
    totalLines: node{"totalLines"}.getInt(0),
    byteOffset: node{"byteOffset"}.getInt(0),
    byteLen: node{"byteLen"}.getInt(0),
    totalBytes: node{"totalBytes"}.getInt(0),
    hasMore: node{"hasMore"}.getBool(false),
    lastLineTruncated: node{"lastLineTruncated"}.getBool(false)
  )

proc fragmentMetaToJson*(m: EvidenceFragmentMeta): JsonNode =
  %*{
    "fragmentId": m.fragmentId,
    "sourceUri": m.sourceUri,
    "sourceKind": $m.sourceKind,
    "revision": m.revision,
    "scope": m.scope,
    "dataSubject": m.dataSubject,
    "producerActionId": m.producerActionId,
    "artifactId": m.artifactId,
    "range": rangeToJson(m.range),
    "contentSha256": m.contentSha256,
    "symbols": m.symbols,
    "subjectRevision": m.subjectRevision,
    "supersededByRevision": m.supersededByRevision,
    "createdAtMs": m.createdAtMs
  }

proc fragmentMetaFromJson*(node: JsonNode): EvidenceFragmentMeta =
  if node == nil or node.kind != JObject:
    return EvidenceFragmentMeta()
  var syms: seq[string] = @[]
  if node.hasKey("symbols") and node["symbols"].kind == JArray:
    for s in node["symbols"]:
      syms.add(s.getStr())
  EvidenceFragmentMeta(
    fragmentId: node{"fragmentId"}.getStr(""),
    sourceUri: node{"sourceUri"}.getStr(""),
    sourceKind: parseEvidenceSourceKind(node{"sourceKind"}.getStr("file")),
    revision: node{"revision"}.getStr(""),
    scope: node{"scope"}.getStr(""),
    dataSubject: node{"dataSubject"}.getStr(""),
    producerActionId: node{"producerActionId"}.getStr(""),
    artifactId: node{"artifactId"}.getStr(""),
    range: rangeFromJson(node{"range"}),
    contentSha256: node{"contentSha256"}.getStr(""),
    symbols: syms,
    subjectRevision: node{"subjectRevision"}.getStr(""),
    supersededByRevision: node{"supersededByRevision"}.getStr(""),
    createdAtMs: (if node.hasKey("createdAtMs"): node["createdAtMs"].getBiggestInt() else: 0'i64)
  )

proc conclusionToJson*(c: EvidenceConclusion): JsonNode =
  var depsArr = newJArray()
  for d in c.dependencies:
    depsArr.add(%*{
      "fragmentId": d.fragmentId,
      "sourceUri": d.sourceUri,
      "requiredRevision": d.requiredRevision
    })
  %*{
    "conclusionId": c.conclusionId,
    "criterion": c.criterion,
    "statement": c.statement,
    "status": $c.status,
    "dependencies": depsArr,
    "contradictionIds": c.contradictionIds,
    "producerStep": c.producerStep,
    "producerActionId": c.producerActionId,
    "invalidationReason": c.invalidationReason,
    "updatedAtMs": c.updatedAtMs
  }

proc conclusionFromJson*(node: JsonNode): EvidenceConclusion =
  if node == nil or node.kind != JObject:
    return EvidenceConclusion()
  var deps: seq[EvidenceDependency] = @[]
  if node.hasKey("dependencies") and node["dependencies"].kind == JArray:
    for d in node["dependencies"]:
      if d.kind == JObject:
        deps.add(EvidenceDependency(
          fragmentId: d{"fragmentId"}.getStr(""),
          sourceUri: d{"sourceUri"}.getStr(""),
          requiredRevision: d{"requiredRevision"}.getStr("")
        ))
  var cids: seq[string] = @[]
  if node.hasKey("contradictionIds") and node["contradictionIds"].kind == JArray:
    for x in node["contradictionIds"]:
      cids.add(x.getStr())
  EvidenceConclusion(
    conclusionId: node{"conclusionId"}.getStr(""),
    criterion: node{"criterion"}.getStr(""),
    statement: node{"statement"}.getStr(""),
    status: parseConclusionStatus(node{"status"}.getStr("needs_reverification")),
    dependencies: deps,
    contradictionIds: cids,
    producerStep: node{"producerStep"}.getStr(""),
    producerActionId: node{"producerActionId"}.getStr(""),
    invalidationReason: node{"invalidationReason"}.getStr(""),
    updatedAtMs: (if node.hasKey("updatedAtMs"): node["updatedAtMs"].getBiggestInt() else: 0'i64)
  )

proc contradictionToJson*(c: ContradictionEntry): JsonNode =
  %*{
    "contradictionId": c.contradictionId,
    "topic": c.topic,
    "leftFragmentId": c.leftFragmentId,
    "leftSourceUri": c.leftSourceUri,
    "leftRevision": c.leftRevision,
    "rightFragmentId": c.rightFragmentId,
    "rightSourceUri": c.rightSourceUri,
    "rightRevision": c.rightRevision,
    "summary": c.summary,
    "isOpen": c.isOpen,
    "resolutionNote": c.resolutionNote,
    "resolvedByFragmentId": c.resolvedByFragmentId,
    "detectedAtMs": c.detectedAtMs
  }

proc contradictionFromJson*(node: JsonNode): ContradictionEntry =
  if node == nil or node.kind != JObject:
    return ContradictionEntry()
  ContradictionEntry(
    contradictionId: node{"contradictionId"}.getStr(""),
    topic: node{"topic"}.getStr(""),
    leftFragmentId: node{"leftFragmentId"}.getStr(""),
    leftSourceUri: node{"leftSourceUri"}.getStr(""),
    leftRevision: node{"leftRevision"}.getStr(""),
    rightFragmentId: node{"rightFragmentId"}.getStr(""),
    rightSourceUri: node{"rightSourceUri"}.getStr(""),
    rightRevision: node{"rightRevision"}.getStr(""),
    summary: node{"summary"}.getStr(""),
    isOpen: node{"isOpen"}.getBool(true),
    resolutionNote: node{"resolutionNote"}.getStr(""),
    resolvedByFragmentId: node{"resolvedByFragmentId"}.getStr(""),
    detectedAtMs: (if node.hasKey("detectedAtMs"): node["detectedAtMs"].getBiggestInt() else: 0'i64)
  )

proc openQuestionToJson*(q: OpenQuestionRecord): JsonNode =
  %*{
    "questionId": q.questionId,
    "question": q.question,
    "targetStep": q.targetStep,
    "requiredRefs": q.requiredRefs,
    "resolved": q.resolved,
    "resolutionRef": q.resolutionRef
  }

proc openQuestionFromJson*(node: JsonNode): OpenQuestionRecord =
  if node == nil or node.kind != JObject:
    return OpenQuestionRecord()
  var refs: seq[string] = @[]
  if node.hasKey("requiredRefs") and node["requiredRefs"].kind == JArray:
    for r in node["requiredRefs"]:
      refs.add(r.getStr())
  OpenQuestionRecord(
    questionId: node{"questionId"}.getStr(""),
    question: node{"question"}.getStr(""),
    targetStep: node{"targetStep"}.getStr(""),
    requiredRefs: refs,
    resolved: node{"resolved"}.getBool(false),
    resolutionRef: node{"resolutionRef"}.getStr("")
  )

proc evidenceLedgerToJson*(ledger: EvidenceLedger): JsonNode =
  if ledger == nil:
    return newJObject()
  var jRev = newJObject()
  for k, v in ledger.latestRevisions.pairs:
    jRev[k] = %v

  var jUnavailable = newJObject()
  for k, v in ledger.unavailableSources.pairs: jUnavailable[k] = %v

  var jFrags = newJArray()
  for _, m in ledger.fragmentsByKey.pairs:
    jFrags.add(fragmentMetaToJson(m))

  var jConcs = newJArray()
  for _, c in ledger.conclusions.pairs:
    jConcs.add(conclusionToJson(c))

  var jContras = newJArray()
  for _, ct in ledger.contradictions.pairs:
    jContras.add(contradictionToJson(ct))

  var jQuestions = newJArray()
  for _, q in ledger.openQuestions.pairs:
    jQuestions.add(openQuestionToJson(q))

  %*{
    "latestRevisions": jRev,
    "unavailableSources": jUnavailable,
    "fragments": jFrags,
    "conclusions": jConcs,
    "contradictions": jContras,
    "openQuestions": jQuestions
  }

proc evidenceLedgerFromJson*(node: JsonNode): EvidenceLedger =
  result = newEvidenceLedger()
  if node == nil or node.kind != JObject:
    return
  if node.hasKey("latestRevisions") and node["latestRevisions"].kind == JObject:
    for k, v in node["latestRevisions"].pairs:
      result.latestRevisions[k] = v.getStr()

  if node.hasKey("unavailableSources") and node["unavailableSources"].kind == JObject:
    for k, v in node["unavailableSources"].pairs:
      result.unavailableSources[k] = v.getStr()

  if node.hasKey("fragments") and node["fragments"].kind == JArray:
    for item in node["fragments"]:
      let m = fragmentMetaFromJson(item)
      if m.fragmentId.len > 0:
        let key = fragmentVersionKey(m.fragmentId, m.revision)
        result.fragmentsByKey[key] = m
        var hist = result.fragmentHistoryBySource.getOrDefault(m.sourceUri, @[])
        if key notin hist:
          hist.add(key)
        result.fragmentHistoryBySource[m.sourceUri] = hist

  if node.hasKey("conclusions") and node["conclusions"].kind == JArray:
    for item in node["conclusions"]:
      let c = conclusionFromJson(item)
      if c.conclusionId.len > 0:
        result.conclusions[c.conclusionId] = c

  if node.hasKey("contradictions") and node["contradictions"].kind == JArray:
    for item in node["contradictions"]:
      let ct = contradictionFromJson(item)
      if ct.contradictionId.len > 0:
        result.contradictions[ct.contradictionId] = ct

  if node.hasKey("openQuestions") and node["openQuestions"].kind == JArray:
    for item in node["openQuestions"]:
      let q = openQuestionFromJson(item)
      if q.questionId.len > 0:
        result.openQuestions[q.questionId] = q
