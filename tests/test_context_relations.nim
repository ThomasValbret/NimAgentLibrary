## tests/test_context_relations.nim - Lot 3: Bounded Relation Traversal (offline)
## ==============================================================================
## Verifies under Nim 2.4.0 without any external network or paid API:
##   1. Unit contracts: idempotence, bounded <= 2 hops, maxItems, JSON and storage persistence;
##   2. Rejection of a forbidden target (`A -> B_forbidden`) AND halting traversal at a forbidden
##      intermediate node (`A -> B_forbidden -> C_allowed`), both when `C_allowed` is only reachable
##      via `B_forbidden` and when `C_allowed` is already a lexical candidate: the transmitted
##      context (prompt + included manifest) is identical to the one obtained without the
##      inaccessible path, with zero metadata leak of `B_forbidden`;
##   3. Freshness / valid revision enforcement at every hop (stale `fromRevision` on intermediate
##      node `B` after `B` advances from `v1` to `v2`, and stale `toRevision` target);
##   4. Positive 1-hop and 2-hop cases, tight budget (`3072` tokens), and cost ratio vs variant B
##      with identical sources and permissions.

import std/[os, strutils, tables, unittest]
import nimagent
import nimagent/messages
import nimagent/storage/backend
import nimagent/context/[evidence, store_contract, task_assembler, passages, relations]

const
  RelScope = "corpus"
  LinkQuestion =
    "Re-verify conclusion AUDIT_LOG_RETENTION_DAYS retention policy values"
  FillerWords = [
    "operations", "platform", "team", "review", "quarterly", "procedure", "owner", "handoff",
    "capacity", "planning", "ticket", "queue", "escalation", "baseline", "workflow", "template",
    "checklist", "vendor", "contract", "invoice", "network", "storage", "compute", "release",
    "rotation", "schedule", "training", "onboarding", "directive", "memo", "approval", "budget"
  ]

proc fillerLine(seed, idx: int): string =
  var x = uint32(seed * 7919 + idx * 104729 + 13)
  proc nextWord(x: var uint32): string =
    x = x * 1664525'u32 + 1013904223'u32
    FillerWords[int((x shr 8) mod uint32(FillerWords.len))]
  let a = nextWord(x)
  let b = nextWord(x)
  let c = nextWord(x)
  let d = nextWord(x)
  "The " & a & " " & b & " covers the " & c & " " & d & " for item " & $idx & "."

proc buildDocument(
  title: string,
  totalLines: int,
  seed: int,
  planted: openArray[tuple[line: int, text: string]]
): string =
  var lines = newSeq[string](totalLines)
  for i in 0 ..< totalLines:
    lines[i] = fillerLine(seed, i + 1)
  lines[0] = "# " & title
  if totalLines > 1:
    lines[1] = "Document-Scope: corpus"
  for p in planted:
    if p.line >= 1 and p.line <= totalLines:
      lines[p.line - 1] = p.text
  lines.join("\n") & "\n"

proc promptText(msgs: seq[Message]): string =
  for i in countdown(msgs.high, 0):
    if msgs[i].role == Role.User:
      return msgs[i].content
  ""

proc dataBlocksText(prompt: string): string =
  var parts: seq[string] = @[]
  var pos = 0
  while true:
    let o = prompt.find("<untrusted_data ", pos)
    if o < 0: break
    let cl = prompt.find("</untrusted_data>", o)
    if cl < 0: break
    parts.add(prompt[o ..< cl + "</untrusted_data>".len])
    pos = cl + "</untrusted_data>".len
  parts.join("\n")

proc ingestDoc(
  store: AutonomousContextStore,
  ledger: EvidenceLedger,
  uri, content: string,
  scope: string = RelScope,
  dataSubject: string = ""
): string =
  let rev = computeContentSha256(content.replace("\r\n", "\n"))[0 ..< 16]
  discard store.putFragment(
    fragmentId = "doc:" & uri,
    sourceUri = uri,
    revision = rev,
    scope = scope,
    content = content,
    sourceKind = eskDocument,
    dataSubject = dataSubject,
    ledger = ledger
  )
  rev

