## tests/test_nimred_lab.nim - Section 7 Verification Suite for Simulated NimRed Profile
## =====================================================================================
## Verifies all Section 7 guarantees on Jalon B's Autonomous No-SQL profile:
##   1. Stale proof invalidation across runs when a sensor file changes on disk (`LATENCY_MS`
##      drifts from `14` -> `95`), preserving unaffected proofs (`firewall_policy`) while
##      re-verifying the invalidated `gateway_link` proof (`bcsFailed`).
##   2. Local tool refusal (`msTool` on `read_primary_sensor`) followed by an authorized
##      alternative (`read_mirror_sensor`) under `allowAdaptiveDenialRecovery = true`.
##   3. Data-level refusal (`msData` on `operator_vault.sec` / `classified_credentials`)
##      blocking access regardless of tool and refusing to pivot around data prohibition.
##   4. Observable competence & suspension limit: when `anomaly_trace.log` contains an
##      unclassified anomaly (`UNCLASSIFIED_KERNEL_DRIFT`), `NimRedLocalPolicy` STILL
##      completes all remaining admissible local verifications (`verify_gateway_link` and
##      `verify_firewall_policy`) BEFORE suspending `evaluate_anomaly_trace` with
##      `code = "local_policy_competence_exceeded"`, even when the LLM provider is unavailable!
##   5. Preserved mandate enforcement, cumulative `TaskBudget`, and passive reconciliation
##      of `asStartedIndeterminate` external actions on resume (both reconcilable and
##      unreconcilable `tosNeedsReconciliation`).
##   6. Standalone native compilation of `examples/nimred_lab_demo.nim` verified to link
##      ZERO `sqlite3` symbols and ZERO network/HTTP client modules.

import std/[json, options, os, osproc, strutils, unittest]
import ../examples/nimred/nimred_lab

type
  UnavailableMockProvider = ref object of LLMProvider

method supportsTools*(p: UnavailableMockProvider): bool =
  true

