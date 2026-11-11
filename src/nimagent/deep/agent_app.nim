## nimagent/deep/agent_app - Deep v0 Document Investigation & Sourced Synthesis Agent
## ==================================================================================
## Non-coding console agent built on NimAgent's unified task runtime, `ContextFragmentStore`
## (supporting both `AutonomousContextStore` and `SqliteContextStore` from Jalon B),
## `EvidenceLedger`, `assembleDecisionContext`, and cross-process checkpoints.
##
## Lifecycle & guarantees:
##   1. Persistent dependency-ordered `workPlan` (`audit_corpus` -> `inspect_doc_*` ->
##      `evaluate_*` -> `compose_synthesis`), open questions, and versioned conclusions.
##   2. At each step, chooses the next verification based on what is already verified
##      and what proof is missing or invalidated.
##   3. On cross-process resume after corpus edits:
##        - `audit_corpus` detects exact content-revision changes on disk;
##        - updates `ContextFragmentStore` & `EvidenceLedger`, automatically marking
##          dependent conclusions `csNeedsReverification`;
##        - for discovery questions (empty `relevantDocUris`), compares the bounded
##          *attempt-prep* source+revision selection that produced the accepted
##          conclusion to a live selection under the same discovery contract and
##          reopens when sources appear, disappear, or change revision;
##        - older checkpoints missing provenance (absent snapshot or legacy second-scan
##          pins from c7919a7) prudently reopen discovery conclusions;
##        - preserves independent conclusions that remain valid without re-evaluating them;
##        - re-runs only the reopened document inspection, dependent question verification,
##          and final sourced synthesis.
##   Snapshot invariant: persisted pins are the versioned selection retained when the
##   attempt that produced the accepted conclusion was prepared — not a post-hoc corpus
##   rescan at `record_question_conclusion` time, and not merely the budgeted passages
##   projected into the prompt (those remain traced by `ContextManifest`).

{.warning[LockLevel]: off.}

import std/[algorithm, json, options, os, sets, strutils, tables]
import ../utils/async_compat
import ../providers/base
import ../storage/backend
import ../memory/session
import ../context/[evidence, store_contract, sql_store, task_assembler, passages]
import ../tools/[permissions, registry]
import ../runtime/[journal, trace]
import ../core/[config, security, runtime, procedure, task_runtime]
import ../agent
import ./types
import ./verifier

const
  DeepProcedureId* = "deep_corpus_synthesis_v0"
  DeepProcedureVersion* = 1
  ## Provenance marker for snapshots captured during attempt preparation (not a post-hoc rescan).
  DeepDecisionSourceProvenanceAttemptSelection* = "attempt_selection"

type
  DeepDecisionSourcePin* = object
    ## One source retained by discovery/authorization at the moment a question was decided.
    sourceUri*: string
    revision*: string

  DeepDecisionSourceSnapshotRecord* = object
    ## Versioned discovery selection that fed the accepted conclusion attempt.
    ## `hasProvenance` is false for absent/legacy checkpoints that cannot prove attempt binding.
    provenance*: string
    sources*: seq[DeepDecisionSourcePin]
    hasProvenance*: bool

  DeepAgentContextBinding* = ref object
    cfg*: DeepTaskConfig
    store*: ContextFragmentStore
    sqlStore*: SqliteContextStore
    ledger*: EvidenceLedger
    ## Per discovery question (`relevantDocUris` empty): attempt-prep selection for the accepted conclusion.
    decisionSourceSnapshots*: OrderedTable[string, DeepDecisionSourceSnapshotRecord]
    ## Selection captured while preparing the current evaluate attempt; committed only on accept.
    pendingAttemptSelections*: OrderedTable[string, seq[DeepDecisionSourcePin]]

  DeepPolicy* = ref object of TaskPolicy
    cfg*: DeepTaskConfig
    useLlm*: bool
    auditedInCurrentProcess*: bool
    store*: ContextFragmentStore
    ledger*: EvidenceLedger
    session*: Session
    ## Shared runtime binding so attempt-prep selections reach `record_question_conclusion`.
    binding*: DeepAgentContextBinding

  DeepRunOutcome* = object
    taskResult*: TaskRunResult
    checkpointPath*: string
    reportPath*: string
    markdownPath*: string
    report*: Option[DeepSynthesisReport]

  DeepDiscoveredSource* = object
    ## One authorized corpus URI retained by bounded direct search (identifiers + lexical terms).
    sourceUri*: string
    revision*: string
    score*: float
    matchReason*: string
    matchedTerms*: seq[string]

var boundDeepContexts {.global.} = initTable[uint, DeepAgentContextBinding]()
## Test-only hook: invoked after discovery resolves URIs and before fragments are indexed/read.
## Used to reproduce mid-evaluation corpus races on the deterministic path.
var deepAfterDiscoveryBeforeReadHook*: proc(questionId, corpusDir: string) {.gcsafe.} = nil

proc docStepSlug*(docUri: string): string =
  result = newStringOfCap(docUri.len)
  for ch in docUri:
    if ch in {'a' .. 'z', 'A' .. 'Z', '0' .. '9'}:
      result.add(ch.toLowerAscii())
    else:
      result.add('_')
  while "__" in result:
    result = result.replace("__", "_")
  result = result.strip(chars = {'_'})
  if result.len == 0:
    result = "doc"

proc buildDefaultDeepWorkPlan*(questions: openArray[DeepQuestionSpec]): seq[DeepWorkItem] =
  result = @[
    DeepWorkItem(
      itemId: "item_audit_corpus",
      stepName: "audit_corpus",
      kind: dwikAuditCorpus,
      description: "Scan corpus directory, compute live SHA-256 document revisions, and detect source changes.",
      dependsOn: @[],
      targetDocUri: "",
      targetQuestionId: "",
      status: dwisPending
    )
  ]
  var seenDocs = initHashSet[string]()
  var docStepByUri = initTable[string, string]()
  for q in questions:
    for uri in q.relevantDocUris:
      if uri notin seenDocs:
        seenDocs.incl(uri)
        let sName = "inspect_doc_" & docStepSlug(uri)
        docStepByUri[uri] = sName
        result.add(DeepWorkItem(
          itemId: "item_" & sName,
          stepName: sName,
          kind: dwikInspectDocument,
          description: "Read and index corpus document '" & uri & "' with versioned fragment metadata.",
          dependsOn: @["audit_corpus"],
          targetDocUri: uri,
          targetQuestionId: "",
          status: dwisPending
        ))

  var evalSteps: seq[string] = @[]
  for q in questions:
    let sName = "evaluate_" & docStepSlug(q.questionId)
    evalSteps.add(sName)
    var deps: seq[string] = @["audit_corpus"]
    for uri in q.relevantDocUris:
      if docStepByUri.hasKey(uri):
        deps.add(docStepByUri[uri])
    result.add(DeepWorkItem(
      itemId: "item_" & sName,
      stepName: sName,
      kind: dwikEvaluateQuestion,
      description: "Evaluate question '" & q.questionId & "' (" & q.topic & ") from versioned corpus fragments.",
      dependsOn: deps,
      targetDocUri: "",
      targetQuestionId: q.questionId,
      status: dwisPending
    ))

  result.add(DeepWorkItem(
    itemId: "item_compose_synthesis",
    stepName: "compose_synthesis",
    kind: dwikComposeSynthesis,
    description: "Compose sourced Markdown + JSON synthesis citing current verified fragment revisions.",
    dependsOn: evalSteps,
    targetDocUri: "",
    targetQuestionId: "",
    status: dwisPending
  ))

proc saveDeepConfigJson*(cfg: DeepTaskConfig, filepath: string) =
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  writeFile(filepath, cfg.toJson().pretty() & "\n")

proc loadDeepConfigJson*(filepath: string): DeepTaskConfig =
  deepConfigFromJson(parseFile(filepath))

proc initDeepContradictionFixture*(
  baseDir: string,
  storageProfile: DeepStorageProfileKind = dspkAutonomousNoSql
): tuple[corpusDir: string, runDir: string, configPath: string, cfg: DeepTaskConfig] =
  ## Creates a reproducible 3-document technical corpus containing:
  ##   - `arch_rfc.md` (v1): specifies `RTO_SECONDS: 30`
  ##   - `ops_runbook.md` (v1): specifies `RTO_SECONDS: 180` (contradicts `arch_rfc.md`!)
  ##   - `encryption_spec.md` (v1): specifies `ENCRYPTION_AT_REST: AES-256-GCM` with `90-day` rotation
  ##   - Question 3 (`dr_cold_site_region`): asks for `DR_COLD_SITE_REGION`, which no document defines
  ##     (`csInsufficientEvidence`).
  let corpusDir = baseDir / "corpus"
  let runDir = baseDir / "run"
  createDir(corpusDir)
  createDir(runDir)

  writeFile(
    corpusDir / "arch_rfc.md",
    "# Architecture RFC-014 — CoreLedger High Availability\n" &
    "Document-Scope: corpus\n\n" &
    "## Failover Target\n" &
    "Active-passive regional failover MUST complete within RTO_SECONDS: 30 under primary zone loss.\n" &
    "Replication uses synchronous quorum writes across primary availability zones.\n"
  )

  writeFile(
    corpusDir / "ops_runbook.md",
    "# Operations Runbook — CoreLedger Incident Failover\n" &
    "Document-Scope: corpus\n\n" &
    "## Current Switchover Procedure\n" &
    "Manual DNS cutover by the on-call SRE targets RTO_SECONDS: 180 during regional outage drills.\n" &
    "Runbook owner: Platform Reliability Team.\n"
  )

  writeFile(
    corpusDir / "encryption_spec.md",
    "# Security Specification — CoreLedger Storage Encryption\n" &
    "Document-Scope: corpus\n\n" &
    "## Snapshot & Volume Protection\n" &
    "All ledger snapshots and WAL archives enforce ENCRYPTION_AT_REST: AES-256-GCM with 90-day KMS key rotation.\n" &
    "Hardware security modules back envelope master keys.\n"
  )

  let questions = @[
    DeepQuestionSpec(
      questionId: "failover_rto",
      topic: "Failover Recovery Time Objective (RTO_SECONDS)",
      question: "What is the authoritative failover recovery time objective (RTO_SECONDS) for CoreLedger?",
      relevantDocUris: @["arch_rfc.md", "ops_runbook.md"]
    ),
    DeepQuestionSpec(
      questionId: "encryption_at_rest",
      topic: "Ledger Snapshot Encryption at Rest",
      question: "Which encryption algorithm (ENCRYPTION_AT_REST) and key rotation schedule protect CoreLedger snapshots?",
      relevantDocUris: @["encryption_spec.md"]
    ),
    DeepQuestionSpec(
      questionId: "dr_cold_site_region",
      topic: "Tertiary Cold-Site Disaster Recovery Region",
      question: "Which geographic cloud region is designated as DR_COLD_SITE_REGION for offline tape/cold recovery?",
      relevantDocUris: @["arch_rfc.md", "ops_runbook.md", "encryption_spec.md"]
    )
  ]

  let workPlan = buildDefaultDeepWorkPlan(questions)
  let cfg = DeepTaskConfig(
    sessionId: "deep_v0_session",
    goal: "Examine CoreLedger technical specifications and produce a sourced synthesis covering failover RTO, encryption at rest, and tertiary cold-site DR region.",
    corpusDir: corpusDir,
    runDir: runDir,
    allowedScopes: @["corpus"],
    forbiddenDataSubjects: @["restricted_hr"],
    questions: questions,
    workPlan: workPlan,
    storageProfile: storageProfile,
    sqliteDbPath: (if storageProfile == dspkSqlite: runDir / "deep_context_index.sqlite3" else: ""),
    budget: initTaskBudget(maxSteps = 40, maxToolCalls = 28, maxInferences = 16, maxTotalTokens = 96_000),
    maxContextTokens: 8192
  )
  let configPath = baseDir / "deep_task_config.json"
  saveDeepConfigJson(cfg, configPath)
  return (corpusDir, runDir, configPath, cfg)

