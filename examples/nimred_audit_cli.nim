## examples/nimred_audit_cli.nim - NimRed config-audit pilot CLI (opt-in)
## =====================================================================
## Offline, no-network, Autonomous No-SQL profile.
##
## Commands:
##   --init-fixture=<dir> [--variant=nominal|corrected]
##       Write a documented input folder (manifest + reference + exports),
##       an empty runDir, and audit_task_config.json.
##
##   --config=<audit_task_config.json> --run [--stop-after=<step>]
##       Run the three deterministic controls from scratch.
##
##   --config=<...> --resume=<checkpoint.json> [--stop-after=<step>]
##       Resume in a new process (re-audits live sources; reopens stale proofs).
##
##   --config=<...> --verify[=<findings.json>]
##       Relit admitted sources, recalculate verdicts/fingerprints; fail if a
##       source changed or a finding diverges.
##
## Reproduction (from repo root, Nim 2.4.0):
##   nim c -d:release -d:nimagentNoNetwork -u:ssl --path:src \
##     -o:build/examples/nimred_audit_cli examples/nimred_audit_cli.nim
##   ./build/examples/nimred_audit_cli --init-fixture=/tmp/nimred_audit_demo --run
##   ./build/examples/nimred_audit_cli --config=/tmp/nimred_audit_demo/audit_task_config.json --verify

import std/[json, options, os, parseopt, strutils]
import nimagent/utils/async_compat
import nimagent/nimred_audit

proc usage() =
  stderr.writeLine("""
Usage:
  nimred_audit_cli --init-fixture=<dir> [--variant=nominal|corrected] [--run]
  nimred_audit_cli --config=<audit_task_config.json> --run [--stop-after=<step>]
  nimred_audit_cli --config=<...> --resume=<checkpoint.json> [--stop-after=<step>]
  nimred_audit_cli --config=<...> --verify[=<findings.json>]
""")

proc main() =
  var initDir = ""
  var variant = "nominal"
  var configPath = ""
  var doRun = false
  var doVerify = false
  var verifyPath = ""
  var resumePath = ""
  var stopAfter = ""

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd:
      break
    of cmdLongOption, cmdShortOption:
      case p.key
      of "init-fixture":
        initDir = p.val
      of "variant":
        variant = p.val
      of "config":
        configPath = p.val
      of "run":
        doRun = true
      of "resume":
        resumePath = p.val
      of "stop-after":
        stopAfter = p.val
      of "verify":
        doVerify = true
        verifyPath = p.val
      else:
        discard
    of cmdArgument:
      discard

  if initDir.len > 0:
    if dirExists(initDir):
      removeDir(initDir)
    let setup = initAuditFixture(initDir, variant = variant)
    echo $(%*{
      "initialized": true,
      "variant": variant,
      "inputDir": setup.inputDir,
      "runDir": setup.runDir,
      "configPath": setup.configPath,
      "referenceId": setup.cfg.reference.referenceId,
      "referenceVersion": setup.cfg.reference.referenceVersion
    })
    if not doRun and resumePath.len == 0 and not doVerify:
      return
    if configPath.len == 0:
      configPath = setup.configPath

  if configPath.len == 0:
    usage()
    quit(2)

  var cfg = loadAuditConfig(configPath)

  if doVerify:
    let findingsFile =
      if verifyPath.len > 0: verifyPath
      else: cfg.runDir / "findings.json"
    if not fileExists(findingsFile):
      stderr.writeLine("findings.json introuvable: " & findingsFile)
      quit(1)
    try:
      let report = reportFromJson(parseFile(findingsFile))
      let manifest = loadInputManifest(cfg.inputDir)
      let reference =
        if cfg.reference.referenceId.len > 0: cfg.reference
        else: loadInputReference(cfg.inputDir)
      let verdict = verifyAuditReport(report, cfg.inputDir, manifest, reference)
      echo $(%*{
        "command": "verify",
        "passed": verdict.passed,
        "checkedFindings": verdict.checkedFindings,
        "errors": verdict.errors,
        "findingsPath": findingsFile
      })
      if not verdict.passed:
        quit(1)
    except CatchableError as e:
      stderr.writeLine("verify refusé: " & e.msg)
      echo $(%*{"command": "verify", "passed": false, "errors": [e.msg]})
      quit(1)
    return

  let outcome =
    try:
      if resumePath.len > 0:
        waitFor resumeAuditTask(cfg, resumePath, stopAfterStep = stopAfter)
      elif doRun:
        waitFor runAuditTask(cfg, stopAfterStep = stopAfter)
      else:
        usage()
        quit(2)
        AuditRunOutcome()
    except CatchableError as e:
      stderr.writeLine("exécution refusée: " & e.msg)
      echo $(%*{"ok": false, "error": e.msg})
      quit(1)
      AuditRunOutcome()

  var verifyJson = newJNull()
  if outcome.report.isSome:
    let manifest = loadInputManifest(cfg.inputDir)
    let v = verifyAuditReport(
      outcome.report.get(),
      cfg.inputDir,
      manifest,
      cfg.reference
    )
    verifyJson = %*{
      "passed": v.passed,
      "checkedFindings": v.checkedFindings,
      "errors": v.errors
    }

  var findingsSummary = newJArray()
  if outcome.report.isSome:
    for f in outcome.report.get().findings:
      findingsSummary.add(%*{
        "ruleId": f.ruleId,
        "verdict": $f.verdict,
        "observedValue": f.observedValue,
        "expectedThreshold": f.expectedThreshold,
        "sourceFile": f.sourceFile,
        "evidenceLocation": f.evidenceLocation,
        "sourceFingerprint": f.sourceFingerprint
      })

  echo $(%*{
    "taskId": outcome.taskId,
    "status": outcome.status,
    "checkpointPath": outcome.checkpointPath,
    "findingsPath": outcome.findingsPath,
    "reportPath": outcome.reportPath,
    "findings": findingsSummary,
    "independentVerification": verifyJson
  })

  if outcome.status == "tosFailed":
    quit(1)

when isMainModule:
  main()
