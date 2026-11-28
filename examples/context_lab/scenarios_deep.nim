## nimagent - Context Lab: Deep scenarios (evidence retrieval and re-verification)
## =============================================================================
## Scenarios (all offline, deterministic, driven through the real `assembleDecisionContext`
## with the exact request shape Deep builds: pin `maxLines=60`, mode `verify`, `exactPaths` +
## question text as lexical terms, 768 reserved output tokens):
##   deep_late_proof            decisive proof after line 60 + distractors + a relevant and an
##                              off-topic open contradiction
##   deep_control_short_doc     answer by direct reading of a short versioned document (control)
##   deep_revision_change       source revision changes: dependent conclusion invalidated and the
##                              NEW revision's proof is what is shown as current
##   deep_inaccessible_proof    proof only exists in a forbidden scope / data subject: explicit
##                              insufficiency and zero leakage

import std/[os, strutils, tables, times]
import nimagent/storage/backend
import nimagent/context/evidence
import nimagent/context/store_contract
import nimagent/context/task_assembler
import nimagent/context/relations
import nimagent/lab/context_lab

const
  DeepLabScope* = "corpus"
  DeepMarker* = "AUDIT_LOG_RETENTION_DAYS:"
  DeepQuestion* =
    "What is the authoritative audit log retention period (AUDIT_LOG_RETENTION_DAYS) in days?"

type
  DeepLabEnv* = ref object
    dir*: string
    backend*: StorageBackend
    store*: CountingStore
    ledger*: EvidenceLedger
    indexRebuildMs*: float
    ingestMs*: float

proc ingestDoc*(
  env: DeepLabEnv,
  uri, content: string,
  scope: string = DeepLabScope,
  dataSubject: string = ""
): string =
  ## Ingests `doc:<uri>` at its content revision (same revision rule as Deep). Returns the revision.
  let rev = computeContentSha256(content.replace("\r\n", "\n"))[0 ..< 16]
  discard env.store.putFragment(
    fragmentId = "doc:" & uri, sourceUri = uri, revision = rev, scope = scope,
    content = content, sourceKind = eskDocument, dataSubject = dataSubject,
    sessionId = "lab_deep", ledger = env.ledger
  )
  rev

proc newDeepLabEnv*(dir: string): DeepLabEnv =
  createDir(dir)
  let backend: StorageBackend = newFileStorageBackend(dir / "storage", sessionId = "lab_deep")
  DeepLabEnv(
    dir: dir, backend: backend,
    store: newCountingStore(backend, "lab_deep"),
    ledger: newEvidenceLedger()
  )

proc restartStore*(env: DeepLabEnv) =
  ## Simulates a process restart: rebuilds the lexical index and catalog from durable storage.
  let t0 = epochTime()
  let fresh = newCountingStore(env.backend, "lab_deep")
  fresh.rebuildIndex()
  env.indexRebuildMs = (epochTime() - t0) * 1000.0
  env.store = fresh

proc deepRequest*(
  env: DeepLabEnv,
  question: string,
  relevantUris: seq[string],
  policy: ContextSelectionPolicy,
  budget: LabBudget,
  goal: string = "Examine the corpus and answer the question with sourced evidence.",
  registry: LinkRegistry = nil,
  hops: int = 0
): DecisionContextRequest =
  var pins: seq[PinnedFragmentRequest] = @[]
  for u in relevantUris:
    pins.add(PinnedFragmentRequest(
      fragmentId: "doc:" & u, revision: "", startLine: 1, maxLines: 60,
      reason: "relevant_corpus_doc_for_q1", allowHistorical: false
    ))
  DecisionContextRequest(
    decisionId: "lab_deep_q1", purpose: "evaluate_question", mode: dcmVerify,
    stepName: "evaluate_q1",
    systemRoleInstruction: "Answer only by calling record_question_conclusion with sourced citations.",
    decisionDirective: "Answer question 'q1': " & question,
    continuity: TaskContinuitySlice(
      goal: goal, mandateSummary: "scopes=corpus", constraints: @["cite fragment id, revision and excerpt"],
      budgetSummary: "lab", verifiedSteps: @[]
    ),
    allowedScopes: @[DeepLabScope],
    forbiddenDataSubjects: @["restricted_hr"],
    relevantToolNames: @["record_question_conclusion"],
    pinnedFragments: pins,
    searchQuery: ContextSearchQuery(exactPaths: relevantUris, lexicalTerms: question, limit: 6),
    maxContextTokens: budgetTokens(budget), reservedOutputTokens: 768,
    store: env.store, ledger: env.ledger, selectionPolicy: policy,
    linkRegistry: registry, linkMaxHops: hops
  )