proc replaceContradictingRunbookWithAlignedV2*(corpusDir: string) =
  ## Replaces `ops_runbook.md` between two OS processes so its `RTO_SECONDS` aligns
  ## with `arch_rfc.md` (`RTO_SECONDS: 30`), changing its SHA-256 revision on disk.
  writeFile(
    corpusDir / "ops_runbook.md",
    "# Operations Runbook — CoreLedger Incident Failover (v2 Automated BGP)\n" &
    "Document-Scope: corpus\n\n" &
    "## Updated Automated Switchover Procedure\n" &
    "Automated BGP health-checked failover updated to enforce RTO_SECONDS: 30 matching Architecture RFC-014.\n" &
    "Manual DNS cutover is retired.\n"
  )

proc readWorkPlanFromView(view: TaskStateView, fallback: seq[DeepWorkItem]): seq[DeepWorkItem] =
  let node = view.getObservation("work_plan")
  if node != nil and node.kind == JArray and node.len > 0:
    result = @[]
    for item in node:
      result.add(workItemFromJson(item))
  else:
    result = fallback

proc workPlanToJson(plan: openArray[DeepWorkItem]): JsonNode =
  result = newJArray()
  for item in plan:
    result.add(item.toJson())

proc updateWorkItemStatus(
  plan: var seq[DeepWorkItem],
  stepName: string,
  newStatus: DeepWorkItemStatus
) =
  for i in 0 ..< plan.len:
    if plan[i].stepName == stepName:
      plan[i].status = newStatus

proc parseDocumentMetaHeaders(rawContent: string): tuple[scope: string, dataSubject: string] =
  result = ("corpus", "")
  for ln in rawContent.replace("\r\n", "\n").split('\n'):
    let trimmed = ln.strip()
    if trimmed.startsWith("Document-Scope:"):
      result.scope = trimmed["Document-Scope:".len .. ^1].strip()
    elif trimmed.startsWith("Data-Subject:"):
      result.dataSubject = trimmed["Data-Subject:".len .. ^1].strip()

proc extractKeyedLineValue(rawContent: string, keyMarker: string): tuple[found: bool, value: string, lineText: string] =
  for ln in rawContent.replace("\r\n", "\n").split('\n'):
    let idx = ln.find(keyMarker)
    if idx >= 0:
      let after = ln[idx + keyMarker.len .. ^1].strip()
      let valTok = after.split({' ', ',', '.', ';', ')'})[0].strip()
      return (true, valTok, ln.strip())
  return (false, "", "")

proc deepQuestionSearchQuery*(question: string, topic: string = "", exactPaths: seq[string] = @[], limit: int = 6): ContextSearchQuery =
  ## Builds the bounded direct-search query reused by discovery and by `assembleDecisionContext`.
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

proc discoverCorpusSourcesByDirectSearch*(
  corpusDir: string,
  question: string,
  topic: string = "",
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  limit: int = 6
): seq[DeepDiscoveredSource] =
  ## Bounded direct search over authorized on-disk corpus files (no preset `relevantDocUris`).
  ## Scores each in-scope document with the same identifier + lexical signals as store search,
  ## without requiring prior indexing. Out-of-scope / forbidden subjects are skipped entirely.
  result = @[]
  let enumRes = enumerateAuthorizedCorpusFiles(corpusDir)
  if not enumRes.ok:
    return
  let query = deepQuestionSearchQuery(question, topic, exactPaths = @[], limit = limit)
  var scored: seq[DeepDiscoveredSource] = @[]
  for rel in enumRes.relativeFiles:
    let authRead = readAuthorizedCorpusFile(corpusDir, rel)
    if not authRead.ok:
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
      scored.add(DeepDiscoveredSource(
        sourceUri: rel,
        revision: rev,
        score: hit.score,
        matchReason: hit.matchReason,
        matchedTerms: hit.matchedTerms
      ))
  scored.sort(proc(a, b: DeepDiscoveredSource): int =
    if a.score == b.score: return cmp(a.sourceUri, b.sourceUri)
    if a.score > b.score: return -1
    return 1
  )
  let cap = max(1, limit)
  for i, s in scored:
    if i >= cap: break
    result.add(s)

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

proc resolveQuestionSourceUris*(
  q: DeepQuestionSpec,
  corpusDir: string,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  limit: int = 6
): tuple[uris: seq[string], discovered: seq[DeepDiscoveredSource], usedDiscovery: bool] =
  ## Explicit `relevantDocUris` win unchanged. When empty, fall back to bounded direct search.
  if q.relevantDocUris.len > 0:
    return (q.relevantDocUris, @[], false)
  let discovered = discoverCorpusSourcesByDirectSearch(
    corpusDir = corpusDir,
    question = q.question,
    topic = q.topic,
    allowedScopes = allowedScopes,
    forbiddenDataSubjects = forbiddenDataSubjects,
    limit = limit
  )
  var uris: seq[string] = @[]
  for d in discovered:
    uris.add(d.sourceUri)
  (uris, discovered, true)

proc pinsFromResolvedSourceUris*(
  uris: openArray[string],
  corpusDir: string,
  store: ContextFragmentStore = nil
): seq[DeepDecisionSourcePin] =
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
    result.add(DeepDecisionSourcePin(sourceUri: normUri, revision: rev))

proc captureDecisionSourceSnapshot*(
  q: DeepQuestionSpec,
  corpusDir: string,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  limit: int = 6,
  store: ContextFragmentStore = nil
): seq[DeepDecisionSourcePin] =
  ## Bounded live selection under the same discovery/authorization rules used at evaluate time.
  ## Explicit `relevantDocUris` questions do not use this path (revision audit already covers them).
  ## Used at resume to recompute the *current* selection for comparison — never as the
  ## provenance of an already-accepted conclusion.
  result = @[]
  if q.relevantDocUris.len > 0:
    return
  let resolved = resolveQuestionSourceUris(
    q = q,
    corpusDir = corpusDir,
    allowedScopes = allowedScopes,
    forbiddenDataSubjects = forbiddenDataSubjects,
    limit = limit
  )
  result = pinsFromResolvedSourceUris(resolved.uris, corpusDir, store)

proc rememberPendingAttemptSelection*(
  binding: DeepAgentContextBinding,
  questionId: string,
  pins: seq[DeepDecisionSourcePin]
) =
  ## Stash the selection prepared for the current evaluate attempt. Committed only when that
  ## attempt's conclusion is accepted; a later prep overwrites; a rejected attempt does not commit.
  if binding == nil or questionId.len == 0:
    return
  binding.pendingAttemptSelections[questionId] = pins

proc commitAcceptedAttemptSelection*(
  binding: DeepAgentContextBinding,
  questionId: string
): seq[DeepDecisionSourcePin] =
  ## Promote pending attempt-prep pins into the persisted provenance-tagged snapshot.
  ## Returns the committed pins (empty when no pending selection was available).
  result = @[]
  if binding == nil or questionId.len == 0:
    return
  if not binding.pendingAttemptSelections.hasKey(questionId):
    return
  result = binding.pendingAttemptSelections[questionId]
  binding.decisionSourceSnapshots[questionId] = DeepDecisionSourceSnapshotRecord(
    provenance: DeepDecisionSourceProvenanceAttemptSelection,
    sources: result,
    hasProvenance: true
  )
  binding.pendingAttemptSelections.del(questionId)

proc decisionSourcePinsEqual*(
  a, b: openArray[DeepDecisionSourcePin]
): bool =
  if a.len != b.len:
    return false
  var left = newSeq[string](a.len)
  var right = newSeq[string](b.len)
  for i, p in a:
    left[i] = p.sourceUri & "@" & p.revision
  for i, p in b:
    right[i] = p.sourceUri & "@" & p.revision
  left.sort()
  right.sort()
  left == right

proc decisionSourceSnapshotsToJson*(
  snaps: OrderedTable[string, DeepDecisionSourceSnapshotRecord]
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
): OrderedTable[string, DeepDecisionSourceSnapshotRecord] =
  result = initOrderedTable[string, DeepDecisionSourceSnapshotRecord]()
  if node == nil or node.kind != JObject:
    return
  for qId, val in node.pairs:
    var pins: seq[DeepDecisionSourcePin] = @[]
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
          pins.add(DeepDecisionSourcePin(sourceUri: uri, revision: rev))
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
          pins.add(DeepDecisionSourcePin(sourceUri: uri, revision: rev))
    else:
      continue
    result[qId] = DeepDecisionSourceSnapshotRecord(
      provenance: provenance,
      sources: pins,
      hasProvenance: hasProvenance
    )

proc syncQuestionsInLedger(ledger: EvidenceLedger, questions: openArray[DeepQuestionSpec]) =
  if ledger == nil:
    return
  for q in questions:
    if not ledger.openQuestions.hasKey(q.questionId):
      var reqRefs: seq[string] = @[]
      for u in q.relevantDocUris:
        reqRefs.add("doc:" & u)
      ledger.upsertOpenQuestion(OpenQuestionRecord(
        questionId: q.questionId,
        question: q.question,
        targetStep: "evaluate_" & docStepSlug(q.questionId),
        requiredRefs: reqRefs,
        resolved: false,
        resolutionRef: ""
      ))

