## Filesystem corpus adapter for the shared fragment store and evidence ledger.
## Discovery restricts returned matches by scope, data subject and count. It scans the
## authorized root, so the host chooses a suitably sized corpus. Header labels describe
## host-admitted documents and do not authenticate their authors.
import std/[algorithm, json, options, sets, strutils, tables]
import ./[corpus_files, evidence, passages, store_contract]
import ../memory/session
export corpus_files

const
  ## Provenance marker for snapshots captured during attempt preparation (not a post-hoc rescan).
  DecisionSourceProvenanceAttemptSelection* = "attempt_selection"

type
  DecisionSourcePin* = object
    ## One source retained by discovery/authorization at the moment a question was decided.
    sourceUri*: string
    revision*: string

  DecisionSourceSnapshotRecord* = object
    ## Versioned discovery selection that fed the accepted conclusion attempt.
    ## `hasProvenance` is false for absent/legacy checkpoints that cannot prove attempt binding.
    provenance*: string
    sources*: seq[DecisionSourcePin]
    hasProvenance*: bool

  DiscoveredSource* = object
    ## One authorized corpus URI retained by bounded direct search (identifiers + lexical terms).
    sourceUri*: string
    revision*: string
    score*: float
    matchReason*: string
    matchedTerms*: seq[string]

  CorpusSearchOutcome* = object
    ## "ok" covers both matches and a completed search with no hits.
    ## A read failure can leave partial results in sources.
    code*: string
    sources*: seq[DiscoveredSource]

proc parseDocumentMetaHeaders*(rawContent: string): tuple[scope: string, dataSubject: string] =
  result = ("corpus", "")
  for ln in rawContent.replace("\r\n", "\n").split('\n'):
    let trimmed = ln.strip()
    if trimmed.startsWith("Document-Scope:"):
      result.scope = trimmed["Document-Scope:".len .. ^1].strip()
    elif trimmed.startsWith("Data-Subject:"):
      result.dataSubject = trimmed["Data-Subject:".len .. ^1].strip()

proc corpusSearchQuery*(question: string, topic: string = "", exactPaths: seq[string] = @[], limit: int = 6): ContextSearchQuery =
  ## Builds the query shared by discovery and decision context assembly.
  ## Identifier-like tokens (e.g. `RTO_SECONDS`) become `symbols` (exact signals); remaining
  ## content terms stay in `lexicalTerms`. Explicit `exactPaths` preserve the preset-doc path.
  var symbols: seq[string] = @[]
  var seen = initHashSet[string]()
  for ident in identifierSignals(question & "\n" & topic):
    if ident notin seen:
      seen.incl(ident)
      symbols.add(ident)
  ContextSearchQuery(
    exactPaths: exactPaths,
    symbols: symbols,
    lexicalTerms: question,
    limit: max(1, limit)
  )

proc searchCorpusSources*(
  corpusDir: string,
  question: string,
  topic: string = "",
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  limit: int = 6
): CorpusSearchOutcome =
  ## Rank files in the authorized corpus and return up to `max(1, limit)` matches.
  ## Scores each in-scope document with the same identifier + lexical signals as store search,
  ## without requiring prior indexing. Out-of-scope / forbidden subjects are skipped entirely.
  let enumRes = enumerateAuthorizedCorpusFiles(corpusDir)
  if not enumRes.ok:
    return CorpusSearchOutcome(code: enumRes.code)
  result.code = "ok"
  let query = corpusSearchQuery(question, topic, exactPaths = @[], limit = limit)
  var scored: seq[DiscoveredSource] = @[]
  for rel in enumRes.relativeFiles:
    let authRead = readAuthorizedCorpusFile(corpusDir, rel)
    if not authRead.ok:
      if result.code == "ok": result.code = authRead.code
      continue
    let raw = authRead.content
    let hdr = parseDocumentMetaHeaders(raw)
    if isDataSubjectForbidden(hdr.dataSubject, forbiddenDataSubjects) or
       not isScopeAllowed(hdr.scope, allowedScopes):
      continue
    let rev = computeCorpusDocRevision(raw)
    let meta = EvidenceFragmentMeta(
      fragmentId: "doc:" & rel,
      sourceUri: rel,
      revision: rev,
      scope: hdr.scope,
      dataSubject: hdr.dataSubject,
      sourceKind: eskDocument,
      range: FragmentRange(
        startLine: 1,
        endLine: max(1, raw.split('\n').len),
        totalLines: raw.split('\n').len,
        totalBytes: raw.len
      )
    )
    let hitOpt = scoreFragmentAgainstQuery(meta, raw, query, isCurrentRev = true)
    if hitOpt.isSome:
      let hit = hitOpt.get()
      scored.add(DiscoveredSource(
        sourceUri: rel,
        revision: rev,
        score: hit.score,
        matchReason: hit.matchReason,
        matchedTerms: hit.matchedTerms
      ))
  scored.sort(proc(a, b: DiscoveredSource): int =
    if a.score == b.score: return cmp(a.sourceUri, b.sourceUri)
    if a.score > b.score: return -1
    return 1
  )
  let cap = max(1, limit)
  for i, s in scored:
    if i >= cap: break
    result.sources.add(s)