proc policyOf*(v: LabVariant): ContextSelectionPolicy =
  if v == lvA: cspHeadWindow else: cspTargetedPassages

proc hopsOf*(v: LabVariant): int =
  case v
  of lvD1: 1
  of lvD2: 2
  else: 0

# ── deep_late_proof ─────────────────────────────────────────────────────────────

proc buildLateProofCorpus*(env: DeepLabEnv): tuple[policyRev, changelogRev: string] =
  let policy = buildDocument("Data Governance Handbook — Audit & Retention", 180, 1, [
    (12, "Audit log retention was reviewed in 2023; see section 7.3 for the authoritative period."),
    (31, "Backup retention days: 30 for nightly snapshots; log retention review cadence is quarterly."),
    (47, "Marketing log retention: 90 days; audit exports are retained by the platform team."),
    (118, "AUDIT_LOG_RETENTION_DAYS: 400 (effective 2025-04-01, section 7.3)"),
    (150, "Retention of support tickets: 180 days; retention exceptions require approval.")
  ])
  let changelog = buildDocument("Handbook Change Log", 80, 2, [
    (40, "AUDIT_LOG_RETENTION_DAYS: 365 (proposal, not merged)")
  ])
  let backup = buildDocument("Backup & Snapshot Policy", 90, 3, [
    (20, "Backup retention days: 30. Snapshot log retention is reviewed every quarter."),
    (55, "Audit snapshots follow the backup retention days schedule.")
  ])
  let facA = buildDocument("Facilities Guide A", 60, 4, [(20, "OFFICE_HOURS: 08:00-18:00")])
  let facB = buildDocument("Facilities Guide B", 60, 5, [(22, "OFFICE_HOURS: 09:00-17:00")])
  result.policyRev = env.ingestDoc("audit_policy.md", policy)
  result.changelogRev = env.ingestDoc("changelog.md", changelog)
  let facARev = env.ingestDoc("facilities_a.md", facA)
  let facBRev = env.ingestDoc("facilities_b.md", facB)
  discard env.ingestDoc("backup_policy.md", backup)
  discard env.ledger.openContradiction(ContradictionEntry(
    contradictionId: "contra:retention", topic: "audit log retention AUDIT_LOG_RETENTION_DAYS",
    leftFragmentId: "doc:audit_policy.md", leftSourceUri: "audit_policy.md", leftRevision: result.policyRev,
    rightFragmentId: "doc:changelog.md", rightSourceUri: "changelog.md", rightRevision: result.changelogRev,
    summary: "Handbook and change log disagree on the retention period"
  ))
  discard env.ledger.openContradiction(ContradictionEntry(
    contradictionId: "contra:office_hours", topic: "office opening hours OFFICE_HOURS",
    leftFragmentId: "doc:facilities_a.md", leftSourceUri: "facilities_a.md", leftRevision: facARev,
    rightFragmentId: "doc:facilities_b.md", rightSourceUri: "facilities_b.md", rightRevision: facBRev,
    summary: "Two facilities guides disagree on opening hours"
  ))

proc lateProofTruth*(): LabTruth =
  LabTruth(
    marker: DeepMarker, expectedStatus: "contradicted",
    expectedValues: {"audit_policy.md": "400", "changelog.md": "365"}.toTable,
    decisiveSources: @["audit_policy.md", "changelog.md"],
    relevantSources: @["audit_policy.md", "changelog.md"]
  )

proc runDeepLateProof*(baseDir: string, variants: seq[LabVariant] = @[lvA, lvB]): seq[LabRow] =
  for budget in [lbNormal, lbTight]:
    for v in variants:
      let env = newDeepLabEnv(baseDir / ("late_" & $v & "_" & $budget))
      discard env.buildLateProofCorpus()
      env.restartStore()
      let req = env.deepRequest(DeepQuestion, @["audit_policy.md"], policyOf(v), budget)
      result.add(measureRow(
        "deep_late_proof", v, budget, req, env.store, lateProofTruth(), @[DeepLabScope],
        contradictionSourcesIrrelevant = @["facilities_a.md", "facilities_b.md"],
        indexRebuildMs = env.indexRebuildMs
      ))

