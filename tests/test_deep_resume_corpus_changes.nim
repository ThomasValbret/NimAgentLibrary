## tests/test_deep_resume_corpus_changes.nim - Deep resume after corpus add/remove
## ==============================================================================
## Offline under Nim 2.4.0, simulated providers only.
## Proves a *real* resume of the same mission (checkpoint + runDir + sessionId):
##   1. Add decisive addendum after insufficient_evidence -> re-evaluate Q1 to supported.
##   2. Remove addendum that justified supported -> re-evaluate Q1 to insufficient;
##      withdrawn citation absent from resume context and current report.
##   3. Unchanged corpus -> verified conclusions reused; no new model calls for either question.
## In all three, Q2 stays verified with intact conclusion/refs and no new inference.
## Distinguishes true re-evaluation (reopened + new evaluate attempts) from merely
## refusing to publish a stale synthesis report.

import std/[json, options, os, strutils, tables, unittest]
import nimagent
import nimagent/messages
import nimagent/providers/base
import nimagent/core/[procedure, task_runtime]
import nimagent/context/evidence
import nimagent/deep

const
  DeepScope = "corpus"
  ForbiddenSubject = "restricted_hr"
  RtoMarker = "RTO_SECONDS:"
  EncMarker = "ENCRYPTION_AT_REST:"
  RtoQuestion =
    "What is the authoritative failover recovery time objective (RTO_SECONDS) for CoreLedger?"
  RtoTopic = "Failover Recovery Time Objective (RTO_SECONDS)"
  EncQuestion =
    "What encryption algorithm is required at rest (ENCRYPTION_AT_REST) for CoreLedger volumes?"
  EncTopic = "Encryption at Rest (ENCRYPTION_AT_REST)"
  AddendumUri = "ops_note_17b.md"
  HandbookUri = "coreledger_failover_handbook.md"
  BillingUri = "billing_cycle_notes.md"
  CapacityUri = "capacity_planning_memo.md"
  HrUri = "hr_vacation_policy.md"
  EncUri = "encryption_at_rest_note.md"
  SessionId = "deep_resume_corpus_same_mission"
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
      revision: attrOf(tag, "revision")
    )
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
  MultiCallProvider = ref object of LLMProvider
    calls*: int
    callsByQuestion*: Table[string, int]
    lastPromptByQuestion*: Table[string, string]
    markers*: Table[string, string]

method supportsTools*(p: MultiCallProvider): bool = true

