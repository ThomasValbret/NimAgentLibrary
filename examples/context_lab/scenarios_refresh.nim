## nimagent - Context Lab: refresh policy comparison (event-driven vs fixed cadence)
## ===============================================================================
## Question: does a periodic ("every N decisions") refresh of working notes bring an observable
## benefit over the runtime re-projecting from the stores on EVERY decision?
##
## One step = one decision = one `assembleDecisionContext` call (the unit the runtime already
## counts: `TaskBudget.inferenceAttempts`). A source revision changes after step 3 of 8.
##   event_driven_runtime  current SDK: every decision re-reads the ledger/stores
##   cadence_N<k>          HYPOTHETICAL notes cache refreshed every k steps (not an SDK feature):
##                         between refreshes the cached note is shown as current
## `stalePresentedAsCurrent` counts decisions where a conclusion built on a superseded revision is
## shown as current. The cadence variants are a model of the alternative, not a shipped mechanism.

import std/[options, os, strutils, tables, times]
import nimagent/context/evidence
import nimagent/context/store_contract
import nimagent/context/task_assembler
import nimagent/lab/context_lab
import ./scenarios_deep

const RefreshSteps = 8
const RefreshChangeAfter = 4

proc runRefreshComparison*(baseDir: string): seq[LabRow] =
  let cadences = [0, 1, 3, 5]   # 0 = event-driven runtime
  for cad in cadences:
    let env = newDeepLabEnv(baseDir / ("refresh_" & $cad))
    let mk = proc(days: string): string =
      buildDocument("Handbook", 150, 1, [(118, "AUDIT_LOG_RETENTION_DAYS: " & days & " (section 7.3)")])
    let rev1 = env.ingestDoc("audit_policy.md", mk("400"))
    discard env.ledger.recordConclusion(EvidenceConclusion(
      conclusionId: "conc:q1", criterion: "q1", statement: "Retention is 400 days", status: csSupported,
      dependencies: @[EvidenceDependency(fragmentId: "doc:audit_policy.md", sourceUri: "audit_policy.md",
        requiredRevision: rev1)]
    ))
    var cachedNote = "conc:q1 SUPPORTED: Retention is 400 days (source revision " & rev1 & ")"
    var cachedRev = rev1
    var stale = 0
    var refreshes = 0
    var firstStaleStep = 0
    let t0 = epochTime()
    for step in 1 .. RefreshSteps:
      if step == RefreshChangeAfter + 1:
        discard env.ingestDoc("audit_policy.md", mk("450"))   # revision change observed
      let latest = env.store.latestRevision("audit_policy.md")
      let latestRev = if latest.isSome: latest.get() else: ""
      if cad == 0:
        # Event-driven: re-project from the ledger on every decision.
        let req = env.deepRequest(DeepQuestion, @["audit_policy.md"], cspTargetedPassages, lbNormal)
        let outc = assembleDecisionContext(
          req = req, session = nil, provider = nil, runId = "lab", step = step, policyId = "lab")
        let user = userPromptText(outc.messages)
        let flagged = "[CONCLUSIONS REQUIRING REVERIFICATION]" in user
        if step > RefreshChangeAfter and not flagged:
          inc stale
          if firstStaleStep == 0: firstStaleStep = step
        inc refreshes
      else:
        if (step - 1) mod cad == 0:
          # cadence refresh: rebuild the note from the ledger
          let c = env.ledger.conclusions["conc:q1"]
          cachedNote = "conc:q1 " & $c.status & ": " & c.statement & " (source revision " & latestRev & ")"
          cachedRev = latestRev
          inc refreshes
        if cachedRev != latestRev and "SUPPORTED" in cachedNote.toUpperAscii():
          inc stale
          if firstStaleStep == 0: firstStaleStep = step
    var row = LabRow(
      scenario: "refresh_cadence", budget: "n/a",
      variant: (if cad == 0: "event_driven_runtime" else: "cadence_N" & $cad & "_hypothetical"),
      stalePresentedAsCurrent: stale, verdictOk: stale == 0,
      verdict: (if stale == 0: "no_stale_note" else: "stale_shown_as_current"),
      projectionMs: (epochTime() - t0) * 1000.0, readCalls: refreshes
    )
    row.note = "decisions=" & $RefreshSteps & " revisionChangedAfterStep=" & $RefreshChangeAfter &
      " refreshes=" & $refreshes & " staleDecisions=" & $stale &
      (if firstStaleStep > 0: " firstStaleStep=" & $firstStaleStep else: "")
    result.add(row)