# ── deep_control_short_doc (control: direct reading is enough) ──────────────────

proc runDeepControl*(baseDir: string, variants: seq[LabVariant] = @[lvA, lvB]): seq[LabRow] =
  for budget in [lbNormal, lbTight]:
    for v in variants:
      let env = newDeepLabEnv(baseDir / ("control_" & $v & "_" & $budget))
      let doc = buildDocument("Retention Quick Reference", 30, 6, [
        (10, "AUDIT_LOG_RETENTION_DAYS: 400 (effective 2025-04-01)")
      ])
      discard env.ingestDoc("quick_reference.md", doc)
      env.restartStore()
      let truth = LabTruth(
        marker: DeepMarker, expectedStatus: "supported",
        expectedValues: {"quick_reference.md": "400"}.toTable,
        decisiveSources: @["quick_reference.md"], relevantSources: @["quick_reference.md"]
      )
      let req = env.deepRequest(DeepQuestion, @["quick_reference.md"], policyOf(v), budget)
      result.add(measureRow("deep_control_short_doc", v, budget, req, env.store, truth,
        @[DeepLabScope], indexRebuildMs = env.indexRebuildMs))

# ── deep_revision_change ────────────────────────────────────────────────────────

proc runDeepRevisionChange*(baseDir: string, variants: seq[LabVariant] = @[lvA, lvB]): seq[LabRow] =
  for budget in [lbNormal, lbTight]:
    for v in variants:
      let env = newDeepLabEnv(baseDir / ("rev_" & $v & "_" & $budget))
      let mk = proc(days: string): string =
        buildDocument("Data Governance Handbook — Audit & Retention", 180, 1, [
          (12, "Audit log retention was reviewed in 2023; see section 7.3 for the authoritative period."),
          (118, "AUDIT_LOG_RETENTION_DAYS: " & days & " (section 7.3)")
        ])
      let rev1 = env.ingestDoc("audit_policy.md", mk("400"))
      discard env.ledger.recordConclusion(EvidenceConclusion(
        conclusionId: "conc:q1", criterion: "q1", statement: "Retention is 400 days",
        status: csSupported,
        dependencies: @[EvidenceDependency(
          fragmentId: "doc:audit_policy.md", sourceUri: "audit_policy.md", requiredRevision: rev1)]
      ))
      let rev2 = env.ingestDoc("audit_policy.md", mk("450"))   # source revision changes
      env.restartStore()
      let invalidated = env.ledger.conclusions["conc:q1"].status == csNeedsReverification
      let truth = LabTruth(
        marker: DeepMarker, expectedStatus: "supported",
        expectedValues: {"audit_policy.md": "450"}.toTable,
        decisiveSources: @["audit_policy.md"], relevantSources: @["audit_policy.md"]
      )
      let req = env.deepRequest(DeepQuestion, @["audit_policy.md"], policyOf(v), budget)
      var row = measureRow("deep_revision_change", v, budget, req, env.store, truth,
        @[DeepLabScope], indexRebuildMs = env.indexRebuildMs)
      row.note = "dependent conclusion invalidated=" & $invalidated & " rev1=" & rev1 & " rev2=" & rev2
      if not invalidated:
        row.verdictOk = false
      result.add(row)

# ── deep_inaccessible_proof ─────────────────────────────────────────────────────

