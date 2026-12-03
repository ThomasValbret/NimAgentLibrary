## Opt-in citable snapshot registration over the existing revisioned fragment store.
## Import `nimagent/context/citable_snapshot`; never loaded by the facade.
## Acquisition stays host-side (`httpFetchTool` / bounded HTTP reader, or a path
## read under host control). This module records an already-acquired body — it
## does not discover the web and does not open a second journal.
import std/[options, strutils]
import ./[corpus_files, evidence, store_contract]
import ../memory/session

type
  SnapshotClockProc* = proc(): int64 {.closure.}
    ## Injectable milliseconds clock for acquisition date. Required; never wall clock.

  SnapshotAcquireProc* = proc(source: string): string {.closure.}
    ## Host-injected acquisition. Production wraps `httpFetchTool` (URL) or a
    ## bounded path read. Tests stub this — no network.

  CitedPassage* = object
    ## Passage retained with the snapshot, with inclusive line bounds (1-based).
    excerpt*: string
    startLine*: int
    endLine*: int

  CitableSnapshot* = object
    ## Registration receipt. Content/revision/provenance live in the fragment store;
    ## `acquiredAtMs` comes only from the injected clock (not `putFragment`'s wall clock).
    source*: string
    acquiredAtMs*: int64
    contentSha256*: string
    revision*: string
    fragmentId*: string
    provenance*: string
    scope*: string
    passage*: CitedPassage
    range*: FragmentRange

  SnapshotCitationResult* = object
    ok*: bool
    code*: string
    reason*: string

const
  CitableSnapshotProducerPrefix* = "citable_snapshot"

proc requireSnapshotClock(clock: SnapshotClockProc): int64 =
  if clock == nil:
    raise newException(ValueError,
      "registerCitableSnapshot requires an injectable SnapshotClockProc (no implicit wall clock)")
  clock()

proc snapshotFragmentId*(source: string): string =
  ## Stable fragment id for a citable source URI/path.
  "snap:" & source.strip()

proc passageSlice(lines: seq[string], startLine, endLine: int): string =
  let lo = max(1, startLine)
  let hi = min(lines.len, endLine)
  if lo > hi or lines.len == 0:
    return ""
  result = lines[lo - 1 .. hi - 1].join("\n")

proc validateCitedPassage(content: string, passage: CitedPassage): SnapshotCitationResult =
  let excerpt = passage.excerpt.strip()
  if excerpt.len == 0:
    return SnapshotCitationResult(
      ok: false, code: "excerpt_empty",
      reason: "Cited passage excerpt is empty; snapshot cannot retain a citation."
    )
  let lines = content.replace("\r\n", "\n").split('\n')
  if passage.startLine < 1 or passage.endLine < passage.startLine or
      passage.endLine > max(1, lines.len) or
      (lines.len == 0 and (passage.startLine != 1 or passage.endLine != 1)):
    return SnapshotCitationResult(
      ok: false, code: "bounds_invalid",
      reason: "Cited passage bounds are outside the acquired content."
    )
  let slice = passageSlice(lines, passage.startLine, passage.endLine)
  if excerpt.toLowerAscii() notin slice.toLowerAscii():
    return SnapshotCitationResult(
      ok: false, code: "excerpt_missing",
      reason: "Cited excerpt was not found within the declared line bounds."
    )
  SnapshotCitationResult(ok: true, code: "ok", reason: "")