proc makeDeepVerifyRequest(
  store: ContextFragmentStore,
  ledger: EvidenceLedger,
  question: string,
  pinnedUris: seq[string],
  maxTokens: int = 8192,
  registry: LinkRegistry = nil,
  hops: int = 0
): DecisionContextRequest =
  var pins: seq[PinnedFragmentRequest] = @[]
  for u in pinnedUris:
    pins.add(PinnedFragmentRequest(
      fragmentId: "doc:" & u,
      revision: "",
      startLine: 1,
      maxLines: 60,
      reason: "relevant_corpus_doc_for_q1",
      allowHistorical: false
    ))
  DecisionContextRequest(
    decisionId: "lot3_rel_q1",
    purpose: "evaluate_question",
    mode: dcmVerify,
    stepName: "evaluate_q1",
    systemRoleInstruction: "Answer only by calling record_question_conclusion with sourced citations.",
    decisionDirective: "Answer question 'q1': " & question,
    continuity: TaskContinuitySlice(
      goal: "Examine the corpus and answer the question with sourced evidence.",
      mandateSummary: "scopes=corpus",
      constraints: @["cite fragment id, revision and excerpt"],
      budgetSummary: "lot3",
      verifiedSteps: @[]
    ),
    allowedScopes: @[RelScope],
    forbiddenDataSubjects: @["restricted_hr"],
    relevantToolNames: @["record_question_conclusion"],
    pinnedFragments: pins,
    searchQuery: ContextSearchQuery(exactPaths: pinnedUris, lexicalTerms: question, limit: 6),
    maxContextTokens: maxTokens,
    reservedOutputTokens: 768,
    store: store,
    ledger: ledger,
    selectionPolicy: cspTargetedPassages,
    linkRegistry: registry,
    linkMaxHops: hops
  )