proc discoverCorpusSourcesByDirectSearch*(corpusDir, question: string, topic = "",
    allowedScopes: seq[string], forbiddenDataSubjects: seq[string] = @[],
    limit = 6): seq[DiscoveredSource] =
  ## Historical projection. Use searchCorpusSources to distinguish a failed scan.
  searchCorpusSources(corpusDir, question, topic, allowedScopes, forbiddenDataSubjects, limit).sources

proc ensureCorpusSourcesIndexed*(
  store: ContextFragmentStore,
  ledger: EvidenceLedger,
  corpusDir: string,
  sourceUris: openArray[string],
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  sessionId: string = "",
  session: Session = nil,
  producerActionId: string = "discover_direct_search"
): seq[string] =
  ## Indexes discovered (or explicit) authorized corpus URIs into the fragment store.
  ## Returns the URIs successfully indexed. Forbidden / out-of-scope sources are omitted.
  result = @[]
  if store == nil:
    return
  for uri in sourceUris:
    let authRead = readAuthorizedCorpusFile(corpusDir, uri)
    if not authRead.ok:
      continue
    let raw = authRead.content
    let hdr = parseDocumentMetaHeaders(raw)
    if isDataSubjectForbidden(hdr.dataSubject, forbiddenDataSubjects) or
       not isScopeAllowed(hdr.scope, allowedScopes):
      continue
    let rev = computeCorpusDocRevision(raw)
    discard store.putFragment(
      fragmentId = "doc:" & authRead.normalizedUri,
      sourceUri = authRead.normalizedUri,
      revision = rev,
      scope = hdr.scope,
      content = raw,
      sourceKind = eskDocument,
      producerActionId = producerActionId,
      dataSubject = hdr.dataSubject,
      sessionId = sessionId,
      ledger = ledger,
      session = session
    )
    result.add(authRead.normalizedUri)

proc pinsFromResolvedSourceUris*(
  uris: openArray[string],
  corpusDir: string,
  store: ContextFragmentStore = nil
): seq[DecisionSourcePin] =
  ## Materialize `(sourceUri, revision)` for a retained selection at attempt-prep time.
  ## Prefers the indexed live revision when present; otherwise hashes the authorized on-disk file.
  result = @[]
  var seen = initHashSet[string]()
  for uri in uris:
    let rawUri = uri.strip()
    if rawUri.len == 0 or rawUri in seen:
      continue
    var normUri = rawUri
    var rev = ""
    if store != nil:
      let liveOpt = store.latestRevision(rawUri)
      if liveOpt.isSome:
        rev = liveOpt.get()
    if rev.len == 0 and corpusDir.len > 0:
      let authRead = readAuthorizedCorpusFile(corpusDir, rawUri)
      if not authRead.ok:
        continue
      normUri = authRead.normalizedUri
      rev = computeCorpusDocRevision(authRead.content)
    elif corpusDir.len > 0:
      let authRead = readAuthorizedCorpusFile(corpusDir, rawUri)
      if authRead.ok:
        normUri = authRead.normalizedUri
    if rev.len == 0:
      continue
    seen.incl(normUri)
    result.add(DecisionSourcePin(sourceUri: normUri, revision: rev))

proc decisionSourcePinsEqual*(
  a, b: openArray[DecisionSourcePin]
): bool =
  if a.len != b.len:
    return false
  var left = newSeq[(string, string)](a.len)
  var right = newSeq[(string, string)](b.len)
  for i, p in a:
    left[i] = (p.sourceUri, p.revision)
  for i, p in b:
    right[i] = (p.sourceUri, p.revision)
  left.sort()
  right.sort()
  left == right

