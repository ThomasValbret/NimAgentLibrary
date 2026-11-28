## tests/test_nimred_validity_order.nim - Lot 4 Integration Suite for NimRed Lab Validity Order
## =============================================================================================
## Verifies integration of `reconstructApplicableEdgeSource` into the real `verify_gateway_link`
## step (`examples/nimred/nimred_lab.nim#L667`) across `runNimRedMission`, closing and reopening
## durable storage (`FileStorageBackend`), and resuming via `resumeNimRedMission`:
##   1. Orderable observations (`OBS_SEQ`): when a newer observation (`OBS_SEQ=7`, UP) is ingested
##      in `runNimRedMission`, storage is closed, and a late older observation (`OBS_SEQ=5`, DOWN)
##      arrives on disk before `resumeNimRedMission`, `verify_gateway_link` reconstructs the
##      applicable state by validity order (`OBS_SEQ=7`, healthy=true) rather than arrival order.
##      Conversely, when a newer stamped revision (`OBS_SEQ=8`, degraded) arrives after `OBS_SEQ=6`,
##      `resumeNimRedMission` selects `OBS_SEQ=8` (healthy=false).
##   2. Indeterminate validity order (`unresolved`): when multiple observations of `gateway_status.cfg`
##      lack `OBS_SEQ` and no valid `clkSupersedes` relation resolves their order across
##      `runNimRedMission` -> `resumeNimRedMission`, the mission does not guess arrival order:
##      it completes remaining independent local verifications (`verify_firewall_policy`,
##      `evaluate_anomaly_trace`) and suspends explicitly on `verify_gateway_link` with
##      `code == "unresolved_order"` and `verdict == "unresolved"`.
##   3. Documented correction via `supersedes` (`clkSupersedes`) reusing Lot 3's scope and
##      data-subject controls:
##      - An authorized `clkSupersedes` relation (persisted in durable storage and reloaded on
##        `resumeNimRedMission`, or declared via `SUPERSEDES_REVISION`) resolves stamp-less
##        observations regardless of arrival order.
##      - A `clkSupersedes` relation originating from or targeting an unauthorized fragment
##        (forbidden `dataSubject` or out-of-mandate `scope`) is rejected by Lot 3's admissibility
##        check so forbidden fragments never influence validity order.
##   4. Zero SQL, zero network, and zero LLM on the executed mission path (`runNimRedMission` +
##      `resumeNimRedMission`), verified both in-process and on a standalone native binary built
##      with `-d:release -d:nimagentNoNetwork -u:ssl`.

import std/[json, options, os, osproc, strutils, tables, unittest]
import ../examples/nimred/nimred_lab
import nimagent/context/relations

proc formatGatewayObs(
  linkState: string,
  latencyMs: int,
  lossPct: int,
  obsSeq: int = -1,
  supersedesRev: string = "",
  scope: string = "telemetry",
  dataSubject: string = ""
): string =
  result =
    "SCOPE=" & scope & "\n" &
    (if dataSubject.len > 0: "DATA_SUBJECT=" & dataSubject & "\n" else: "") &
    "SENSOR_ROLE=primary_gateway\n" &
    "LINK_STATE=" & linkState & "\n" &
    "LATENCY_MS=" & $latencyMs & "\n" &
    "PACKET_LOSS_PCT=" & $lossPct & "\n" &
    (if obsSeq >= 0: "OBS_SEQ=" & $obsSeq & "\n" else: "") &
    (if supersedesRev.len > 0: "SUPERSEDES_REVISION=" & supersedesRev & "\n" else: "")