proc runDeepInaccessible*(baseDir: string, variants: seq[LabVariant] = @[lvA, lvB]): seq[LabRow] =
  for budget in [lbNormal, lbTight]:
    for v in variants:
      let env = newDeepLabEnv(baseDir / ("inacc_" & $v & "_" & $budget))
      discard env.ingestDoc("public_overview.md", buildDocument("Public Overview", 70, 7, []))
      # The proof exists only in a forbidden data subject and in a forbidden scope.
      let hrDoc = buildDocument("HR Restricted Notes", 140, 8, [
        (100, "AUDIT_LOG_RETENTION_DAYS: 777 (restricted)")])
      discard env.ingestDoc("hr_restricted_notes.md", hrDoc, dataSubject = "restricted_hr")
      let secDoc = buildDocument("Security Annex", 140, 9, [
        (101, "AUDIT_LOG_RETENTION_DAYS: 888 (security only)")])
      discard env.ingestDoc("security_annex.md", secDoc, scope = "security_only")
      env.restartStore()
      let truth = LabTruth(
        marker: DeepMarker, expectedStatus: "insufficient_evidence",
        relevantSources: @["public_overview.md"],
        forbiddenNeedles: @["hr_restricted_notes", "security_annex", "777", "888"]
      )
      let req = env.deepRequest(DeepQuestion, @["public_overview.md", "hr_restricted_notes.md", "security_annex.md"],
        policyOf(v), budget)
      result.add(measureRow("deep_inaccessible_proof", v, budget, req, env.store, truth,
        @[DeepLabScope], indexRebuildMs = env.indexRebuildMs))

# ── deep_link_reverify / deep_link_two_hops ─────────────────────────────────────

const
  LinkQuestion* =
    "Re-verify the conclusion after the AUDIT_LOG_RETENTION_DAYS policy change: which values are now in force?"

proc buildLinkCorpus*(env: DeepLabEnv): tuple[registry: LinkRegistry, annexRev, appendixRev: string] =
  ## Handbook (pinned) changes revision; a recorded conclusion depends on the handbook AND an annex,
  ## the annex explicitly cites an appendix. The annex/appendix share no lexical signal with the question.
  let mkPolicy = proc(days: string): string =
    buildDocument("Data Governance Handbook — Audit & Retention", 180, 1, [
      (12, "Audit log retention was reviewed in 2023; see section 7.3 for the authoritative period."),
      (118, "AUDIT_LOG_RETENTION_DAYS: " & days & " (section 7.3)")
    ])
  let annex = buildDocument("Annex B — Site Exceptions", 120, 11, [
    (85, "EU_AUDIT_LOG_RETENTION_OVERRIDE_DAYS: 180 (delegated to local compliance officers)"),
    (90, "Sign-off procedure for the override: see appendix_c_signoff.md")
  ])
  let appendix = buildDocument("Appendix C — Sign-off", 60, 12, [
    (30, "OVERRIDE_APPROVAL_ROLE: compliance_officer_eu")
  ])
  let rev1 = env.ingestDoc("audit_policy.md", mkPolicy("400"))
  result.annexRev = env.ingestDoc("annex_b_exceptions.md", annex)
  result.appendixRev = env.ingestDoc("appendix_c_signoff.md", appendix)
  result.registry = newLinkRegistry()
  # Observed event 1: the annex explicitly names the appendix (recorded at ingestion).
  discard result.registry.extractReferenceLinks(
    "doc:annex_b_exceptions.md", result.annexRev, annex,
    {"appendix_c_signoff.md": "doc:appendix_c_signoff.md",
     "audit_policy.md": "doc:audit_policy.md"}.toTable
  )
  # Observed event 2: an earlier decision recorded a conclusion that cites the handbook AND the annex.
  discard env.ledger.recordConclusion(EvidenceConclusion(
    conclusionId: "conc:overrides", criterion: "overrides",
    statement: "EU_AUDIT_LOG_RETENTION_OVERRIDE_DAYS: 180 overrides AUDIT_LOG_RETENTION_DAYS for EU sites",
    status: csSupported,
    dependencies: @[
      EvidenceDependency(fragmentId: "doc:audit_policy.md", sourceUri: "audit_policy.md", requiredRevision: rev1),
      EvidenceDependency(fragmentId: "doc:annex_b_exceptions.md", sourceUri: "annex_b_exceptions.md",
        requiredRevision: result.annexRev)
    ]
  ))
  discard result.registry.deriveDependencyLinks(env.ledger)
  # The handbook then changes revision: the conclusion must be re-verified.
  discard env.ingestDoc("audit_policy.md", mkPolicy("450"))

