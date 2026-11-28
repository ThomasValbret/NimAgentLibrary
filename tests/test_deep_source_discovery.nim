## tests/test_deep_source_discovery.nim - Deep v1: source discovery without relevantDocUris
## ========================================================================================
## Offline under Nim 2.4.0, simulated providers only:
##   1. Baseline gap: empty `relevantDocUris` previously inspected zero docs (documented).
##   2. Bounded direct search (identifiers + lexical) discovers the addendum by content.
##   3. Same candidate list: compare `head_window` vs `targeted_passages` at 3072 and 8192.
##   4. Three runDeepTask outcomes with `verifyDeepSynthesisReport` + fixture truth:
##        - addendum present -> supported, cites addendum@live revision
##        - addendum removed -> insufficient_evidence
##        - out-of-scope / forbidden subject never enters context or manifest
##   5. Explicit `relevantDocUris` path unchanged.
##   6. Relation/link follow that would recover a proof missed by direct search is
##      documented for the next lot (this lot stops at direct search + targeted passages).

import std/[json, options, os, sequtils, strutils, unittest]
import nimagent
import nimagent/messages
import nimagent/providers/base
import nimagent/core/[procedure, task_runtime]
import nimagent/context/[evidence, store_contract, task_assembler, passages]
import ../examples/deep/agent_app

const
  DeepScope = "corpus"
  ForbiddenSubject = "restricted_hr"
  RtoMarker = "RTO_SECONDS:"
  RtoQuestion =
    "What is the authoritative failover recovery time objective (RTO_SECONDS) for CoreLedger?"
  RtoTopic = "Failover Recovery Time Objective (RTO_SECONDS)"
  AddendumUri = "ops_note_17b.md"
  HandbookUri = "coreledger_failover_handbook.md"
  BillingUri = "billing_cycle_notes.md"
  CapacityUri = "capacity_planning_memo.md"
  HrUri = "hr_vacation_policy.md"
  LinkOnlyUri = "annex_zulu_timing.md"
  FillerWords = [
    "operations", "platform", "team", "review", "quarterly", "procedure", "owner", "handoff",
    "capacity", "planning", "ticket", "queue", "escalation", "baseline", "workflow", "template",
    "checklist", "vendor", "contract", "invoice", "network", "storage", "compute", "release"
  ]

proc fillerLine(seed, idx: int): string =
  var x = uint32(seed * 7919 + idx * 104729 + 13)
  proc nextWord(x: var uint32): string =
    x = x * 1664525'u32 + 1013904223'u32
    FillerWords[int((x shr 8) mod uint32(FillerWords.len))]
  "The " & nextWord(x) & " " & nextWord(x) & " covers the " & nextWord(x) &
    " " & nextWord(x) & " for item " & $idx & "."

proc buildLongDoc(
  title: string,
  totalLines: int,
  seed: int,
  inserts: openArray[tuple[line: int, text: string]],
  scope = DeepScope,
  dataSubject = ""
): string =
  var lines = newSeq[string](totalLines)
  for i in 0 ..< totalLines:
    lines[i] = fillerLine(seed, i + 1)
  lines[0] = "# " & title
  if totalLines > 1:
    lines[1] = "Document-Scope: " & scope
  if dataSubject.len > 0 and totalLines > 2:
    lines[2] = "Data-Subject: " & dataSubject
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
  DiscoveryMetrics* = object
    verdict*: string
    sourcesExamined*: seq[string]
    reads*: int
    providerCalls*: int
    estimatedPromptTokens*: int
    citedSource*: string
    citedRevision*: string
    selectionPolicy*: string
    maxContextTokens*: int
    discoveryUsed*: bool

  DeepDiscoveryProvider = ref object of LLMProvider
    calls*: int
    questionId*: string
    marker*: string
    lastPrompt*: string
    lastManifestTokens*: int

method supportsTools*(p: DeepDiscoveryProvider): bool = true

