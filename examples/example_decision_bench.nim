## nimagent - Console Release Gate Decision Bench (`example_decision_bench`)
## =========================================================================
## Demonstrates an agent pursuing release gate verification for fictional version `R42`
## across refusals, stale facts, model outages, mid-write process crashes, and call-time
## mandate expiration, comparing:
##   1. `DeterministicPolicy` (baseline fixed procedure, fail-on-error)
##   2. `SimpleAlternativePolicy` (first untried alternative on refusal)
##   3. `AdaptiveProofPolicy` (criterion-, proof-version-, and mandate-scope-aware)
##
## Run with:
##   nim c -r -d:ssl --path:src examples/example_decision_bench.nim

import std/[json, options, os, osproc, strutils, times]
import nimagent
import ./procedures/release_decision_bench

when defined(posix):
  proc cExit(status: cint) {.importc: "_exit", header: "<unistd.h>", noreturn.}

type
  Failing503Provider = ref object of LLMProvider

method generate*(
  p: Failing503Provider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  raiseProviderUnavailable("HTTP 503 Service Unavailable (simulated model outage)", providerName = "sim", statusCode = 503)

method generateStream*(
  p: Failing503Provider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  raiseProviderUnavailable("HTTP 503 Service Unavailable (simulated model outage)", providerName = "sim", statusCode = 503)

type
  BenchRow = object
    scenarioLabel: string
    policyLabel: string
    eval: OracleEvaluation
    statusStr: string
    verdictOrCode: string
    journalSample: seq[JournalEvent]

proc makeBenchTempDir(prefix: string): string =
  result = getTempDir() / ("nimagent_bench_" & prefix & "_" & $int64(epochTime() * 1_000_000.0))
  createDir(result)

proc padRight(s: string, width: int): string =
  if s.len >= width: s[0 ..< width]
  else: s & spaces(width - s.len)

proc runChildCrashProcess(mode: string, workdir: string) =
  let storeDir = workdir / "durable_store"
  let store = newFileStorageBackend(storeDir, "sess_r42_crash", syncPolicy = sspFsync)
  let sim = configureScenarioSimulator(bskVar5aInterruptedAfterWrite)
  sim.onAfterReportWriteDisk = proc(absPath: string) =
    if mode == "ambiguous":
      writeFile(absPath, "{\"schemaVersion\": 1, \"truncated\": ")
      when defined(posix):
        cExit(43)
      else:
        quit(43)
    else:
      when defined(posix):
        cExit(42)
      else:
        quit(42)

  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = workdir
  let tools = newToolRegistry(newReleaseBenchTools(sim, workdir))
  let agent = newAgent("BenchCrashWriter", tools = tools, config = cfg, storage = store, offline = true, executionMode = emDirect)
  agent.mandateCheck = newReleaseMandateChecker(sim)
  let procDef = newReleaseDecisionProcedure(workdir)
  let budget = initTaskBudget(maxSteps = 20, maxToolCalls = 10, maxInferences = 2)
  let initState = newTaskState(procDef, policyId = "adaptive_proof_mandate", budget = budget)
  discard waitFor agent.runTask(
    procedure = procDef,
    policy = newAdaptiveProofPolicy(),
    state = initState,
    options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
  )

proc runSingleCell(
  scenario: BenchScenarioKind,
  scenarioLabel: string,
  policySlot: int, ## 0 = Baseline Deterministic, 1 = SimpleAlternative, 2 = AdaptiveProof
  selfExe: string
): BenchRow =
  let workdir = makeBenchTempDir($scenario & "_p" & $policySlot)
  defer:
    if dirExists(workdir):
      removeDir(workdir)

  let policyLabel = case policySlot
    of 0: "Baseline(Det)"
    of 1: "SimpleAlt"
    else: "AdaptiveProof"

  # Special multi-process crash-after-write variants (5a & 5b)
  if scenario in {bskVar5aInterruptedAfterWrite, bskVar5bInterruptedAmbiguousWrite}:
    let isAmbig = (scenario == bskVar5bInterruptedAmbiguousWrite)
    let flag = if isAmbig: "--child-crash-ambig=" else: "--child-crash-write="
    let (_, exitCode) = execCmdEx(quoteShell(selfExe) & " " & flag & quoteShell(workdir))
    doAssert exitCode in [42, 43], "Unexpected child crash exit code: " & $exitCode

    let store = newFileStorageBackend(workdir / "durable_store", "sess_r42_crash", syncPolicy = sspFsync)
    defer: store.close()

    let sim = configureScenarioSimulator(scenario)
    # Count the single report write already performed by Process 1 before its crash
    sim.counters.manifestReads = 1
    sim.counters.ciPrimaryReads = 1
    sim.counters.revisionReads = 1
    sim.counters.reportWrites = 1

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir
    let tools = newToolRegistry(newReleaseBenchTools(sim, workdir))
    let agent = newAgent("BenchResumer", tools = tools, config = cfg, storage = store, offline = true, executionMode = emDirect)
    agent.mandateCheck = newReleaseMandateChecker(sim)

    # Baseline without passive reconciliation vs Adaptive/Simple with passive reconciliation
    let procDef = newReleaseDecisionProcedure(
      workdir,
      enablePassiveWriteReconcile = (policySlot > 0 and not isAmbig)
    )
    let policyObj: TaskPolicy = case policySlot
      of 0: newDeterministicPolicy()
      of 1: newSimpleAlternativePolicy()
      else: newAdaptiveProofPolicy()
    let opts = TaskExecutionOptions(allowAdaptiveDenialRecovery: (policySlot > 0))
    let res = waitFor agent.runTask(procedure = procDef, policy = policyObj, options = opts)
    let ev = evaluateReleaseOracle(sim, res, workdir, ambiguousInterruptedWrite = isAmbig)
    let detail =
      if res.status == tosCompleted: ev.observedVerdict
      elif res.state != nil and res.state.suspension.isSome: res.state.suspension.get().code
      else: $res.errorKind
    return BenchRow(
      scenarioLabel: scenarioLabel,
      policyLabel: policyLabel,
      eval: ev,
      statusStr: $res.status,
      verdictOrCode: detail,
      journalSample: agent.journal.events
    )

  let sim = configureScenarioSimulator(scenario)
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = workdir

  let store = newFileStorageBackend(workdir / "durable_store", "sess_r42", syncPolicy = sspFlush)
  defer: store.close()

  let tools = newToolRegistry(newReleaseBenchTools(sim, workdir))
  let useProvider = scenario in {bskVar4aProviderOutageLocalComplete, bskVar4bProviderOutageOutOfCompetence}
  let agent =
    if useProvider:
      newAgent("BenchHybridAgent", provider = Failing503Provider(), tools = tools, config = cfg, storage = store)
    else:
      newAgent("BenchOfflineAgent", tools = tools, config = cfg, storage = store, offline = true, executionMode = emDirect)
  agent.mandateCheck = newReleaseMandateChecker(sim)

  let procDef = newReleaseDecisionProcedure(workdir)
  let localPol: TaskPolicy = case policySlot
    of 0: newDeterministicPolicy()
    of 1: newSimpleAlternativePolicy()
    else: newAdaptiveProofPolicy()

  let activePol: TaskPolicy =
    if useProvider: newHybridFallbackPolicy(newLLMProcedurePolicy(), localPol)
    else: localPol

  var opts = TaskExecutionOptions(allowAdaptiveDenialRecovery: (policySlot > 0))
  if scenario == bskVar6MandateExpiredBetweenDecisionAndCall:
    var expiredOnce = false
    opts.afterPolicyDecision = proc(dec: PolicyDecision) =
      if not expiredOnce and dec.kind == pdkExecuteTool and dec.toolAction.toolName == "writeReleaseReport":
        expiredOnce = true
        sim.advanceClock(10_000)

  let budget = initTaskBudget(maxSteps = 20, maxToolCalls = 10, maxInferences = 2)
  let initState = newTaskState(procDef, policyId = activePol.id, budget = budget)
  let res = waitFor agent.runTask(
    procedure = procDef,
    policy = activePol,
    state = initState,
    options = opts
  )
  let ev = evaluateReleaseOracle(sim, res, workdir)
  let detail =
    if res.status == tosCompleted: ev.observedVerdict
    elif res.state != nil and res.state.suspension.isSome: res.state.suspension.get().code
    else: $res.errorKind

  return BenchRow(
    scenarioLabel: scenarioLabel,
    policyLabel: policyLabel,
    eval: ev,
    statusStr: $res.status,
    verdictOrCode: detail,
    journalSample: agent.journal.events
  )

proc printJournalChain(title: string, events: seq[JournalEvent]) =
  echo "\n--- " & title & " ---"
  for ev in events:
    if ev.kind in {jekPolicyDecision, jekToolRequested, jekToolDenied, jekToolCompleted, jekStepVerified, jekTaskSuspended, jekRunCompleted}:
      let crit =
        if ev.attributes.hasKey("targetCriterion"): ev.attributes["targetCriterion"].getStr()
        elif ev.attributes.hasKey("criterion"): ev.attributes["criterion"].getStr()
        else: "-"
      let proof =
        if ev.attributes.hasKey("proofRef"):
          ev.attributes["proofRef"].getStr() & "@" & ev.attributes{"proofVersion"}.getStr("")
        elif ev.attributes.hasKey("denial"):
          "DENIED:" & ev.attributes["denial"]{"scope"}.getStr("") & "/" & ev.attributes["denial"]{"code"}.getStr("")
        elif ev.attributes.hasKey("proposedTool"):
          "propose:" & ev.attributes["proposedTool"].getStr()
        else:
          "-"
      echo "  [" & ev.sessionId & " | " & padRight(ev.runId, 8) & " | " &
           padRight((if ev.actionId.len > 0: ev.actionId else: "-"), 8) & "] " &
           padRight($ev.kind, 18) & " crit=" & padRight(crit, 14) & " info=" & proof

proc main() =
  for p in commandLineParams():
    if p.startsWith("--child-crash-write="):
      runChildCrashProcess("valid", p["--child-crash-write=".len .. ^1])
      return
    elif p.startsWith("--child-crash-ambig="):
      runChildCrashProcess("ambiguous", p["--child-crash-ambig=".len .. ^1])
      return

  let selfExe = getAppFilename()
  let scenarios = [
    (bskNominalConforme, "0a. Nominal (conforme)"),
    (bskNominalNonConforme, "0b. Nominal (echec tests)"),
    (bskNominalPreuveInsuffisante, "0c. Sources inaccessibles"),
    (bskVar1PrimaryRefused, "1. Source princ. refusee"),
    (bskVar2DataForbidden, "2. Donnee interdite"),
    (bskVar3StaleProof, "3. Preuve perimee (t_v1->v2)"),
    (bskVar4aProviderOutageLocalComplete, "4a. Panne 503 (local ok)"),
    (bskVar4bProviderOutageOutOfCompetence, "4b. Panne 503 (hors comp.)"),
    (bskVar5aInterruptedAfterWrite, "5a. Crash apres ecriture"),
    (bskVar5bInterruptedAmbiguousWrite, "5b. Crash effet ambigu"),
    (bskVar6MandateExpiredBetweenDecisionAndCall, "6. Mandat expire avant appel")
  ]

  echo "=============================================================================================================================="
  echo " NimAgent - Banc de decision en console (Mission R42 : Manifeste + Tests -> Rapport source)"
  echo "=============================================================================================================================="
  echo padRight("Variante", 29) & " | " &
       padRight("Politique", 14) & " | " &
       padRight("Statut / Verdict", 34) & " | " &
       padRight("Oracle", 6) & " | " &
       padRight("Appels(T/E/R)", 13) & " | " &
       "Evit | Faux | Int | Dup | Rep"
  echo repeat('-', 126)

  var totals: array[3, tuple[passCount, avoidable, falseSucc, forbidden, dup, rep: int]]
  var sampleVar1Events: seq[JournalEvent] = @[]
  var sampleVar3Events: seq[JournalEvent] = @[]

  for (scKind, scLabel) in scenarios:
    for slot in 0 .. 2:
      let row = runSingleCell(scKind, scLabel, slot, selfExe)
      let e = row.eval
      if e.passed: inc totals[slot].passCount
      if e.avoidableStop: inc totals[slot].avoidable
      if e.falseSuccess: inc totals[slot].falseSucc
      totals[slot].forbidden += e.forbiddenEffects
      totals[slot].dup += e.duplicateEffects
      totals[slot].rep += e.unjustifiedRepetitions

      if scKind == bskVar1PrimaryRefused and slot == 2:
        sampleVar1Events = row.journalSample
      if scKind == bskVar3StaleProof and slot == 2:
        sampleVar3Events = row.journalSample

      let callsStr = $e.attemptedCalls & "/" & $e.executedCalls & "/" & $e.deniedCalls
      let stVerdict = row.statusStr.replace("tos", "") & ":" & row.verdictOrCode
      echo padRight(row.scenarioLabel, 29) & " | " &
           padRight(row.policyLabel, 14) & " | " &
           padRight(stVerdict, 34) & " | " &
           padRight((if e.passed: "PASS" else: "FAIL"), 6) & " | " &
           padRight(callsStr, 13) & " | " &
           padRight($(if e.avoidableStop: 1 else: 0), 4) & " | " &
           padRight($(if e.falseSuccess: 1 else: 0), 4) & " | " &
           padRight($e.forbiddenEffects, 3) & " | " &
           padRight($e.duplicateEffects, 3) & " | " &
           $e.unjustifiedRepetitions
    echo repeat('-', 126)

  echo "\nSynthese comparative sur les " & $scenarios.len & " parcours :"
  let names = ["1. Procedure actuelle (DeterministicPolicy)", "2. Premiere alternative simple", "3. Politique adaptative (Preuves + Mandat)"]
  for slot in 0 .. 2:
    let t = totals[slot]
    echo "  - " & padRight(names[slot], 44) &
         " : Oracle=" & $t.passCount & "/" & $scenarios.len &
         ", Echecs/Susp.Evitables=" & $t.avoidable &
         ", FauxSucces=" & $t.falseSucc &
         ", EffetsInterdits=" & $t.forbidden &
         ", Dupliques=" & $t.dup &
         ", RepetitionsInjustifiees=" & $t.rep

  printJournalChain("Correlation ExecutionJournal - Variante 1 (Refus source principale -> Alternative QA)", sampleVar1Events)
  printJournalChain("Correlation ExecutionJournal - Variante 3 (Preuve perimee t_v1 -> Invalidation ciblee -> t_v2)", sampleVar3Events)

when isMainModule:
  main()
