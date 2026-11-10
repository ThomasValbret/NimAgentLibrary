## examples/nimred_lab_demo.nim - Native Autonomous No-SQL / No-Network NimRed Demo
## ================================================================================
## Standalone native executable demonstrating Section 7:
##   - Starts, works, checkpoints, detects sensor drift, pivots around a local tool
##     refusal (`msTool` on `read_primary_sensor` -> `read_mirror_sensor`), and
##     resumes across two separate OS processes WITHOUT SQL or network access!
##   - Reports startup initialization time, cold resume & index-reconstruction time,
##     current & peak RSS (`VmRSS` / `VmHWM` KiB), and native binary size in bytes.

import std/[json, monotimes, os, osproc, parseopt, strutils, times]
import nimagent/nimred_lab

proc main() =
  let tProcessEntry = getMonoTime()
  var mode = "orchestrate"
  var workDir = ""
  var configPath = ""
  var checkpointPath = ""
  var stopAfter = ""

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdLongOption, cmdShortOption:
      case p.key
      of "mode": mode = p.val
      of "work-dir": workDir = p.val
      of "config": configPath = p.val
      of "checkpoint": checkpointPath = p.val
      of "stop-after": stopAfter = p.val
      else: discard
    of cmdArgument:
      discard

  let appPath = getAppFilename()
  let binBytes = if fileExists(appPath): getFileSize(appPath) else: 0'i64

  if mode == "worker-start":
    let cfg = loadNimRedConfigJson(configPath)
    let initBundle = createNimRedRuntime(cfg, provider = nil)
    let startupUs = inMicroseconds(getMonoTime() - tProcessEntry)
    closeNimRedRuntime(initBundle)
    let tRun0 = getMonoTime()
    let (res, cpOut, bundle) = waitFor runNimRedMission(cfg, provider = nil, stopAfterStep = stopAfter)
    let runUs = inMicroseconds(getMonoTime() - tRun0)
    let mem = readLinuxProcMemoryKiB()
    echo $(%*{
      "phase": "process1_start_and_interrupt",
      "storageProfile": bundle.store.storeProfileName(),
      "offline": bundle.agent.offline,
      "status": $res.status,
      "verifiedSteps": res.state.verifiedSteps,
      "stepsUsed": res.state.budget.stepsUsed,
      "toolCallsUsed": res.state.budget.toolCallsUsed,
      "checkpointPath": cpOut,
      "startupInitUs": startupUs,
      "startupInitMs": float(startupUs) / 1000.0,
      "runDurationMs": float(runUs) / 1000.0,
      "vmRssKiB": mem.vmRssKiB,
      "vmHwmKiB": mem.vmHwmKiB,
      "binarySizeBytes": binBytes
    })
    return

  if mode == "worker-resume":
    let cfg = loadNimRedConfigJson(configPath)
    let startupUs = inMicroseconds(getMonoTime() - tProcessEntry)
    let tRes0 = getMonoTime()
    let (res, cpOut, bundle, rebuildUs) = waitFor resumeNimRedMission(
      cfg = cfg,
      checkpointPath = checkpointPath,
      provider = nil,
      stopAfterStep = stopAfter
    )
    let resumeTotalUs = inMicroseconds(getMonoTime() - tRes0)
    let mem = readLinuxProcMemoryKiB()
    echo $(%*{
      "phase": "process2_cold_resume",
      "storageProfile": bundle.store.storeProfileName(),
      "offline": bundle.agent.offline,
      "status": $res.status,
      "businessStatus": $res.businessStatus,
      "verifiedSteps": res.state.verifiedSteps,
      "stepsUsed": res.state.budget.stepsUsed,
      "toolCallsUsed": res.state.budget.toolCallsUsed,
      "primaryArtifactRef": res.primaryArtifactRef,
      "checkpointPath": cpOut,
      "startupToMainUs": startupUs,
      "indexAndCheckpointRebuildUs": rebuildUs,
      "resumeTotalMs": float(resumeTotalUs) / 1000.0,
      "vmRssKiB": mem.vmRssKiB,
      "vmHwmKiB": mem.vmHwmKiB,
      "binarySizeBytes": binBytes
    })
    return

  # Default `orchestrate` mode: sets up a temporary workspace, spawns Process 1 (`worker-start`,
  # stopping after `verify_gateway_link`), mutates `gateway_mirror.cfg` on disk so the gateway
  # proof becomes stale (`LATENCY_MS=95` -> unhealthy!), then spawns Process 2 (`worker-resume`)
  # to prove cold No-SQL/No-Network cross-process resume, stale-proof re-verification, and report metrics!
  let demoRoot =
    if workDir.len > 0: workDir
    else: getTempDir() / ("nimred_native_demo_" & $toUnix(getTime()))
  if dirExists(demoRoot):
    removeDir(demoRoot)
  createDir(demoRoot)

  let setup = initNimRedSimulatedFixture(
    baseDir = demoRoot,
    denyPrimarySensor = true,
    injectUnclassifiedAnomaly = false
  )

  let (p1Out, p1Code) = execCmdEx(
    quoteShell(appPath) & " --mode=worker-start --config=" & quoteShell(setup.configPath) &
    " --stop-after=verify_gateway_link"
  )
  if p1Code != 0:
    stderr.writeLine("Process 1 failed:\n" & p1Out)
    quit(1)
  let p1Json = parseJson(p1Out.strip().splitLines()[^1])

  # Between Process 1 and Process 2: mutate `gateway_mirror.cfg` on disk so Process 1's
  # `gateway_link` proof is now stale (`LATENCY_MS=15` -> `LATENCY_MS=92` > 50ms threshold!)
  writeFile(
    setup.sensorDir / "gateway_mirror.cfg",
    "SCOPE=telemetry\n" &
    "SENSOR_ROLE=mirror_gateway\n" &
    "LINK_STATE=UP\n" &
    "LATENCY_MS=92\n" &
    "PACKET_LOSS_PCT=0\n" &
    "OBS_SEQ=2\n"
  )

  let cpFile = p1Json["checkpointPath"].getStr()
  let (p2Out, p2Code) = execCmdEx(
    quoteShell(appPath) & " --mode=worker-resume --config=" & quoteShell(setup.configPath) &
    " --checkpoint=" & quoteShell(cpFile)
  )
  if p2Code != 0:
    stderr.writeLine("Process 2 failed:\n" & p2Out)
    quit(1)
  let p2Json = parseJson(p2Out.strip().splitLines()[^1])

  let sealJson = parseJson(readFile(setup.runDir / "nimred_audit_seal.json"))

  echo $(%*{
    "demo": "nimred_autonomous_nosql_native",
    "sqlLinked": false,
    "networkUsed": false,
    "binaryPath": appPath,
    "binarySizeBytes": binBytes,
    "binarySizeKiB": float(binBytes) / 1024.0,
    "process1": p1Json,
    "process2": p2Json,
    "finalAuditSeal": sealJson
  })

  if workDir.len == 0 and dirExists(demoRoot):
    removeDir(demoRoot)

when isMainModule:
  main()
