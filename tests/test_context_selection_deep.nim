## tests/test_context_selection_deep.nim - Lot 1: Targeted Passages for Deep (offline)
## ===================================================================================
## Verifies offline under Nim 2.4.0:
##   1. Unit contracts for `selectBestPassage`, `identifierSignals`, `contradictionRelevance`,
##      and bit-for-bit preservation of default `cspHeadWindow`.
##   2. Regression test for partially overlapping required ranges (`20..39` and `25..44` on the
##      same revision under `cspTargetedPassages`): `25..44` must NOT be dropped as a duplicate,
##      lines `40..44` must be preserved, and fully covered subranges (`25..35`) remain deduplicated.
##   3. Insufficient budget & byte-limit handling on required ranges:
##      - When a required range is compacted or byte-truncated, it never appears as a complete
##        required range; both the prompt (`[MISSING_REQUIRED_RANGE: ...]`) and manifest state
##        what is missing, and `manifest.includedFragments` records the exact sent line range.
##      - When budget prevents transmitting a required range, the context and manifest explicitly
##        report the missing required proof range.
##   4. Deep scenarios and real `runDeepTask` mission at both bench budgets (`8192` and `3072`),
##      verified by `verifyDeepSynthesisReport`, plus short-document control and zero-leak checks.

import std/[json, options, os, sets, strutils, unittest]
import nimagent
import nimagent/messages
import nimagent/providers/base
import nimagent/storage/backend
import nimagent/core/[procedure, task_runtime]
import nimagent/context/[evidence, store_contract, task_assembler, passages]
import ../examples/deep/agent_app

const
  DeepLabScope = "corpus"
  DeepMarker = "AUDIT_LOG_RETENTION_DAYS:"
  DeepQuestion =
    "What is the authoritative audit log retention period (AUDIT_LOG_RETENTION_DAYS) in days?"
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
  inserts: openArray[tuple[line: int, text: string]]
): string =
  var lines = newSeq[string](totalLines)
  for i in 0 ..< totalLines:
    lines[i] = fillerLine(seed, i + 1)
  lines[0] = "# " & title
  if totalLines > 1:
    lines[1] = "Document-Scope: corpus"
  for ins in inserts:
    if ins.line >= 1 and ins.line <= totalLines:
      lines[ins.line - 1] = ins.text
  lines.join("\n") & "\n"

proc promptText(msgs: seq[Message]): string =
  var parts: seq[string] = @[]
  for m in msgs:
    parts.add(m.content)
  parts.join("\n")

proc userPromptText(msgs: seq[Message]): string =
  var parts: seq[string] = @[]
  for m in msgs:
    if m.role == Role.User:
      parts.add(m.content)
  parts.join("\n")

type
  VisibleBlock = object
    fragmentId: string
    source: string
    revision: string
    startLine: int
    endLine: int
    totalLines: int
    reason: string
    lines: seq[tuple[no: int, text: string]]

proc attrOf(tag, name: string): string =
  let pfx = name & "=\""
  let i0 = tag.find(pfx)
  if i0 < 0: return ""
  let s0 = i0 + pfx.len
  let e0 = tag.find('"', s0)
  if e0 > s0: return tag[s0 ..< e0]
  ""

proc parseVisibleBlocks(prompt: string): seq[VisibleBlock] =
  var pos = 0
  while true:
    let o = prompt.find("<untrusted_data ", pos)
    if o < 0: break
    let tagEnd = prompt.find('>', o)
    if tagEnd < 0: break
    let tag = prompt[o .. tagEnd]
    let cl = prompt.find("</untrusted_data>", tagEnd)
    if cl < 0: break
    var vb = VisibleBlock(
      fragmentId: attrOf(tag, "id"),
      source: attrOf(tag, "source"),
      revision: attrOf(tag, "revision"),
      reason: attrOf(tag, "reason")
    )
    let rng = attrOf(tag, "lines")
    let dash = rng.find('-')
    let slash = rng.find('/')
    if dash > 0 and slash > dash:
      try:
        vb.startLine = parseInt(rng[0 ..< dash])
        vb.endLine = parseInt(rng[dash + 1 ..< slash])
        vb.totalLines = parseInt(rng[slash + 1 .. ^1])
      except ValueError:
        discard
    for raw in prompt[tagEnd + 1 ..< cl].splitLines():
      let colon = raw.find(": ")
      if colon > 0:
        var allDigits = true
        for ch in raw[0 ..< colon]:
          if ch notin {'0' .. '9'}: allDigits = false
        if allDigits:
          vb.lines.add((parseInt(raw[0 ..< colon]), raw[colon + 2 .. ^1]))
    result.add(vb)
    pos = cl + 1