proc registerCitableSnapshot*(
  store: ContextFragmentStore,
  source: string,
  content: string,
  clock: SnapshotClockProc,
  provenance: string,
  scope: string,
  passage: CitedPassage,
  ledger: EvidenceLedger = nil,
  dataSubject: string = "",
  sessionId: string = "",
  session: Session = nil
): CitableSnapshot =
  ## Record an already-acquired body into the existing fragment store with provenance.
  ## `clock` is mandatory. Revision is content-derived (corpus 16-hex convention).
  if store == nil:
    raise newException(ValueError, "registerCitableSnapshot requires a ContextFragmentStore")
  let src = source.strip()
  if src.len == 0:
    raise newException(ValueError, "registerCitableSnapshot requires a non-empty source")
  let cleanScope = scope.strip()
  if cleanScope.len == 0:
    raise newException(ValueError, "registerCitableSnapshot requires a non-empty scope")
  let prov = provenance.strip()
  if prov.len == 0:
    raise newException(ValueError, "registerCitableSnapshot requires non-empty provenance")
  let acquiredAt = requireSnapshotClock(clock)
  let normalized = content.replace("\r\n", "\n")
  let check = validateCitedPassage(normalized, passage)
  if not check.ok:
    raise newException(ValueError, check.code & ": " & check.reason)
  let digest = computeContentSha256(normalized)
  let rev = computeCorpusDocRevision(normalized)
  let fragId = snapshotFragmentId(src)
  let producer =
    if prov.startsWith(CitableSnapshotProducerPrefix):
      prov
    else:
      CitableSnapshotProducerPrefix & ":" & prov
  let meta = store.putFragment(
    fragmentId = fragId,
    sourceUri = src,
    revision = rev,
    scope = cleanScope,
    content = normalized,
    sourceKind = eskDocument,
    producerActionId = producer,
    dataSubject = dataSubject,
    sessionId = sessionId,
    ledger = ledger,
    session = session
  )
  CitableSnapshot(
    source: src,
    acquiredAtMs: acquiredAt,
    contentSha256: digest,
    revision: rev,
    fragmentId: fragId,
    provenance: producer,
    scope: cleanScope,
    passage: CitedPassage(
      excerpt: passage.excerpt.strip(),
      startLine: passage.startLine,
      endLine: passage.endLine
    ),
    range: meta.range
  )

proc acquireAndRegisterCitableSnapshot*(
  store: ContextFragmentStore,
  source: string,
  acquire: SnapshotAcquireProc,
  clock: SnapshotClockProc,
  provenance: string,
  scope: string,
  passage: CitedPassage,
  ledger: EvidenceLedger = nil,
  dataSubject: string = "",
  sessionId: string = "",
  session: Session = nil
): CitableSnapshot =
  ## Acquire then register. `acquire` is host-injected (wrap `httpFetchTool` or stub).
  if acquire == nil:
    raise newException(ValueError,
      "acquireAndRegisterCitableSnapshot requires a SnapshotAcquireProc (no implicit fetch)")
  let body = acquire(source.strip())
  registerCitableSnapshot(
    store, source, body, clock, provenance, scope, passage,
    ledger, dataSubject, sessionId, session
  )

proc verifySnapshotCitation*(
  store: ContextFragmentStore,
  snap: CitableSnapshot,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[]
): SnapshotCitationResult =
  ## Verify the retained passage against the stored snapshot revision, then require
  ## that revision still be the latest for the source (refuse after a newer edition).
  if store == nil:
    return SnapshotCitationResult(
      ok: false, code: "store_missing",
      reason: "No fragment store available for snapshot citation."
    )
  if allowedScopes.len == 0:
    return SnapshotCitationResult(
      ok: false, code: "scope_denied",
      reason: "At least one allowed scope is required."
    )
  let excerpt = snap.passage.excerpt.strip()
  if excerpt.len == 0:
    return SnapshotCitationResult(
      ok: false, code: "excerpt_empty",
      reason: "Supporting excerpt is empty; citation cannot be verified."
    )
  let lineCount = snap.passage.endLine - snap.passage.startLine + 1
  let got = store.getFragment(
    snap.fragmentId, snap.revision,
    allowedScopes, forbiddenDataSubjects,
    startLine = snap.passage.startLine,
    maxLines = max(1, lineCount)
  )
  if got.status != frsOk:
    let code =
      case got.status
      of frsNotFound: "fragment_not_found"
      of frsRevisionMismatch: "stale_revision"
      of frsForbiddenScope, frsForbiddenDataSubject: "scope_denied"
      of frsContentUnavailable: "corpus_inaccessible"
      of frsOk: "ok"
    return SnapshotCitationResult(
      ok: false, code: code,
      reason: if got.denialReason.len > 0: got.denialReason else: $got.status
    )
  if excerpt.toLowerAscii() notin got.content.toLowerAscii():
    return SnapshotCitationResult(
      ok: false, code: "excerpt_missing",
      reason: "Cited excerpt was NOT found in snapshot fragment '" & snap.fragmentId & "'."
    )
  let latest = store.latestRevision(snap.source)
  if latest.isNone or latest.get() != snap.revision:
    return SnapshotCitationResult(
      ok: false, code: "stale_revision",
      reason: "Snapshot revision is no longer the latest for '" & snap.source & "'."
    )
  SnapshotCitationResult(ok: true, code: "ok", reason: "")
