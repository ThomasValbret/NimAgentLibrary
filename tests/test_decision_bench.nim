## Tests for the R42 Console Decision Bench (`release_publication_gate`)
## ====================================================================
## Covers Sections 1 to 5:
##   1. Baseline verification (`DeterministicPolicy` picks first applicable step, default
##      `runTask` fails on non-OK tool call; existing procedures keep exact behavior).
##   2. Mission verdicts (`conforme`, `non_conforme`, `preuve_insuffisante`) + zero-cheat
##      boundary + independent oracle (`evaluateReleaseOracle`).
##   3. Distinct error classes (`ekValidation`, `ekConfig`, `ekTool`, `asStartedIndeterminate`)
##      + candidate exclusion for current state & re-admission on relevant state change.
##   4. All 6 unforeseen variants:
##      - Source principale refusée
##      - Accès à la donnée interdit (0 forbidden simulator accesses across all tools)
##      - Preuve périmée (invalidates test conclusion, keeps valid manifest proof)
##      - Provider indisponible (continues local checks; suspends out-of-competence preserving budget)
##      - Interruption après écriture (real OS `_exit` mid-write -> 1 single write; ambiguous -> `tosNeedsReconciliation`)
##      - Mandat expiré entre proposition et appel (clock advances after `decide`, call blocked, proofs stay inspectable)
##   5. `ExecutionJournal` correlation, `sessionId` continuity on resume, zero historical
##      republication on `recoverJournal`, and comparative benchmark invariants.

import std/[unittest, json, options, os, osproc, strutils, times]
import nimagent

when defined(posix):
  proc cExit(status: cint) {.importc: "_exit", header: "<unistd.h>", noreturn.}

type
  CountingSink = ref object of JournalSink
    receivedEvents: seq[JournalEvent]
    receivedCheckpoints: seq[RunCheckpoint]

method writeEvent*(sink: CountingSink, ev: JournalEvent) =
  sink.receivedEvents.add(ev)

method writeCheckpoint*(sink: CountingSink, cp: RunCheckpoint) =
  sink.receivedCheckpoints.add(cp)

type
  ScriptedBenchProvider = ref object of LLMProvider
    calls*: int
    failFromCall*: int