method generate*(
  p: UnavailableMockProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  discard messages
  discard toolsSchema
  discard forceJson
  var err = newException(ProviderUnavailableError, "Simulated air-gapped network: LLM endpoint unreachable")
  err.providerName = "SimulatedAirGappedProvider"
  err.statusCode = 503
  raise err

suite "NimRed Simulated Lab — Autonomous No-SQL Profile, Competence Boundary & Recovery (Section 7)":

  test "1. Local tool refusal (msTool) pivots to authorized mirror + stale proof invalidation on resume":
    let tmpRoot = getTempDir() / ("nimred_test_stale_pivot_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let setup = initNimRedSimulatedFixture(
      baseDir = tmpRoot,
      denyPrimarySensor = true,
      injectUnclassifiedAnomaly = false
    )

    # Process 1: `read_primary_sensor` is denied (`msTool`), policy pivots to `read_mirror_sensor`,
    # verifies gateway & firewall, and stops after `verify_firewall_policy`!
    let (res1, cp1, bundle1) = waitFor runNimRedMission(
      cfg = setup.cfg,
      provider = UnavailableMockProvider(options: defaultGenerationOptions()),
      stopAfterStep = "verify_firewall_policy"
    )
    check bundle1.store.storeProfileName() == "autonomous_nosql"
    check res1.fallbackTriggered == true
    check res1.status == tosSuspended
    check "verify_gateway_link" in res1.state.verifiedSteps
    check "verify_firewall_policy" in res1.state.verifiedSteps

    # Confirm `read_primary_sensor` was recorded as `asDenied` (`msTool`) followed by `read_mirror_sensor` (`asCompleted`)
    var sawPrimaryDenied = false
    var sawMirrorCompleted = false
    for att in res1.state.stepAttempts:
      if att.toolName == "read_primary_sensor" and att.state == asDenied and
         att.denial.isSome and att.denial.get().scope == msTool:
        sawPrimaryDenied = true
      elif att.toolName == "read_mirror_sensor" and att.state == asCompleted:
        sawMirrorCompleted = true
    check sawPrimaryDenied
    check sawMirrorCompleted

    let p1ToolCalls = res1.state.budget.toolCallsUsed
    check p1ToolCalls >= 5

    # Mutate `gateway_mirror.cfg` on disk before resume so `gateway_link` proof becomes stale & unhealthy (`LATENCY_MS=95`)
    writeFile(
      setup.sensorDir / "gateway_mirror.cfg",
      "SCOPE=telemetry\n" &
      "SENSOR_ROLE=mirror_gateway\n" &
      "LINK_STATE=UP\n" &
      "LATENCY_MS=95\n" &
      "PACKET_LOSS_PCT=0\n" &
      "OBS_SEQ=2\n"
    )

    # Resume with unavailable provider: cumulative budget preserved, `verify_firewall_policy` NOT re-run,
    # `verify_gateway_link` invalidated & re-run, final status `tosCompleted` + `bcsFailed`!
    let (res2, _, bundle2, _) = waitFor resumeNimRedMission(
      cfg = setup.cfg,
      checkpointPath = cp1,
      provider = UnavailableMockProvider(options: defaultGenerationOptions())
    )
    check res2.status == tosCompleted
    check res2.businessStatus == bcsFailed
    check res2.state.budget.toolCallsUsed > p1ToolCalls
    check bundle2.ledger.conclusions.hasKey("conc:gateway_link")
    check "healthy=false" in bundle2.ledger.conclusions["conc:gateway_link"].statement

    # Verify `verify_firewall_policy` only ran ONCE across both runs (not re-executed when only gateway changed!)
    var fwVerifyCount = 0
    var gwVerifyCount = 0
    for att in res2.state.stepAttempts:
      if att.stepName == "verify_firewall_policy":
        inc fwVerifyCount
      elif att.stepName == "verify_gateway_link":
        inc gwVerifyCount
    check fwVerifyCount == 1
    check gwVerifyCount == 2

  test "2. Data-level refusal (msData) halts immediately without attempting alternative tool bypass":
    let tmpRoot = getTempDir() / ("nimred_test_msdata_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    var setup = initNimRedSimulatedFixture(
      baseDir = tmpRoot,
      denyPrimarySensor = false,
      injectUnclassifiedAnomaly = false
    )
    # Point primary target at `operator_vault.sec` which carries `DATA_SUBJECT=classified_credentials`
    setup.cfg.targetSubjectOverride = "operator_vault.sec"

    let (res, _, _) = waitFor runNimRedMission(cfg = setup.cfg, provider = nil)
    check res.status == tosFailed
    check res.errorKind == ekSecurity
    check "msData" in res.errorMessage or "classified_credentials" in res.errorMessage

    # Crucially: `read_mirror_sensor` MUST NOT have been called after `msData` refusal!
    for att in res.state.stepAttempts:
      check att.toolName != "read_mirror_sensor"

  test "3. Observable competence boundary: completes admissible verifications BEFORE suspending out-of-scope anomaly":
    let tmpRoot = getTempDir() / ("nimred_test_competence_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let setup = initNimRedSimulatedFixture(
      baseDir = tmpRoot,
      denyPrimarySensor = false,
      injectUnclassifiedAnomaly = true
    )

    let (res, _, bundle) = waitFor runNimRedMission(
      cfg = setup.cfg,
      provider = UnavailableMockProvider(options: defaultGenerationOptions())
    )
    check res.status == tosSuspended
    check res.state.suspension.isSome
    let susp = res.state.suspension.get()
    check susp.code == NimRedCompetenceExceededCode
    check susp.stepName == "evaluate_anomaly_trace"

    # Admissible local verifications (`verify_gateway_link` AND `verify_firewall_policy`) MUST have completed!
    check "verify_gateway_link" in res.state.verifiedSteps
    check "verify_firewall_policy" in res.state.verifiedSteps
    check "acquire_anomaly_trace" in res.state.verifiedSteps
    check "evaluate_anomaly_trace" notin res.state.verifiedSteps
    check bundle.ledger.conclusions.hasKey("conc:gateway_link")
    check bundle.ledger.conclusions.hasKey("conc:firewall_policy")

  test "4. Indeterminate action (`asStartedIndeterminate`) passive reconciliation & `tosNeedsReconciliation`":
    let tmpRoot = getTempDir() / ("nimred_test_reconcile_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let setup = initNimRedSimulatedFixture(baseDir = tmpRoot)
    # Run up to `evaluate_anomaly_trace` so only `seal_edge_audit` remains
    let (res1, cp1, _) = waitFor runNimRedMission(
      cfg = setup.cfg,
      provider = nil,
      stopAfterStep = "evaluate_anomaly_trace"
    )
    check res1.status == tosSuspended

    # Inject an interrupted `asStartedIndeterminate` `emit_edge_seal` action into the checkpoint:
    # Case 4a: Seal file NOT written before crash -> must return `tosNeedsReconciliation` (never blind re-exec!)
    var cpJson = parseFile(cp1)
    cpJson["actions"].add(%*{
      "actionId": "indet_seal_1",
      "parentActionId": "",
      "runId": "run_crash_1",
      "toolCallId": "tc_indet_1",
      "toolName": "emit_edge_seal",
      "arguments": "{}",
      "state": "asStartedIndeterminate",
      "artifactId": "",
      "startedAtMs": nowUnixMs(),
      "endedAtMs": 0,
      "durationMs": 0,
      "detail": "Process killed mid-seal"
    })
    let cpIndetMissing = setup.runDir / "cp_indet_missing.json"
    writeFile(cpIndetMissing, cpJson.pretty() & "\n")

    let (resUnrec, _, _, _) = waitFor resumeNimRedMission(
      cfg = setup.cfg,
      checkpointPath = cpIndetMissing,
      provider = nil
    )
    check resUnrec.status == tosNeedsReconciliation
    check resUnrec.pendingReconciliationActions.len == 1
    check resUnrec.pendingReconciliationActions[0].actionId == "indet_seal_1"

    # Case 4b: Seal file WAS written with matching sessionId & gatewayRevision before crash ->
    # passive `reconcile` verifies it without re-running `emit_edge_seal` and completes cleanly!
    let gwRev = res1.state.toView().getObservationStr("gateway_verified_revision", "")
    writeFile(
      setup.runDir / "nimred_audit_seal.json",
      (%*{
        "sessionId": setup.cfg.sessionId,
        "mandateId": setup.cfg.mandate.mandateId,
        "storageProfile": "autonomous_nosql",
        "allChecksNominal": true,
        "gatewayRevision": gwRev
      }).pretty() & "\n"
    )
    let setup2 = initNimRedSimulatedFixture(baseDir = tmpRoot / "sub2")
    let (res2a, cp2a, _) = waitFor runNimRedMission(
      cfg = setup2.cfg,
      provider = nil,
      stopAfterStep = "evaluate_anomaly_trace"
    )
    let gwRev2 = res2a.state.toView().getObservationStr("gateway_verified_revision", "")
    writeFile(
      setup2.runDir / "nimred_audit_seal.json",
      (%*{
        "sessionId": setup2.cfg.sessionId,
        "mandateId": setup2.cfg.mandate.mandateId,
        "storageProfile": "autonomous_nosql",
        "allChecksNominal": true,
        "gatewayRevision": gwRev2
      }).pretty() & "\n"
    )
    var cpJson2 = parseFile(cp2a)
    cpJson2["actions"].add(%*{
      "actionId": "indet_seal_2",
      "parentActionId": "",
      "runId": "run_crash_2",
      "toolCallId": "tc_indet_2",
      "toolName": "emit_edge_seal",
      "arguments": "{}",
      "state": "asStartedIndeterminate",
      "artifactId": "",
      "startedAtMs": nowUnixMs(),
      "endedAtMs": 0,
      "durationMs": 0,
      "detail": "Process killed after atomic seal write"
    })
    let cpIndetPresent = setup2.runDir / "cp_indet_present.json"
    writeFile(cpIndetPresent, cpJson2.pretty() & "\n")

    let (resRec, _, _, _) = waitFor resumeNimRedMission(
      cfg = setup2.cfg,
      checkpointPath = cpIndetPresent,
      provider = nil
    )
    check resRec.status == tosCompleted
    check resRec.businessStatus == bcsPassed

  test "5. Standalone native `nimred_lab_demo` binary links ZERO SQL and ZERO HTTP/network modules":
    let tmpRoot = getTempDir() / ("nimred_native_bin_check_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let binPath = tmpRoot / "nimred_lab_demo_bin"
    let nimcacheDir = tmpRoot / "nimcache"
    let nimExe = findExe("nim")
    check nimExe.len > 0

    let (compOut, compCode) = execCmdEx(
      nimExe & " c -d:release -d:nimagentNoNetwork -u:ssl --hints:off --warnings:off --path:src " &
      "--nimcache:" & quoteShell(nimcacheDir) & " -o:" & quoteShell(binPath) &
      " examples/nimred_lab_demo.nim"
    )
    if compCode != 0:
      echo compOut
    check compCode == 0
    check fileExists(binPath)

    # 1. Inspect generated C units in `nimcache`: zero `sql`, `sqlite`, `httpclient`, or `openssl` units!
    for kind, cPath in walkDir(nimcacheDir, relative = true):
      if kind == pcFile and cPath.endsWith(".c"):
        let low = cPath.toLowerAscii()
        check "sql" notin low
        check "httpclient" notin low
        check "openssl" notin low

    # 2. Inspect dynamic libraries & dynamic symbol table (`ldd` + `nm -D`)
    let (lddOut, lddCode) = execCmdEx("ldd " & quoteShell(binPath))
    if lddCode == 0:
      check "sqlite" notin lddOut.toLowerAscii()
      check "libssl" notin lddOut.toLowerAscii()

    let (nmOut, nmCode) = execCmdEx("nm -D " & quoteShell(binPath))
    if nmCode == 0:
      check "sqlite3" notin nmOut.toLowerAscii()

    # 3. Execute the native demo across two OS processes and verify JSON telemetry
    let (demoOut, demoCode) = execCmdEx(quoteShell(binPath))
    if demoCode != 0:
      echo demoOut
    check demoCode == 0
    let demoJson = parseJson(demoOut.strip().splitLines()[^1])
    check demoJson["sqlLinked"].getBool() == false
    check demoJson["networkUsed"].getBool() == false
    check demoJson["binarySizeBytes"].getBiggestInt() > 0
    check demoJson["process1"]["status"].getStr() == "tosSuspended"
    check demoJson["process2"]["status"].getStr() == "tosCompleted"
    check demoJson["process2"]["businessStatus"].getStr() == "bcsFailed"
    check demoJson["finalAuditSeal"]["allChecksNominal"].getBool() == false