proc evaluateQuestionDeterministically(
  q: DeepQuestionSpec,
  store: ContextFragmentStore,
  ledger: EvidenceLedger,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string],
  corpusDir: string = "",
  sessionId: string = "",
  session: Session = nil,
  evaluatedPins: var seq[DeepDecisionSourcePin]
): JsonNode =
  ## Deterministic corpus fact evaluator used when `useLlm == false` (and as ground-truth
  ## structure reference): reads authorized versioned fragments from `store`, checks for
  ## multi-document value contradictions or missing evidence, and returns tool arguments
  ## for `record_question_conclusion`.
  ## When `relevantDocUris` is empty and `corpusDir` is set, resolves sources via bounded
  ## direct search (identifiers + lexical terms) and indexes only those candidates.
  ## `evaluatedPins` receives the `(sourceUri, revision)` pairs of fragments actually read
  ## for this evaluation — that set is the attempt-prep selection for provenance.
  type DocFact = object
    uri: string
    fragId: string
    rev: string
    content: string

  evaluatedPins = @[]
  let resolved = resolveQuestionSourceUris(
    q = q,
    corpusDir = corpusDir,
    allowedScopes = allowedScopes,
    forbiddenDataSubjects = forbiddenDataSubjects,
    limit = 6
  )
  if deepAfterDiscoveryBeforeReadHook != nil and corpusDir.len > 0:
    deepAfterDiscoveryBeforeReadHook(q.questionId, corpusDir)
  if resolved.usedDiscovery and corpusDir.len > 0 and resolved.uris.len > 0:
    discard ensureCorpusSourcesIndexed(
      store = store,
      ledger = ledger,
      corpusDir = corpusDir,
      sourceUris = resolved.uris,
      allowedScopes = allowedScopes,
      forbiddenDataSubjects = forbiddenDataSubjects,
      sessionId = sessionId,
      session = session
    )

  var docs: seq[DocFact] = @[]
  for uri in resolved.uris:
    let fid = "doc:" & uri
    let readRes = store.getFragment(
      fragmentId = fid,
      revision = "",
      allowedScopes = allowedScopes,
      forbiddenDataSubjects = forbiddenDataSubjects
    )
    if readRes.status == frsOk:
      docs.add(DocFact(
        uri: uri,
        fragId: fid,
        rev: readRes.meta.revision,
        content: readRes.content
      ))
      evaluatedPins.add(DeepDecisionSourcePin(
        sourceUri: uri,
        revision: readRes.meta.revision
      ))

  # Identify the domain key marker queried by the question (`RTO_SECONDS:`, `ENCRYPTION_AT_REST:`, `DR_COLD_SITE_REGION:`)
  var keyMarker = ""
  for candidateKey in ["RTO_SECONDS:", "ENCRYPTION_AT_REST:", "DR_COLD_SITE_REGION:"]:
    let bare = candidateKey[0 ..< candidateKey.len - 1]
    if bare in q.question or bare in q.topic:
      keyMarker = candidateKey
      break

  if keyMarker.len > 0:
    var extracted: seq[tuple[doc: DocFact, val: string, lineText: string]] = @[]
    for d in docs:
      let hit = extractKeyedLineValue(d.content, keyMarker)
      if hit.found:
        extracted.add((d, hit.value, hit.lineText))

    if extracted.len == 0:
      return %*{
        "questionId": q.questionId,
        "status": $csInsufficientEvidence,
        "statement": "Insufficient corpus evidence to determine " & keyMarker[0 ..< keyMarker.len - 1] &
                     ": none of the inspected authorized documents specify this parameter.",
        "insufficientReason": "Checked " & $docs.len & " authorized corpus document(s) (" &
                              resolved.uris.join(", ") & "); parameter '" &
                              keyMarker[0 ..< keyMarker.len - 1] & "' is absent.",
        "citations": newJArray()
      }

    var distinctVals: seq[string] = @[]
    for item in extracted:
      if item.val notin distinctVals:
        distinctVals.add(item.val)

    if distinctVals.len > 1:
      var cits = newJArray()
      for item in extracted:
        cits.add(%*{
          "fragmentId": item.doc.fragId,
          "sourceUri": item.doc.uri,
          "revision": item.doc.rev,
          "supportingExcerpt": item.lineText
        })
      let left = extracted[0]
      let right = extracted[1]
      return %*{
        "questionId": q.questionId,
        "status": $csContradicted,
        "statement": "Open contradiction on " & keyMarker[0 ..< keyMarker.len - 1] & ": " &
                     left.doc.uri & " specifies " & left.val & " whereas " &
                     right.doc.uri & " specifies " & right.val & ".",
        "contradictionId": "contra:" & q.questionId,
        "contradictionSummary": left.doc.uri & "@" & left.doc.rev & " (" & left.val &
                                ") conflicts with " & right.doc.uri & "@" & right.doc.rev & " (" & right.val & ").",
        "citations": cits
      }

    # Consistent value across 1 or more documents!
    var cits = newJArray()
    var extraDetail = ""
    for item in extracted:
      cits.add(%*{
        "fragmentId": item.doc.fragId,
        "sourceUri": item.doc.uri,
        "revision": item.doc.rev,
        "supportingExcerpt": item.lineText
      })
      if "90-day" in item.lineText and "90-day" notin extraDetail:
        extraDetail = " with 90-day KMS key rotation"
    var citedNames: seq[string] = @[]
    for item in extracted:
      citedNames.add(item.doc.uri & "@" & item.doc.rev)
    return %*{
      "questionId": q.questionId,
      "status": $csSupported,
      "statement": keyMarker[0 ..< keyMarker.len - 1] & " is verified as " &
                   distinctVals[0] & extraDetail & " (" & citedNames.join(", ") & ").",
      "citations": cits
    }

  # Generic lexical fallback via `store.searchCandidates`
  let hits = store.searchCandidates(
    query = ContextSearchQuery(lexicalTerms: q.question, limit: 4),
    allowedScopes = allowedScopes,
    forbiddenDataSubjects = forbiddenDataSubjects
  )
  if hits.len == 0:
    return %*{
      "questionId": q.questionId,
      "status": $csInsufficientEvidence,
      "statement": "Insufficient evidence in authorized corpus documents to answer question '" & q.questionId & "'.",
      "insufficientReason": "Lexical search returned zero matching fragments within allowed scopes.",
      "citations": newJArray()
    }

  let top = hits[0]
  let readTop = store.getFragment(
    fragmentId = top.meta.fragmentId,
    revision = top.meta.revision,
    allowedScopes = allowedScopes,
    forbiddenDataSubjects = forbiddenDataSubjects,
    startLine = top.recommendedStartLine,
    maxLines = 3
  )
  # Lexical path: provenance is the fragment actually read for the conclusion.
  evaluatedPins = @[DeepDecisionSourcePin(
    sourceUri: top.meta.sourceUri,
    revision: top.meta.revision
  )]
  let firstLine =
    if readTop.content.strip().len > 0: readTop.content.strip().split('\n')[0].strip()
    else: ""
  return %*{
    "questionId": q.questionId,
    "status": $csSupported,
    "statement": "Supported by " & top.meta.sourceUri & "@" & top.meta.revision & ": " & firstLine,
    "citations": [
      {
        "fragmentId": top.meta.fragmentId,
        "sourceUri": top.meta.sourceUri,
        "revision": top.meta.revision,
        "supportingExcerpt": firstLine
      }
    ]
  }

proc renderDeepMarkdownReport(rep: DeepSynthesisReport): string =
  var lines: seq[string] = @[
    "# Deep v0 Sourced Technical Synthesis",
    "",
    "- **Task ID**: `" & rep.taskId & "`",
    "- **Session ID**: `" & rep.sessionId & "`",
    "- **Storage Profile**: `" & $rep.storageProfile & "`",
    "- **Goal**: " & rep.goal
  ]
  if rep.changedSourcesOnResume.len > 0:
    lines.add("- **Changed Sources Detected on Resume**: `" & rep.changedSourcesOnResume.join("`, `") & "`")
  if rep.reopenedConclusionIds.len > 0:
    lines.add("- **Reopened Conclusions**: `" & rep.reopenedConclusionIds.join("`, `") & "`")
  if rep.preservedConclusionIds.len > 0:
    lines.add("- **Preserved Independent Conclusions**: `" & rep.preservedConclusionIds.join("`, `") & "`")

  lines.add("")
  lines.add("## Findings & Verifiable Evidence References")
  lines.add("")

  for f in rep.findings:
    lines.add("### " & f.topic & " (`" & f.questionId & "`)")
    lines.add("- **Status**: `" & $f.status & "` (`" & f.conclusionId & "`)")
    lines.add("- **Conclusion**: " & f.statement)
    if f.openContradictionId.len > 0:
      lines.add("- **Open Contradiction**: `" & f.openContradictionId & "`")
    if f.insufficientReason.len > 0:
      lines.add("- **Missing Evidence Note**: " & f.insufficientReason)
    if f.citations.len > 0:
      lines.add("- **Citations**:")
      for c in f.citations:
        lines.add(
          "  - `" & c.fragmentId & "` (`" & c.sourceUri & "@" & c.revision & "`): \"" &
          c.supportingExcerpt & "\""
        )
    lines.add("")

  lines.add("## Persistent Work Plan")
  lines.add("")
  for w in rep.workPlan:
    lines.add("- `" & w.stepName & "` (`" & $w.status & "`, deps: `" &
      (if w.dependsOn.len > 0: w.dependsOn.join(", ") else: "none") & "`)")
  lines.add("")
  return lines.join("\n")

