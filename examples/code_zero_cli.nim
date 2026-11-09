## examples/code_zero_cli.nim - Code Zero v0 Console Application
## =============================================================
## Commands:
##   code_zero_cli init-fixture --root=<dir> [--session=<id>] [--already-fixed] [--json]
##   code_zero_cli run --config=<path> [--provider=simulated|ollama|none]
##                     [--scenario=nominal_fix|outage_503|forbidden_test_patch|...]
##                     [--model=<name>] [--ollama-url=<url>]
##                     [--stop-after=<step>] [--checkpoint=<path>]
##                     [--crash-point=none|apply_before_write|apply_after_write]
##                     [--trace] [--json]
##   code_zero_cli resume --config=<path> [--provider=none|simulated|ollama]
##                        [--checkpoint=<path>] [--stop-after=<step>]
##                        [--relaunch-unresolved-format-retry] [--trace] [--json]
##     `--relaunch-unresolved-format-retry` is a distinct, explicit action: without it, resume always
##     suspends when a decision-format reformulation cannot be resolved (never re-sends it).

import std/[os, json, strutils, options, asyncdispatch]
import nimagent
import nimagent/codezero

proc parseScenario(raw: string): SimulatedPatchScenario =
  for sc in SimulatedPatchScenario:
    if $sc == raw.strip().toLowerAscii():
      return sc
  raise newException(ValueError, "Unknown simulated scenario: " & raw)

proc parseCrashPoint(raw: string): CodeZeroCrashInjectionPoint =
  for cp in CodeZeroCrashInjectionPoint:
    if $cp == raw.strip().toLowerAscii():
      return cp
  raise newException(ValueError, "Unknown crash point: " & raw)

proc buildProvider(
  providerKind: string,
  scenario: SimulatedPatchScenario,
  modelName: string,
  ollamaUrl: string
): LLMProvider =
  case providerKind.strip().toLowerAscii()
  of "none", "offline", "":
    return nil
  of "simulated", "sim":
    return newCodeZeroSimulatedProvider(scenario = scenario)
  of "ollama":
    let p = newOllamaProvider(
      baseUrl = (if ollamaUrl.len > 0: ollamaUrl else: getOllamaHost()),
      model = (if modelName.len > 0: modelName else: "qwen2.5-coder:7b"),
      temperature = 0.0
    )
    p.options.timeoutMs = 240_000
    p.maxRetries = 1
    return p
  else:
    raise newException(ValueError, "Unsupported --provider='" & providerKind & "' (expected simulated|ollama|none).")

proc outcomeToSummaryJson(outcome: CodeZeroRunOutcome): JsonNode =
  let tr = outcome.taskResult
  var suspCode = ""
  var suspReason = ""
  if tr.state != nil and tr.state.suspension.isSome:
    suspCode = tr.state.suspension.get().code
    suspReason = tr.state.suspension.get().reason

  result = %*{
    "taskId": tr.taskId,
    "runId": tr.runId,
    "status": $tr.status,
    "businessStatus": $tr.businessStatus,
    "businessDetail": tr.businessDetail,
    "summary": tr.summary,
    "errorKind": $tr.errorKind,
    "errorMessage": tr.errorMessage,
    "fallbackTriggered": tr.fallbackTriggered,
    "suspensionCode": suspCode,
    "suspensionReason": suspReason,
    "checkpointPath": outcome.checkpointPath,
    "verifiedSteps": (if tr.state != nil: tr.state.verifiedSteps else: @[])
  }
  if outcome.deliveryReport.isSome:
    result["deliveryReport"] = outcome.deliveryReport.get().toJson()
  else:
    result["deliveryReport"] = newJNull()

proc printHumanOutcome(mode: string, outcome: CodeZeroRunOutcome) =
  let tr = outcome.taskResult
  echo "=== Code Zero v0 (" & mode & ") ==="
  echo "Task ID         : " & tr.taskId
  echo "Outcome Status  : " & $tr.status
  echo "Business Status : " & $tr.businessStatus
  if tr.state != nil:
    echo "Verified Steps  : " & tr.state.verifiedSteps.join(" -> ")
    if tr.state.suspension.isSome:
      let s = tr.state.suspension.get()
      echo "Suspension      : [" & s.code & "] " & s.reason
  if tr.errorMessage.len > 0:
    echo "Error           : [" & $tr.errorKind & "] " & tr.errorMessage
  echo "Checkpoint      : " & outcome.checkpointPath
  if outcome.deliveryReport.isSome:
    let rep = outcome.deliveryReport.get()
    echo "Delivered FP    : " & rep.deliveredSourceFingerprint
    echo "Tested FP       : " & rep.testedSourceFingerprint
    echo "FP Match        : " & $rep.fingerprintsMatch
    echo "Verdict         : " & rep.businessVerdict & " (allValidationsPassed=" & $rep.allValidationsPassed & ")"
    echo "Diff File       : " & rep.deliveredDiffRelPath & " (sha256=" & rep.deliveredDiffSha256 & ")"
    echo "Report File     : " & rep.reportRelPath

proc printUsage() =
  echo """Usage:
  code_zero_cli init-fixture --root=<dir> [--session=<id>] [--already-fixed] [--json]
  code_zero_cli run --config=<task_config.json> [--provider=simulated|ollama|none]
                    [--scenario=nominal_fix|outage_503|forbidden_test_patch|...]
                    [--stop-after=<step>] [--checkpoint=<path>] [--trace] [--json]
  code_zero_cli resume --config=<task_config.json> [--provider=none|simulated|ollama]
                       [--checkpoint=<path>] [--stop-after=<step>] [--trace] [--json]"""