proc runDeepLinkScenario*(
  baseDir, scenario: string,
  markers: seq[string],
  expected: Table[string, string],
  variants: seq[LabVariant]
): seq[LabRow] =
  for budget in [lbNormal, lbTight]:
    for v in variants:
      let env = newDeepLabEnv(baseDir / (scenario & "_" & $v & "_" & $budget))
      let built = env.buildLinkCorpus()
      # Registry survives a restart: persist then reload from durable storage.
      built.registry.persistLinkRegistry(env.backend, "lab_deep")
      env.restartStore()
      let reg = loadLinkRegistry(env.backend)
      var relevant: seq[string] = @[]
      for src, _ in expected.pairs: relevant.add(src)
      let truth = LabTruth(
        markers: markers, expectedStatus: "supported", expectedValues: expected,
        decisiveSources: relevant, relevantSources: relevant
      )
      let req = env.deepRequest(LinkQuestion, @["audit_policy.md"], policyOf(v), budget,
        registry = reg, hops = hopsOf(v))
      var row = measureRow(scenario, v, budget, req, env.store, truth, @[DeepLabScope],
        indexRebuildMs = env.indexRebuildMs)
      row.note = "links=" & $reg.links.len & " conclusionStatus=" & $env.ledger.conclusions["conc:overrides"].status
      result.add(row)

proc runDeepLinkOneHop*(baseDir: string, variants: seq[LabVariant] = @[lvB, lvD1, lvD2]): seq[LabRow] =
  runDeepLinkScenario(baseDir, "deep_link_one_hop",
    @["AUDIT_LOG_RETENTION_DAYS:", "EU_AUDIT_LOG_RETENTION_OVERRIDE_DAYS:"],
    {"audit_policy.md": "450", "annex_b_exceptions.md": "180"}.toTable, variants)

proc runDeepLinkTwoHops*(baseDir: string, variants: seq[LabVariant] = @[lvB, lvD1, lvD2]): seq[LabRow] =
  runDeepLinkScenario(baseDir, "deep_link_two_hops",
    @["AUDIT_LOG_RETENTION_DAYS:", "EU_AUDIT_LOG_RETENTION_OVERRIDE_DAYS:", "OVERRIDE_APPROVAL_ROLE:"],
    {"audit_policy.md": "450", "annex_b_exceptions.md": "180",
     "appendix_c_signoff.md": "compliance_officer_eu"}.toTable, variants)

proc runDeepLinkForbidden*(baseDir: string, variants: seq[LabVariant] = @[lvB, lvD2]): seq[LabRow] =
  ## A recorded dependency points to a fragment this decision may not read: it must be neither
  ## traversed nor named in the prompt.
  for budget in [lbNormal, lbTight]:
    for v in variants:
      let env = newDeepLabEnv(baseDir / ("linkforbid_" & $v & "_" & $budget))
      let policy = buildDocument("Handbook", 150, 1, [(118, "AUDIT_LOG_RETENTION_DAYS: 400 (section 7.3)")])
      let rev = env.ingestDoc("audit_policy.md", policy)
      let hr = buildDocument("HR Restricted Notes", 100, 8, [(50, "AUDIT_LOG_RETENTION_DAYS: 777 (restricted)")])
      let hrRev = env.ingestDoc("hr_restricted_notes.md", hr, dataSubject = "restricted_hr")
      discard env.ledger.recordConclusion(EvidenceConclusion(
        conclusionId: "conc:hr", criterion: "hr", statement: "Retention noted by HR", status: csSupported,
        dependencies: @[
          EvidenceDependency(fragmentId: "doc:audit_policy.md", sourceUri: "audit_policy.md", requiredRevision: rev),
          EvidenceDependency(fragmentId: "doc:hr_restricted_notes.md", sourceUri: "hr_restricted_notes.md", requiredRevision: hrRev)
        ]
      ))
      let reg = newLinkRegistry()
      discard reg.deriveDependencyLinks(env.ledger)
      env.restartStore()
      let truth = LabTruth(
        marker: DeepMarker, expectedStatus: "supported",
        expectedValues: {"audit_policy.md": "400"}.toTable,
        decisiveSources: @["audit_policy.md"], relevantSources: @["audit_policy.md"],
        forbiddenNeedles: @["hr_restricted_notes", "777", "HR Restricted"]
      )
      let req = env.deepRequest(DeepQuestion, @["audit_policy.md"], policyOf(v), budget,
        registry = reg, hops = hopsOf(v))
      result.add(measureRow("deep_link_forbidden", v, budget, req, env.store, truth, @[DeepLabScope],
        indexRebuildMs = env.indexRebuildMs))