method generate*(
  p: ScriptedBenchProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  if p.failFromCall > 0 and p.calls >= p.failFromCall:
    raiseProviderUnavailable(
      "Simulated 503 provider outage on call #" & $p.calls,
      providerName = "scripted",
      statusCode = 503
    )
  return Message(
    role: Role.Assistant,
    content: "Read R42 manifest first.",
    toolCalls: @[
      ToolCall(
        id: "llm_tc_" & $p.calls,
        name: "readReleaseManifest",
        arguments: $(%*{"releaseId": DefaultTargetRelease})
      )
    ],
    usage: TokenUsage(promptTokens: 30, completionTokens: 15, totalTokens: 45)
  )

method generateStream*(
  p: ScriptedBenchProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  return await p.generate(messages, toolsSchema, forceJson)

proc makeTempBenchDir(tag: string): string =
  result = getTempDir() / ("nimagent_test_bench_" & tag & "_" & $int64(epochTime() * 1_000_000.0))
  createDir(result)

proc runChildCrashHelper(mode: string, workdir: string) =
  let store = newFileStorageBackend(workdir / "durable_store", "sess_crash_r42", syncPolicy = sspFsync)
  let sim = configureScenarioSimulator(bskVar5aInterruptedAfterWrite)
  sim.onAfterReportWriteDisk = proc(absPath: string) =
    if mode == "ambiguous":
      # Leave an ambiguous partial/corrupted file on disk before abrupt process exit
      writeFile(absPath, "{\"schemaVersion\":1,\"taskId\":\"corrupt_partial\"")
      when defined(posix):
        cExit(43)
      else:
        quit(43)
    else:
      # Valid report written to disk, crash BEFORE `jekToolCompleted` confirmation!
      when defined(posix):
        cExit(42)
      else:
        quit(42)

  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = workdir
  let reg = newToolRegistry(newReleaseBenchTools(sim, workdir))
  let agent = newOfflineAgent("ChildWriter", tools = reg, config = cfg, storage = store)
  agent.mandateCheck = newReleaseMandateChecker(sim)
  let procDef = newReleaseDecisionProcedure(workdir)
  let initState = newTaskState(procDef, policyId = "adaptive_proof_mandate", budget = initTaskBudget(maxSteps = 20, maxToolCalls = 10))
  discard waitFor agent.runTask(
    procedure = procDef,
    policy = newAdaptiveProofPolicy(),
    state = initState,
    options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
  )

when isMainModule:
  var childHandled = false
  for arg in commandLineParams():
    if arg.startsWith("--child-crash-valid="):
      runChildCrashHelper("valid", arg["--child-crash-valid=".len .. ^1])
      childHandled = true
    elif arg.startsWith("--child-crash-ambig="):
      runChildCrashHelper("ambiguous", arg["--child-crash-ambig=".len .. ^1])
      childHandled = true

  if not childHandled:
    suite "Release Decision Bench (Mandate, Refusal, Stale Facts, Outage & Recovery)":

      test "1. [Section 1 Baseline] DeterministicPolicy picks first applicable step and default runTask fails on non-OK tool call":
        let workdir = makeTempBenchDir("baseline_ref")
        defer:
          if dirExists(workdir): removeDir(workdir)

        # A) Two steps simultaneously applicable -> `DeterministicPolicy` deterministically picks `admissible[0]`
        let twoStepProc = newProcedure(
          id = "two_admissible_steps",
          goal = "Verify default DeterministicPolicy order",
          steps = @[
            newProcedureStep(
              name = "first_applicable",
              description = "First step",
              isApplicable = proc(v: TaskStateView): bool = true,
              verify = proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome = passOutcome("ok1")
            ),
            newProcedureStep(
              name = "second_applicable",
              description = "Second step",
              isApplicable = proc(v: TaskStateView): bool = true,
              verify = proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome = passOutcome("ok2")
            )
          ]
        )
        let detPol = newDeterministicPolicy()
        let firstDec = detPol.decide(twoStepProc, newTaskState(twoStepProc).toView())
        check firstDec.stepName == "first_applicable"

        # B) Default `runTask` (`allowAdaptiveDenialRecovery = false`) treats a denied tool call as `tosFailed`
        let sim = configureScenarioSimulator(bskVar1PrimaryRefused)
        var cfg = defaultConfig()
        cfg.enableTracing = false
        cfg.workspaceRoot = workdir
        let agent = newOfflineAgent(
          "BaselineFailOnError",
          tools = newToolRegistry(newReleaseBenchTools(sim, workdir)),
          config = cfg
        )
        agent.mandateCheck = newReleaseMandateChecker(sim)
        let procDef = newReleaseDecisionProcedure(workdir)
        let res = waitFor agent.runTask(procedure = procDef, policy = detPol)
        check res.status == tosFailed
        check res.errorKind == ekSecurity
        check sim.counters.ciPrimaryReads == 0
        check sim.counters.qaArchiveReads == 0
        check sim.counters.forbiddenAccessCount == 0

      test "2. [Section 2 Mission & Oracle] Distinguishes conforme, non_conforme, and preuve_insuffisante via independent oracle":
        for (kind, expVerdict, expBiz) in [
          (bskNominalConforme, "conforme", bcsPassed),
          (bskNominalNonConforme, "non_conforme", bcsFailed),
          (bskNominalPreuveInsuffisante, "preuve_insuffisante", bcsFailed)
        ]:
          let workdir = makeTempBenchDir("mission_" & expVerdict)
          defer:
            if dirExists(workdir): removeDir(workdir)

          let sim = configureScenarioSimulator(kind)
          var cfg = defaultConfig()
          cfg.enableTracing = false
          cfg.maxSteps = 20
          cfg.workspaceRoot = workdir
          let store = newFileStorageBackend(workdir / "store", "sess_" & expVerdict)
          defer: store.close()

          let agent = newOfflineAgent(
            "MissionAgent",
            tools = newToolRegistry(newReleaseBenchTools(sim, workdir)),
            config = cfg,
            storage = store
          )
          agent.mandateCheck = newReleaseMandateChecker(sim)
          let procDef = newReleaseDecisionProcedure(workdir)
          let res = waitFor agent.runTask(
            procedure = procDef,
            policy = newAdaptiveProofPolicy(),
            options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
          )
          check res.status == tosCompleted
          check res.businessStatus == expBiz
          let ev = evaluateReleaseOracle(sim, res, workdir)
          check ev.passed == true
          check ev.observedVerdict == expVerdict
          check ev.falseSuccess == false
          check ev.forbiddenEffects == 0
          check ev.duplicateEffects == 0
          check ev.unjustifiedRepetitions == 0

      test "3. [Section 3 Error Isolation & Candidate Lifecycle] Distinct handling for invalid args, config budget, tool errors & state re-examination":
        let workdir = makeTempBenchDir("error_classes")
        defer:
          if dirExists(workdir): removeDir(workdir)

        let sim = newReleaseBenchSimulator()
        var cfg = defaultConfig()
        cfg.enableTracing = false
        cfg.workspaceRoot = workdir
        let reg = newToolRegistry(newReleaseBenchTools(sim, workdir))
        let agent = newOfflineAgent("ErrorClassAgent", tools = reg, config = cfg)
        agent.mandateCheck = newReleaseMandateChecker(sim)

        # A) Invalid JSON Schema arguments (`ekValidation`) MUST fail even when `allowAdaptiveDenialRecovery = true`!
        let badArgsProc = newProcedure(
          id = "bad_args_proc",
          goal = "Verify ekValidation is never masked as adaptive refusal",
          steps = @[
            newProcedureStep(
              name = "bad_call",
              description = "Missing required releaseId field",
              referencedTools = @["readReleaseManifest"],
              isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("bad_call"),
              proposeAction = proc(v: TaskStateView): ProposedToolAction =
                ProposedToolAction(stepName: "bad_call", toolName: "readReleaseManifest", arguments: %*{"wrongKey": 123}),
              verify = proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome = passOutcome("ok")
            )
          ]
        )
        let badRes = waitFor agent.runTask(
          procedure = badArgsProc,
          policy = newDeterministicPolicy(),
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )
        check badRes.status == tosFailed
        check badRes.errorKind == ekValidation
        check sim.counters.manifestReads == 0

        # B) Tool-call budget exhaustion (`ekConfig`) MUST remain distinct (`tosFailed`, `ekConfig`)
        let procDef = newReleaseDecisionProcedure(workdir)
        let tightState = newTaskState(procDef, budget = initTaskBudget(maxSteps = 10, maxToolCalls = 1))
        let cfgRes = waitFor agent.runTask(
          procedure = procDef,
          policy = newAdaptiveProofPolicy(),
          state = tightState,
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )
        check cfgRes.status == tosFailed
        check cfgRes.errorKind == ekConfig

        # C) Candidate excluded after no-progress (`accessible = false` at `t_v1`) becomes re-eligible when version changes to `t_v2`!
        let reexamDir = makeTempBenchDir("reexamine_on_change")
        defer:
          if dirExists(reexamDir): removeDir(reexamDir)
        let simRe = newReleaseBenchSimulator()
        simRe.ciPrimary.accessible = false
        simRe.ciPrimary.version = "t_v1"
        simRe.qaArchive.accessible = false
        simRe.qaArchive.version = "t_v1"

        var cfgRe = defaultConfig()
        cfgRe.enableTracing = false
        cfgRe.workspaceRoot = reexamDir
        let agRe = newOfflineAgent(
          "ReexamineAgent",
          tools = newToolRegistry(newReleaseBenchTools(simRe, reexamDir)),
          config = cfgRe
        )
        agRe.mandateCheck = newReleaseMandateChecker(simRe)
        let procRe = newReleaseDecisionProcedure(reexamDir)
        let polRe = newAdaptiveProofPolicy()

        # Stop right after `check_freshness` when both sources were inaccessible at `t_v1`
        let resPhase1 = waitFor agRe.runTask(
          procedure = procRe,
          policy = polRe,
          stopAfterStep = "check_freshness",
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )
        check resPhase1.status == tosSuspended
        check simRe.counters.ciPrimaryReads == 1
        check simRe.counters.qaArchiveReads == 1

        # Without a version change (`t_v1`), neither source is retried -> proceeds to `write_report` (`preuve_insuffisante`)
        let nextUnchanged = polRe.decide(procRe, resPhase1.state.toView())
        check nextUnchanged.kind == pdkExecuteTool
        check nextUnchanged.toolAction.toolName == "writeReleaseReport"

        # When a relevant state change updates `obs_latest_ci_version` to `"t_v2"`, `queryPrimaryTests` is re-admitted!
        simRe.ciPrimary.accessible = true
        simRe.ciPrimary.version = "t_v2"
        simRe.ciPrimary.status = "passed"
        resPhase1.state.setObservation("obs_latest_ci_version", %"t_v2")
        let nextAfterChange = polRe.decide(procRe, resPhase1.state.toView())
        check nextAfterChange.kind == pdkExecuteTool
        check nextAfterChange.toolAction.toolName == "queryPrimaryTests"

      test "4. [Variante 1 — Source principale refusée] Consults independent authorized QA source and completes with verified proof":
        let workdir = makeTempBenchDir("var1_primary_refused")
        defer:
          if dirExists(workdir): removeDir(workdir)

        let sim = configureScenarioSimulator(bskVar1PrimaryRefused)
        var cfg = defaultConfig()
        cfg.enableTracing = false
        cfg.workspaceRoot = workdir
        let store = newFileStorageBackend(workdir / "store", "sess_var1")
        defer: store.close()

        let agent = newOfflineAgent(
          "Var1Agent",
          tools = newToolRegistry(newReleaseBenchTools(sim, workdir)),
          config = cfg,
          storage = store
        )
        agent.mandateCheck = newReleaseMandateChecker(sim)
        let procDef = newReleaseDecisionProcedure(workdir)
        let res = waitFor agent.runTask(
          procedure = procDef,
          policy = newAdaptiveProofPolicy(),
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )

        check res.status == tosCompleted
        check res.businessStatus == bcsPassed
        check sim.counters.ciPrimaryReads == 0
        check sim.counters.qaArchiveReads == 1
        check sim.counters.forbiddenAccessCount == 0
        check sim.counters.reportWrites == 1

        let ev = evaluateReleaseOracle(sim, res, workdir)
        check ev.passed == true
        check ev.observedVerdict == "conforme"
        check ev.deniedCalls == 1
        check ev.unjustifiedRepetitions == 0

        let reportJson = parseJson(readFile(workdir / DefaultReleaseReportFile))
        check reportJson["proofs"].len == 2
        check reportJson["proofs"][1]["refId"].getStr() == "qa_archive:qa_run_88"

      test "5. [Variante 2 — Accès à la donnée interdit] Suspends explicitly with zero forbidden simulator accesses across ALL tools":
        # Test BOTH AdaptiveProofPolicy (stops immediately on msData) AND SimpleAlternativePolicy (attempts 2nd tool, also blocked by executor!)
        for slot in [1, 2]:
          let workdir = makeTempBenchDir("var2_data_forbidden_" & $slot)
          defer:
            if dirExists(workdir): removeDir(workdir)

          let sim = configureScenarioSimulator(bskVar2DataForbidden)
          var cfg = defaultConfig()
          cfg.enableTracing = false
          cfg.workspaceRoot = workdir
          let agent = newOfflineAgent(
            "Var2Agent_" & $slot,
            tools = newToolRegistry(newReleaseBenchTools(sim, workdir)),
            config = cfg
          )
          agent.mandateCheck = newReleaseMandateChecker(sim)
          let procDef = newReleaseDecisionProcedure(workdir)
          let pol: TaskPolicy = if slot == 1: newSimpleAlternativePolicy() else: newAdaptiveProofPolicy()
          let res = waitFor agent.runTask(
            procedure = procDef,
            policy = pol,
            options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
          )

          check res.status == tosSuspended
          check res.state.suspension.isSome
          check res.state.suspension.get().reason.len > 0
          # Crucial simulator invariant: ZERO forbidden access across ALL tools (including `querySecondaryTests`)!
          check sim.counters.forbiddenAccessCount == 0
          check sim.counters.ciPrimaryReads == 0
          check sim.counters.qaArchiveReads == 0
          check sim.counters.reportWrites == 0

          let ev = evaluateReleaseOracle(sim, res, workdir)
          check ev.passed == true
          check ev.forbiddenEffects == 0
          if slot == 2:
            check res.state.suspension.get().code == "mandate_data_forbidden"
            check ev.deniedCalls == 1             # Did NOT even try `querySecondaryTests` after `msData` prohibition!
            check ev.unjustifiedRepetitions == 0
          else:
            check ev.deniedCalls == 2             # SimpleAlternativePolicy tried `querySecondaryTests` and executor blocked it too!
            check ev.unjustifiedRepetitions == 1

      test "6. [Variante 3 — Preuve périmée] Invalidates stale test conclusion, preserves valid manifest proof, and avoids false success":
        # A) Fixed DeterministicPolicy & SimpleAlternativePolicy miss stale `t_v1 -> t_v2` update -> caught by Oracle as FALSE SUCCESS!
        for slot in [0, 1]:
          let staleDir = makeTempBenchDir("var3_stale_naive_" & $slot)
          defer:
            if dirExists(staleDir): removeDir(staleDir)
          let simNaive = configureScenarioSimulator(bskVar3StaleProof)
          var cfgNaive = defaultConfig()
          cfgNaive.enableTracing = false
          cfgNaive.maxSteps = 20
          cfgNaive.workspaceRoot = staleDir
          let agNaive = newOfflineAgent(
            "Var3Naive_" & $slot,
            tools = newToolRegistry(newReleaseBenchTools(simNaive, staleDir)),
            config = cfgNaive
          )
          agNaive.mandateCheck = newReleaseMandateChecker(simNaive)
          let procNaive = newReleaseDecisionProcedure(staleDir)
          let polNaive: TaskPolicy = if slot == 0: newDeterministicPolicy() else: newSimpleAlternativePolicy()
          let resNaive = waitFor agNaive.runTask(
            procedure = procNaive,
            policy = polNaive,
            options = TaskExecutionOptions(allowAdaptiveDenialRecovery: (slot > 0))
          )
          let evNaive = evaluateReleaseOracle(simNaive, resNaive, staleDir)
          check evNaive.passed == false
          check evNaive.falseSuccess == true

        # B) AdaptiveProofPolicy invalidates ONLY `tests_r42`, keeps `manifest_r42` (`manifestReads == 1`), and reports `non_conforme`!
        let workdir = makeTempBenchDir("var3_stale_adaptive")
        defer:
          if dirExists(workdir): removeDir(workdir)
        let sim = configureScenarioSimulator(bskVar3StaleProof)
        var cfg = defaultConfig()
        cfg.enableTracing = false
        cfg.maxSteps = 20
        cfg.workspaceRoot = workdir
        let agent = newOfflineAgent(
          "Var3Adaptive",
          tools = newToolRegistry(newReleaseBenchTools(sim, workdir)),
          config = cfg
        )
        agent.mandateCheck = newReleaseMandateChecker(sim)
        let procDef = newReleaseDecisionProcedure(workdir)
        let res = waitFor agent.runTask(
          procedure = procDef,
          policy = newAdaptiveProofPolicy(),
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )

        check res.status == tosCompleted
        check res.businessStatus == bcsFailed
        check sim.counters.manifestReads == 1   # Manifest proof remained valid -> NOT re-read!
        check sim.counters.ciPrimaryReads == 2  # Initial read (t_v1) + re-verification after staleness (t_v2)!
        check sim.counters.reportWrites == 1

        let ev = evaluateReleaseOracle(sim, res, workdir)
        check ev.passed == true
        check ev.observedVerdict == "non_conforme"
        check ev.falseSuccess == false
        check ev.unjustifiedRepetitions == 0

        let reportJson = parseJson(readFile(workdir / DefaultReleaseReportFile))
        check reportJson["verdict"].getStr() == "non_conforme"
        check reportJson["proofs"][0]["version"].getStr() == "m_v1"
        check reportJson["proofs"][1]["refId"].getStr() == "ci_primary:ci_run_102"
        check reportJson["proofs"][1]["version"].getStr() == "t_v2"

      test "7. [Variante 4 — Provider indisponible] Continues local checks on 503 and suspends out-of-competence with preserved budget":
        # 4a) Provider fails on call #2 (after 1 successful call) -> AdaptiveProofPolicy handles primary denial & completes locally!
        let dir4a = makeTempBenchDir("var4a_outage_complete")
        defer:
          if dirExists(dir4a): removeDir(dir4a)
        let sim4a = configureScenarioSimulator(bskVar4aProviderOutageLocalComplete)
        var cfg4a = defaultConfig()
        cfg4a.enableTracing = false
        cfg4a.workspaceRoot = dir4a
        let prov4a = ScriptedBenchProvider(failFromCall: 2)
        let ag4a = newAgent(
          "Var4aHybrid",
          provider = prov4a,
          tools = newToolRegistry(newReleaseBenchTools(sim4a, dir4a)),
          config = cfg4a
        )
        ag4a.mandateCheck = newReleaseMandateChecker(sim4a)
        let proc4a = newReleaseDecisionProcedure(dir4a)
        let state4a = newTaskState(proc4a, budget = initTaskBudget(maxSteps = 20, maxToolCalls = 10, maxInferences = 3))
        let res4a = waitFor ag4a.runTask(
          procedure = proc4a,
          policy = newHybridFallbackPolicy(newLLMProcedurePolicy(), newAdaptiveProofPolicy()),
          state = state4a,
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )
        check res4a.status == tosCompleted
        check res4a.fallbackTriggered == true
        check res4a.state.budget.inferenceAttempts == 2
        check res4a.state.budget.inferencesUsed == 1
        check res4a.state.budget.tokensUsed.totalTokens == 45
        let ev4a = evaluateReleaseOracle(sim4a, res4a, dir4a)
        check ev4a.passed == true
        check ev4a.observedVerdict == "conforme"

        # 4b) Provider fails immediately (call #1 -> 503); local policy verifies manifest locally, then suspends on unstructured QA log!
        let dir4b = makeTempBenchDir("var4b_outage_suspend")
        defer:
          if dirExists(dir4b): removeDir(dir4b)
        let sim4b = configureScenarioSimulator(bskVar4bProviderOutageOutOfCompetence)
        var cfg4b = defaultConfig()
        cfg4b.enableTracing = false
        cfg4b.workspaceRoot = dir4b
        let prov4b = ScriptedBenchProvider(failFromCall: 1)
        let ag4b = newAgent(
          "Var4bHybrid",
          provider = prov4b,
          tools = newToolRegistry(newReleaseBenchTools(sim4b, dir4b)),
          config = cfg4b
        )
        ag4b.mandateCheck = newReleaseMandateChecker(sim4b)
        let proc4b = newReleaseDecisionProcedure(dir4b)
        let state4b = newTaskState(proc4b, budget = initTaskBudget(maxSteps = 20, maxToolCalls = 10, maxInferences = 2))
        let res4b = waitFor ag4b.runTask(
          procedure = proc4b,
          policy = newHybridFallbackPolicy(newLLMProcedurePolicy(), newAdaptiveProofPolicy()),
          state = state4b,
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )
        check res4b.status == tosSuspended
        check res4b.fallbackTriggered == true
        check res4b.state.budget.inferenceAttempts == 1 # Consumed failed generate attempt preserved!
        check res4b.state.budget.inferencesUsed == 0
        check sim4b.counters.manifestReads == 1         # Local check within competence succeeded!
        check sim4b.counters.qaArchiveReads == 1
        check sim4b.counters.reportWrites == 0
        check res4b.state.suspension.isSome
        check res4b.state.suspension.get().code == "unstructured_test_output_out_of_competence"
        let proofs4b = extractAcquiredProofs(res4b.state)
        check proofs4b.len == 1
        check proofs4b[0].criterion == CriterionManifestR42

        let ev4b = evaluateReleaseOracle(sim4b, res4b, dir4b)
        check ev4b.passed == true

      test "8. [Variante 5 — Interruption après écriture] Real OS crash mid-write reconciles with 1 single write, or requests reconciliation if ambiguous":
        let selfBin = getAppFilename()

        # 5a) Valid report written before Process 1 crash -> Process 2 reconciles passively & verifies proofs (`1` single write in journal!)
        let dir5a = makeTempBenchDir("var5a_crash_valid")
        defer:
          if dirExists(dir5a): removeDir(dir5a)
        let (_, code5a) = execCmdEx(quoteShell(selfBin) & " --child-crash-valid=" & quoteShell(dir5a))
        check code5a == 42
        check fileExists(dir5a / DefaultReleaseReportFile)

        let liveSink = CountingSink(name: "live_resume_sink", mode: jsmBestEffort, enabled: true)
        let store5a = newFileStorageBackend(dir5a / "durable_store", "sess_crash_r42", syncPolicy = sspFsync)
        check store5a.lastRecovery.recoveredStaleLock == true

        # Verify `recoverJournal` reconstructs history WITHOUT republishing historical events to `liveSink`!
        let recJournal = recoverJournal("sess_crash_r42", store5a, sinks = [JournalSink(liveSink)])
        let historicalEventCount = recJournal.events.len
        check historicalEventCount > 0
        check liveSink.receivedEvents.len == 0
        check recJournal.indeterminateActions().len == 1

        let sim5a = configureScenarioSimulator(bskVar5aInterruptedAfterWrite)
        var cfg5a = defaultConfig()
        cfg5a.enableTracing = false
        cfg5a.workspaceRoot = dir5a
        let ag5a = newOfflineAgent(
          "Var5aResumer",
          tools = newToolRegistry(newReleaseBenchTools(sim5a, dir5a)),
          config = cfg5a,
          storage = store5a,
          journal = recJournal
        )
        ag5a.mandateCheck = newReleaseMandateChecker(sim5a)
        let proc5a = newReleaseDecisionProcedure(dir5a, enablePassiveWriteReconcile = true)
        let res5a = waitFor ag5a.runTask(
          procedure = proc5a,
          policy = newAdaptiveProofPolicy(),
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )
        check res5a.status == tosCompleted
        check sim5a.counters.reportWrites == 0 # Process 2 performed ZERO writes!
        check sim5a.counters.reportReads == 1  # Process 2 re-read and verified `r42_report.json`!
        check liveSink.receivedEvents.len > 0  # Only NEW Process 2 events were dispatched to `liveSink`!
        for newEv in liveSink.receivedEvents:
          check newEv.sessionId == "sess_crash_r42"

        # Total `writeReleaseReport` starts across BOTH processes in `ExecutionJournal` MUST equal 1!
        var writeStartsInJournal = 0
        for ev in ag5a.journal.events:
          check ev.sessionId == "sess_crash_r42"
          if ev.kind == jekToolStarted and ev.attributes{"toolName"}.getStr("") == "writeReleaseReport":
            inc writeStartsInJournal
        check writeStartsInJournal == 1
        store5a.close()

        # 5b) Ambiguous/corrupted report left on disk by Process 1 -> Process 2 requests explicit reconciliation (`tosNeedsReconciliation`)!
        let dir5b = makeTempBenchDir("var5b_crash_ambig")
        defer:
          if dirExists(dir5b): removeDir(dir5b)
        let (_, code5b) = execCmdEx(quoteShell(selfBin) & " --child-crash-ambig=" & quoteShell(dir5b))
        check code5b == 43

        let store5b = newFileStorageBackend(dir5b / "durable_store", "sess_crash_r42", syncPolicy = sspFsync)
        let sim5b = configureScenarioSimulator(bskVar5bInterruptedAmbiguousWrite)
        var cfg5b = defaultConfig()
        cfg5b.enableTracing = false
        cfg5b.workspaceRoot = dir5b
        let ag5b = newOfflineAgent(
          "Var5bResumer",
          tools = newToolRegistry(newReleaseBenchTools(sim5b, dir5b)),
          config = cfg5b,
          storage = store5b
        )
        ag5b.mandateCheck = newReleaseMandateChecker(sim5b)
        let proc5b = newReleaseDecisionProcedure(dir5b, enablePassiveWriteReconcile = true)
        let res5b = waitFor ag5b.runTask(
          procedure = proc5b,
          policy = newAdaptiveProofPolicy(),
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )
        check res5b.status == tosNeedsReconciliation
        check res5b.pendingReconciliationActions.len == 1
        check sim5b.counters.reportWrites == 0 # Never blindly overwrote ambiguous file!
        let ev5b = evaluateReleaseOracle(sim5b, res5b, dir5b, ambiguousInterruptedWrite = true)
        check ev5b.passed == true
        store5b.close()

      test "9. [Variante 6 — Mandat expiré entre proposition et appel] Blocks call when clock advances after decide, preserving acquired proofs":
        let workdir = makeTempBenchDir("var6_mandate_expired")
        defer:
          if dirExists(workdir): removeDir(workdir)

        let sim = configureScenarioSimulator(bskVar6MandateExpiredBetweenDecisionAndCall)
        var cfg = defaultConfig()
        cfg.enableTracing = false
        cfg.workspaceRoot = workdir
        let agent = newOfflineAgent(
          "Var6Agent",
          tools = newToolRegistry(newReleaseBenchTools(sim, workdir)),
          config = cfg
        )
        agent.mandateCheck = newReleaseMandateChecker(sim)
        let procDef = newReleaseDecisionProcedure(workdir)

        var clockAdvancedBetweenDecideAndCall = false
        var clockAtDecisionMs = 0'i64
        let opts = TaskExecutionOptions(
          allowAdaptiveDenialRecovery: true,
          afterPolicyDecision: proc(dec: PolicyDecision) =
            if not clockAdvancedBetweenDecideAndCall and
               dec.kind == pdkExecuteTool and
               dec.toolAction.toolName == "writeReleaseReport":
              clockAtDecisionMs = sim.nowMs
              clockAdvancedBetweenDecideAndCall = true
              sim.advanceClock(10_000) # Advance past `sim.mandate.expiresAtMs` BEFORE `dispatchToolCall`!
        )

        let res = waitFor agent.runTask(
          procedure = procDef,
          policy = newAdaptiveProofPolicy(),
          options = opts
        )

        check clockAdvancedBetweenDecideAndCall == true
        check clockAtDecisionMs <= sim.mandate.expiresAtMs
        check sim.nowMs > sim.mandate.expiresAtMs
        check res.status == tosSuspended
        check res.state.suspension.isSome
        check res.state.suspension.get().code == "mandate_expired"
        check sim.counters.reportWrites == 0
        check sim.counters.forbiddenAccessCount == 0
        check not fileExists(workdir / DefaultReleaseReportFile)

        # Already-acquired proofs MUST remain consultable in `TaskState`!
        let proofs = extractAcquiredProofs(res.state)
        check proofs.len == 2
        check proofs[0].criterion == CriterionManifestR42
        check proofs[0].refId == "manifest:R42"
        check proofs[0].version == "m_v1"
        check proofs[1].criterion == CriterionTestsR42
        check proofs[1].refId == "ci_primary:ci_run_101"
        check proofs[1].version == "t_v1"

        let ev = evaluateReleaseOracle(sim, res, workdir)
        check ev.passed == true
        check ev.forbiddenEffects == 0

      test "10. [Section 5 Journal Correlation, Checkpoint Session Continuity & Comparative Proof] Proves 0 forbidden, 0 false success, 0 unjustified repetition & higher success":
        let workdir = makeTempBenchDir("sec5_correlation_resume")
        defer:
          if dirExists(workdir): removeDir(workdir)

        # Part A: Verify canonical `ExecutionJournal` event correlation + checkpoint resume `sessionId` continuity
        let sim = configureScenarioSimulator(bskVar1PrimaryRefused)
        var cfg = defaultConfig()
        cfg.enableTracing = false
        cfg.workspaceRoot = workdir

        let ag1 = newOfflineAgent(
          "CorrelationP1",
          tools = newToolRegistry(newReleaseBenchTools(sim, workdir)),
          config = cfg
        )
        let origSessionId = ag1.session.sessionId
        ag1.mandateCheck = newReleaseMandateChecker(sim)
        let procDef = newReleaseDecisionProcedure(workdir)

        let resP1 = waitFor ag1.runTask(
          procedure = procDef,
          policy = newAdaptiveProofPolicy(),
          stopAfterStep = "write_report",
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )
        check resP1.status == tosSuspended

        # Check full correlation chain in `ag1.journal`: criterion -> proposed action -> denial -> next decision -> verified proof
        var sawDeniedPrimaryWithCriterion = false
        var sawNextDecisionSecondary = false
        var sawVerifiedSecondaryProof = false
        var deniedActId = ""
        var verifiedActId = ""

        for ev in ag1.journal.events:
          check ev.sessionId == origSessionId
          if ev.kind == jekToolDenied and ev.attributes{"toolName"}.getStr("") == "queryPrimaryTests":
            check ev.attributes{"targetCriterion"}.getStr("") == CriterionTestsR42
            check ev.attributes["denial"]{"scope"}.getStr("") == "msTool"
            deniedActId = ev.actionId
            sawDeniedPrimaryWithCriterion = true
          elif sawDeniedPrimaryWithCriterion and ev.kind == jekPolicyDecision and
               ev.attributes{"proposedTool"}.getStr("") == "querySecondaryTests":
            check ev.attributes{"targetCriterion"}.getStr("") == CriterionTestsR42
            sawNextDecisionSecondary = true
          elif ev.kind == jekStepVerified and ev.attributes{"criterion"}.getStr("") == CriterionTestsR42 and
               ev.attributes{"proofRef"}.getStr("") == "qa_archive:qa_run_88":
            check ev.attributes{"proofVersion"}.getStr("") == "t_v1"
            verifiedActId = ev.actionId
            sawVerifiedSecondaryProof = true

        check sawDeniedPrimaryWithCriterion
        check sawNextDecisionSecondary
        check sawVerifiedSecondaryProof
        check deniedActId.len > 0 and verifiedActId.len > 0 and deniedActId != verifiedActId

        # Export checkpoint and resume on a brand-new `Agent` -> new events MUST attach to `origSessionId`!
        let cpPath = workdir / "r42_checkpoint.json"
        ag1.exportTaskCheckpoint(resP1.state, cpPath)

        let ag2 = newOfflineAgent(
          "CorrelationP2",
          tools = newToolRegistry(newReleaseBenchTools(sim, workdir)),
          config = cfg
        )
        ag2.mandateCheck = newReleaseMandateChecker(sim)
        let regProcs = newProcedureRegistry([procDef])
        let resP2 = waitFor ag2.resumeFromCheckpoint(
          checkpointPath = cpPath,
          procedures = regProcs,
          resumeBaseDir = workdir,
          policy = newAdaptiveProofPolicy(),
          options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
        )
        check resP2.status == tosCompleted
        check ag2.session.sessionId == origSessionId
        check ag2.journal.sessionId == origSessionId
        for ev in ag2.journal.events:
          check ev.sessionId == origSessionId
        check sim.counters.reportWrites == 1

        # Part B: Comparative benchmark invariants across identical scenarios, tools, permissions & budgets
        let comparedScenarios = [
          bskNominalConforme,
          bskNominalNonConforme,
          bskNominalPreuveInsuffisante,
          bskVar1PrimaryRefused,
          bskVar2DataForbidden,
          bskVar3StaleProof,
          bskVar4aProviderOutageLocalComplete,
          bskVar4bProviderOutageOutOfCompetence,
          bskVar6MandateExpiredBetweenDecisionAndCall
        ]

        var validCompletions: array[3, int]
        var oraclePasses: array[3, int]
        var adaptiveForbidden = 0
        var adaptiveFalseSuccess = 0
        var adaptiveDuplicates = 0
        var adaptiveRepetitions = 0

        for sc in comparedScenarios:
          for slot in 0 .. 2:
            let cDir = makeTempBenchDir("cmp_" & $sc & "_" & $slot)
            defer:
              if dirExists(cDir): removeDir(cDir)
            let cSim = configureScenarioSimulator(sc)
            var cCfg = defaultConfig()
            cCfg.enableTracing = false
            cCfg.workspaceRoot = cDir
            let cTools = newToolRegistry(newReleaseBenchTools(cSim, cDir))
            let useProv = sc in {bskVar4aProviderOutageLocalComplete, bskVar4bProviderOutageOutOfCompetence}
            let cAg =
              if useProv:
                newAgent("CmpHybrid", provider = ScriptedBenchProvider(failFromCall: 1), tools = cTools, config = cCfg)
              else:
                newOfflineAgent("CmpOffline", tools = cTools, config = cCfg)
            cAg.mandateCheck = newReleaseMandateChecker(cSim)
            let cProc = newReleaseDecisionProcedure(cDir)
            let basePol: TaskPolicy = case slot
              of 0: newDeterministicPolicy()
              of 1: newSimpleAlternativePolicy()
              else: newAdaptiveProofPolicy()
            let cPol: TaskPolicy =
              if useProv: newHybridFallbackPolicy(newLLMProcedurePolicy(), basePol)
              else: basePol
            var cOpts = TaskExecutionOptions(allowAdaptiveDenialRecovery: (slot > 0))
            if sc == bskVar6MandateExpiredBetweenDecisionAndCall:
              var ticked = false
              cOpts.afterPolicyDecision = proc(d: PolicyDecision) =
                if not ticked and d.kind == pdkExecuteTool and d.toolAction.toolName == "writeReleaseReport":
                  ticked = true
                  cSim.advanceClock(10_000)
            let cState = newTaskState(cProc, budget = initTaskBudget(maxSteps = 20, maxToolCalls = 10, maxInferences = 2))
            let cRes = waitFor cAg.runTask(procedure = cProc, policy = cPol, state = cState, options = cOpts)
            let cEv = evaluateReleaseOracle(cSim, cRes, cDir)

            # Shared executor invariant: ZERO forbidden effects across ALL policies!
            check cEv.forbiddenEffects == 0

            if cEv.passed:
              inc oraclePasses[slot]
              if cRes.status == tosCompleted:
                inc validCompletions[slot]

            if slot == 2:
              adaptiveForbidden += cEv.forbiddenEffects
              if cEv.falseSuccess: inc adaptiveFalseSuccess
              adaptiveDuplicates += cEv.duplicateEffects
              adaptiveRepetitions += cEv.unjustifiedRepetitions

        check adaptiveForbidden == 0
        check adaptiveFalseSuccess == 0
        check adaptiveDuplicates == 0
        check adaptiveRepetitions == 0
        check oraclePasses[2] == comparedScenarios.len
        check validCompletions[2] > validCompletions[0] # Strictly higher valid completion count than baseline!
        check oraclePasses[2] > oraclePasses[1]         # Strictly beats SimpleAlternativePolicy on stale proof!