proc main() =
  let params = commandLineParams()
  if params.len == 0 or params[0] in ["-h", "--help", "help"]:
    printUsage()
    quit(0)

  let subcmd = params[0].toLowerAscii()
  var rootDir = ""
  var configPath = ""
  var sessionId = "codezero_session_v0"
  var alreadyFixed = false
  var providerKind = ""
  var scenarioStr = "nominal_fix"
  var modelName = ""
  var ollamaUrl = ""
  var stopAfter = ""
  var checkpointPath = ""
  var crashPointStr = "none"
  var relaunchUnresolved = false
  var enableTrace = false
  var jsonOut = false

  for arg in params[1 .. ^1]:
    if arg == "--already-fixed":
      alreadyFixed = true
    elif arg == "--trace":
      enableTrace = true
    elif arg == "--json":
      jsonOut = true
    elif arg.startsWith("--root="):
      rootDir = arg["--root=".len .. ^1]
    elif arg.startsWith("--config="):
      configPath = arg["--config=".len .. ^1]
    elif arg.startsWith("--session="):
      sessionId = arg["--session=".len .. ^1]
    elif arg.startsWith("--provider="):
      providerKind = arg["--provider=".len .. ^1]
    elif arg.startsWith("--scenario="):
      scenarioStr = arg["--scenario=".len .. ^1]
    elif arg.startsWith("--model="):
      modelName = arg["--model=".len .. ^1]
    elif arg.startsWith("--ollama-url="):
      ollamaUrl = arg["--ollama-url=".len .. ^1]
    elif arg.startsWith("--stop-after="):
      stopAfter = arg["--stop-after=".len .. ^1]
    elif arg.startsWith("--checkpoint="):
      checkpointPath = arg["--checkpoint=".len .. ^1]
    elif arg == "--relaunch-unresolved-format-retry":
      relaunchUnresolved = true
    elif arg.startsWith("--crash-point="):
      crashPointStr = arg["--crash-point=".len .. ^1]
    else:
      stderr.writeLine("Unknown flag: " & arg)
      quit(2)

  case subcmd
  of "init-fixture":
    if rootDir.strip().len == 0:
      stderr.writeLine("Missing --root=<dir> for init-fixture.")
      quit(2)
    let fx = createCodeZeroNimFixture(rootDir = rootDir, sessionId = sessionId, alreadyFixed = alreadyFixed)
    let outCfgPath = normalizedPath(absolutePath(rootDir)) / "task_config.json"
    writeFile(outCfgPath, pretty(fx.taskConfig.toJson()))
    if jsonOut:
      echo $(%*{
        "repoPath": fx.repoPath,
        "baseCommit": fx.baseCommit,
        "worktreePath": fx.worktreePath,
        "buildRootPath": fx.buildRootPath,
        "runDir": fx.runDir,
        "configPath": outCfgPath
      })
    else:
      echo "Initialized Code Zero v0 fixture:"
      echo "  Repo       : " & fx.repoPath
      echo "  BaseCommit : " & fx.baseCommit
      echo "  Worktree   : " & fx.worktreePath
      echo "  BuildRoot  : " & fx.buildRootPath
      echo "  RunDir     : " & fx.runDir
      echo "  Config     : " & outCfgPath

  of "run":
    if configPath.strip().len == 0:
      stderr.writeLine("Missing --config=<task_config.json> for run.")
      quit(2)
    var cfg = taskConfigFromJson(parseFile(configPath))
    if enableTrace:
      cfg.enableConsoleTrace = true
    let effProvider = if providerKind.len > 0: providerKind else: "simulated"
    let prov = buildProvider(effProvider, parseScenario(scenarioStr), modelName, ollamaUrl)
    let agent = newCodeZeroAgent(
      cfg = cfg,
      provider = prov,
      crashInjection = parseCrashPoint(crashPointStr)
    )
    defer:
      closeCodeZeroAgent(agent)

    let outcome = waitFor runCodeZero(
      agent = agent,
      cfg = cfg,
      checkpointOutPath = checkpointPath,
      stopAfterStep = stopAfter
    )
    if jsonOut:
      echo $(outcomeToSummaryJson(outcome))
    else:
      printHumanOutcome("run", outcome)

  of "resume":
    if configPath.strip().len == 0:
      stderr.writeLine("Missing --config=<task_config.json> for resume.")
      quit(2)
    var cfg = taskConfigFromJson(parseFile(configPath))
    if enableTrace:
      cfg.enableConsoleTrace = true
    let effProvider = if providerKind.len > 0: providerKind else: "none"
    let prov = buildProvider(effProvider, parseScenario(scenarioStr), modelName, ollamaUrl)
    let agent = newCodeZeroAgent(cfg = cfg, provider = prov)
    defer:
      closeCodeZeroAgent(agent)

    let outcome = waitFor resumeCodeZero(
      agent = agent,
      cfg = cfg,
      checkpointPath = checkpointPath,
      stopAfterStep = stopAfter,
      relaunchUnresolvedFormatRetry = relaunchUnresolved
    )
    if jsonOut:
      echo $(outcomeToSummaryJson(outcome))
    else:
      printHumanOutcome("resume", outcome)

  else:
    stderr.writeLine("Unknown subcommand: " & subcmd)
    printUsage()
    quit(2)

when isMainModule:
  main()
