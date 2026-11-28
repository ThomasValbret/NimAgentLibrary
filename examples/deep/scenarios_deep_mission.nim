## nimagent - Context Lab: Deep mission through the real entry point (`runDeepTask`)
## ==============================================================================
## Same late-proof document as `deep_late_proof`, but driven end to end by the real Deep runtime
## (corpus audit, inspection, LLM evaluation step with the real `record_question_conclusion` tool,
## synthesis). The provider is a deterministic extractive reader that only uses what is visible in
## the real request. The verdict is checked by Deep's independent verifier
## (`verifyDeepSynthesisReport`), which re-reads the corpus on disk.

import std/[json, options, os, strutils, tables]
import nimagent/utils/async_compat
import nimagent/messages
import nimagent/providers/base
import ./agent_app
import nimagent/core/task_runtime
import nimagent/context/passages
import nimagent/context/evidence
import nimagent/lab/context_lab
import ../context_lab/scenarios_deep

type
  DeepExtractiveProvider* = ref object of LLMProvider
    calls*: int
    firstPrompt*: string
    firstChars*: int

method supportsTools*(p: DeepExtractiveProvider): bool = true

method getMaxContextTokens*(p: DeepExtractiveProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: DeepExtractiveProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  let user = userPromptText(messages)
  var all = ""
  for m in messages: all.add(m.content & "\n")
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
          "questionId": "q1", "status": "supported",
          "statement": "Authoritative value: " & ln.text.strip(),
          "citations": [{
            "fragmentId": b.fragmentId, "sourceUri": b.source, "revision": b.revision,
            "supportingExcerpt": ln.text.strip()
          }]
        }
  if not found:
    args = %*{
      "questionId": "q1", "status": "insufficient_evidence",
      "statement": "Insufficient evidence: the marker line is not visible in the supplied passages.",
      "insufficientReason": "No supplied passage contains the authoritative marker.",
      "citations": []
    }
  var msg = assistantMsg("Recording corpus conclusion.")
  msg.toolCalls = @[ToolCall(id: "deep_tc_" & $p.calls, name: "record_question_conclusion", arguments: $args)]
  msg.usage = TokenUsage(promptTokens: 220, completionTokens: 60, totalTokens: 280)
  return msg

proc runDeepRealMission*(baseDir: string, variants: seq[LabVariant] = @[lvA, lvB]): seq[LabRow] =
  for budget in [lbNormal, lbTight]:
    for v in variants:
      let dir = baseDir / ("mission_" & $v & "_" & $budget)
      let corpusDir = dir / "corpus"
      let runDir = dir / "run"
      createDir(corpusDir)
      createDir(runDir)
      let policyDoc = buildDocument("Data Governance Handbook — Audit & Retention", 180, 1, [
        (12, "Audit log retention was reviewed in 2023; see section 7.3 for the authoritative period."),
        (31, "Backup retention days: 30 for nightly snapshots; log retention review cadence is quarterly."),
        (118, "AUDIT_LOG_RETENTION_DAYS: 400 (effective 2025-04-01, section 7.3)")
      ])
      writeFile(corpusDir / "audit_policy.md", policyDoc)
      let questions = @[DeepQuestionSpec(
        questionId: "q1", topic: "Audit log retention period",
        question: DeepQuestion, relevantDocUris: @["audit_policy.md"]
      )]
      let cfg = DeepTaskConfig(
        sessionId: "lab_deep_mission", goal: "Determine the authoritative audit log retention period with a sourced synthesis.",
        corpusDir: corpusDir, runDir: runDir, allowedScopes: @["corpus"], forbiddenDataSubjects: @["restricted_hr"],
        questions: questions, workPlan: buildDefaultDeepWorkPlan(questions),
        storageProfile: dspkAutonomousNoSql,
        budget: initTaskBudget(maxSteps = 40, maxToolCalls = 28, maxInferences = 16, maxTotalTokens = 96_000),
        maxContextTokens: budgetTokens(budget),
        selectionPolicy: policyOf(v)
      )
      let prov = DeepExtractiveProvider(options: defaultGenerationOptions())
      let outcome = waitFor runDeepTask(cfg, provider = prov)
      var row = LabRow(scenario: "deep_real_mission", variant: $v, budget: $budget,
        usableBudgetTokens: budgetTokens(budget) - 768)
      row.estimatedPromptTokens = prov.firstChars div 4
      row.envelopeTokens = envelopeTokenEstimate(prov.firstPrompt)
      let blocks = parseVisibleBlocks(prov.firstPrompt)
      row.blocks = blocks.len
      for b in blocks:
        row.visibleLines += b.lines.len
        row.included.add(b.source & "@" & b.revision & ":" & $b.startLine & "-" & $b.endLine & "[" & b.reason & "]")
        for ln in b.lines:
          if (DeepMarker & " 400") in ln.text: row.proofVisible = true
      var status = "no_report"
      if outcome.report.isSome:
        let rep = outcome.report.get()
        let truth = DeepExpectedQuestionTruth(
          questionId: "q1", expectedStatus: csSupported,
          requiredStatementSubstrings: @["400"], requiredSourceUris: @["audit_policy.md"]
        )
        let verdict = verifyDeepSynthesisReport(rep, corpusDir, [truth])
        for f in rep.findings:
          if f.questionId == "q1": status = $f.status
        row.verdictOk = verdict.passed
        if not verdict.passed and verdict.errors.len > 0:
          row.note = verdict.errors[0]
      row.verdict = status
      row.explicitInsufficiency = (status == "insufficient_evidence")
      row.note = (if row.note.len > 0: row.note & " | " else: "") & "providerCalls=" & $prov.calls &
        " taskStatus=" & $outcome.taskResult.status
      row.readCalls = prov.calls
      result.add(row)