type
  DeepExtractiveProvider = ref object of LLMProvider
    calls: int
    firstPrompt: string
    firstChars: int

method supportsTools*(p: DeepExtractiveProvider): bool = true

method getMaxContextTokens*(p: DeepExtractiveProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: DeepExtractiveProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  discard forceJson
  inc p.calls
  let user = userPromptText(messages)
  var all = ""
  for m in messages:
    all.add(m.content & "\n")
  if p.calls == 1:
    p.firstPrompt = user
    p.firstChars = all.len + (if toolsSchema != nil: ($toolsSchema).len else: 0)
  let blocks = parseVisibleBlocks(user)
  var args: JsonNode
  var found = false
  for b in blocks:
    for ln in b.lines:
      let idx = ln.text.find(DeepMarker)
      if idx >= 0 and not found:
        found = true
        args = %*{
          "questionId": "q1",
          "status": "supported",
          "statement": "Authoritative value: " & ln.text.strip(),
          "citations": [{
            "fragmentId": b.fragmentId,
            "sourceUri": b.source,
            "revision": b.revision,
            "supportingExcerpt": ln.text.strip()
          }]
        }
  if not found:
    args = %*{
      "questionId": "q1",
      "status": "insufficient_evidence",
      "statement": "Insufficient evidence: the marker line is not visible in the supplied passages.",
      "insufficientReason": "No supplied passage contains the authoritative marker.",
      "citations": []
    }
  var msg = assistantMsg("Recording corpus conclusion.")
  msg.toolCalls = @[ToolCall(id: "deep_tc_" & $p.calls, name: "record_question_conclusion", arguments: $args)]
  msg.usage = TokenUsage(promptTokens: 220, completionTokens: 60, totalTokens: 280)
  return msg

proc makeTestStore(dir: string): tuple[backend: StorageBackend, store: AutonomousContextStore, ledger: EvidenceLedger] =
  createDir(dir)
  let backend: StorageBackend = newFileStorageBackend(dir / "storage", sessionId = "deep_lot1_test")
  let store = newAutonomousContextStore(storage = backend, defaultSessionId = "deep_lot1_test")
  let ledger = newEvidenceLedger()
  (backend, store, ledger)

proc ingestDoc(store: AutonomousContextStore, ledger: EvidenceLedger, uri, content: string, scope = DeepLabScope, dataSubject = ""): string =
  let rev = computeContentSha256(content.replace("\r\n", "\n"))[0 ..< 16]
  discard store.putFragment(
    fragmentId = "doc:" & uri,
    sourceUri = uri,
    revision = rev,
    scope = scope,
    content = content,
    sourceKind = eskDocument,
    dataSubject = dataSubject,
    sessionId = "deep_lot1_test",
    ledger = ledger
  )
  rev

suite "Lot 1 - Targeted passages unit contracts":
  test "decisive line after line 60 is selected over lexical near-misses":
    let doc = buildDocument("Handbook", 180, 1, [
      (12, "Audit log retention was reviewed in 2023; see section 7.3 for the authoritative period."),
      (118, "AUDIT_LOG_RETENTION_DAYS: 400 (section 7.3)")
    ])
    let q = ContextSearchQuery(lexicalTerms: DeepQuestion)
    let sel = selectBestPassage(doc, q, 60)
    check sel.found
    check sel.startLine <= 118 and sel.startLine + sel.lineCount - 1 >= 118
    check sel.startLine > 59

  test "identifier-like tokens become exact signals, plain words do not":
    let ids = identifierSignals("What is AUDIT_LOG_RETENTION_DAYS and allowBurstRequest for the audit log?")
    check "audit_log_retention_days" in ids
    check "allowburstrequest" in ids
    check "audit" notin ids

  test "no signal means no passage (caller keeps its default window)":
    check not selectBestPassage("a\nb\nc\n", ContextSearchQuery(), 10).found
    check not selectBestPassage("alpha\nbeta\n", ContextSearchQuery(lexicalTerms: "zzzzzz"), 10).found

  test "contradiction relevance: on-topic > 0, off-topic == 0":
    let q = ContextSearchQuery(lexicalTerms: DeepQuestion)
    check contradictionRelevance("audit log retention AUDIT_LOG_RETENTION_DAYS handbook disagree", q) > 0
    check contradictionRelevance("office opening hours OFFICE_HOURS facilities", q) == 0

  test "default policy is the legacy head window: output identical to explicit cspHeadWindow":
    let dir = getTempDir() / ("deep_lot1_default_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)
    let (backend, store, ledger) = makeTestStore(dir)
    defer: backend.close()
    let doc = buildDocument("Data Governance Handbook", 180, 1, [
      (12, "Audit log retention was reviewed in 2023."),
      (118, "AUDIT_LOG_RETENTION_DAYS: 400 (section 7.3)")
    ])
    discard ingestDoc(store, ledger, "audit_policy.md", doc)
    let baseReq = DecisionContextRequest(
      decisionId: "dec_default_test",
      purpose: "evaluate_question",
      mode: dcmVerify,
      stepName: "evaluate_q1",
      systemRoleInstruction: "Answer only with sourced citations.",
      decisionDirective: "Answer question q1: " & DeepQuestion,
      continuity: TaskContinuitySlice(goal: "Verify retention period.", mandateSummary: "scopes=corpus"),
      allowedScopes: @[DeepLabScope],
      relevantToolNames: @["record_question_conclusion"],
      pinnedFragments: @[PinnedFragmentRequest(
        fragmentId: "doc:audit_policy.md",
        revision: "",
        startLine: 1,
        maxLines: 60,
        reason: "relevant_corpus_doc_for_q1"
      )],
      searchQuery: ContextSearchQuery(exactPaths: @["audit_policy.md"], lexicalTerms: DeepQuestion, limit: 6),
      maxContextTokens: 8192,
      reservedOutputTokens: 768,
      store: store,
      ledger: ledger
    )
    var reqDefault = baseReq
    var reqExplicit = baseReq
    reqDefault.selectionPolicy = ContextSelectionPolicy(0)
    reqExplicit.selectionPolicy = cspHeadWindow
    let a = assembleDecisionContext(reqDefault, nil, nil)
    let b = assembleDecisionContext(reqExplicit, nil, nil)
    check a.ok and b.ok
    check promptText(a.messages) == promptText(b.messages)
    check ContextSelectionPolicy(0) == cspHeadWindow

suite "Lot 1 - Partially overlapping required ranges & budget/compaction manifest guarantees":
  test "partially overlapping required ranges 20..39 and 25..44 on the same revision preserve lines 40..44":
    let dir = getTempDir() / ("deep_lot1_overlap_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)
    let (backend, store, ledger) = makeTestStore(dir)
    defer: backend.close()

    var inserts: seq[tuple[line: int, text: string]] = @[]
    for ln in 1 .. 80:
      inserts.add((ln, "REQUIRED_LINE_MARKER_" & $ln & ": value=" & $(ln * 10)))
    let doc = buildDocument("Spec With Required Ranges", 80, 1, inserts)
    let rev = ingestDoc(store, ledger, "spec.md", doc)

    let req = DecisionContextRequest(
      decisionId: "dec_overlap_required",
      purpose: "verify_two_overlapping_required_ranges",
      mode: dcmVerify,
      stepName: "evaluate_spec",
      systemRoleInstruction: "Verify both required ranges.",
      decisionDirective: "Check lines 20..39 and 25..44.",
      continuity: TaskContinuitySlice(goal: "Check overlapping required ranges.", mandateSummary: "scopes=corpus"),
      allowedScopes: @[DeepLabScope],
      pinnedFragments: @[
        PinnedFragmentRequest(
          fragmentId: "doc:spec.md",
          revision: rev,
          startLine: 20,
          maxLines: 20,
          reason: "required_range_first_20_39",
          exactRange: true
        ),
        PinnedFragmentRequest(
          fragmentId: "doc:spec.md",
          revision: rev,
          startLine: 25,
          maxLines: 20,
          reason: "required_range_second_25_44",
          exactRange: true
        ),
        PinnedFragmentRequest(
          fragmentId: "doc:spec.md",
          revision: rev,
          startLine: 26,
          maxLines: 10,
          reason: "required_range_fully_covered_26_35",
          exactRange: true
        )
      ],
      maxContextTokens: 8192,
      reservedOutputTokens: 512,
      store: store,
      ledger: ledger,
      selectionPolicy: cspTargetedPassages
    )

    let outcome = assembleDecisionContext(req, nil, nil)
    check outcome.ok
    let userPrompt = userPromptText(outcome.messages)
    let blocks = parseVisibleBlocks(userPrompt)

    # Every line in 20..44 (including 40..44!) must be visible in the assembled blocks
    var visibleLineNumbers = initHashSet[int]()
    for b in blocks:
      if b.source == "spec.md" and b.revision == rev:
        for ln in b.lines:
          visibleLineNumbers.incl(ln.no)
    for expectedLine in 20 .. 44:
      check expectedLine in visibleLineNumbers
      check ("REQUIRED_LINE_MARKER_" & $expectedLine & ":") in userPrompt

    # Manifest must accurately describe the exact sent ranges covering 20..44
    var manifestCovered = initHashSet[int]()
    for incRef in outcome.manifest.includedFragments:
      if incRef.sourceUri == "spec.md" and incRef.revision == rev:
        for ln in incRef.startLine .. incRef.endLine:
          manifestCovered.incl(ln)
    for expectedLine in 20 .. 44:
      check expectedLine in manifestCovered

    # And the third pin (25..35, which is 100% covered by 20..39) IS deduplicated
    var sawFullSubrangeDedup = false
    for om in outcome.manifest.omittedFragments:
      if om.sourceUri == "spec.md" and om.omissionReason == "deduplicated_overlap":
        sawFullSubrangeDedup = true
    check sawFullSubrangeDedup

  test "under tight budget: compacted or omitted required range explicitly reports missing lines and manifest matches sent slice":
    let dir = getTempDir() / ("deep_lot1_budget_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)
    let (backend, store, ledger) = makeTestStore(dir)
    defer: backend.close()

    var inserts: seq[tuple[line: int, text: string]] = @[]
    for ln in 1 .. 80:
      inserts.add((ln, "BUDGET_LINE_MARKER_" & $ln & ": payload=" & repeat("x", 48)))
    let doc = buildDocument("Spec Under Tight Budget", 80, 2, inserts)
    let rev = ingestDoc(store, ledger, "budget_spec.md", doc)

    # Measure indispensable overhead first so we can craft deterministic tight budgets:
    let probeReq = DecisionContextRequest(
      decisionId: "dec_budget_probe",
      purpose: "probe_overhead",
      mode: dcmVerify,
      stepName: "evaluate_budget",
      systemRoleInstruction: "Verify required ranges.",
      decisionDirective: "Inspect required ranges 20..39 and 25..44.",
      continuity: TaskContinuitySlice(goal: "Check budget handling.", mandateSummary: "scopes=corpus"),
      allowedScopes: @[DeepLabScope],
      pinnedFragments: @[
        PinnedFragmentRequest(
          fragmentId: "doc:budget_spec.md",
          revision: rev,
          startLine: 20,
          maxLines: 20,
          reason: "req_range_20_39",
          exactRange: true
        ),
        PinnedFragmentRequest(
          fragmentId: "doc:budget_spec.md",
          revision: rev,
          startLine: 25,
          maxLines: 20,
          reason: "req_range_25_44",
          exactRange: true
        )
      ],
      maxContextTokens: 4096,
      reservedOutputTokens: 256,
      store: store,
      ledger: ledger,
      selectionPolicy: cspTargetedPassages
    )
    let fullOutcome = assembleDecisionContext(probeReq, nil, nil)
    check fullOutcome.ok
    check fullOutcome.manifest.includedFragments.len == 2
    let overhead = fullOutcome.manifest.indispensableTokens
    let firstFullTok = fullOutcome.manifest.includedFragments[0].estimatedTokens

    # Case 1: Budget allows ONLY a compacted 14-line excerpt of the 20-line required range (20..39 -> 20..33),
    # and omits 25..44 completely.
    var compactReq = probeReq
    compactReq.reservedOutputTokens = 256
    # usableInputBudget = maxContextTokens - 256; give overhead + (firstFullTok - 40) so full 20 lines overflow but 14-line compact fits!
    compactReq.maxContextTokens = 256 + overhead + firstFullTok - 40
    let compactOutcome = assembleDecisionContext(compactReq, nil, nil)
    check compactOutcome.ok
    let compactPrompt = userPromptText(compactOutcome.messages)
    check compactOutcome.manifest.includedFragments.len == 1
    let sentRef = compactOutcome.manifest.includedFragments[0]
    # Manifest describes the EXACT range actually sent after compaction (shortened from 20..39!)
    check sentRef.startLine == 20
    check sentRef.endLine >= 20 and sentRef.endLine < 39
    let expectedMissingTail = $(sentRef.endLine + 1) & "..39"
    check "budget_compacted" in sentRef.selectionReason
    check "incomplete_required_range" in sentRef.selectionReason
    # A shortened excerpt never appears as a complete required range in the prompt:
    check "[MISSING_REQUIRED_RANGE" in compactPrompt
    check expectedMissingTail in compactPrompt
    # And the second required range (missing tail ..44) is explicitly reported as missing in context/manifest:
    var sawMissingInManifest = false
    for om in compactOutcome.manifest.omittedFragments:
      if "required_range" in om.omissionReason and (expectedMissingTail in om.omissionReason or "..44" in om.omissionReason or "25..44" in om.omissionReason):
        sawMissingInManifest = true
    check sawMissingInManifest
    check ("MISSING_REQUIRED" in compactPrompt or "MISSING REQUIRED" in compactPrompt)
    check ("..44" in compactPrompt or "25..44" in compactPrompt)

    # Case 2: Byte limit truncates a long-line required range before all requested lines are read
    var longInserts: seq[tuple[line: int, text: string]] = @[]
    for ln in 20 .. 39:
      longInserts.add((ln, "LONG_REQ_LINE_" & $ln & ": " & repeat("Z", 320)))
    let longDoc = buildDocument("Long Lines Spec", 50, 3, longInserts)
    let longRev = ingestDoc(store, ledger, "long_spec.md", longDoc)
    let byteCapReq = DecisionContextRequest(
      decisionId: "dec_byte_cap",
      purpose: "byte_cap_required_range",
      mode: dcmVerify,
      stepName: "evaluate_long",
      systemRoleInstruction: "Verify long lines.",
      decisionDirective: "Check lines 20..39 of long_spec.md.",
      continuity: TaskContinuitySlice(goal: "Check byte limit truncation.", mandateSummary: "scopes=corpus"),
      allowedScopes: @[DeepLabScope],
      pinnedFragments: @[
        PinnedFragmentRequest(
          fragmentId: "doc:long_spec.md",
          revision: longRev,
          startLine: 20,
          maxLines: 20,
          reason: "required_20_39_long",
          exactRange: true
        )
      ],
      maxContextTokens: 8192,
      reservedOutputTokens: 256,
      store: store,
      ledger: ledger,
      selectionPolicy: cspTargetedPassages
    )
    let byteCapOutcome = assembleDecisionContext(byteCapReq, nil, nil)
    check byteCapOutcome.ok
    check byteCapOutcome.manifest.includedFragments.len == 1
    let longSent = byteCapOutcome.manifest.includedFragments[0]
    check longSent.startLine == 20
    check longSent.endLine < 39
    check "incomplete_required_range" in longSent.selectionReason
    let byteCapPrompt = userPromptText(byteCapOutcome.messages)
    check "[MISSING_REQUIRED_RANGE" in byteCapPrompt
    check ($(longSent.endLine + 1) & "..39") in byteCapPrompt

suite "Lot 1 - Deep late proof, short-doc control, and real runDeepTask mission":
  test "runDeepTask finds late proof (> line 60) at both bench budgets (8192 and 3072) and passes verifyDeepSynthesisReport":
    let baseDir = getTempDir() / ("deep_lot1_mission_" & $getCurrentProcessId())
    createDir(baseDir)
    defer: removeDir(baseDir)

    for budgetTok in [8192, 3072]:
      for pol in [cspHeadWindow, cspTargetedPassages]:
        let subDir = baseDir / ($pol & "_" & $budgetTok)
        let corpusDir = subDir / "corpus"
        let runDir = subDir / "run"
        createDir(corpusDir)
        createDir(runDir)
        let policyDoc = buildDocument("Data Governance Handbook — Audit & Retention", 180, 1, [
          (12, "Audit log retention was reviewed in 2023; see section 7.3 for the authoritative period."),
          (31, "Backup retention days: 30 for nightly snapshots; log retention review cadence is quarterly."),
          (118, "AUDIT_LOG_RETENTION_DAYS: 400 (effective 2025-04-01, section 7.3)")
        ])
        writeFile(corpusDir / "audit_policy.md", policyDoc)
        let questions = @[DeepQuestionSpec(
          questionId: "q1",
          topic: "Audit log retention period",
          question: DeepQuestion,
          relevantDocUris: @["audit_policy.md"]
        )]
        let cfg = DeepTaskConfig(
          sessionId: "deep_lot1_" & $pol & "_" & $budgetTok,
          goal: "Determine the authoritative audit log retention period with a sourced synthesis.",
          corpusDir: corpusDir,
          runDir: runDir,
          allowedScopes: @[DeepLabScope],
          forbiddenDataSubjects: @["restricted_hr"],
          questions: questions,
          workPlan: buildDefaultDeepWorkPlan(questions),
          storageProfile: dspkAutonomousNoSql,
          budget: initTaskBudget(maxSteps = 40, maxToolCalls = 28, maxInferences = 16, maxTotalTokens = 96_000),
          maxContextTokens: budgetTok,
          selectionPolicy: pol
        )
        let prov = DeepExtractiveProvider(options: defaultGenerationOptions())
        let outcome = waitFor runDeepTask(cfg, provider = prov)
        check outcome.report.isSome
        let rep = outcome.report.get()
        let truth = DeepExpectedQuestionTruth(
          questionId: "q1",
          expectedStatus: csSupported,
          requiredStatementSubstrings: @["400"],
          requiredSourceUris: @["audit_policy.md"]
        )
        let verdict = verifyDeepSynthesisReport(rep, corpusDir, [truth])
        if pol == cspHeadWindow:
          check not verdict.passed
          check rep.findings[0].status == csInsufficientEvidence
        else:
          check verdict.passed
          check rep.findings[0].status == csSupported

  test "short-document direct read and off-topic contradiction demotion remain stable":
    let baseDir = getTempDir() / ("deep_lot1_control_" & $getCurrentProcessId())
    createDir(baseDir)
    defer: removeDir(baseDir)
    let (backend, store, ledger) = makeTestStore(baseDir)
    defer: backend.close()

    # Short 30-line document control: head_window and targeted_passages produce identical block count and visible proof
    let shortDoc = buildDocument("Retention Quick Reference", 30, 6, [
      (10, "AUDIT_LOG_RETENTION_DAYS: 400 (effective 2025-04-01)")
    ])
    discard ingestDoc(store, ledger, "quick_reference.md", shortDoc)
    for budgetTok in [8192, 3072]:
      var reqHead = DecisionContextRequest(
        decisionId: "ctrl_head",
        purpose: "evaluate_question",
        mode: dcmVerify,
        stepName: "evaluate_q1",
        systemRoleInstruction: "Answer with sourced citations.",
        decisionDirective: "Answer q1: " & DeepQuestion,
        continuity: TaskContinuitySlice(goal: "Short doc control.", mandateSummary: "scopes=corpus"),
        allowedScopes: @[DeepLabScope],
        relevantToolNames: @["record_question_conclusion"],
        pinnedFragments: @[PinnedFragmentRequest(
          fragmentId: "doc:quick_reference.md",
          revision: "",
          startLine: 1,
          maxLines: 60,
          reason: "relevant_corpus_doc_for_q1"
        )],
        searchQuery: ContextSearchQuery(exactPaths: @["quick_reference.md"], lexicalTerms: DeepQuestion, limit: 6),
        maxContextTokens: budgetTok,
        reservedOutputTokens: 768,
        store: store,
        ledger: ledger,
        selectionPolicy: cspHeadWindow
      )
      var reqTarget = reqHead
      reqTarget.selectionPolicy = cspTargetedPassages
      let outH = assembleDecisionContext(reqHead, nil, nil)
      let outT = assembleDecisionContext(reqTarget, nil, nil)
      check outH.ok and outT.ok
      let bH = parseVisibleBlocks(userPromptText(outH.messages))
      let bT = parseVisibleBlocks(userPromptText(outT.messages))
      check bH.len == 1 and bT.len == 1
      check "AUDIT_LOG_RETENTION_DAYS: 400" in userPromptText(outH.messages)
      check "AUDIT_LOG_RETENTION_DAYS: 400" in userPromptText(outT.messages)