proc decisionSourceSnapshotsToJson*(
  snaps: OrderedTable[string, DecisionSourceSnapshotRecord]
): JsonNode =
  result = newJObject()
  for qId, rec in snaps.pairs:
    var arr = newJArray()
    for p in rec.sources:
      arr.add(%*{
        "sourceUri": p.sourceUri,
        "revision": p.revision
      })
    # Object form with explicit provenance. Empty `sources` + provenance is a valid empty selection.
    if rec.hasProvenance:
      result[qId] = %*{
        "provenance": rec.provenance,
        "sources": arr
      }
    else:
      # Legacy array form (pre-provenance); kept only when replaying inherited checkpoints.
      result[qId] = arr

proc decisionSourceSnapshotsFromJson*(
  node: JsonNode
): OrderedTable[string, DecisionSourceSnapshotRecord] =
  result = initOrderedTable[string, DecisionSourceSnapshotRecord]()
  if node == nil or node.kind != JObject:
    return
  for qId, val in node.pairs:
    var pins: seq[DecisionSourcePin] = @[]
    var provenance = ""
    var hasProvenance = false
    if val.kind == JObject:
      provenance = val{"provenance"}.getStr("").strip()
      hasProvenance = provenance.len > 0
      let arr =
        if val.hasKey("sources") and val["sources"].kind == JArray: val["sources"]
        elif val.hasKey("pins") and val["pins"].kind == JArray: val["pins"]
        else: newJArray()
      for item in arr:
        if item.kind != JObject:
          continue
        let uri = item{"sourceUri"}.getStr("").strip()
        let rev = item{"revision"}.getStr("").strip()
        if uri.len > 0:
          pins.add(DecisionSourcePin(sourceUri: uri, revision: rev))
    elif val.kind == JArray:
      # Legacy c7919a7 second-scan array: pins present but provenance cannot be established.
      hasProvenance = false
      provenance = ""
      for item in val:
        if item.kind != JObject:
          continue
        let uri = item{"sourceUri"}.getStr("").strip()
        let rev = item{"revision"}.getStr("").strip()
        if uri.len > 0:
          pins.add(DecisionSourcePin(sourceUri: uri, revision: rev))
    else:
      continue
    result[qId] = DecisionSourceSnapshotRecord(
      provenance: provenance,
      sources: pins,
      hasProvenance: hasProvenance
    )


proc verifyCorpusCitation*(corpusDir: string, proof: EvidenceDependency, supportingExcerpt: string,
                           allowedScopes: openArray[string],
                           forbiddenDataSubjects: openArray[string] = []): tuple[ok: bool, code, reason: string] =
  ## Check the declared dependency against the current file. A non-empty supporting
  ## excerpt is required; empty or whitespace-only input fails with `excerpt_empty`.
  ## Present excerpts use the corpus reader's newline normalization and the historical
  ## case-insensitive comparison (`excerpt_missing` when not found).
  let doc = readAuthorizedCorpusFile(corpusDir, proof.sourceUri)
  if not doc.ok:
    return (false, doc.code, doc.reason)
  let labels = parseDocumentMetaHeaders(doc.content)
  if not isScopeAllowed(labels.scope, allowedScopes) or
      isDataSubjectForbidden(labels.dataSubject, forbiddenDataSubjects):
    return (false, "scope_denied", "Source outside the authorized scopes or data subjects.")
  let revision = computeCorpusDocRevision(doc.content)
  if revision != proof.requiredRevision:
    return (false, "stale_revision", "Stale or mismatched revision for '" & doc.normalizedUri & "'.")
  if proof.fragmentId != "doc:" & doc.normalizedUri:
    return (false, "fragment_mismatch", "Unexpected fragmentId '" & proof.fragmentId & "'.")
  let excerpt = supportingExcerpt.strip()
  if excerpt.len == 0:
    return (false, "excerpt_empty", "Supporting excerpt is empty; citation cannot be verified.")
  if excerpt.toLowerAscii() notin doc.content.toLowerAscii():
    return (false, "excerpt_missing", "Cited excerpt was NOT found in live document '" & doc.normalizedUri & "'.")
  (true, "ok", "")