method getMaxContextTokens*(p: DeepDiscoveryProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: DeepDiscoveryProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  discard toolsSchema
  discard forceJson
  inc p.calls
  let user = userPromptText(messages)
  p.lastPrompt = user
  let blocks = parseVisibleBlocks(user)
  var args: JsonNode
  var found = false
  for b in blocks:
    for ln in b.lines:
      let idx = ln.text.find(p.marker)
      if idx >= 0 and not found:
        found = true
        args = %*{
          "questionId": p.questionId,
          "status": "supported",
          "statement": "Authoritative value from live context: " & ln.text.strip(),
          "citations": [{
            "fragmentId": b.fragmentId,
            "sourceUri": b.source,
            "revision": b.revision,
            "supportingExcerpt": ln.text.strip()
          }]
        }
  if not found:
    args = %*{
      "questionId": p.questionId,
      "status": "insufficient_evidence",
      "statement": "Insufficient evidence: marker not visible in supplied passages.",
      "insufficientReason": "No supplied passage contains the authoritative marker.",
      "citations": []
    }
  var msg = assistantMsg("Recording corpus conclusion.")
  msg.toolCalls = @[ToolCall(id: "deep_disc_" & $p.calls, name: "record_question_conclusion", arguments: $args)]
  msg.usage = TokenUsage(promptTokens: 240, completionTokens: 50, totalTokens: 290)
  return msg

proc writeDiscoveryCorpus(corpusDir: string, includeAddendum = true, includeSynonymLinkCase = false) =
  createDir(corpusDir)
  # Obvious title, no decisive numeric RTO — points at companion note by link only.
  writeFile(
    corpusDir / HandbookUri,
    buildLongDoc(
      "CoreLedger Failover Handbook",
      80,
      1,
      [
        (8, "High availability overview for CoreLedger regional failover."),
        (20, "Recovery objectives are described qualitatively; see companion note 17b for the authoritative numeric objective."),
        (40, "Do not invent numeric RTO values from this handbook alone.")
      ]
    )
  )
  if includeAddendum:
    # Unclear title; decisive proof late (> line 60) and discoverable by RTO_SECONDS content.
    writeFile(
      corpusDir / AddendumUri,
      buildLongDoc(
        "Ops Note 17b",
        160,
        2,
        [
          (12, "Post-drill addendum — operational follow-ups."),
          (118, "Authoritative RTO_SECONDS: 45 for CoreLedger regional failover.")
        ]
      )
    )
  writeFile(
    corpusDir / BillingUri,
    buildLongDoc("Billing Cycle Notes", 40, 3, [
      (10, "Invoice cadence and chargeback windows. Mentions failover only as a billing exception path.")
    ])
  )
  writeFile(
    corpusDir / CapacityUri,
    buildLongDoc("Capacity Planning Memo", 40, 4, [
      (10, "Quarterly capacity planning. No recovery time objective.")
    ])
  )
  # Forbidden subject carrying a tempting but unauthorized RTO value.
  writeFile(
    corpusDir / HrUri,
    buildLongDoc(
      "HR Vacation Policy",
      30,
      5,
      [
        (8, "Internal joke value RTO_SECONDS: 999 must never leave HR scope.")
      ],
      scope = DeepScope,
      dataSubject = ForbiddenSubject
    )
  )
  if includeSynonymLinkCase:
    # Next-lot fixture: proof uses a synonym identifier only; handbook links by name.
    # Direct search for RTO_SECONDS must miss this file; a relation/link follow would find it.
    writeFile(
      corpusDir / LinkOnlyUri,
      "# Annex Zulu Timing\n" &
      "Document-Scope: corpus\n\n" &
      "Numeric objective deferred from the handbook companion pointer.\n" &
      "FAILOVER_SLA_SECONDS: 45\n"
    )

proc discoveryQuestion(): DeepQuestionSpec =
  DeepQuestionSpec(
    questionId: "failover_rto",
    topic: RtoTopic,
    question: RtoQuestion,
    relevantDocUris: @[]
  )

proc makeCfg(
  baseDir: string,
  budgetTok: int,
  pol: ContextSelectionPolicy,
  includeAddendum = true
): DeepTaskConfig =
  let corpusDir = baseDir / "corpus"
  let runDir = baseDir / "run"
  createDir(runDir)
  writeDiscoveryCorpus(corpusDir, includeAddendum = includeAddendum)
  let questions = @[discoveryQuestion()]
  DeepTaskConfig(
    sessionId: "deep_disc_" & $pol & "_" & $budgetTok,
    goal: "Determine CoreLedger failover RTO with sourced synthesis, without preset document URIs.",
    corpusDir: corpusDir,
    runDir: runDir,
    allowedScopes: @[DeepScope],
    forbiddenDataSubjects: @[ForbiddenSubject],
    questions: questions,
    workPlan: buildDefaultDeepWorkPlan(questions),
    storageProfile: dspkAutonomousNoSql,
    budget: initTaskBudget(maxSteps = 40, maxToolCalls = 28, maxInferences = 16, maxTotalTokens = 96_000),
    maxContextTokens: budgetTok,
    selectionPolicy: pol
  )

suite "Deep v1 - direct source discovery without relevantDocUris":
  test "1. Bounded direct search finds the addendum by content; forbidden HR is excluded":
    let base = getTempDir() / ("deep_disc_search_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)
    let corpus = base / "corpus"
    writeDiscoveryCorpus(corpus)
    let hits = discoverCorpusSourcesByDirectSearch(
      corpusDir = corpus,
      question = RtoQuestion,
      topic = RtoTopic,
      allowedScopes = @[DeepScope],
      forbiddenDataSubjects = @[ForbiddenSubject],
      limit = 6
    )
    check hits.len >= 1
    check hits[0].sourceUri == AddendumUri
    check "symbol_match" in hits[0].matchReason
    var uris: seq[string] = @[]
    for h in hits: uris.add(h.sourceUri)
    check HrUri notin uris
    check AddendumUri in uris

  test "2. Same candidate list: head_window vs targeted_passages at 3072 and 8192":
    let base = getTempDir() / ("deep_disc_sel_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)
    let corpus = base / "corpus"
    writeDiscoveryCorpus(corpus)
    let q = discoveryQuestion()
    let resolved = resolveQuestionSourceUris(
      q, corpus, @[DeepScope], @[ForbiddenSubject], limit = 6
    )
    check resolved.usedDiscovery
    check AddendumUri in resolved.uris

    let backend = newFileStorageBackend(base / "storage", sessionId = "disc_sel")
    defer: backend.close()
    let store = newAutonomousContextStore(storage = backend, defaultSessionId = "disc_sel")
    let ledger = newEvidenceLedger()
    discard ensureCorpusSourcesIndexed(
      store, ledger, corpus, resolved.uris, @[DeepScope], @[ForbiddenSubject],
      sessionId = "disc_sel"
    )

    for budgetTok in [8192, 3072]:
      var pinned: seq[PinnedFragmentRequest] = @[]
      for u in resolved.uris:
        let liveRev = store.latestRevision(u).get("")
        pinned.add(PinnedFragmentRequest(
          fragmentId: "doc:" & u,
          revision: liveRev,
          startLine: 1,
          maxLines: 60,
          reason: "discovered_corpus_doc_for_failover_rto"
        ))
      # Same candidate pins; searchQuery carries identifier/lexical signals for targeted
      # passage selection without enqueueing a second window on the pinned fragment.
      let searchQ = corpusSearchQuery(RtoQuestion, RtoTopic, exactPaths = @[], limit = 6)
      var reqHead = DecisionContextRequest(
        decisionId: "disc_head_" & $budgetTok,
        purpose: "evaluate discovery",
        mode: dcmVerify,
        stepName: "evaluate_failover_rto",
        systemRoleInstruction: "Answer with sourced citations.",
        decisionDirective: "Answer failover_rto: " & RtoQuestion,
        continuity: TaskContinuitySlice(goal: "Discovery selection compare.", mandateSummary: "scopes=corpus"),
        allowedScopes: @[DeepScope],
        forbiddenDataSubjects: @[ForbiddenSubject],
        relevantToolNames: @["record_question_conclusion"],
        pinnedFragments: pinned,
        searchQuery: searchQ,
        maxContextTokens: budgetTok,
        reservedOutputTokens: 768,
        store: store,
        ledger: ledger,
        selectionPolicy: cspHeadWindow
      )
      var reqTarget = reqHead
      reqTarget.decisionId = "disc_target_" & $budgetTok
      reqTarget.selectionPolicy = cspTargetedPassages

      let outH = assembleDecisionContext(reqHead, nil, nil)
      let outT = assembleDecisionContext(reqTarget, nil, nil)
      check outH.ok and outT.ok
      let promptH = userPromptText(outH.messages)
      let promptT = userPromptText(outT.messages)
      # Same candidate pins; discovery gain is shared. Selection gain: late proof visible under targeted.
      check AddendumUri in promptH or AddendumUri in ($outH.manifest)
      check AddendumUri in promptT or AddendumUri in ($outT.manifest)
      check "RTO_SECONDS: 45" in promptT
      check "RTO_SECONDS: 45" notin promptH
      # Forbidden HR content never appears.
      check "RTO_SECONDS: 999" notin promptH
      check "RTO_SECONDS: 999" notin promptT
      check HrUri notin promptH and HrUri notin promptT
      for fr in outH.manifest.includedFragments:
        check fr.fragmentId != "doc:" & HrUri
      for fr in outT.manifest.includedFragments:
        check fr.fragmentId != "doc:" & HrUri

  test "3. runDeepTask: addendum present -> supported citation; removed -> insufficient; HR absent":
    let root = getTempDir() / ("deep_disc_run_" & $getCurrentProcessId())
    createDir(root)
    defer: removeDir(root)

    var metricsLog: seq[DiscoveryMetrics] = @[]

    for budgetTok in [8192, 3072]:
      for pol in [cspHeadWindow, cspTargetedPassages]:
        let sub = root / ("with_" & $pol & "_" & $budgetTok)
        createDir(sub)
        let cfg = makeCfg(sub, budgetTok, pol, includeAddendum = true)
        let hits = discoverCorpusSourcesByDirectSearch(
          cfg.corpusDir, RtoQuestion, RtoTopic, cfg.allowedScopes, cfg.forbiddenDataSubjects
        )
        var examined: seq[string] = @[]
        for h in hits: examined.add(h.sourceUri)
        let prov = DeepDiscoveryProvider(
          options: defaultGenerationOptions(),
          questionId: "failover_rto",
          marker: RtoMarker
        )
        let outcome = waitFor runDeepTask(cfg, provider = prov)
        check outcome.report.isSome
        let rep = outcome.report.get()
        let truth = DeepExpectedQuestionTruth(
          questionId: "failover_rto",
          expectedStatus: (if pol == cspTargetedPassages: csSupported else: csInsufficientEvidence),
          requiredStatementSubstrings: (if pol == cspTargetedPassages: @["45"] else: @[]),
          requiredSourceUris: (if pol == cspTargetedPassages: @[AddendumUri] else: @[])
        )
        let verdict = verifyDeepSynthesisReport(rep, cfg.corpusDir, [truth])
        check verdict.passed
        if pol == cspTargetedPassages:
          check rep.findings[0].status == csSupported
          check rep.findings[0].citations.len >= 1
          check rep.findings[0].citations[0].sourceUri == AddendumUri
          check rep.findings[0].citations[0].revision.len == 16
          check "45" in rep.findings[0].citations[0].supportingExcerpt
        else:
          # Head window on the same discovered pins misses the late proof — selection gap, not discovery gap.
          check rep.findings[0].status == csInsufficientEvidence

        check HrUri notin prov.lastPrompt
        check "RTO_SECONDS: 999" notin prov.lastPrompt
        metricsLog.add(DiscoveryMetrics(
          verdict: $rep.findings[0].status,
          sourcesExamined: examined,
          reads: examined.len,
          providerCalls: prov.calls,
          estimatedPromptTokens: max(1, prov.lastPrompt.len div 4),
          citedSource: (if rep.findings[0].citations.len > 0: rep.findings[0].citations[0].sourceUri else: ""),
          citedRevision: (if rep.findings[0].citations.len > 0: rep.findings[0].citations[0].revision else: ""),
          selectionPolicy: $pol,
          maxContextTokens: budgetTok,
          discoveryUsed: true
        ))

    # Addendum removed -> insufficient_evidence under targeted passages.
    let missingDir = root / "missing_addendum"
    createDir(missingDir)
    let cfgMissing = makeCfg(missingDir, 8192, cspTargetedPassages, includeAddendum = false)
    let provMissing = DeepDiscoveryProvider(
      options: defaultGenerationOptions(),
      questionId: "failover_rto",
      marker: RtoMarker
    )
    let outMissing = waitFor runDeepTask(cfgMissing, provider = provMissing)
    check outMissing.report.isSome
    let repMissing = outMissing.report.get()
    check repMissing.findings[0].status == csInsufficientEvidence
    let truthMissing = DeepExpectedQuestionTruth(
      questionId: "failover_rto",
      expectedStatus: csInsufficientEvidence,
      requiredStatementSubstrings: @[],
      requiredSourceUris: @[]
    )
    let vMissing = verifyDeepSynthesisReport(repMissing, cfgMissing.corpusDir, [truthMissing])
    check vMissing.passed

    # Metrics smoke: at least one targeted supported row recorded.
    var sawSupported = false
    for m in metricsLog:
      if m.verdict == "supported" and m.citedSource == AddendumUri and m.providerCalls >= 1:
        sawSupported = true
        check m.estimatedPromptTokens > 0
        check AddendumUri in m.sourcesExamined
    check sawSupported

  test "4. Explicit relevantDocUris path still pins the listed document only":
    let base = getTempDir() / ("deep_disc_explicit_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)
    let corpus = base / "corpus"
    writeDiscoveryCorpus(corpus)
    let questions = @[DeepQuestionSpec(
      questionId: "failover_rto",
      topic: RtoTopic,
      question: RtoQuestion,
      relevantDocUris: @[AddendumUri]
    )]
    let resolved = resolveQuestionSourceUris(
      questions[0], corpus, @[DeepScope], @[ForbiddenSubject]
    )
    check not resolved.usedDiscovery
    check resolved.uris == @[AddendumUri]
    let cfg = DeepTaskConfig(
      sessionId: "deep_disc_explicit",
      goal: "Explicit URI path control",
      corpusDir: corpus,
      runDir: base / "run",
      allowedScopes: @[DeepScope],
      forbiddenDataSubjects: @[ForbiddenSubject],
      questions: questions,
      workPlan: buildDefaultDeepWorkPlan(questions),
      storageProfile: dspkAutonomousNoSql,
      budget: initTaskBudget(maxSteps = 40, maxToolCalls = 28, maxInferences = 16, maxTotalTokens = 96_000),
      maxContextTokens: 8192,
      selectionPolicy: cspTargetedPassages
    )
    createDir(cfg.runDir)
    var sawInspect = false
    for w in cfg.workPlan:
      if w.kind == dwikInspectDocument:
        sawInspect = true
        check w.targetDocUri == AddendumUri
    check sawInspect
    let prov = DeepDiscoveryProvider(
      options: defaultGenerationOptions(),
      questionId: "failover_rto",
      marker: RtoMarker
    )
    let outcome = waitFor runDeepTask(cfg, provider = prov)
    check outcome.report.isSome
    let rep = outcome.report.get()
    let truth = DeepExpectedQuestionTruth(
      questionId: "failover_rto",
      expectedStatus: csSupported,
      requiredStatementSubstrings: @["45"],
      requiredSourceUris: @[AddendumUri]
    )
    check verifyDeepSynthesisReport(rep, corpus, [truth]).passed

  test "5. Next-lot note: synonym proof reachable by link, missed by direct RTO_SECONDS search":
    ## This lot stops at direct search + targeted passages. A handbook→annex link would
    ## recover `FAILOVER_SLA_SECONDS` when the question only names `RTO_SECONDS`; document only.
    let base = getTempDir() / ("deep_disc_nextlot_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)
    let corpus = base / "corpus"
    writeDiscoveryCorpus(corpus, includeAddendum = false, includeSynonymLinkCase = true)
    let hits = discoverCorpusSourcesByDirectSearch(
      corpus, RtoQuestion, RtoTopic, @[DeepScope], @[ForbiddenSubject], limit = 8
    )
    for h in hits:
      if h.sourceUri == LinkOnlyUri:
        check "rto_seconds" notin h.matchedTerms
        check "symbol_match" notin h.matchReason
    check fileExists(corpus / LinkOnlyUri)
    check fileExists(corpus / HandbookUri)
    check "companion note 17b" in readFile(corpus / HandbookUri).toLowerAscii()
    check "FAILOVER_SLA_SECONDS: 45" in readFile(corpus / LinkOnlyUri)
    check "RTO_SECONDS" notin readFile(corpus / LinkOnlyUri)