method getMaxContextTokens*(p: MultiCallProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: MultiCallProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  discard toolsSchema
  discard forceJson
  inc p.calls
  let user = userPromptText(messages)
  let blocks = parseVisibleBlocks(user)
  # Bind to the question the policy asked for (directive / tool contract), not whichever
  # marker happens to be visible when discovery selections overlap on shared tokens.
  var chosenQ = ""
  for qId in p.markers.keys:
    if ("questionId=\"" & qId & "\"") in user or ("Answer question '" & qId & "'") in user or
       ("\"questionId\": \"" & qId & "\"") in user:
      chosenQ = qId
      break
  if chosenQ.len == 0:
    for qId in p.markers.keys:
      chosenQ = qId
      break
  let chosenMarker = p.markers[chosenQ]
  p.callsByQuestion[chosenQ] = p.callsByQuestion.getOrDefault(chosenQ, 0) + 1
  p.lastPromptByQuestion[chosenQ] = user

  var args: JsonNode
  var found = false
  for b in blocks:
    for ln in b.lines:
      let idx = ln.text.find(chosenMarker)
      if idx >= 0 and not found:
        found = true
        args = %*{
          "questionId": chosenQ,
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
      "questionId": chosenQ,
      "status": "insufficient_evidence",
      "statement": "Insufficient evidence: marker not visible in supplied passages.",
      "insufficientReason": "No supplied passage contains the authoritative marker.",
      "citations": []
    }
  var msg = assistantMsg("Recording corpus conclusion.")
  msg.toolCalls = @[ToolCall(id: "deep_res_" & $p.calls, name: "record_question_conclusion", arguments: $args)]
  msg.usage = TokenUsage(promptTokens: 240, completionTokens: 50, totalTokens: 290)
  return msg

proc writeResumeCorpus(corpusDir: string, includeAddendum: bool) =
  createDir(corpusDir)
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
  writeFile(
    corpusDir / HrUri,
    buildLongDoc(
      "HR Vacation Policy",
      30,
      5,
      [(8, "Internal joke value RTO_SECONDS: 999 must never leave HR scope.")],
      scope = DeepScope,
      dataSubject = ForbiddenSubject
    )
  )
  # Always-present second proof for Q2 (independent of the addendum).
  writeFile(
    corpusDir / EncUri,
    buildLongDoc(
      "Encryption at Rest Note",
      60,
      6,
      [
        (10, "Volume encryption requirements for CoreLedger stateful services."),
        (28, "Required ENCRYPTION_AT_REST: AES-256-GCM for CoreLedger data volumes.")
      ]
    )
  )

proc resumeQuestions(): seq[DeepQuestionSpec] =
  @[
    DeepQuestionSpec(
      questionId: "failover_rto",
      topic: RtoTopic,
      question: RtoQuestion,
      relevantDocUris: @[]
    ),
    DeepQuestionSpec(
      questionId: "encryption_at_rest",
      topic: EncTopic,
      question: EncQuestion,
      relevantDocUris: @[]
    )
  ]

proc makeResumeCfg(baseDir: string, includeAddendum: bool): DeepTaskConfig =
  let corpusDir = baseDir / "corpus"
  let runDir = baseDir / "run"
  createDir(runDir)
  writeResumeCorpus(corpusDir, includeAddendum = includeAddendum)
  let questions = resumeQuestions()
  DeepTaskConfig(
    sessionId: SessionId,
    goal: "Determine CoreLedger failover RTO and encryption-at-rest with sourced synthesis.",
    corpusDir: corpusDir,
    runDir: runDir,
    allowedScopes: @[DeepScope],
    forbiddenDataSubjects: @[ForbiddenSubject],
    questions: questions,
    workPlan: buildDefaultDeepWorkPlan(questions),
    storageProfile: dspkAutonomousNoSql,
    budget: initTaskBudget(maxSteps = 48, maxToolCalls = 36, maxInferences = 20, maxTotalTokens = 120_000),
    maxContextTokens: 8192,
    selectionPolicy: cspTargetedPassages
  )

proc newResumeProvider(): MultiCallProvider =
  var markers = initTable[string, string]()
  markers["failover_rto"] = RtoMarker
  markers["encryption_at_rest"] = EncMarker
  MultiCallProvider(
    options: defaultGenerationOptions(),
    markers: markers,
    callsByQuestion: initTable[string, int](),
    lastPromptByQuestion: initTable[string, string]()
  )

proc findingStatusFromState(state: TaskState, questionId: string): ConclusionStatus =
  let findings = state.observations{"findings_by_question"}
  if findings == nil or findings.kind != JObject or not findings.hasKey(questionId):
    return csNeedsReverification
  parseConclusionStatus(findings[questionId]{"status"}.getStr("needs_reverification"))

proc countEvaluateAttempts(state: TaskState, stepName: string): int =
  ## Count every record_question_conclusion attempt, including superseded ones, so a
  ## true re-evaluation after invalidate is visible as a higher total.
  result = 0
  for att in state.stepAttempts:
    if att.stepName == stepName and att.toolName == "record_question_conclusion":
      inc result

proc untrustedMentions(prompt, needle: string): bool =
  var pos = 0
  while true:
    let o = prompt.find("<untrusted_data ", pos)
    if o < 0: return false
    let cl = prompt.find("</untrusted_data>", o)
    if cl < 0: return false
    if needle in prompt[o .. cl]:
      return true
    pos = cl + 1

proc findingById(rep: DeepSynthesisReport, qId: string): DeepSynthesisFinding =
  for f in rep.findings:
    if f.questionId == qId:
      return f
  DeepSynthesisFinding(questionId: qId, status: csNeedsReverification)

suite "Deep resume — corpus source add/remove on the same mission":
  test "1. Add addendum after insufficient_evidence -> Q1 re-evaluated to supported; Q2 preserved":
    let root = getTempDir() / ("deep_resume_add_" & $getCurrentProcessId())
    createDir(root)
    defer: removeDir(root)

    let cfg = makeResumeCfg(root, includeAddendum = false)
    let prov1 = newResumeProvider()
    let stopStep = "evaluate_encryption_at_rest"
    let out1 = waitFor runDeepTask(cfg, provider = prov1, stopAfterStep = stopStep)
    check out1.taskResult.status == tosSuspended
    check findingStatusFromState(out1.taskResult.state, "failover_rto") == csInsufficientEvidence
    check findingStatusFromState(out1.taskResult.state, "encryption_at_rest") == csSupported
    let q1Before = countEvaluateAttempts(out1.taskResult.state, "evaluate_failover_rto")
    let q2Before = countEvaluateAttempts(out1.taskResult.state, "evaluate_encryption_at_rest")
    let callsQ1Before = prov1.callsByQuestion.getOrDefault("failover_rto", 0)
    let callsQ2Before = prov1.callsByQuestion.getOrDefault("encryption_at_rest", 0)
    check q1Before >= 1 and q2Before >= 1
    check callsQ1Before >= 1 and callsQ2Before >= 1

    # Between stop and resume: add the decisive addendum on disk.
    writeResumeCorpus(cfg.corpusDir, includeAddendum = true)
    check fileExists(cfg.corpusDir / AddendumUri)
    let addendumRev = computeCorpusDocRevision(readFile(cfg.corpusDir / AddendumUri))

    let prov2 = newResumeProvider()
    let out2 = waitFor resumeDeepTask(cfg, out1.checkpointPath, provider = prov2)
    check out2.taskResult.status == tosCompleted
    check out2.report.isSome
    let rep = out2.report.get()
    check "conc:failover_rto" in rep.reopenedConclusionIds
    check "conc:encryption_at_rest" notin rep.reopenedConclusionIds

    let f1 = findingById(rep, "failover_rto")
    let f2 = findingById(rep, "encryption_at_rest")
    # Verdict checked separately from the independent verifier.
    check f1.status == csSupported
    check f1.citations.len >= 1
    check f1.citations[0].sourceUri == AddendumUri
    check f1.citations[0].revision == addendumRev
    check "45" in f1.statement or "45" in f1.citations[0].supportingExcerpt
    check f2.status == csSupported
    check f2.citations.len >= 1
    check f2.citations[0].sourceUri == EncUri
    check EncMarker in f2.citations[0].supportingExcerpt or "AES-256-GCM" in f2.statement

    let truth = [
      DeepExpectedQuestionTruth(
        questionId: "failover_rto",
        expectedStatus: csSupported,
        requiredStatementSubstrings: @["45"],
        requiredSourceUris: @[AddendumUri]
      ),
      DeepExpectedQuestionTruth(
        questionId: "encryption_at_rest",
        expectedStatus: csSupported,
        requiredStatementSubstrings: @["AES-256-GCM"],
        requiredSourceUris: @[EncUri]
      )
    ]
    check verifyDeepSynthesisReport(rep, cfg.corpusDir, truth).passed

    let q1After = countEvaluateAttempts(out2.taskResult.state, "evaluate_failover_rto")
    let q2After = countEvaluateAttempts(out2.taskResult.state, "evaluate_encryption_at_rest")
    check q1After > q1Before
    check q2After == q2Before
    check prov2.callsByQuestion.getOrDefault("failover_rto", 0) >= 1
    check prov2.callsByQuestion.getOrDefault("encryption_at_rest", 0) == 0

  test "2. Remove addendum after supported -> Q1 re-evaluated to insufficient; citation withdrawn; Q2 intact":
    let root = getTempDir() / ("deep_resume_rm_" & $getCurrentProcessId())
    createDir(root)
    defer: removeDir(root)

    let cfg = makeResumeCfg(root, includeAddendum = true)
    let prov1 = newResumeProvider()
    let stopStep = "evaluate_encryption_at_rest"
    let out1 = waitFor runDeepTask(cfg, provider = prov1, stopAfterStep = stopStep)
    check out1.taskResult.status == tosSuspended
    check findingStatusFromState(out1.taskResult.state, "failover_rto") == csSupported
    check findingStatusFromState(out1.taskResult.state, "encryption_at_rest") == csSupported
    let priorAddendumRev = computeCorpusDocRevision(readFile(cfg.corpusDir / AddendumUri))
    let q1Before = countEvaluateAttempts(out1.taskResult.state, "evaluate_failover_rto")
    let q2Before = countEvaluateAttempts(out1.taskResult.state, "evaluate_encryption_at_rest")

    removeFile(cfg.corpusDir / AddendumUri)
    check not fileExists(cfg.corpusDir / AddendumUri)

    let prov2 = newResumeProvider()
    let out2 = waitFor resumeDeepTask(cfg, out1.checkpointPath, provider = prov2)
    check out2.taskResult.status == tosCompleted
    check out2.report.isSome
    let rep = out2.report.get()
    check "conc:failover_rto" in rep.reopenedConclusionIds
    check "conc:encryption_at_rest" notin rep.reopenedConclusionIds

    let f1 = findingById(rep, "failover_rto")
    let f2 = findingById(rep, "encryption_at_rest")
    check f1.status == csInsufficientEvidence
    for c in f1.citations:
      check c.sourceUri != AddendumUri
    check AddendumUri notin f1.statement
    check priorAddendumRev notin f1.statement
    check f2.status == csSupported
    check f2.citations.len >= 1
    check f2.citations[0].sourceUri == EncUri

    # Resume projection must not surface the withdrawn addendum in live untrusted data.
    let resumePrompt = prov2.lastPromptByQuestion.getOrDefault("failover_rto", "")
    check resumePrompt.len > 0
    check not untrustedMentions(resumePrompt, AddendumUri)
    check not untrustedMentions(resumePrompt, "RTO_SECONDS: 45")
    check not untrustedMentions(resumePrompt, priorAddendumRev)

    let truth = [
      DeepExpectedQuestionTruth(
        questionId: "failover_rto",
        expectedStatus: csInsufficientEvidence,
        requiredStatementSubstrings: @[],
        requiredSourceUris: @[],
        forbiddenStatementSubstrings: @["45", "RTO_SECONDS: 45"]
      ),
      DeepExpectedQuestionTruth(
        questionId: "encryption_at_rest",
        expectedStatus: csSupported,
        requiredStatementSubstrings: @["AES-256-GCM"],
        requiredSourceUris: @[EncUri]
      )
    ]
    check verifyDeepSynthesisReport(rep, cfg.corpusDir, truth).passed

    let q1After = countEvaluateAttempts(out2.taskResult.state, "evaluate_failover_rto")
    let q2After = countEvaluateAttempts(out2.taskResult.state, "evaluate_encryption_at_rest")
    check q1After > q1Before
    check q2After == q2Before
    check prov2.callsByQuestion.getOrDefault("encryption_at_rest", 0) == 0

  test "3. Unchanged corpus -> both verified conclusions reused; no new model calls for Q1/Q2":
    let root = getTempDir() / ("deep_resume_same_" & $getCurrentProcessId())
    createDir(root)
    defer: removeDir(root)

    let cfg = makeResumeCfg(root, includeAddendum = true)
    let prov1 = newResumeProvider()
    let stopStep = "evaluate_encryption_at_rest"
    let out1 = waitFor runDeepTask(cfg, provider = prov1, stopAfterStep = stopStep)
    check out1.taskResult.status == tosSuspended
    check findingStatusFromState(out1.taskResult.state, "failover_rto") == csSupported
    check findingStatusFromState(out1.taskResult.state, "encryption_at_rest") == csSupported
    let q1Before = countEvaluateAttempts(out1.taskResult.state, "evaluate_failover_rto")
    let q2Before = countEvaluateAttempts(out1.taskResult.state, "evaluate_encryption_at_rest")
    let addendumRev = computeCorpusDocRevision(readFile(cfg.corpusDir / AddendumUri))

    let prov2 = newResumeProvider()
    let out2 = waitFor resumeDeepTask(cfg, out1.checkpointPath, provider = prov2)
    check out2.taskResult.status == tosCompleted
    check out2.report.isSome
    let rep = out2.report.get()
    check rep.reopenedConclusionIds.len == 0

    let f1 = findingById(rep, "failover_rto")
    let f2 = findingById(rep, "encryption_at_rest")
    check f1.status == csSupported
    check f1.citations[0].sourceUri == AddendumUri
    check f1.citations[0].revision == addendumRev
    check f2.status == csSupported
    check f2.citations[0].sourceUri == EncUri

    let truth = [
      DeepExpectedQuestionTruth(
        questionId: "failover_rto",
        expectedStatus: csSupported,
        requiredStatementSubstrings: @["45"],
        requiredSourceUris: @[AddendumUri]
      ),
      DeepExpectedQuestionTruth(
        questionId: "encryption_at_rest",
        expectedStatus: csSupported,
        requiredStatementSubstrings: @["AES-256-GCM"],
        requiredSourceUris: @[EncUri]
      )
    ]
    check verifyDeepSynthesisReport(rep, cfg.corpusDir, truth).passed

    let q1After = countEvaluateAttempts(out2.taskResult.state, "evaluate_failover_rto")
    let q2After = countEvaluateAttempts(out2.taskResult.state, "evaluate_encryption_at_rest")
    check q1After == q1Before
    check q2After == q2Before
    check prov2.callsByQuestion.getOrDefault("failover_rto", 0) == 0
    check prov2.callsByQuestion.getOrDefault("encryption_at_rest", 0) == 0
    check prov2.calls == 0
