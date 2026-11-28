## examples/deep_cli.nim - Deep v0 Console Document Synthesis CLI
## ==============================================================
## Supports:
##   --init-demo=<dir>                        Initialize reproducible 3-doc contradicting corpus fixture
##   --replace-runbook=<corpusDir>            Replace contradicting ops_runbook.md with aligned v2
##   --config=<path>                          Path to deep_task_config.json
##   --run                                    Run Deep v0 from scratch
##   --resume=<checkpoint.json>               Resume Deep v0 from checkpoint in a new OS process
##   --stop-after=<stepName>                  Optional controlled interruption after step verification
##   --storage-profile=autonomous_nosql|sqlite_sql
##   --model=<ollama-model>                   Optional real local Ollama model (temperature=0.0)
##   --ollama-url=<url>                       Default http://127.0.0.1:11434

import std/[json, options, os, parseopt, strutils]
import nimagent
import ./deep/agent_app

proc main() =
  var initDemoDir = ""
  var replaceRunbookDir = ""
  var configPath = ""
  var doRun = false
  var resumePath = ""
  var stopAfter = ""
  var profileOverride = ""
  var modelName = ""
  var ollamaUrl = "http://127.0.0.1:11434"

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd:
      break
    of cmdLongOption, cmdShortOption:
      case p.key
      of "init-demo":
        initDemoDir = p.val
      of "replace-runbook":
        replaceRunbookDir = p.val
      of "config":
        configPath = p.val
      of "run":
        doRun = true
      of "resume":
        resumePath = p.val
      of "stop-after":
        stopAfter = p.val
      of "storage-profile":
        profileOverride = p.val
      of "model":
        modelName = p.val
      of "ollama-url":
        ollamaUrl = p.val
      else:
        discard
    of cmdArgument:
      discard

  if initDemoDir.len > 0:
    let prof =
      if profileOverride.len > 0: parseStorageProfileKind(profileOverride)
      else: dspkAutonomousNoSql
    let setup = initDeepContradictionFixture(initDemoDir, storageProfile = prof)
    echo $(%*{
      "initialized": true,
      "corpusDir": setup.corpusDir,
      "runDir": setup.runDir,
      "configPath": setup.configPath,
      "storageProfile": $setup.cfg.storageProfile
    })
    if not doRun and resumePath.len == 0:
      return
    if configPath.len == 0:
      configPath = setup.configPath

  if replaceRunbookDir.len > 0:
    replaceContradictingRunbookWithAlignedV2(replaceRunbookDir)
    echo $(%*{
      "replacedRunbook": true,
      "corpusDir": replaceRunbookDir
    })
    if not doRun and resumePath.len == 0:
      return

  if configPath.len == 0:
    stderr.writeLine("Usage: deep_cli --config=<deep_task_config.json> [--run | --resume=<checkpoint.json>] [--model=<ollama-model>]")
    quit(2)

  var cfg = loadDeepConfigJson(configPath)
  if profileOverride.len > 0:
    cfg.storageProfile = parseStorageProfileKind(profileOverride)
    if cfg.storageProfile == dspkSqlite and cfg.sqliteDbPath.len == 0:
      cfg.sqliteDbPath = cfg.runDir / "deep_context_index.sqlite3"

  var prov: LLMProvider = nil
  if modelName.strip().len > 0:
    let op = newOllamaProvider(
      baseUrl = ollamaUrl,
      model = modelName.strip(),
      temperature = 0.0
    )
    op.options.timeoutMs = 240_000
    op.maxRetries = 1
    prov = op

  let outcome =
    if resumePath.len > 0:
      waitFor resumeDeepTask(cfg, resumePath, provider = prov, stopAfterStep = stopAfter)
    elif doRun:
      waitFor runDeepTask(cfg, provider = prov, stopAfterStep = stopAfter)
    else:
      stderr.writeLine("Specify --run or --resume=<checkpoint.json>.")
      quit(2)

  var verdictJson = newJNull()
  if outcome.report.isSome:
    let v = verifyDeepSynthesisReport(outcome.report.get(), cfg.corpusDir)
    verdictJson = %*{
      "passed": v.passed,
      "checkedFindings": v.checkedFindings,
      "verifiedCitations": v.verifiedCitations,
      "errors": v.errors
    }

  echo $(%*{
    "taskId": outcome.taskResult.taskId,
    "status": $outcome.taskResult.status,
    "businessStatus": $outcome.taskResult.businessStatus,
    "storageProfile": $cfg.storageProfile,
    "modelUsed": (if modelName.len > 0: modelName else: "deterministic_offline"),
    "checkpointPath": outcome.checkpointPath,
    "reportPath": outcome.reportPath,
    "markdownPath": outcome.markdownPath,
    "stepsUsed": outcome.taskResult.state.budget.stepsUsed,
    "toolCallsUsed": outcome.taskResult.state.budget.toolCallsUsed,
    "inferencesUsed": outcome.taskResult.state.budget.inferencesUsed,
    "totalTokens": outcome.taskResult.state.budget.tokensUsed.totalTokens,
    "independentVerification": verdictJson
  })

  if outcome.taskResult.status == tosFailed:
    quit(1)

when isMainModule:
  main()