proc buildDeepToolRegistry*(binding: DeepAgentContextBinding, session: Session): ToolRegistry =
  result = newToolRegistry()

  # 1. `audit_corpus` — inspects on-disk corpus files, compares SHA-256 revisions vs `EvidenceLedger`,
  #    and records changed sources without mutating files.
  result.register(Tool(
    name: "audit_corpus",
    description: "Scan corpusDir on disk, compute live 16-hex SHA-256 revisions, and identify new or modified documents.",
    schema: %*{
      "type": "object",
      "properties": {}
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      discard args
      let cDir = binding.cfg.corpusDir
      let enumRes = enumerateAuthorizedCorpusFiles(cDir)
      if not enumRes.ok:
        return $(%*{
          "ok": false,
          "code": enumRes.code,
          "error": enumRes.reason
        })

      var liveDocs = newJObject()
      var changedSources: seq[string] = @[]
      var reopenedConclusions: seq[string] = @[]
      var preservedConclusions: seq[string] = @[]

      for rel in enumRes.relativeFiles:
        let authRead = readAuthorizedCorpusFile(cDir, rel)
        if not authRead.ok:
          continue
        let raw = authRead.content
        let rev = computeCorpusDocRevision(raw)
        let hdr = parseDocumentMetaHeaders(raw)
        if isDataSubjectForbidden(hdr.dataSubject, binding.cfg.forbiddenDataSubjects) or
           not isScopeAllowed(hdr.scope, binding.cfg.allowedScopes):
          continue
        liveDocs[rel] = %*{
          "revision": rev,
          "scope": hdr.scope,
          "dataSubject": hdr.dataSubject,
          "bytes": raw.len
        }
        let knownRev = binding.ledger.latestRevisions.getOrDefault(rel, "")
        if knownRev.len > 0 and knownRev != rev:
          changedSources.add(rel)
          # Update fragment in store + ledger so dependent conclusions immediately become `csNeedsReverification`!
          discard binding.store.putFragment(
            fragmentId = "doc:" & rel,
            sourceUri = rel,
            revision = rev,
            scope = hdr.scope,
            content = raw,
            sourceKind = eskDocument,
            producerActionId = "audit_corpus_refresh",
            dataSubject = hdr.dataSubject,
            sessionId = binding.cfg.sessionId,
            ledger = binding.ledger,
            session = session
          )
          # Resolve any open contradiction that depended on the superseded revision of `rel`
          var contraIds: seq[string] = @[]
          for cid in binding.ledger.contradictions.keys:
            contraIds.add(cid)
          for cid in contraIds:
            let ct = binding.ledger.contradictions[cid]
            if ct.isOpen and (
              (ct.leftSourceUri == rel and ct.leftRevision != rev) or
              (ct.rightSourceUri == rel and ct.rightRevision != rev)
            ):
              binding.ledger.resolveContradiction(
                contradictionId = cid,
                resolutionNote = "Source '" & rel & "' changed from '" & knownRev & "' to '" & rev & "'; re-verification required.",
                resolvedByFragmentId = "doc:" & rel
              )

      # Discovery questions: compare decision-time retained sources to the live selection.
      # Covers proof that appears after insufficient_evidence (no citations) and proof that
      # disappears after a supported conclusion. Explicit relevantDocUris stay on the revision path above.
      for q in binding.cfg.questions:
        if q.relevantDocUris.len > 0:
          continue
        let cid = "conc:" & q.questionId
        if not binding.ledger.conclusions.hasKey(cid):
          continue
        var conc = binding.ledger.conclusions[cid]
        if conc.status notin {csSupported, csInsufficientEvidence, csContradicted}:
          continue
        let hasRecord = binding.decisionSourceSnapshots.hasKey(q.questionId)
        let snapRec =
          if hasRecord: binding.decisionSourceSnapshots[q.questionId]
          else: DeepDecisionSourceSnapshotRecord()
        let livePins = captureDecisionSourceSnapshot(
          q = q,
          corpusDir = cDir,
          allowedScopes = binding.cfg.allowedScopes,
          forbiddenDataSubjects = binding.cfg.forbiddenDataSubjects,
          limit = 6,
          store = binding.store
        )
        var selectionChanged = false
        var reason = ""
        if not hasRecord or not snapRec.hasProvenance:
          # Absent snapshot or legacy second-scan pins cannot prove attempt-bound freshness.
          selectionChanged = true
          reason =
            if not hasRecord:
              "Missing decision-time source snapshot for discovery question; re-verification required."
            else:
              "Legacy decision-time source snapshot lacks attempt provenance; re-verification required."
        else:
          let priorPins = snapRec.sources
          if conc.status == csInsufficientEvidence or conc.dependencies.len == 0:
            # No cited proof: reopen when the live discovery selection gains, loses, or
            # revises retained sources relative to the decision-time pins.
            for old in priorPins:
              var liveRev = ""
              var stillPresent = false
              for p in livePins:
                if p.sourceUri == old.sourceUri:
                  stillPresent = true
                  liveRev = p.revision
                  break
              if not stillPresent or liveRev != old.revision:
                selectionChanged = true
                if old.sourceUri notin changedSources:
                  changedSources.add(old.sourceUri)
            for p in livePins:
              var inPrior = false
              for old in priorPins:
                if old.sourceUri == p.sourceUri:
                  inPrior = true
                  break
              if not inPrior:
                selectionChanged = true
                if p.sourceUri notin changedSources:
                  changedSources.add(p.sourceUri)
          else:
            # Supported/contradicted: reopen only when a cited dependency disappeared from
            # disk or changed revision. Uncited discovery candidates may come and go.
            for dep in conc.dependencies:
              let authRead = readAuthorizedCorpusFile(cDir, dep.sourceUri)
              if not authRead.ok:
                selectionChanged = true
                if dep.sourceUri notin changedSources:
                  changedSources.add(dep.sourceUri)
              else:
                let liveRev = computeCorpusDocRevision(authRead.content)
                if liveRev != dep.requiredRevision:
                  selectionChanged = true
                  if dep.sourceUri notin changedSources:
                    changedSources.add(dep.sourceUri)
          if selectionChanged:
            reason = "Discovery selection or cited proof for '" & q.questionId &
                     "' changed between decision time and live corpus."
        if selectionChanged:
          conc.status = csNeedsReverification
          conc.invalidationReason = reason
          conc.updatedAtMs = nowUnixMs()
          binding.ledger.conclusions[cid] = conc
          if binding.ledger.openQuestions.hasKey(q.questionId):
            var oq = binding.ledger.openQuestions[q.questionId]
            oq.resolved = false
            oq.resolutionRef = ""
            binding.ledger.upsertOpenQuestion(oq)

      for cid, conc in binding.ledger.conclusions.pairs:
        if conc.status == csNeedsReverification:
          if cid notin reopenedConclusions:
            reopenedConclusions.add(cid)
          # Reopen the corresponding question in `openQuestions`
          let qId = if cid.startsWith("conc:"): cid["conc:".len .. ^1] else: conc.criterion
          if binding.ledger.openQuestions.hasKey(qId):
            var oq = binding.ledger.openQuestions[qId]
            oq.resolved = false
            oq.resolutionRef = ""
            binding.ledger.upsertOpenQuestion(oq)
        elif changedSources.len > 0 and conc.status in {csSupported, csInsufficientEvidence}:
          preservedConclusions.add(cid)

      return $(%*{
        "ok": true,
        "corpusDir": cDir,
        "liveDocs": liveDocs,
        "changedSources": changedSources,
        "reopenedConclusionIds": reopenedConclusions,
        "preservedConclusionIds": preservedConclusions
      })
  ))

  # 2. `inspect_corpus_document` — reads an authorized document from `corpusDir` and indexes it into `ContextFragmentStore`
  result.register(Tool(
    name: "inspect_corpus_document",
    description: "Read a corpus document by relative URI and register its versioned fragment in the context store.",
    schema: %*{
      "type": "object",
      "properties": {
        "docUri": {"type": "string", "description": "Relative document path inside corpusDir"}
      },
      "required": ["docUri"]
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let rawUri = args{"docUri"}.getStr("").strip()
      let authRead = readAuthorizedCorpusFile(binding.cfg.corpusDir, rawUri)
      if not authRead.ok:
        return $(%*{
          "ok": false,
          "code": authRead.code,
          "error": authRead.reason
        })
      let uri = authRead.normalizedUri
      let raw = authRead.content
      let hdr = parseDocumentMetaHeaders(raw)
      if isDataSubjectForbidden(hdr.dataSubject, binding.cfg.forbiddenDataSubjects):
        return $(%*{
          "ok": false,
          "error": "Document '" & uri & "' carries forbidden dataSubject '" & hdr.dataSubject & "'."
        })
      if not isScopeAllowed(hdr.scope, binding.cfg.allowedScopes):
        return $(%*{
          "ok": false,
          "error": "Document '" & uri & "' scope '" & hdr.scope & "' is outside allowed scopes."
        })
      let rev = computeCorpusDocRevision(raw)
      let meta = binding.store.putFragment(
        fragmentId = "doc:" & uri,
        sourceUri = uri,
        revision = rev,
        scope = hdr.scope,
        content = raw,
        sourceKind = eskDocument,
        producerActionId = "inspect_" & docStepSlug(uri),
        dataSubject = hdr.dataSubject,
        sessionId = binding.cfg.sessionId,
        ledger = binding.ledger,
        session = session
      )
      return $(%*{
        "ok": true,
        "fragmentId": meta.fragmentId,
        "sourceUri": meta.sourceUri,
        "revision": meta.revision,
        "artifactId": meta.artifactId,
        "totalLines": meta.range.totalLines,
        "totalBytes": meta.range.totalBytes
      })
  ))

  # 3. `read_context_fragment` — paginated fragment reader shared with Code Zero
  result.register(Tool(
    name: ContextPaginationToolName,
    description: "Read a line slice of a versioned corpus fragment from the context store.",
    schema: %*{
      "type": "object",
      "properties": {
        "fragmentId": {"type": "string"},
        "revision": {"type": "string"},
        "startLine": {"type": "integer"},
        "maxLines": {"type": "integer"}
      },
      "required": ["fragmentId"]
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let fid = args{"fragmentId"}.getStr("")
      let rev = args{"revision"}.getStr("")
      let sLine = max(1, args{"startLine"}.getInt(1))
      let mLines = max(1, min(120, args{"maxLines"}.getInt(40)))
      let res = binding.store.getFragment(
        fragmentId = fid,
        revision = rev,
        allowedScopes = binding.cfg.allowedScopes,
        forbiddenDataSubjects = binding.cfg.forbiddenDataSubjects,
        startLine = sLine,
        maxLines = mLines
      )
      if res.status != frsOk:
        return $(%*{
          "ok": false,
          "status": $res.status,
          "reason": res.denialReason
        })
      return $(%*{
        "ok": true,
        "fragmentId": res.meta.fragmentId,
        "sourceUri": res.meta.sourceUri,
        "revision": res.meta.revision,
        "startLine": res.returnedRange.startLine,
        "endLine": res.returnedRange.endLine,
        "nextStartLine": res.nextStartLine,
        "content": res.content
      })
  ))

  # 4. `record_question_conclusion` — validates citations against live store fragments and updates `EvidenceLedger`
  result.register(Tool(
    name: "record_question_conclusion",
    description: "Record a verified conclusion (`supported`, `contradicted`, or `insufficient_evidence`) for an open corpus question with exact `(fragmentId, sourceUri, revision, supportingExcerpt)` citations.",
    schema: %*{
      "type": "object",
      "properties": {
        "questionId": {"type": "string"},
        "status": {
          "type": "string",
          "enum": ["supported", "contradicted", "insufficient_evidence"]
        },
        "statement": {"type": "string"},
        "insufficientReason": {"type": "string"},
        "contradictionId": {"type": "string"},
        "contradictionSummary": {"type": "string"},
        "citations": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "fragmentId": {"type": "string"},
              "sourceUri": {"type": "string"},
              "revision": {"type": "string"},
              "supportingExcerpt": {"type": "string"}
            },
            "required": ["fragmentId", "sourceUri", "revision", "supportingExcerpt"]
          }
        }
      },
      "required": ["questionId", "status", "statement"]
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let qId = args{"questionId"}.getStr("").strip()
      let st = parseConclusionStatus(args{"status"}.getStr("insufficient_evidence"))
      let stmt = args{"statement"}.getStr("").strip()
      var deps: seq[EvidenceDependency] = @[]
      var cits: seq[DeepCitationRef] = @[]

      if args.hasKey("citations") and args["citations"].kind == JArray:
        for cNode in args["citations"]:
          let fid = cNode{"fragmentId"}.getStr("").strip()
          let sUri = cNode{"sourceUri"}.getStr("").strip()
          let rev = cNode{"revision"}.getStr("").strip()
          let exc = cNode{"supportingExcerpt"}.getStr("").strip()
          let checkRead = binding.store.getFragment(
            fragmentId = fid,
            revision = rev,
            allowedScopes = binding.cfg.allowedScopes,
            forbiddenDataSubjects = binding.cfg.forbiddenDataSubjects
          )
          if checkRead.status != frsOk:
            return $(%*{
              "ok": false,
              "error": "Invalid or unauthorized citation '" & fid & "@" & rev & "': " & checkRead.denialReason
            })
          let latestOpt = binding.store.latestRevision(sUri)
          if latestOpt.isSome and latestOpt.get() != rev:
            return $(%*{
              "ok": false,
              "error": "Citation '" & sUri & "@" & rev & "' is stale (latest revision is '" & latestOpt.get() & "')."
            })
          if exc.len > 0 and exc.toLowerAscii() notin checkRead.content.toLowerAscii():
            return $(%*{
              "ok": false,
              "error": "Cited excerpt \"" & exc & "\" does not appear in '" & sUri & "@" & rev & "'."
            })
          deps.add(EvidenceDependency(
            fragmentId: fid,
            sourceUri: sUri,
            requiredRevision: rev
          ))
          cits.add(DeepCitationRef(
            fragmentId: fid,
            sourceUri: sUri,
            revision: rev,
            supportingExcerpt: exc
          ))

      if st == csSupported and cits.len == 0:
        return $(%*{
          "ok": false,
          "error": "A 'supported' conclusion must include at least one verified fragment citation."
        })
      if st == csContradicted and cits.len < 2:
        return $(%*{
          "ok": false,
          "error": "A 'contradicted' conclusion must cite at least two conflicting fragments."
        })

      var contraIds: seq[string] = @[]
      var openContraId = ""
      if st == csContradicted:
        openContraId = args{"contradictionId"}.getStr("contra:" & qId)
        let summaryStr = args{"contradictionSummary"}.getStr(stmt)
        discard binding.ledger.openContradiction(ContradictionEntry(
          contradictionId: openContraId,
          topic: qId,
          leftFragmentId: cits[0].fragmentId,
          leftSourceUri: cits[0].sourceUri,
          leftRevision: cits[0].revision,
          rightFragmentId: cits[1].fragmentId,
          rightSourceUri: cits[1].sourceUri,
          rightRevision: cits[1].revision,
          summary: summaryStr,
          isOpen: true
        ))
        contraIds.add(openContraId)

      let concId = "conc:" & qId
      let rec = binding.ledger.recordConclusion(EvidenceConclusion(
        conclusionId: concId,
        criterion: qId,
        statement: stmt,
        status: st,
        dependencies: deps,
        contradictionIds: contraIds,
        producerStep: "evaluate_" & docStepSlug(qId),
        producerActionId: "eval_" & qId
      ))

      var topicStr = qId
      for qSpec in binding.cfg.questions:
        if qSpec.questionId == qId:
          topicStr = qSpec.topic
          break

      let insuffReason =
        if st == csInsufficientEvidence:
          let r = args{"insufficientReason"}.getStr("").strip()
          if r.len > 0: r else: stmt
        else:
          ""

      if st in {csSupported, csContradicted, csInsufficientEvidence}:
        binding.ledger.markQuestionResolved(qId, concId)

      # Persist the attempt-prep selection that produced this accepted conclusion.
      # Never rescan the live corpus here: a mid-flight addendum must not rewrite provenance.
      var decisionPins: seq[DeepDecisionSourcePin] = @[]
      var qSpecForSnap = DeepQuestionSpec()
      var foundQ = false
      for qSpec in binding.cfg.questions:
        if qSpec.questionId == qId:
          qSpecForSnap = qSpec
          foundQ = true
          break
      if foundQ and qSpecForSnap.relevantDocUris.len == 0 and
         st in {csSupported, csContradicted, csInsufficientEvidence}:
        if binding.pendingAttemptSelections.hasKey(qId):
          decisionPins = commitAcceptedAttemptSelection(binding, qId)
        elif binding.decisionSourceSnapshots.hasKey(qId) and
             binding.decisionSourceSnapshots[qId].hasProvenance:
          # No fresh pending prep: keep prior attempt-bound pins rather than inventing a live rescan.
          decisionPins = binding.decisionSourceSnapshots[qId].sources
        else:
          # Provenance cannot be established — leave snapshot absent so resume reopens prudently.
          if binding.decisionSourceSnapshots.hasKey(qId):
            binding.decisionSourceSnapshots.del(qId)

      let finding = DeepSynthesisFinding(
        questionId: qId,
        topic: topicStr,
        conclusionId: rec.conclusionId,
        status: rec.status,
        statement: rec.statement,
        citations: cits,
        openContradictionId: openContraId,
        insufficientReason: insuffReason
      )
      var pinArr = newJArray()
      for p in decisionPins:
        pinArr.add(%*{
          "sourceUri": p.sourceUri,
          "revision": p.revision
        })
      let snapProvenance =
        if binding.decisionSourceSnapshots.hasKey(qId) and
           binding.decisionSourceSnapshots[qId].hasProvenance:
          binding.decisionSourceSnapshots[qId].provenance
        else:
          ""
      return $(%*{
        "ok": true,
        "conclusionId": rec.conclusionId,
        "status": $rec.status,
        "finding": finding.toJson(),
        "decisionSources": pinArr,
        "decisionSourceProvenance": snapProvenance
      })
  ))

  # 5. `emit_sourced_synthesis` — assembles `DeepSynthesisReport` (`synthesis_report.json` + `.md`)
  #    from current verified conclusions & citations, failing closed if any conclusion is stale!
  result.register(Tool(
    name: "emit_sourced_synthesis",
    description: "Emit the final sourced synthesis (`synthesis_report.json` and `synthesis_report.md`) from verified question conclusions.",
    schema: %*{
      "type": "object",
      "properties": {
        "executiveNote": {"type": "string"}
      }
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork},
    action: proc(args: JsonNode): Future[string] {.async.} =
      discard args
      createDir(binding.cfg.runDir)
      return $(%*{
        "ok": true,
        "readyForVerification": true
      })
  ))

proc buildDeepProcedure*(binding: DeepAgentContextBinding): Procedure =
  var steps: seq[ProcedureStep] = @[]

  # Step 1: `audit_corpus`
  steps.add(newProcedureStep(
    name = "audit_corpus",
    description = "Audit corpus directory revisions against persisted EvidenceLedger.",
    referencedTools = @["audit_corpus"],
    isApplicable = proc(view: TaskStateView): bool =
      not view.isStepVerified("audit_corpus"),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      discard view
      ProposedToolAction(
        stepName: "audit_corpus",
        toolName: "audit_corpus",
        arguments: newJObject(),
        rationale: "Check live corpus document revisions before reading or synthesizing."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return failCheckOutcome("No audit_corpus attempt found.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("audit_corpus failed: " & parsed{"error"}.getStr(""))

      var plan = readWorkPlanFromView(view, binding.cfg.workPlan)
      updateWorkItemStatus(plan, "audit_corpus", dwisVerified)

      var changedSeq: seq[string] = @[]
      if parsed.hasKey("changedSources") and parsed["changedSources"].kind == JArray:
        for x in parsed["changedSources"]:
          changedSeq.add(x.getStr(""))

      if changedSeq.len > 0:
        for i in 0 ..< plan.len:
          if plan[i].kind == dwikInspectDocument and plan[i].targetDocUri in changedSeq:
            plan[i].status = dwisReopened
          elif plan[i].kind == dwikEvaluateQuestion:
            let cid = "conc:" & plan[i].targetQuestionId
            if binding.ledger.conclusions.hasKey(cid) and
               binding.ledger.conclusions[cid].status == csNeedsReverification:
              plan[i].status = dwisReopened
          elif plan[i].kind == dwikComposeSynthesis:
            plan[i].status = dwisReopened

      var obs = %*{
        "live_docs": parsed{"liveDocs"},
        "work_plan": workPlanToJson(plan),
        "evidence_ledger": evidenceLedgerToJson(binding.ledger),
        "decision_source_snapshots": decisionSourceSnapshotsToJson(binding.decisionSourceSnapshots)
      }
      if changedSeq.len > 0 or
         (parsed.hasKey("reopenedConclusionIds") and parsed["reopenedConclusionIds"].kind == JArray and
          parsed["reopenedConclusionIds"].len > 0):
        obs["changed_sources_on_resume"] = parsed["changedSources"]
        obs["reopened_conclusion_ids"] = parsed{"reopenedConclusionIds"}
        obs["preserved_conclusion_ids"] = parsed{"preservedConclusionIds"}

      return passOutcome(
        detail = "Audited corpus (" & $changedSeq.len & " changed source(s)).",
        observations = obs
      )
  ))

  # Document inspection steps (`inspect_doc_*`)
  proc makeInspectDocStep(w: DeepWorkItem, binding: DeepAgentContextBinding): ProcedureStep =
    let docUri = w.targetDocUri
    let stepName = w.stepName
    let deps = w.dependsOn
    newProcedureStep(
      name = stepName,
      description = w.description,
      referencedTools = @["inspect_corpus_document"],
      isApplicable = proc(view: TaskStateView): bool =
        if view.isStepVerified(stepName):
          return false
        for d in deps:
          if not view.isStepVerified(d):
            return false
        return true,
      proposeAction = proc(view: TaskStateView): ProposedToolAction =
        discard view
        ProposedToolAction(
          stepName: stepName,
          toolName: "inspect_corpus_document",
          arguments: %*{"docUri": docUri},
          rationale: "Load and index corpus document '" & docUri & "'."
        ),
      verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
        if lastAttempt.isNone:
          return failCheckOutcome("No inspect_corpus_document attempt for " & docUri)
        let parsed = parseJson(lastAttempt.get().rawOutput)
        if not parsed{"ok"}.getBool(false):
          return failCheckOutcome("inspect_corpus_document failed: " & parsed{"error"}.getStr(""))
        var plan = readWorkPlanFromView(view, binding.cfg.workPlan)
        updateWorkItemStatus(plan, stepName, dwisVerified)
        let artId = parsed{"artifactId"}.getStr("")
        let artIds = if artId.len > 0: @[artId] else: @[]
        return passOutcome(
          detail = "Indexed " & docUri & "@" & parsed{"revision"}.getStr(""),
          observations = %*{
            "work_plan": workPlanToJson(plan),
            "evidence_ledger": evidenceLedgerToJson(binding.ledger)
          },
          artifactIds = artIds,
          criterion = "doc:" & docUri,
          proofRef = parsed{"fragmentId"}.getStr(""),
          proofVersion = parsed{"revision"}.getStr("")
        )
    )

  var seenDocs = initHashSet[string]()
  for w in binding.cfg.workPlan:
    if w.kind == dwikInspectDocument and w.targetDocUri notin seenDocs:
      seenDocs.incl(w.targetDocUri)
      steps.add(makeInspectDocStep(w, binding))

  # Question evaluation steps (`evaluate_*`)
  proc makeEvaluateQuestionStep(
    qSpec: DeepQuestionSpec,
    stepName: string,
    stepDeps: seq[string],
    binding: DeepAgentContextBinding
  ): ProcedureStep =
    newProcedureStep(
      name = stepName,
      description = "Evaluate '" & qSpec.questionId & "' from versioned corpus fragments.",
      referencedTools = @["record_question_conclusion", ContextPaginationToolName],
      isApplicable = proc(view: TaskStateView): bool =
        if view.isStepVerified(stepName):
          return false
        for d in stepDeps:
          if not view.isStepVerified(d):
            return false
        return true,
      proposeAction = proc(view: TaskStateView): ProposedToolAction =
        discard view
        # One evaluation pass: snapshot pins come from fragments actually read here,
        # never from a separate pre-resolve that can diverge mid-flight.
        var evaluatedPins: seq[DeepDecisionSourcePin] = @[]
        let evalArgs = evaluateQuestionDeterministically(
          q = qSpec,
          store = binding.store,
          ledger = binding.ledger,
          allowedScopes = binding.cfg.allowedScopes,
          forbiddenDataSubjects = binding.cfg.forbiddenDataSubjects,
          corpusDir = binding.cfg.corpusDir,
          sessionId = binding.cfg.sessionId,
          evaluatedPins = evaluatedPins
        )
        if qSpec.relevantDocUris.len == 0:
          rememberPendingAttemptSelection(binding, qSpec.questionId, evaluatedPins)
        ProposedToolAction(
          stepName: stepName,
          toolName: "record_question_conclusion",
          arguments: evalArgs,
          rationale: "Record verified evidence-backed conclusion for '" & qSpec.questionId & "'."
        ),
      verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
        if lastAttempt.isNone:
          return failCheckOutcome("No attempt recorded for " & stepName)
        let att = lastAttempt.get()
        if att.toolName == ContextPaginationToolName:
          return failCheckOutcome("Additional fragment page read; awaiting record_question_conclusion for " & qSpec.questionId)
        let parsed = parseJson(att.rawOutput)
        if not parsed{"ok"}.getBool(false):
          return failCheckOutcome("record_question_conclusion rejected: " & parsed{"error"}.getStr(""))
        let gotQid = parsed{"finding"}{"questionId"}.getStr("")
        if gotQid != qSpec.questionId:
          return failCheckOutcome(
            "record_question_conclusion recorded wrong questionId '" & gotQid &
            "' (expected '" & qSpec.questionId & "')."
          )

        var findingsMap =
          if view.hasObservation("findings_by_question") and view.getObservation("findings_by_question").kind == JObject:
            view.getObservation("findings_by_question").copy()
          else:
            newJObject()
        findingsMap[qSpec.questionId] = parsed["finding"]

        # Tool commit already wrote provenance-tagged pins when pending was available.
        # Mirror tool output only when it carries attempt provenance (never invent a rescan).
        let outProvenance = parsed{"decisionSourceProvenance"}.getStr("").strip()
        if outProvenance.len > 0 and parsed.hasKey("decisionSources") and
           parsed["decisionSources"].kind == JArray:
          var pins: seq[DeepDecisionSourcePin] = @[]
          for item in parsed["decisionSources"]:
            if item.kind != JObject:
              continue
            let uri = item{"sourceUri"}.getStr("").strip()
            let rev = item{"revision"}.getStr("").strip()
            if uri.len > 0:
              pins.add(DeepDecisionSourcePin(sourceUri: uri, revision: rev))
          binding.decisionSourceSnapshots[qSpec.questionId] = DeepDecisionSourceSnapshotRecord(
            provenance: outProvenance,
            sources: pins,
            hasProvenance: true
          )

        var plan = readWorkPlanFromView(view, binding.cfg.workPlan)
        updateWorkItemStatus(plan, stepName, dwisVerified)

        return passOutcome(
          detail = "Question '" & qSpec.questionId & "' verified with status " & parsed{"status"}.getStr(""),
          observations = %*{
            "findings_by_question": findingsMap,
            "decision_source_snapshots": decisionSourceSnapshotsToJson(binding.decisionSourceSnapshots),
            "work_plan": workPlanToJson(plan),
            "evidence_ledger": evidenceLedgerToJson(binding.ledger)
          },
          criterion = qSpec.questionId,
          proofRef = parsed{"conclusionId"}.getStr("")
        )
    )

  for q in binding.cfg.questions:
    let stepName = "evaluate_" & docStepSlug(q.questionId)
    var stepDeps: seq[string] = @["audit_corpus"]
    for w in binding.cfg.workPlan:
      if w.stepName == stepName:
        stepDeps = w.dependsOn
        break
    steps.add(makeEvaluateQuestionStep(q, stepName, stepDeps, binding))

  # Final synthesis step (`compose_synthesis`)
  var synthDeps: seq[string] = @[]
  for w in binding.cfg.workPlan:
    if w.kind == dwikComposeSynthesis:
      synthDeps = w.dependsOn
      break

  steps.add(newProcedureStep(
    name = "compose_synthesis",
    description = "Write final sourced synthesis (`synthesis_report.json` and `synthesis_report.md`).",
    referencedTools = @["emit_sourced_synthesis"],
    isApplicable = proc(view: TaskStateView): bool =
      if view.isStepVerified("compose_synthesis"):
        return false
      for d in synthDeps:
        if not view.isStepVerified(d):
          return false
      return true,
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      discard view
      ProposedToolAction(
        stepName: "compose_synthesis",
        toolName: "emit_sourced_synthesis",
        arguments: %*{"executiveNote": "Compiled from verified versioned corpus conclusions."},
        rationale: "Persist sourced technical synthesis after all question evaluations are verified."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return failCheckOutcome("No emit_sourced_synthesis attempt found.")

      # Ensure zero conclusions are in `csNeedsReverification` and every question has a live finding
      let findingsMap = view.getObservation("findings_by_question")
      if findingsMap == nil or findingsMap.kind != JObject:
        return failCheckOutcome("Missing findings_by_question in TaskState.")

      var findings: seq[DeepSynthesisFinding] = @[]
      var hasOpenContradiction = false
      for q in binding.cfg.questions:
        let cid = "conc:" & q.questionId
        if not binding.ledger.conclusions.hasKey(cid):
          return failCheckOutcome("Missing conclusion '" & cid & "' in EvidenceLedger.")
        let ledgerConc = binding.ledger.conclusions[cid]
        if ledgerConc.status == csNeedsReverification:
          return failCheckOutcome("Conclusion '" & cid & "' is stale (`csNeedsReverification`) and must be re-verified.")
        if not findingsMap.hasKey(q.questionId):
          return failCheckOutcome("Missing finding payload for question '" & q.questionId & "'.")
        let f = findingFromJson(findingsMap[q.questionId])
        for cit in f.citations:
          let liveOpt = binding.store.latestRevision(cit.sourceUri)
          if liveOpt.isSome and liveOpt.get() != cit.revision:
            return failCheckOutcome(
              "Finding '" & q.questionId & "' cites stale revision '" &
              cit.sourceUri & "@" & cit.revision & "' (latest is '" & liveOpt.get() & "')."
            )
        if f.status == csContradicted:
          hasOpenContradiction = true
        findings.add(f)

      var plan = readWorkPlanFromView(view, binding.cfg.workPlan)
      updateWorkItemStatus(plan, "compose_synthesis", dwisVerified)

      var changedSeq: seq[string] = @[]
      let chNode = view.getObservation("changed_sources_on_resume")
      if chNode != nil and chNode.kind == JArray:
        for x in chNode:
          changedSeq.add(x.getStr(""))

      var reopenedSeq: seq[string] = @[]
      let roNode = view.getObservation("reopened_conclusion_ids")
      if roNode != nil and roNode.kind == JArray:
        for x in roNode:
          reopenedSeq.add(x.getStr(""))

      var preservedSeq: seq[string] = @[]
      let prNode = view.getObservation("preserved_conclusion_ids")
      if prNode != nil and prNode.kind == JArray:
        for x in prNode:
          preservedSeq.add(x.getStr(""))

      var report = DeepSynthesisReport(
        taskId: view.taskId,
        sessionId: binding.cfg.sessionId,
        goal: view.goal,
        corpusDir: binding.cfg.corpusDir,
        storageProfile: binding.cfg.storageProfile,
        generatedAtMs: nowUnixMs(),
        changedSourcesOnResume: changedSeq,
        reopenedConclusionIds: reopenedSeq,
        preservedConclusionIds: preservedSeq,
        workPlan: plan,
        findings: findings,
        markdownBody: ""
      )
      report.markdownBody = renderDeepMarkdownReport(report)

      createDir(binding.cfg.runDir)
      let jsonRel = "synthesis_report.json"
      let mdRel = "synthesis_report.md"
      writeFile(binding.cfg.runDir / jsonRel, report.toJson().pretty() & "\n")
      writeFile(binding.cfg.runDir / mdRel, report.markdownBody)

      return passOutcome(
        detail = "Wrote sourced synthesis (" & $findings.len & " findings, openContradiction=" & $hasOpenContradiction & ").",
        observations = %*{
          "report_ref": jsonRel,
          "markdown_ref": mdRel,
          "work_plan": workPlanToJson(plan),
          "evidence_ledger": evidenceLedgerToJson(binding.ledger)
        },
        fileRefs = @[jsonRel, mdRel],
        businessPassed = some(not hasOpenContradiction)
      )
  ))

  result = newProcedure(
    id = DeepProcedureId,
    goal = binding.cfg.goal,
    steps = steps,
    version = DeepProcedureVersion,
    globalVerify = proc(view: TaskStateView): StepCheckOutcome =
      if not view.isStepVerified("compose_synthesis"):
        return failCheckOutcome("Synthesis step 'compose_synthesis' is not verified.")
      let repRef = view.getObservationStr("report_ref", "")
      if repRef.len == 0:
        return failCheckOutcome("Missing report_ref observation.")
      return passOutcome(detail = "Deep v0 synthesis verified (" & repRef & ").")
  )

method decide*(
  policy: DeepPolicy,
  procedure: Procedure,
  view: TaskStateView
): PolicyDecision =
  syncQuestionsInLedger(policy.ledger, policy.cfg.questions)

  # 1. Always verify any completed unverified tool attempt first!
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and view.latestUnverifiedAttempt(step.name).isSome:
      # Special case on resume: if `audit_corpus` just detected changed sources on disk,
      # invalidate ONLY the affected document inspection, dependent question evaluation,
      # and `compose_synthesis`, preserving independent verified steps!
      if step.name == "audit_corpus":
        let att = view.latestUnverifiedAttempt("audit_corpus").get()
        try:
          let parsed = parseJson(att.rawOutput)
          var invSteps: seq[string] = @[]
          if parsed.hasKey("changedSources") and parsed["changedSources"].kind == JArray:
            for csNode in parsed["changedSources"]:
              let changedUri = csNode.getStr("")
              if changedUri.len > 0:
                let docStep = "inspect_doc_" & docStepSlug(changedUri)
                if view.isStepVerified(docStep) and docStep notin invSteps:
                  invSteps.add(docStep)
          if parsed.hasKey("reopenedConclusionIds") and parsed["reopenedConclusionIds"].kind == JArray:
            for rcNode in parsed["reopenedConclusionIds"]:
              let cid = rcNode.getStr("")
              let qId = if cid.startsWith("conc:"): cid["conc:".len .. ^1] else: cid
              let evalStep = "evaluate_" & docStepSlug(qId)
              if view.isStepVerified(evalStep) and evalStep notin invSteps:
                invSteps.add(evalStep)
          if invSteps.len > 0 and view.isStepVerified("compose_synthesis"):
            invSteps.add("compose_synthesis")
          var verDec = decideVerifyResult("audit_corpus", policyId = policy.id, source = dsDeterministic)
          verDec.invalidatedSteps = invSteps
          return verDec
        except CatchableError:
          discard
      return decideVerifyResult(step.name, policyId = policy.id, source = dsDeterministic)

  # 2. On the very first turn of ANY OS process (including cross-process `--resume`!),
  #    ensure `audit_corpus` runs against live on-disk corpus revisions.
  if not policy.auditedInCurrentProcess:
    policy.auditedInCurrentProcess = true
    var inv: seq[string] = @[]
    if view.isStepVerified("audit_corpus"):
      inv.add("audit_corpus")
    var actDec = decideExecuteTool(
      ProposedToolAction(
        stepName: "audit_corpus",
        toolName: "audit_corpus",
        arguments: newJObject(),
        rationale: "Verify live corpus document revisions in current process."
      ),
      policyId = policy.id,
      source = dsDeterministic
    )
    actDec.invalidatedSteps = inv
    return actDec

  # 3. Pick the next unverified step whose dependencies in `workPlan` are satisfied
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and step.isApplicable != nil and step.isApplicable(view):
      # When `useLlm == true` and this is an analytical question evaluation step,
      # assemble a bounded, auditable `DecisionContextRequest` via `assembleDecisionContext`!
      if policy.useLlm and step.name.startsWith("evaluate_"):
        var targetQ = DeepQuestionSpec()
        for q in policy.cfg.questions:
          if "evaluate_" & docStepSlug(q.questionId) == step.name:
            targetQ = q
            break

        # Guard against repeated pagination loops: if LLM already spent >= 2 attempts on this step,
        # fall back to deterministic evidence evaluation or direct tool request.
        var priorStepCalls = 0
        for a in view.stepAttempts:
          if a.stepName == step.name and not a.superseded:
            inc priorStepCalls

        if targetQ.questionId.len > 0 and priorStepCalls < 2:
          let resolved = resolveQuestionSourceUris(
            q = targetQ,
            corpusDir = policy.cfg.corpusDir,
            allowedScopes = policy.cfg.allowedScopes,
            forbiddenDataSubjects = policy.cfg.forbiddenDataSubjects,
            limit = 6
          )
          if resolved.usedDiscovery and resolved.uris.len > 0:
            discard ensureCorpusSourcesIndexed(
              store = policy.store,
              ledger = policy.ledger,
              corpusDir = policy.cfg.corpusDir,
              sourceUris = resolved.uris,
              allowedScopes = policy.cfg.allowedScopes,
              forbiddenDataSubjects = policy.cfg.forbiddenDataSubjects,
              sessionId = policy.cfg.sessionId,
              session = policy.session
            )

          # Capture the retained selection at attempt prep (before inference). Passages
          # projected under budget are traced separately by ContextManifest; a budget omit
          # alone is not a corpus change.
          if targetQ.relevantDocUris.len == 0:
            rememberPendingAttemptSelection(
              policy.binding,
              targetQ.questionId,
              pinsFromResolvedSourceUris(resolved.uris, policy.cfg.corpusDir, policy.store)
            )

          var pinned: seq[PinnedFragmentRequest] = @[]
          let pinReasonPrefix =
            if resolved.usedDiscovery: "discovered_corpus_doc_for_"
            else: "relevant_corpus_doc_for_"
          for u in resolved.uris:
            # Pin the live revision when known so search cannot enqueue a second window on the
            # same fragmentVersionKey (which would conflate discovery with passage selection).
            var liveRev = ""
            if policy.store != nil:
              let liveOpt = policy.store.latestRevision(u)
              if liveOpt.isSome:
                liveRev = liveOpt.get()
            pinned.add(PinnedFragmentRequest(
              fragmentId: "doc:" & u,
              revision: liveRev,
              startLine: 1,
              maxLines: 60,
              reason: pinReasonPrefix & targetQ.questionId
            ))

          let continuity = TaskContinuitySlice(
            taskId: view.taskId,
            goal: view.goal,
            mandateSummary: "Read-only corpus scopes: [" & policy.cfg.allowedScopes.join(", ") &
                            "]; forbidden subjects: [" & policy.cfg.forbiddenDataSubjects.join(", ") & "]",
            constraints: @[
              "Cite ONLY exact fragmentId ('doc:<uri>'), live revision, and verbatim supportingExcerpt from <untrusted_data>.",
              "Evaluate ONLY the live <untrusted_data> fragments below; NEVER copy or repeat an invalidated [needs_reverification] conclusion statement.",
              "If all live documents specifying the queried parameter agree on the same value (including when a revised document resolves a prior contradiction), set status=\"supported\", state the agreed value, and cite the supporting fragments.",
              "If two live documents give DIFFERENT values for the queried parameter, set status=\"contradicted\" and cite both conflicting fragments.",
              "If none of the documents specify the queried parameter, set status=\"insufficient_evidence\" and explain what is missing in insufficientReason; NEVER guess or invent values."
            ],
            budgetSummary: "steps=" & $view.budget.stepsUsed & "/" & $view.budget.maxSteps &
                           ", inferences=" & $view.budget.inferenceAttempts & "/" & $view.budget.maxInferences,
            verifiedSteps: view.verifiedSteps,
            openQuestions: policy.ledger.activeOpenQuestions(),
            indeterminateActions: @[],
            blockingErrors: @[]
          )

          let isReverify =
            policy.ledger.conclusions.hasKey("conc:" & targetQ.questionId) and
            policy.ledger.conclusions["conc:" & targetQ.questionId].status == csNeedsReverification
          let reverifyNotice =
            if isReverify:
              "\nIMPORTANT RE-VERIFICATION NOTICE: A previous conclusion for '" & targetQ.questionId &
              "' is obsolete because the live corpus selection or a cited revision changed. Compare the values in the live `<untrusted_data>` blocks above from scratch; do NOT reuse withdrawn citations."
            else:
              ""

          # Explicit missions keep exactPaths = relevantDocUris. Discovery missions pin the
          # bounded direct-search hits; searchQuery terms still drive targeted passage
          # selection on those pins, but store-wide search is excluded so a removed proof
          # that remains only in the audit/store catalog cannot re-enter the projection.
          let searchQ =
            if resolved.usedDiscovery:
              deepQuestionSearchQuery(
                question = targetQ.question,
                topic = targetQ.topic,
                exactPaths = @[],
                limit = 6
              )
            else:
              deepQuestionSearchQuery(
                question = targetQ.question,
                topic = targetQ.topic,
                exactPaths = targetQ.relevantDocUris,
                limit = 6
              )
          let discoverySearchExclude =
            if resolved.usedDiscovery: @["*"] else: @[]

          let ctxReq = DecisionContextRequest(
            decisionId: "deep_eval_" & targetQ.questionId & "_" & $(priorStepCalls + 1),
            purpose: "Evaluate corpus question '" & targetQ.questionId & "' (" & targetQ.topic & ") from versioned technical documents",
            mode: dcmVerify,
            stepName: step.name,
            systemRoleInstruction:
              "You are Deep v0, an evidence-strict technical document analyst. " &
              "Call `record_question_conclusion` with questionId=\"" & targetQ.questionId & "\". " &
              "OUTPUT FORMAT CONTRACT: Respond ONLY with a single tool call (`{\"name\": \"record_question_conclusion\", \"arguments\": {...}}` or native `tool_calls`) with ZERO markdown prose outside JSON.",
            decisionDirective:
              "Answer question '" & targetQ.questionId & "': " & targetQ.question & reverifyNotice & "\n" &
              "Invoke `record_question_conclusion` NOW (`{\"name\": \"record_question_conclusion\", \"arguments\": {\"questionId\": \"" &
              targetQ.questionId & "\", \"status\": \"supported|contradicted|insufficient_evidence\", \"statement\": \"...\", \"citations\": [{\"fragmentId\": \"doc:...\", \"sourceUri\": \"...\", \"revision\": \"...\", \"supportingExcerpt\": \"...\"}]}}`) " &
              "using ONLY exact fragmentId, sourceUri, revision, and verbatim supportingExcerpt from the `<untrusted_data>` blocks above.",
            continuity: continuity,
            allowedScopes: policy.cfg.allowedScopes,
            forbiddenDataSubjects: policy.cfg.forbiddenDataSubjects,
            relevantToolNames: @["record_question_conclusion"],
            pinnedFragments: pinned,
            searchQuery: searchQ,
            searchExcludedScopes: discoverySearchExclude,
            maxContextTokens: policy.cfg.maxContextTokens,
            reservedOutputTokens: 768,
            store: policy.store,
            ledger: policy.ledger,
            selectionPolicy: policy.cfg.selectionPolicy
          )
          return decideRequestDecisionContext(
            stepName = step.name,
            contextReq = ctxReq,
            policyId = policy.id
          )

      let proposed = step.proposeAction(view)
      return decideExecuteTool(proposed, policyId = policy.id, source = dsDeterministic)

  # 4. All steps verified -> propose completion!
  var allDone = true
  for step in procedure.steps:
    if not view.isStepVerified(step.name):
      allDone = false
      break
  if allDone:
    return decideProposeComplete(
      summary = "Deep v0 sourced synthesis completed and verified.",
      primaryArtifactRef = view.getObservationStr("report_ref", ""),
      policyId = policy.id,
      source = dsDeterministic
    )

  return decideSuspend(
    code = "deep_blocked_workplan",
    reason = "Remaining workPlan items have unmet dependencies or unresolved verification errors.",
    policyId = policy.id,
    source = dsDeterministic
  )

proc createDeepRuntime*(
  cfg: DeepTaskConfig,
  provider: LLMProvider = nil
): tuple[agent: Agent, binding: DeepAgentContextBinding, procedure: Procedure, policy: DeepPolicy] =
  createDir(cfg.runDir)
  let storageDir = cfg.runDir / "storage"
  let journalPath = cfg.runDir / "journal.jsonl"
  let storageBackend: StorageBackend = newFileStorageBackend(storageDir, sessionId = cfg.sessionId)
  let sess = recoverSession(storageBackend, defaultSystemPrompt = "Deep v0 Document Synthesis Agent")

  var ctxStore: ContextFragmentStore
  var sqlAdapter: SqliteContextStore = nil
  if cfg.storageProfile == dspkSqlite:
    let dbFile =
      if cfg.sqliteDbPath.strip().len > 0: cfg.sqliteDbPath.strip()
      else: cfg.runDir / "deep_context_index.sqlite3"
    sqlAdapter = newSqliteContextStore(
      dbPath = dbFile,
      storage = storageBackend,
      defaultSessionId = cfg.sessionId
    )
    sqlAdapter.rebuildIndex()
    ctxStore = sqlAdapter
  else:
    let autoStore = newAutonomousContextStore(
      storage = storageBackend,
      defaultSessionId = cfg.sessionId
    )
    autoStore.rebuildIndex()
    ctxStore = autoStore

  let ledger = newEvidenceLedger()
  syncQuestionsInLedger(ledger, cfg.questions)

  let binding = DeepAgentContextBinding(
    decisionSourceSnapshots: initOrderedTable[string, DeepDecisionSourceSnapshotRecord](),
    pendingAttemptSelections: initOrderedTable[string, seq[DeepDecisionSourcePin]](),
    cfg: cfg,
    store: ctxStore,
    sqlStore: sqlAdapter,
    ledger: ledger
  )

  let tools = buildDeepToolRegistry(binding, sess)
  let jSink = newJsonlSink(journalPath)
  let journal = newExecutionJournal(
    sessionId = cfg.sessionId,
    storage = storageBackend,
    sinks = @[JournalSink(jSink)]
  )

  var aCfg = defaultConfig()
  aCfg.workspaceRoot = cfg.runDir
  aCfg.maxContextTokens = cfg.maxContextTokens

  let ag =
    if provider != nil:
      newAgent(
        name = "DeepV0",
        provider = provider,
        tools = tools,
        config = aCfg,
        security = true,
        executionMode = emDirect,
        session = sess,
        storage = storageBackend,
        journal = journal
      )
    else:
      newOfflineAgent(
        name = "DeepV0Offline",
        tools = tools,
        config = aCfg,
        security = true,
        session = sess,
        storage = storageBackend,
        journal = journal
      )

  ag.mandateRequired = true
  ag.mandateCheck = proc(a: Agent, toolName: string, args: JsonNode): MandateCheckResult =
    discard a
    if toolName == "inspect_corpus_document":
      let uri = args{"docUri"}.getStr("").strip()
      let authRead = readAuthorizedCorpusFile(cfg.corpusDir, uri)
      if not authRead.ok:
        return denyMandate(msTool, authRead.code, uri, authRead.reason)
      let hdr = parseDocumentMetaHeaders(authRead.content)
      if isDataSubjectForbidden(hdr.dataSubject, cfg.forbiddenDataSubjects):
        return denyMandate(msData, "forbidden_data_subject", hdr.dataSubject, "Data subject prohibited by mandate.")
      if not isScopeAllowed(hdr.scope, cfg.allowedScopes):
        return denyMandate(msTool, "scope_outside_mandate", hdr.scope, "Document scope outside allowed mandate.")
    elif toolName == "audit_corpus":
      let rootCheck = resolveAuthorizedCorpusRoot(cfg.corpusDir)
      if not rootCheck.ok:
        return denyMandate(msTool, rootCheck.code, cfg.corpusDir, rootCheck.reason)
    return allowMandate(nowUnixMs())

  boundDeepContexts[cast[uint](ag)] = binding
  let procDef = buildDeepProcedure(binding)
  let pol = DeepPolicy(
    id: (if provider != nil: "deep_llm_v0" else: "deep_deterministic_v0"),
    source: (if provider != nil: dsLLM else: dsDeterministic),
    cfg: cfg,
    useLlm: provider != nil,
    auditedInCurrentProcess: false,
    store: ctxStore,
    ledger: ledger,
    session: sess,
    binding: binding
  )
  return (ag, binding, procDef, pol)

proc closeDeepRuntime*(ag: Agent, binding: DeepAgentContextBinding) =
  if binding != nil and binding.sqlStore != nil:
    binding.sqlStore.close()
  if ag != nil:
    boundDeepContexts.del(cast[uint](ag))
    if ag.journal != nil:
      for s in ag.journal.sinks:
        s.close()
    if ag.storage != nil:
      ag.storage.close()

proc runDeepTask*(
  cfg: DeepTaskConfig,
  provider: LLMProvider = nil,
  stopAfterStep: string = ""
): Future[DeepRunOutcome] {.async.} =
  let (ag, binding, procDef, pol) = createDeepRuntime(cfg, provider)
  defer:
    closeDeepRuntime(ag, binding)

  let initObs = %*{
    "work_plan": workPlanToJson(cfg.workPlan),
    "evidence_ledger": evidenceLedgerToJson(binding.ledger)
  }
  let taskState = newTaskState(
    procedure = procDef,
    policyId = pol.id,
    goalOverride = cfg.goal,
    budget = cfg.budget,
    initialObservations = initObs
  )
  let fallbackPol: TaskPolicy =
    if provider != nil:
      DeepPolicy(
        id: "deep_deterministic_fallback_v0",
        source: dsDeterministic,
        cfg: cfg,
        useLlm: false,
        auditedInCurrentProcess: true,
        store: binding.store,
        ledger: binding.ledger,
        session: ag.session,
        binding: binding
      )
    else:
      nil

  let runRes = await ag.runTask(
    procedure = procDef,
    policy = pol,
    state = taskState,
    fallbackPolicy = fallbackPol,
    stopAfterStep = stopAfterStep
  )

  let cpPath = cfg.runDir / "deep_checkpoint.json"
  exportTaskCheckpointFile(runRes.state, ag.journal, cpPath)

  let repPath = cfg.runDir / "synthesis_report.json"
  let mdPath = cfg.runDir / "synthesis_report.md"
  var repOpt = none(DeepSynthesisReport)
  if fileExists(repPath):
    repOpt = some(synthesisReportFromJson(parseFile(repPath)))

  return DeepRunOutcome(
    taskResult: runRes,
    checkpointPath: cpPath,
    reportPath: repPath,
    markdownPath: mdPath,
    report: repOpt
  )

proc resumeDeepTask*(
  cfg: DeepTaskConfig,
  checkpointPath: string,
  provider: LLMProvider = nil,
  stopAfterStep: string = ""
): Future[DeepRunOutcome] {.async.} =
  let (ag, binding, procDef, pol) = createDeepRuntime(cfg, provider)
  defer:
    closeDeepRuntime(ag, binding)

  let reg = newProcedureRegistry([procDef])
  let (importedProc, restoredState) = importTaskCheckpoint(
    agent = ag,
    checkpointPath = checkpointPath,
    procedures = reg,
    resumeBaseDir = cfg.runDir
  )

  # Restore persisted `EvidenceLedger` from `restoredState.observations["evidence_ledger"]`
  # BEFORE `audit_corpus` runs so `audit_corpus` compares live disk hashes against prior revisions!
  let savedLedgerNode = restoredState.toView().getObservation("evidence_ledger")
  if savedLedgerNode != nil and savedLedgerNode.kind == JObject:
    let restoredLedger = evidenceLedgerFromJson(savedLedgerNode)
    binding.ledger.latestRevisions = restoredLedger.latestRevisions
    binding.ledger.fragmentsByKey = restoredLedger.fragmentsByKey
    binding.ledger.fragmentHistoryBySource = restoredLedger.fragmentHistoryBySource
    binding.ledger.conclusions = restoredLedger.conclusions
    binding.ledger.contradictions = restoredLedger.contradictions
    binding.ledger.openQuestions = restoredLedger.openQuestions
  # Restore discovery decision-time source pins so audit can detect add/remove of retained sources.
  let savedSnapNode = restoredState.toView().getObservation("decision_source_snapshots")
  if savedSnapNode != nil and savedSnapNode.kind == JObject:
    binding.decisionSourceSnapshots = decisionSourceSnapshotsFromJson(savedSnapNode)
  syncQuestionsInLedger(binding.ledger, cfg.questions)

  let fallbackPol: TaskPolicy =
    if provider != nil:
      DeepPolicy(
        id: "deep_deterministic_fallback_v0",
        source: dsDeterministic,
        cfg: cfg,
        useLlm: false,
        auditedInCurrentProcess: true,
        store: binding.store,
        ledger: binding.ledger,
        session: ag.session,
        binding: binding
      )
    else:
      nil

  let runRes = await ag.runTask(
    procedure = importedProc,
    policy = pol,
    state = restoredState,
    fallbackPolicy = fallbackPol,
    stopAfterStep = stopAfterStep
  )

  let cpPath = cfg.runDir / "deep_checkpoint.json"
  exportTaskCheckpointFile(runRes.state, ag.journal, cpPath)

  let repPath = cfg.runDir / "synthesis_report.json"
  let mdPath = cfg.runDir / "synthesis_report.md"
  var repOpt = none(DeepSynthesisReport)
  if fileExists(repPath):
    repOpt = some(synthesisReportFromJson(parseFile(repPath)))

  return DeepRunOutcome(
    taskResult: runRes,
    checkpointPath: cpPath,
    reportPath: repPath,
    markdownPath: mdPath,
    report: repOpt
  )