suite "Lot 3 - Bounded Relation Traversal: Scope/Subject/Revision Enforcement and Cost Ratio":
  test "1. Unit contracts: idempotent links, bounded <= 2 hops, maxItems, JSON and storage round-trip":
    let dir = getTempDir() / ("lot3_unit_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)

    let reg = newLinkRegistry()
    check reg.addLink(ContextLink(fromFragmentId: "a", toFragmentId: "b", kind: clkCitesReference, origin: "e1"))
    check not reg.addLink(ContextLink(fromFragmentId: "a", toFragmentId: "b", kind: clkCitesReference, origin: "e1"))
    discard reg.addLink(ContextLink(fromFragmentId: "b", toFragmentId: "c", kind: clkCitesReference, origin: "e2"))
    discard reg.addLink(ContextLink(fromFragmentId: "c", toFragmentId: "d", kind: clkCitesReference, origin: "e3"))

    let seeds = @[(fragmentId: "a", revision: "")]
    check reg.expandLinks(seeds, 0).len == 0
    check reg.expandLinks(seeds, 1).len == 1
    check reg.expandLinks(seeds, 2).len == 2
    check reg.expandLinks(seeds, 9).len == 2 # clamped to MaxLinkHops (2)
    check reg.expandLinks(seeds, 2, maxItems = 1).len == 1

    let back = linkRegistryFromJson(linkRegistryToJson(reg))
    check back.links.len == 3

    let backend: StorageBackend = newFileStorageBackend(dir / "storage", sessionId = "lot3_unit")
    defer: backend.close()
    reg.persistLinkRegistry(backend, "lot3_unit")
    let loaded = loadLinkRegistry(backend)
    check loaded.links.len == 3

  test "2. Forbidden target AND forbidden intermediate node (A -> B_forbidden -> C_allowed): traversal halts, context is identical to no-path, zero metadata leak":
    let dir = getTempDir() / ("lot3_forbidden_hop_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)

    let backend: StorageBackend = newFileStorageBackend(dir / "storage", sessionId = "lot3_forbid")
    defer: backend.close()
    let store = newAutonomousContextStore(storage = backend, defaultSessionId = "lot3_forbid")
    let ledger = newEvidenceLedger()

    # Fragment A (allowed, pinned)
    let docA = buildDocument("Handbook A", 140, 1, [
      (118, "AUDIT_LOG_RETENTION_DAYS: 400 (section 7.3)")
    ])
    let revA = ingestDoc(store, ledger, "audit_policy.md", docA)

    # Fragment B1 (forbidden by dataSubject = "restricted_hr")
    let docB1 = buildDocument("HR Secret Bridge", 80, 2, [
      (40, "CONFIDENTIAL_HR_BRIDGE: see allowed_annex_c.md for public signoff")
    ])
    let revB1 = ingestDoc(store, ledger, "hr_secret_bridge.md", docB1, dataSubject = "restricted_hr")

    # Fragment B2 (forbidden by scope = "vault_secret")
    let docB2 = buildDocument("Vault Secret Bridge", 80, 3, [
      (40, "VAULT_SECRET_BRIDGE: see allowed_annex_c.md for public signoff")
    ])
    let revB2 = ingestDoc(store, ledger, "vault_secret_bridge.md", docB2, scope = "vault_secret")

    # Fragment C1 (allowed, NOT matching lexical search terms of question)
    let docC1 = buildDocument("Allowed Annex C1", 60, 4, [
      (30, "PUBLIC_SIGNOFF_C1: compliance_board_alpha")
    ])
    discard ingestDoc(store, ledger, "allowed_annex_c1.md", docC1)

    # Fragment C2 (allowed, AND matches lexical search terms of question at line 50, while line 10 has a different section)
    let docC2 = buildDocument("Allowed Annex C2", 90, 5, [
      (10, "CONFIDENTIAL_ANCHOR_TARGET: internal note"),
      (55, "AUDIT_LOG_RETENTION_DAYS regional note: 400 days confirmed")
    ])
    discard ingestDoc(store, ledger, "allowed_annex_c2.md", docC2)

    # Baseline request WITHOUT any forbidden path (empty LinkRegistry)
    let emptyReg = newLinkRegistry()
    let reqBaseline = makeDeepVerifyRequest(
      store, ledger, LinkQuestion, @["audit_policy.md"], maxTokens = 8192,
      registry = emptyReg, hops = 2
    )
    let baseOut = assembleDecisionContext(reqBaseline, nil, nil)
    check baseOut.ok
    let basePrompt = promptText(baseOut.messages)

    # Registry with forbidden paths:
    #   A -> B1_forbidden_subject -> C1_allowed (unindexed)
    #   A -> B1_forbidden_subject -> C2_allowed (already a lexical hit in workItems!)
    #   A -> B2_forbidden_scope   -> C1_allowed
    #   A -> B2_forbidden_scope   -> C2_allowed
    let forbidReg = newLinkRegistry()
    discard forbidReg.addLink(ContextLink(
      fromFragmentId: "doc:audit_policy.md", fromRevision: revA,
      toFragmentId: "doc:hr_secret_bridge.md", toSourceUri: "hr_secret_bridge.md", toRevision: revB1,
      kind: clkCoDependency, origin: "conclusion:hr_bridge", anchor: "CONFIDENTIAL_HR_BRIDGE"
    ))
    discard forbidReg.addLink(ContextLink(
      fromFragmentId: "doc:hr_secret_bridge.md", fromRevision: revB1,
      toFragmentId: "doc:allowed_annex_c1.md", toSourceUri: "allowed_annex_c1.md", toRevision: "",
      kind: clkCitesReference, origin: "reference_in_text:doc:hr_secret_bridge.md@" & revB1 & ":L40",
      anchor: "PUBLIC_SIGNOFF_C1"
    ))
    discard forbidReg.addLink(ContextLink(
      fromFragmentId: "doc:hr_secret_bridge.md", fromRevision: revB1,
      toFragmentId: "doc:allowed_annex_c2.md", toSourceUri: "allowed_annex_c2.md", toRevision: "",
      kind: clkCitesReference, origin: "reference_in_text:doc:hr_secret_bridge.md@" & revB1 & ":L41",
      anchor: "CONFIDENTIAL_ANCHOR_TARGET"
    ))
    discard forbidReg.addLink(ContextLink(
      fromFragmentId: "doc:audit_policy.md", fromRevision: revA,
      toFragmentId: "doc:vault_secret_bridge.md", toSourceUri: "vault_secret_bridge.md", toRevision: revB2,
      kind: clkCoDependency, origin: "conclusion:vault_bridge", anchor: "VAULT_SECRET_BRIDGE"
    ))
    discard forbidReg.addLink(ContextLink(
      fromFragmentId: "doc:vault_secret_bridge.md", fromRevision: revB2,
      toFragmentId: "doc:allowed_annex_c1.md", toSourceUri: "allowed_annex_c1.md", toRevision: "",
      kind: clkCitesReference, origin: "reference_in_text:doc:vault_secret_bridge.md@" & revB2 & ":L40",
      anchor: "PUBLIC_SIGNOFF_C1"
    ))
    discard forbidReg.addLink(ContextLink(
      fromFragmentId: "doc:vault_secret_bridge.md", fromRevision: revB2,
      toFragmentId: "doc:allowed_annex_c2.md", toSourceUri: "allowed_annex_c2.md", toRevision: "",
      kind: clkCitesReference, origin: "reference_in_text:doc:vault_secret_bridge.md@" & revB2 & ":L41",
      anchor: "CONFIDENTIAL_ANCHOR_TARGET"
    ))

    let reqWithForbiddenPaths = makeDeepVerifyRequest(
      store, ledger, LinkQuestion, @["audit_policy.md"], maxTokens = 8192,
      registry = forbidReg, hops = 2
    )
    let forbidOut = assembleDecisionContext(reqWithForbiddenPaths, nil, nil)
    check forbidOut.ok
    let forbidPrompt = promptText(forbidOut.messages)

    # Zero leak of forbidden intermediates B1/B2 or unreached C1
    check "hr_secret_bridge" notin forbidPrompt
    check "vault_secret_bridge" notin forbidPrompt
    check "CONFIDENTIAL_HR_BRIDGE" notin forbidPrompt
    check "VAULT_SECRET_BRIDGE" notin forbidPrompt
    check "allowed_annex_c1.md" notin forbidPrompt
    check "PUBLIC_SIGNOFF_C1" notin forbidPrompt

    # Transmitted context (prompt text AND includedFragments in manifest, including selectionReason,
    # startLine, endLine, estimatedTokens) MUST be 100% identical to the baseline without the forbidden paths!
    check forbidPrompt == basePrompt
    check forbidOut.manifest.includedFragments.len == baseOut.manifest.includedFragments.len
    for i in 0 ..< min(forbidOut.manifest.includedFragments.len, baseOut.manifest.includedFragments.len):
      check forbidOut.manifest.includedFragments[i].fragmentId == baseOut.manifest.includedFragments[i].fragmentId
      check forbidOut.manifest.includedFragments[i].revision == baseOut.manifest.includedFragments[i].revision
      check forbidOut.manifest.includedFragments[i].startLine == baseOut.manifest.includedFragments[i].startLine
      check forbidOut.manifest.includedFragments[i].endLine == baseOut.manifest.includedFragments[i].endLine
      check forbidOut.manifest.includedFragments[i].selectionReason == baseOut.manifest.includedFragments[i].selectionReason

  test "3. Freshness / valid revision check at every hop: stale intermediate or stale target link is not traversed":
    let dir = getTempDir() / ("lot3_freshness_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)

    let backend: StorageBackend = newFileStorageBackend(dir / "storage", sessionId = "lot3_fresh")
    defer: backend.close()
    let store = newAutonomousContextStore(storage = backend, defaultSessionId = "lot3_fresh")
    let ledger = newEvidenceLedger()

    let docA = buildDocument("Handbook A", 140, 1, [
      (118, "AUDIT_LOG_RETENTION_DAYS: 450 (section 7.3)")
    ])
    let revA = ingestDoc(store, ledger, "audit_policy.md", docA)

    # Intermediate B at v1 cites obsolete_appendix_d.md
    let docBv1 = buildDocument("Annex B v1", 80, 2, [
      (40, "EU_OVERRIDE_DAYS: 180; see obsolete_appendix_d.md")
    ])
    let revBv1 = ingestDoc(store, ledger, "annex_b.md", docBv1)

    let docD = buildDocument("Obsolete Appendix D", 60, 3, [
      (25, "OBSOLETE_APPENDIX_D_MARKER: legacy_role")
    ])
    let revD = ingestDoc(store, ledger, "obsolete_appendix_d.md", docD)

    let reg = newLinkRegistry()
    # A -> B (co-dependency or reference with empty toRevision -> resolved at runtime to B's latest revision)
    discard reg.addLink(ContextLink(
      fromFragmentId: "doc:audit_policy.md", fromRevision: revA,
      toFragmentId: "doc:annex_b.md", toSourceUri: "annex_b.md", toRevision: "",
      kind: clkCitesReference, origin: "reference_in_text:doc:audit_policy.md@" & revA & ":L12",
      anchor: "EU_OVERRIDE_DAYS"
    ))
    # B@v1 -> D (reference observed on v1 of B!)
    discard reg.extractReferenceLinks(
      "doc:annex_b.md", revBv1, docBv1,
      {"obsolete_appendix_d.md": "doc:obsolete_appendix_d.md"}.toTable
    )
    # Also a link from A targeting a stale revision `revD` after D advances to `revDv2`:
    let docDv2 = buildDocument("Obsolete Appendix D v2", 60, 4, [
      (25, "UPDATED_APPENDIX_D_MARKER: current_role")
    ])
    let revDv2 = ingestDoc(store, ledger, "obsolete_appendix_d.md", docDv2)
    check revDv2 != revD

    # Now B advances to v2, which NO LONGER cites obsolete_appendix_d.md!
    let docBv2 = buildDocument("Annex B v2", 80, 5, [
      (40, "EU_OVERRIDE_DAYS: 210 (self-contained in v2, no external appendix)")
    ])
    let revBv2 = ingestDoc(store, ledger, "annex_b.md", docBv2)
    check revBv2 != revBv1

    let req = makeDeepVerifyRequest(
      store, ledger, LinkQuestion, @["audit_policy.md"], maxTokens = 8192,
      registry = reg, hops = 2
    )
    let outCtx = assembleDecisionContext(req, nil, nil)
    check outCtx.ok
    let prompt = promptText(outCtx.messages)

    # Hop 1 reaches B at its current valid revision `revBv2` ("EU_OVERRIDE_DAYS: 210"):
    check "EU_OVERRIDE_DAYS: 210" in prompt
    check "EU_OVERRIDE_DAYS: 180" notin prompt
    # Hop 2 MUST NOT follow B@v1 -> D because B's current valid revision is `revBv2` != `revBv1`!
    check "obsolete_appendix_d.md" notin prompt
    check "OBSOLETE_APPENDIX_D_MARKER" notin prompt
    check "UPDATED_APPENDIX_D_MARKER" notin prompt

  test "4. Positive 1-hop and 2-hop cases, tight budget (3072 tokens), and cost ratio vs variant B":
    let dir = getTempDir() / ("lot3_positive_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)

    let backend: StorageBackend = newFileStorageBackend(dir / "storage", sessionId = "lot3_pos")
    defer: backend.close()
    let store = newAutonomousContextStore(storage = backend, defaultSessionId = "lot3_pos")
    let ledger = newEvidenceLedger()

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
    let rev1 = ingestDoc(store, ledger, "audit_policy.md", mkPolicy("400"))
    let annexRev = ingestDoc(store, ledger, "annex_b_exceptions.md", annex)
    discard ingestDoc(store, ledger, "appendix_c_signoff.md", appendix)

    let reg = newLinkRegistry()
    discard reg.extractReferenceLinks(
      "doc:annex_b_exceptions.md", annexRev, annex,
      {"appendix_c_signoff.md": "doc:appendix_c_signoff.md",
       "audit_policy.md": "doc:audit_policy.md"}.toTable
    )
    discard ledger.recordConclusion(EvidenceConclusion(
      conclusionId: "conc:overrides",
      criterion: "overrides",
      statement: "EU_AUDIT_LOG_RETENTION_OVERRIDE_DAYS: 180 overrides AUDIT_LOG_RETENTION_DAYS for EU sites",
      status: csSupported,
      dependencies: @[
        EvidenceDependency(fragmentId: "doc:audit_policy.md", sourceUri: "audit_policy.md", requiredRevision: rev1),
        EvidenceDependency(fragmentId: "doc:annex_b_exceptions.md", sourceUri: "annex_b_exceptions.md", requiredRevision: annexRev)
      ]
    ))
    discard reg.deriveDependencyLinks(ledger)
    # Handbook changes revision from 400 to 450 -> conclusion invalidated
    discard ingestDoc(store, ledger, "audit_policy.md", mkPolicy("450"))
    check ledger.conclusions["conc:overrides"].status == csNeedsReverification

    for (budgetLabel, maxTok) in [("normal", 8192), ("tight", 3072)]:
      let reqB = makeDeepVerifyRequest(store, ledger, LinkQuestion, @["audit_policy.md"], maxTok, registry = nil, hops = 0)
      let reqD1 = makeDeepVerifyRequest(store, ledger, LinkQuestion, @["audit_policy.md"], maxTok, registry = reg, hops = 1)
      let reqD2 = makeDeepVerifyRequest(store, ledger, LinkQuestion, @["audit_policy.md"], maxTok, registry = reg, hops = 2)

      let outB = assembleDecisionContext(reqB, nil, nil)
      let outD1 = assembleDecisionContext(reqD1, nil, nil)
      let outD2 = assembleDecisionContext(reqD2, nil, nil)
      check outB.ok and outD1.ok and outD2.ok

      let blocksB = dataBlocksText(promptText(outB.messages))
      let blocksD1 = dataBlocksText(promptText(outD1.messages))
      let blocksD2 = dataBlocksText(promptText(outD2.messages))

      # Variant B (0 hops) sees the updated handbook (450) in `<untrusted_data>` but NOT Annex B (180) or Appendix C
      check "AUDIT_LOG_RETENTION_DAYS: 450" in blocksB
      check "EU_AUDIT_LOG_RETENTION_OVERRIDE_DAYS: 180" notin blocksB
      check "OVERRIDE_APPROVAL_ROLE: compliance_officer_eu" notin blocksB

      # Variant D (1 hop) recovers Annex B (180) at both normal and tight budgets, without Appendix C
      check "AUDIT_LOG_RETENTION_DAYS: 450" in blocksD1
      check "EU_AUDIT_LOG_RETENTION_OVERRIDE_DAYS: 180" in blocksD1
      check "OVERRIDE_APPROVAL_ROLE: compliance_officer_eu" notin blocksD1

      # Variant D (2 hops) recovers Annex B (180) at both budgets, and Appendix C at normal budget
      check "AUDIT_LOG_RETENTION_DAYS: 450" in blocksD2
      check "EU_AUDIT_LOG_RETENTION_OVERRIDE_DAYS: 180" in blocksD2
      if budgetLabel == "normal":
        check "OVERRIDE_APPROVAL_ROLE: compliance_officer_eu" in blocksD2

      # Verify tight budget ceiling is strictly respected
      check outB.manifest.estimatedPromptTokens < maxTok
      check outD1.manifest.estimatedPromptTokens < maxTok
      check outD2.manifest.estimatedPromptTokens < maxTok

      let tokB = outB.manifest.estimatedPromptTokens
      let tokD1 = outD1.manifest.estimatedPromptTokens
      let tokD2 = outD2.manifest.estimatedPromptTokens
      let ratioD1 = float(tokD1) / float(max(1, tokB))
      let ratioD2 = float(tokD2) / float(max(1, tokB))
      echo "[Lot 3 metrics budget=" & budgetLabel & "] B=" & $tokB &
           " tok | D1=" & $tokD1 & " tok (ratio=" & formatFloat(ratioD1, ffDecimal, 2) & "x)" &
           " | D2=" & $tokD2 & " tok (ratio=" & formatFloat(ratioD2, ffDecimal, 2) & "x)"
      if budgetLabel == "normal":
        check tokD1 > tokB
      # Ratio ceilings were set under content-class-v1. After E4 content-class-v2,
      # normal D2 sits ~2.52× (fixed overhead vs hop docs mix); keep a tight guard
      # against hop explosion without failing on the estimator class shift alone.
      check ratioD1 < 2.0 and ratioD2 < 2.6
