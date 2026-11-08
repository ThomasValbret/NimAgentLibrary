## Shared Evidence Immutability & Revision Contract Test
## =====================================================
## Executed identically against both No-SQL (`AutonomousContextStore` on RAM & File)
## and SQL (`SqliteContextStore` with FTS5 & lexical fallback) profiles.

import std/[options, tables]
import nimagent

proc currentStorageArtifactWrites(storage: StorageBackend): int =
  if storage == nil:
    return 0
  if storage of MemoryStorageBackend:
    return MemoryStorageBackend(storage).nextArtifactNum
  if storage of FileStorageBackend:
    return FileStorageBackend(storage).nextArtifactNum
  return 0

proc runEvidenceImmutabilityContract*(
  store: ContextFragmentStore,
  storage: StorageBackend,
  profileLabel: string,
  checkFn: proc(cond: bool, label: string)
) =
  let sessId =
    if storage != nil and storage.fixedSessionId().len > 0: storage.fixedSessionId()
    elif store.defaultSessionId.len > 0: store.defaultSessionId
    else: "immutability_contract_sess"

  let ledger = newEvidenceLedger()
  let sess = recoverSession(
    storage = storage,
    sessionId = sessId,
    defaultSystemPrompt = "Evidence immutability contract"
  )

  # 1. Register `original` under `("fact", "v1")` and an independent proof `("indep", "v1")`
  let metaOrig = store.putFragment(
    fragmentId = "fact",
    sourceUri = "facts/primary.txt",
    revision = "v1",
    scope = "facts",
    content = "original",
    sourceKind = eskDocument,
    symbols = @["SYM_ORIG"],
    sessionId = sess.sessionId,
    ledger = ledger,
    session = sess
  )
  let metaIndep = store.putFragment(
    fragmentId = "indep",
    sourceUri = "facts/independent.txt",
    revision = "v1",
    scope = "facts",
    content = "independent_value",
    sourceKind = eskDocument,
    sessionId = sess.sessionId,
    ledger = ledger,
    session = sess
  )

  discard ledger.recordConclusion(EvidenceConclusion(
    conclusionId: "conc_dep",
    criterion: "primary_fact",
    statement: "Primary fact is original.",
    status: csSupported,
    dependencies: @[
      EvidenceDependency(
        fragmentId: metaOrig.fragmentId,
        sourceUri: metaOrig.sourceUri,
        requiredRevision: "v1"
      )
    ]
  ))
  discard ledger.recordConclusion(EvidenceConclusion(
    conclusionId: "conc_indep",
    criterion: "independent_fact",
    statement: "Independent fact holds.",
    status: csSupported,
    dependencies: @[
      EvidenceDependency(
        fragmentId: metaIndep.fragmentId,
        sourceUri: metaIndep.sourceUri,
        requiredRevision: "v1"
      )
    ]
  ))
  discard sess.recordSummary(
    content = "Summary relying on facts/primary.txt@v1",
    coveredMessageIds = @["m_imm_1"],
    coveredTurnIds = @[1],
    sourceRefs = @[SummarySourceRef(sourceUri: "facts/primary.txt", revision: "v1")]
  )

  let writesAfterV1 = currentStorageArtifactWrites(storage)

  # 2. Idempotent rewrite of `("fact", "v1")` with identical bytes and identity metadata
  let metaIdem = store.putFragment(
    fragmentId = "fact",
    sourceUri = "facts/primary.txt",
    revision = "v1",
    scope = "facts",
    content = "original",
    sourceKind = eskDocument,
    symbols = @["SYM_ORIG"],
    sessionId = sess.sessionId,
    ledger = ledger,
    session = sess
  )
  let writesAfterIdem = currentStorageArtifactWrites(storage)
  let idempotentOk =
    metaIdem.fragmentId == metaOrig.fragmentId and
    metaIdem.revision == metaOrig.revision and
    metaIdem.contentSha256 == metaOrig.contentSha256 and
    metaIdem.artifactId == metaOrig.artifactId and
    metaIdem.createdAtMs == metaOrig.createdAtMs and
    writesAfterIdem == writesAfterV1 and
    ledger.conclusions["conc_dep"].status == csSupported and
    ledger.conclusions["conc_indep"].status == csSupported and
    sess.latestValidSummary().isSome

  checkFn(
    idempotentOk,
    "[" & profileLabel & "] Idempotent rewrite of ('fact', 'v1') returns existing proof without artifact rewrite or transition replay"
  )

  # 3. Attempt conflicting content `"changed"` and incompatible metadata under `("fact", "v1")`,
  #    incompatible existing-artifact content, and direct `ledger.observeSourceRevision` bypass
  var rejectedContentOverwrite = false
  try:
    discard store.putFragment(
      fragmentId = "fact",
      sourceUri = "facts/primary.txt",
      revision = "v1",
      scope = "facts",
      content = "changed",
      sourceKind = eskDocument,
      symbols = @["SYM_ORIG"],
      sessionId = sess.sessionId,
      ledger = ledger,
      session = sess
    )
  except StorageError:
    rejectedContentOverwrite = true

  var rejectedScopeMismatch = false
  try:
    discard store.putFragment(
      fragmentId = "fact",
      sourceUri = "facts/primary.txt",
      revision = "v1",
      scope = "other_scope",
      content = "original",
      sourceKind = eskDocument,
      symbols = @["SYM_ORIG"],
      sessionId = sess.sessionId,
      ledger = ledger,
      session = sess
    )
  except StorageError:
    rejectedScopeMismatch = true

  var rejectedSourceMismatch = false
  try:
    discard store.putFragment(
      fragmentId = "fact",
      sourceUri = "facts/other_source.txt",
      revision = "v1",
      scope = "facts",
      content = "original",
      sourceKind = eskDocument,
      symbols = @["SYM_ORIG"],
      sessionId = sess.sessionId,
      ledger = ledger,
      session = sess
    )
  except StorageError:
    rejectedSourceMismatch = true

  var rejectedLedgerBypass = false
  try:
    var forgedMeta = metaOrig
    forgedMeta.contentSha256 = computeContentSha256("changed")
    discard ledger.observeSourceRevision(forgedMeta, session = sess)
  except StorageError:
    rejectedLedgerBypass = true

  var artifactContractOk = true
  if storage != nil:
    let extArt = storage.putArtifact(
      sessionId = sess.sessionId,
      runId = "run_ext",
      actionId = "act_ext",
      toolName = "capture_tool",
      rawContent = "verified_artifact_bytes",
      status = "ok",
      preferredArtifactId = "art_contract_ext_v1"
    )
    var rejectedArtifactContentMismatch = false
    try:
      discard store.putFragment(
        fragmentId = "ext_proof",
        sourceUri = "facts/ext_proof.log",
        revision = "v1",
        scope = "facts",
        content = "mismatched_inline_bytes",
        sourceKind = eskToolOutput,
        artifactId = extArt.artifactId,
        sessionId = sess.sessionId,
        ledger = ledger,
        session = sess
      )
    except StorageError:
      rejectedArtifactContentMismatch = true

    var rejectedArtifactSessionMismatch = false
    try:
      discard store.putFragment(
        fragmentId = "ext_proof",
        sourceUri = "facts/ext_proof.log",
        revision = "v1",
        scope = "facts",
        content = "",
        sourceKind = eskToolOutput,
        artifactId = extArt.artifactId,
        sessionId = "foreign_session_id",
        ledger = ledger
      )
    except StorageError:
      rejectedArtifactSessionMismatch = true

    let extMeta = store.putFragment(
      fragmentId = "ext_proof",
      sourceUri = "facts/ext_proof.log",
      revision = "v1",
      scope = "facts",
      content = "",
      sourceKind = eskToolOutput,
      artifactId = extArt.artifactId,
      sessionId = sess.sessionId,
      ledger = ledger,
      session = sess
    )
    artifactContractOk =
      rejectedArtifactContentMismatch and
      rejectedArtifactSessionMismatch and
      extMeta.contentSha256 == computeContentSha256("verified_artifact_bytes")

  let readAfterConflicts = store.getFragment(
    fragmentId = "fact",
    revision = "v1",
    allowedScopes = @["facts"]
  )
  let unmutatedAfterConflict =
    rejectedContentOverwrite and
    rejectedScopeMismatch and
    rejectedSourceMismatch and
    rejectedLedgerBypass and
    artifactContractOk and
    readAfterConflicts.status == frsOk and
    readAfterConflicts.content == "original" and
    readAfterConflicts.meta.contentSha256 == computeContentSha256("original") and
    readAfterConflicts.meta.sourceUri == "facts/primary.txt" and
    readAfterConflicts.meta.scope == "facts" and
    ledger.fragmentsByKey[fragmentVersionKey("fact", "v1")].contentSha256 == computeContentSha256("original") and
    ledger.conclusions["conc_dep"].status == csSupported and
    ledger.conclusions["conc_indep"].status == csSupported and
    sess.latestValidSummary().isSome

  checkFn(
    unmutatedAfterConflict,
    "[" & profileLabel & "] Conflicting bytes/metadata on ('fact', 'v1') and direct ledger bypass are rejected before any mutation"
  )

  # 4. Register `"changed"` under `"v2"` -> `"v1"` stays `"original"`, `"v2"` becomes current,
  #    and ONLY dependent conclusion `conc_dep` transitions to `csNeedsReverification`
  let metaV2 = store.putFragment(
    fragmentId = "fact",
    sourceUri = "facts/primary.txt",
    revision = "v2",
    scope = "facts",
    content = "changed",
    sourceKind = eskDocument,
    symbols = @["SYM_CHANGED"],
    sessionId = sess.sessionId,
    ledger = ledger,
    session = sess
  )
  let v1Hist = store.getFragment("fact", revision = "v1", allowedScopes = @["facts"])
  let v2Cur = store.getFragment("fact", allowedScopes = @["facts"])
  let v2TransitionOk =
    metaV2.revision == "v2" and
    metaV2.contentSha256 == computeContentSha256("changed") and
    v1Hist.status == frsOk and
    v1Hist.content == "original" and
    v1Hist.meta.contentSha256 == computeContentSha256("original") and
    v1Hist.meta.supersededByRevision == "v2" and
    v2Cur.status == frsOk and
    v2Cur.meta.revision == "v2" and
    v2Cur.content == "changed" and
    store.latestRevision("facts/primary.txt") == some("v2") and
    ledger.conclusions["conc_dep"].status == csNeedsReverification and
    ledger.conclusions["conc_indep"].status == csSupported and
    sess.latestValidSummary().isNone

  checkFn(
    v2TransitionOk,
    "[" & profileLabel & "] New revision 'v2' preserves 'v1' == 'original', makes 'v2' current, and invalidates only dependent conclusion"
  )

  # 5. Re-reading `"v1"` (and idempotent re-put of `"v1"`) MUST NOT make `"v1"` current again
  let rereadV1 = store.getFragment("fact", revision = "v1", allowedScopes = @["facts"])
  discard store.putFragment(
    fragmentId = "fact",
    sourceUri = "facts/primary.txt",
    revision = "v1",
    scope = "facts",
    content = "original",
    sourceKind = eskDocument,
    symbols = @["SYM_ORIG"],
    sessionId = sess.sessionId,
    ledger = ledger,
    session = sess
  )
  let latestAfterReread = store.getFragment("fact", allowedScopes = @["facts"])
  let rereadKeepsV2Current =
    rereadV1.status == frsOk and
    rereadV1.content == "original" and
    store.latestRevision("facts/primary.txt") == some("v2") and
    latestAfterReread.status == frsOk and
    latestAfterReread.meta.revision == "v2" and
    latestAfterReread.content == "changed" and
    (not ledger.isRevisionCurrent("facts/primary.txt", "v1")) and
    ledger.isRevisionCurrent("facts/primary.txt", "v2")

  checkFn(
    rereadKeepsV2Current,
    "[" & profileLabel & "] Re-reading (or idempotently re-registering) historical 'v1' never makes 'v1' current again"
  )