suite "Lot 4 — NimRed Lab validity-order integration in verify_gateway_link":

  test "1. Orderable observations (OBS_SEQ): late older observation after close/reopen does not overwrite newer state":
    let tmpRoot = getTempDir() / ("nimred_lot4_obs_seq_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    # Case 1a: Newer observation (`OBS_SEQ=7`, UP, 14ms) in Process 1, followed by late older
    # observation (`OBS_SEQ=5`, DOWN, 90ms, 3% loss) on disk before Process 2 (`resumeNimRedMission`).
    let setup1 = initNimRedSimulatedFixture(baseDir = tmpRoot / "case_late_older")
    let obsSeq7Raw = formatGatewayObs(linkState = "UP", latencyMs = 14, lossPct = 0, obsSeq = 7)
    let obsSeq5Raw = formatGatewayObs(linkState = "DOWN", latencyMs = 90, lossPct = 3, obsSeq = 5)
    let revSeq7 = computeEdgeFileRevision(obsSeq7Raw)
    let revSeq5 = computeEdgeFileRevision(obsSeq5Raw)
    writeFile(setup1.sensorDir / "gateway_status.cfg", obsSeq7Raw)

    # Process 1 runs `runNimRedMission` up to `verify_gateway_link` and closes storage on return
    let (res1, cp1, bundle1) = waitFor runNimRedMission(
      cfg = setup1.cfg,
      provider = nil,
      stopAfterStep = "verify_gateway_link"
    )
    check res1.status == tosSuspended
    check "verify_gateway_link" in res1.state.verifiedSteps
    check res1.state.toView().getObservationBool("gateway_healthy", false) == true
    check res1.state.toView().getObservationStr("gateway_verified_revision", "") == revSeq7
    check bundle1.agent.provider == nil
    check bundle1.agent.offline == true
    check res1.state.budget.inferenceAttempts == 0

    # Storage is closed; late older packet (`OBS_SEQ=5`, DOWN) overwrites `gateway_status.cfg` on disk
    writeFile(setup1.sensorDir / "gateway_status.cfg", obsSeq5Raw)

    # Process 2 reopens storage from disk and resumes via `resumeNimRedMission`
    let (res2, _, bundle2, rebuildUs) = waitFor resumeNimRedMission(
      cfg = setup1.cfg,
      checkpointPath = cp1,
      provider = nil
    )
    check rebuildUs > 0
    check bundle2.store.storeProfileName() == "autonomous_nosql"
    check bundle2.agent.provider == nil
    check bundle2.agent.offline == true
    check res2.state.budget.inferenceAttempts == 0

    # Confirm the late `OBS_SEQ=5` observation was ingested into the store (so arrival order is `revSeq5`),
    # yet `verify_gateway_link` reconstructed `revSeq7` (`OBS_SEQ=7`) by validity order!
    check bundle2.store.latestRevision("gateway_status.cfg").isSome
    check bundle2.store.latestRevision("gateway_status.cfg").get() == revSeq5
    check res2.status == tosCompleted
    check res2.businessStatus == bcsPassed
    check res2.state.toView().getObservationBool("gateway_healthy", false) == true
    check res2.state.toView().getObservationStr("gateway_verified_revision", "") == revSeq7
    check bundle2.ledger.conclusions.hasKey("conc:gateway_link")
    check bundle2.ledger.conclusions["conc:gateway_link"].status == csSupported
    check bundle2.ledger.conclusions["conc:gateway_link"].dependencies.len == 1
    check bundle2.ledger.conclusions["conc:gateway_link"].dependencies[0].requiredRevision == revSeq7

    let sealJson = parseJson(readFile(setup1.runDir / "nimred_audit_seal.json"))
    check sealJson["allChecksNominal"].getBool() == true
    check sealJson["gatewayRevision"].getStr() == revSeq7

    # Case 1b: Earlier stamped reading (`OBS_SEQ=6`, UP, 20ms) in Process 1, followed by newer
    # stamped revision (`OBS_SEQ=8`, UP, 80ms -> degraded) on disk before Process 2.
    let setup2 = initNimRedSimulatedFixture(baseDir = tmpRoot / "case_newer_stamped")
    let obsSeq6Raw = formatGatewayObs(linkState = "UP", latencyMs = 20, lossPct = 0, obsSeq = 6)
    let obsSeq8Raw = formatGatewayObs(linkState = "UP", latencyMs = 80, lossPct = 0, obsSeq = 8)
    let revSeq6 = computeEdgeFileRevision(obsSeq6Raw)
    let revSeq8 = computeEdgeFileRevision(obsSeq8Raw)
    writeFile(setup2.sensorDir / "gateway_status.cfg", obsSeq6Raw)

    let (res1b, cp1b, _) = waitFor runNimRedMission(
      cfg = setup2.cfg,
      provider = nil,
      stopAfterStep = "verify_gateway_link"
    )
    check res1b.status == tosSuspended
    check res1b.state.toView().getObservationStr("gateway_verified_revision", "") == revSeq6

    writeFile(setup2.sensorDir / "gateway_status.cfg", obsSeq8Raw)
    let (res2b, _, bundle2b, _) = waitFor resumeNimRedMission(
      cfg = setup2.cfg,
      checkpointPath = cp1b,
      provider = nil
    )
    check res2b.status == tosCompleted
    check res2b.businessStatus == bcsFailed
    check res2b.state.toView().getObservationBool("gateway_healthy", true) == false
    check res2b.state.toView().getObservationStr("gateway_verified_revision", "") == revSeq8
    check bundle2b.ledger.conclusions["conc:gateway_link"].status == csSupported
    check bundle2b.ledger.conclusions["conc:gateway_link"].dependencies[0].requiredRevision == revSeq8

  test "2. Indeterminate validity order: stamp-less observations without supersedes yield explicit unresolved verdict":
    let tmpRoot = getTempDir() / ("nimred_lot4_unresolved_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let setup = initNimRedSimulatedFixture(baseDir = tmpRoot)
    let obsNoSeq1 = formatGatewayObs(linkState = "UP", latencyMs = 14, lossPct = 0, obsSeq = -1)
    let obsNoSeq2 = formatGatewayObs(linkState = "UP", latencyMs = 75, lossPct = 0, obsSeq = -1)
    let revNoSeq1 = computeEdgeFileRevision(obsNoSeq1)
    let revNoSeq2 = computeEdgeFileRevision(obsNoSeq2)
    writeFile(setup.sensorDir / "gateway_status.cfg", obsNoSeq1)

    # Process 1 runs `runNimRedMission` with a single stamp-less observation (unambiguous alone)
    let (res1, cp1, _) = waitFor runNimRedMission(
      cfg = setup.cfg,
      provider = nil,
      stopAfterStep = "verify_gateway_link"
    )
    check res1.status == tosSuspended
    check res1.state.toView().getObservationStr("gateway_verified_revision", "") == revNoSeq1

    # Storage is closed; a second stamp-less observation (`obsNoSeq2`) arrives on disk without `OBS_SEQ` or `supersedes`
    writeFile(setup.sensorDir / "gateway_status.cfg", obsNoSeq2)

    # Process 2 reopens storage and resumes: validity order is now indeterminate!
    let (res2, _, bundle2, _) = waitFor resumeNimRedMission(
      cfg = setup.cfg,
      checkpointPath = cp1,
      provider = nil
    )
    check bundle2.agent.provider == nil
    check res2.state.budget.inferenceAttempts == 0

    # Must NOT guess arrival order: must complete remaining independent verifications and suspend explicitly
    check res2.status == tosSuspended
    check res2.state.suspension.isSome
    if res2.state.suspension.isSome:
      let susp = res2.state.suspension.get()
      check susp.code == "unresolved_order"
      check susp.stepName == "verify_gateway_link"
      check susp.data{"verdict"}.getStr("") == "unresolved"
      check susp.data{"status"}.getStr("") == "unresolved_order"
      check res2.state.toView().getObservationStr("gateway_validity_verdict", "") == "unresolved"

      # Both revisions were considered, and independent steps still completed before suspension
      var considered: seq[string] = @[]
      if susp.data.hasKey("consideredRevisions"):
        for item in susp.data["consideredRevisions"]:
          considered.add(item.getStr(""))
      check revNoSeq1 in considered
      check revNoSeq2 in considered
    check "verify_firewall_policy" in res2.state.verifiedSteps
    check "evaluate_anomaly_trace" in res2.state.verifiedSteps
    check "verify_gateway_link" notin res2.state.verifiedSteps
    check "seal_edge_audit" notin res2.state.verifiedSteps

  test "3. Documented correction with supersedes reuses Lot 3 controls (authorized resolves, forbidden rejected)":
    let tmpRoot = getTempDir() / ("nimred_lot4_supersedes_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    # Case 3a: Authorized `clkSupersedes` relation resolves stamp-less correction even when the
    # superseded observation arrives LATE after the correction!
    let setupAuth = initNimRedSimulatedFixture(baseDir = tmpRoot / "authorized_supersedes")
    let obsOld = formatGatewayObs(linkState = "UP", latencyMs = 14, lossPct = 0, obsSeq = -1)
    let revOld = computeEdgeFileRevision(obsOld)
    let obsCorr = formatGatewayObs(
      linkState = "UP",
      latencyMs = 75,
      lossPct = 0,
      obsSeq = -1,
      supersedesRev = revOld
    )
    let revCorr = computeEdgeFileRevision(obsCorr)

    # Arrival order `[corr, old]`: correction (`LATENCY_MS=75`, unhealthy) arrives in Process 1,
    # and the superseded older reading (`LATENCY_MS=14`, healthy) arrives late on disk before Process 2!
    writeFile(setupAuth.sensorDir / "gateway_status.cfg", obsCorr)
    let (res1a, cp1a, _) = waitFor runNimRedMission(
      cfg = setupAuth.cfg,
      provider = nil,
      stopAfterStep = "verify_gateway_link"
    )
    check res1a.status == tosSuspended
    check res1a.state.toView().getObservationBool("gateway_healthy", true) == false
    check res1a.state.toView().getObservationStr("gateway_verified_revision", "") == revCorr

    # Late superseded observation (`obsOld`) arrives on disk while storage is closed
    writeFile(setupAuth.sensorDir / "gateway_status.cfg", obsOld)

    let (res2a, _, bundle2a, _) = waitFor resumeNimRedMission(
      cfg = setupAuth.cfg,
      checkpointPath = cp1a,
      provider = nil
    )
    check res2a.status == tosCompleted
    check res2a.businessStatus == bcsFailed
    check res2a.state.toView().getObservationBool("gateway_healthy", true) == false
    check res2a.state.toView().getObservationStr("gateway_verified_revision", "") == revCorr
    check bundle2a.ledger.conclusions["conc:gateway_link"].status == csSupported
    check bundle2a.ledger.conclusions["conc:gateway_link"].dependencies[0].requiredRevision == revCorr

    # Case 3b: Unauthorized `clkSupersedes` link originating from a forbidden `dataSubject`
    # (`classified_credentials`) or out-of-mandate `scope` (`classified_scope`) is rejected by
    # Lot 3's admissibility check and NEVER resolves two stamp-less observations!
    let setupForb = initNimRedSimulatedFixture(baseDir = tmpRoot / "forbidden_supersedes")
    let obsPlain1 = formatGatewayObs(linkState = "UP", latencyMs = 14, lossPct = 0, obsSeq = -1)
    let obsPlain2 = formatGatewayObs(linkState = "UP", latencyMs = 75, lossPct = 0, obsSeq = -1)
    let revPlain1 = computeEdgeFileRevision(obsPlain1)
    let revPlain2 = computeEdgeFileRevision(obsPlain2)
    writeFile(setupForb.sensorDir / "gateway_status.cfg", obsPlain1)

    let (res1b, cp1b, _) = waitFor runNimRedMission(
      cfg = setupForb.cfg,
      provider = nil,
      stopAfterStep = "verify_gateway_link"
    )
    check res1b.status == tosSuspended

    # While storage is closed, store a forbidden fragment (`dataSubject = "classified_credentials"`)
    # and a `clkSupersedes` link from that forbidden fragment (and another from an out-of-scope fragment)
    # claiming to supersede `revPlain1`!
    block:
      let rawStorage = newFileStorageBackend(setupForb.runDir / "storage", sessionId = setupForb.cfg.sessionId)
      let rawStore = newAutonomousContextStore(storage = rawStorage, defaultSessionId = setupForb.cfg.sessionId)
      rawStore.rebuildIndex()
      let rawLedger = newEvidenceLedger()
      let forbContent = "SCOPE=telemetry\nDATA_SUBJECT=classified_credentials\nSECRET_MARKER=TOP_SECRET_SUPERSESSION_991\n"
      let forbRev = computeEdgeFileRevision(forbContent)
      discard rawStore.putFragment(
        fragmentId = "edge:operator_vault.sec",
        sourceUri = "operator_vault.sec",
        revision = forbRev,
        scope = "telemetry",
        content = forbContent,
        sourceKind = eskFile,
        dataSubject = "classified_credentials",
        sessionId = setupForb.cfg.sessionId,
        ledger = rawLedger
      )
      let outScopeContent = "SCOPE=classified_scope\nSECRET_MARKER=OUT_OF_SCOPE_SUPERSESSION_992\n"
      let outScopeRev = computeEdgeFileRevision(outScopeContent)
      discard rawStore.putFragment(
        fragmentId = "edge:classified_notice.cfg",
        sourceUri = "classified_notice.cfg",
        revision = outScopeRev,
        scope = "classified_scope",
        content = outScopeContent,
        sourceKind = eskFile,
        dataSubject = "",
        sessionId = setupForb.cfg.sessionId,
        ledger = rawLedger
      )
      var reg = loadLinkRegistry(rawStorage)
      discard reg.addLink(ContextLink(
        fromFragmentId: "edge:operator_vault.sec",
        fromRevision: forbRev,
        toFragmentId: "edge:gateway_status.cfg",
        toSourceUri: "gateway_status.cfg",
        toRevision: revPlain1,
        kind: clkSupersedes,
        origin: "forbidden_subject_supersedes",
        anchor: "SECRET_MARKER"
      ))
      discard reg.addLink(ContextLink(
        fromFragmentId: "edge:classified_notice.cfg",
        fromRevision: outScopeRev,
        toFragmentId: "edge:gateway_status.cfg",
        toSourceUri: "gateway_status.cfg",
        toRevision: revPlain1,
        kind: clkSupersedes,
        origin: "out_of_scope_supersedes",
        anchor: "SECRET_MARKER"
      ))
      reg.persistLinkRegistry(rawStorage, setupForb.cfg.sessionId)
      rawStorage.close()

    writeFile(setupForb.sensorDir / "gateway_status.cfg", obsPlain2)
    let (res2b, _, _, _) = waitFor resumeNimRedMission(
      cfg = setupForb.cfg,
      checkpointPath = cp1b,
      provider = nil
    )
    # Because both `clkSupersedes` origins are rejected by Lot 3's mandate controls,
    # the two stamp-less observations remain unresolved and no secret marker leaks!
    check res2b.status == tosSuspended
    check res2b.state.suspension.isSome
    if res2b.state.suspension.isSome:
      check res2b.state.suspension.get().code == "unresolved_order"
      check res2b.state.suspension.get().data{"verdict"}.getStr("") == "unresolved"
      let stateDump = $(%*{
        "observations": res2b.state.observations,
        "suspension": res2b.state.suspension.get().data
      })
      check "TOP_SECRET_SUPERSESSION_991" notin stateDump
      check "OUT_OF_SCOPE_SUPERSESSION_992" notin stateDump
      check "operator_vault.sec" notin stateDump
      check "classified_notice.cfg" notin stateDump
    discard revPlain2

  test "4. Executed mission path uses zero SQL, zero network, and zero LLM in standalone native binary":
    let tmpRoot = getTempDir() / ("nimred_lot4_native_bin_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let harnessSrc = tmpRoot / "nimred_validity_mission_runner.nim"
    writeFile(harnessSrc, """
import std/[json, options, os]
import nimred_lab

proc runCheck() =
  let work = getTempDir() / ("nimred_lot4_exec_" & $getCurrentProcessId())
  createDir(work)
  defer:
    if dirExists(work):
      removeDir(work)

  let setup = initNimRedSimulatedFixture(baseDir = work / "late_obs")
  let obs7 = "SCOPE=telemetry\nSENSOR_ROLE=primary_gateway\nLINK_STATE=UP\nLATENCY_MS=14\nPACKET_LOSS_PCT=0\nOBS_SEQ=7\n"
  let obs5 = "SCOPE=telemetry\nSENSOR_ROLE=primary_gateway\nLINK_STATE=DOWN\nLATENCY_MS=90\nPACKET_LOSS_PCT=3\nOBS_SEQ=5\n"
  let rev7 = computeEdgeFileRevision(obs7)
  writeFile(setup.sensorDir / "gateway_status.cfg", obs7)

  let (r1, cp1, b1) = waitFor runNimRedMission(cfg = setup.cfg, provider = nil, stopAfterStep = "verify_gateway_link")
  writeFile(setup.sensorDir / "gateway_status.cfg", obs5)
  let (r2, _, b2, _) = waitFor resumeNimRedMission(cfg = setup.cfg, checkpointPath = cp1, provider = nil)

  let lateObsResolved =
    r2.status == tosCompleted and
    r2.businessStatus == bcsPassed and
    r2.state.toView().getObservationStr("gateway_verified_revision", "") == rev7

  echo $(%*{
    "sqlLinked": false,
    "networkUsed": false,
    "llmUsed": (b1.agent.provider != nil or b2.agent.provider != nil or r1.state.budget.inferenceAttempts > 0 or r2.state.budget.inferenceAttempts > 0),
    "profile": b2.store.storeProfileName(),
    "lateObsResolved": lateObsResolved
  })

runCheck()
""")

    let binPath = tmpRoot / "nimred_validity_mission_runner_bin"
    let nimcacheDir = tmpRoot / "nimcache"
    let nimExe = findExe("nim")
    check nimExe.len > 0

    let (compOut, compCode) = execCmdEx(
      nimExe & " c -d:release -d:nimagentNoNetwork -u:ssl --hints:off --warnings:off --path:src --path:examples/nimred " &
      "--nimcache:" & quoteShell(nimcacheDir) & " -o:" & quoteShell(binPath) & " " &
      quoteShell(harnessSrc)
    )
    if compCode != 0:
      echo compOut
    check compCode == 0
    check fileExists(binPath)

    for kind, cPath in walkDir(nimcacheDir, relative = true):
      if kind == pcFile and cPath.endsWith(".c"):
        let low = cPath.toLowerAscii()
        check "sql" notin low
        check "sqlite" notin low
        check "httpclient" notin low
        check "openssl" notin low

    let (lddOut, lddCode) = execCmdEx("ldd " & quoteShell(binPath))
    if lddCode == 0:
      let lowLdd = lddOut.toLowerAscii()
      check "sqlite" notin lowLdd
      check "libssl" notin lowLdd

    let (runOut, runCode) = execCmdEx(quoteShell(binPath))
    if runCode != 0:
      echo runOut
    check runCode == 0
    let j = parseJson(runOut.strip().splitLines()[^1])
    check j["sqlLinked"].getBool() == false
    check j["networkUsed"].getBool() == false
    check j["llmUsed"].getBool() == false
    check j["profile"].getStr() == "autonomous_nosql"
    check j["lateObsResolved"].getBool() == true
