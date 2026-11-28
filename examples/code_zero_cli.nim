## examples/code_zero_cli.nim - Code Zero v0 Console Application
## =============================================================
## Commands:
##   code_zero_cli init-fixture --root=<dir> [--session=<id>] [--already-fixed] [--json]
##   code_zero_cli run --config=<path> [--provider=simulated|ollama|openai-compatible|none]
##                     [--scenario=nominal_fix|outage_503|forbidden_test_patch|...]
##                     [--model=<name>] [--ollama-url=<url>] [--base-url=<url>]
##                     [--reasoning-effort=<none|low|medium|...>]
##                     [--max-completion-tokens=<n>]
##                     [--costs-endpoint=<url>] [--costs-queue-dir=<path>]
##                     [--costs-project=<id>] [--no-costs]
##                     [--stop-after=<step>] [--checkpoint=<path>]
##                     [--crash-point=none|apply_before_write|apply_after_write]
##                     [--trace] [--json]
##   code_zero_cli resume --config=<path> [--provider=none|simulated|ollama|openai-compatible]
##                        [--checkpoint=<path>] [--stop-after=<step>]
##                        [--costs-endpoint=<url>] [--costs-queue-dir=<path>]
##                        [--costs-project=<id>] [--no-costs]
##                        [--relaunch-unresolved-format-retry] [--trace] [--json]
##     `--relaunch-unresolved-format-retry` is a distinct, explicit action: without it, resume always
##     suspends when a decision-format reformulation cannot be resolved (never re-sends it).
##
## OpenAI-compatible credentials are read only from the process environment (`OPENAI_API_KEY`),
## optionally primed via local `.envkey` / `.envskeys` / `.env` files. The key is never accepted
## as a CLI argument and must not be written into mission config, journals, or checkpoints.
##
## Usage-cost telemetry (schema v2): when `--provider=openai-compatible` (unless `--no-costs`),
## attempts are queued under `<runDir>/usage_costs` and one `run_batch` per `run_id` is posted
## when `NIMAGENT_COSTS_INGEST_URL` (or `--costs-endpoint`) is set, authenticated via
## `NIMAGENT_COSTS_WRITE_TOKEN`. Drain pending batches with:
##   code_zero_cli drain-costs [--costs-queue-dir=<path>] [--costs-endpoint=<url>]

import std/[os, json, strutils, options, asyncdispatch]
import nimagent
import ./codezero/application
when NimAgentWithUsageCostsHttp:
  import nimagent/runtime/usage_costs_http
# nowUnixMs via nimagent storage backend export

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

proc looksLikeLunaModel(modelName: string): bool =
  "luna" in modelName.strip().toLowerAscii()

proc buildOpenAICompatibleProvider*(
  modelName: string,
  baseUrl: string,
  reasoningEffort: string,
  maxCompletionTokens: int
): LLMProvider =
  ## Builds an `OpenAIProvider` for Code Zero. API key comes from `OPENAI_API_KEY` only.
  let key = getApiKey("openai")
  let model = if modelName.len > 0: modelName else: "gpt-5.6-luna"
  let url = if baseUrl.len > 0: baseUrl else: "https://api.openai.com/v1"
  let p = newOpenAIProvider(apiKey = key, model = model, baseUrl = url)
  p.options.timeoutMs = 240_000
  p.options.maxRetries = 1
  # Leave temperature unset: several OpenAI reasoning models (gpt-5*) reject non-default values.

  var effort = reasoningEffort.strip()
  # Luna + tools path (Code Zero always exposes tools): require reasoning_effort=none unless overridden.
  if effort.len == 0 and looksLikeLunaModel(model):
    effort = "none"
  if effort.len > 0:
    p.options.reasoningEffort = effort

  var outCap = maxCompletionTokens
  if outCap <= 0 and (looksLikeLunaModel(model) or effort.len > 0):
    outCap = 2048
  if outCap > 0:
    p.options.maxTokens = some(outCap)
    p.options.useMaxCompletionTokens = true
  return p

proc buildProvider(
  providerKind: string,
  scenario: SimulatedPatchScenario,
  modelName: string,
  ollamaUrl: string,
  baseUrl: string,
  reasoningEffort: string,
  maxCompletionTokens: int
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
  of "openai-compatible", "openai_compatible", "openai":
    return buildOpenAICompatibleProvider(
      modelName = modelName,
      baseUrl = baseUrl,
      reasoningEffort = reasoningEffort,
      maxCompletionTokens = maxCompletionTokens
    )
  else:
    raise newException(
      ValueError,
      "Unsupported --provider='" & providerKind &
      "' (expected simulated|ollama|openai-compatible|none)."
    )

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
  code_zero_cli run --config=<task_config.json> [--provider=simulated|ollama|openai-compatible|none]
                    [--scenario=nominal_fix|outage_503|forbidden_test_patch|...]
                    [--model=<name>] [--base-url=<url>] [--ollama-url=<url>]
                    [--reasoning-effort=none|low|medium|...] [--max-completion-tokens=<n>]
                    [--costs-endpoint=<url>] [--costs-queue-dir=<path>]
                    [--costs-project=<id>] [--no-costs]
                    [--stop-after=<step>] [--checkpoint=<path>] [--trace] [--json]
  code_zero_cli resume --config=<task_config.json> [--provider=none|simulated|ollama|openai-compatible]
                       [--checkpoint=<path>] [--stop-after=<step>]
                       [--costs-endpoint=<url>] [--costs-queue-dir=<path>]
                       [--costs-project=<id>] [--no-costs] [--trace] [--json]
  code_zero_cli drain-costs [--costs-queue-dir=<path>] [--costs-endpoint=<url>]

OPENAI_API_KEY is read from the environment (optionally loaded from local .envkey).
Never pass secrets or write tokens on the command line.

NIMAGENT_COSTS_INGEST_URL / NIMAGENT_COSTS_WRITE_TOKEN control usage-cost batch upload
(default project: nimagnet). Optional: NIMAGENT_COSTS_SERVER_ID, NIMAGENT_COSTS_QUEUE_DIR,
NIMAGENT_COSTS_QUEUE_PATH, NIMAGENT_COSTS_PROJECT, NIMAGENT_COSTS_RUNNER_ID.
Pending batches stay under <runDir>/usage_costs until durable ACK.
Drain: code_zero_cli drain-costs [--costs-queue-dir=<path>] [--costs-endpoint=<url>]"""

proc attachUsageCostsIfNeeded(
  prov: LLMProvider,
  cfg: CodeZeroTaskConfig,
  scenario: string,
  disableCosts: bool,
  costsEndpoint: string,
  costsQueueDir: string,
  costsProject: string
): UsageCostEmitter =
  if prov == nil or disableCosts:
    return nil
  let runId = "cz_" & cfg.sessionId & "_" & $nowUnixMs()
  when NimAgentWithUsageCostsHttp:
    let transport: UsageCostTransport = httpUsageCostsTransport
  else:
    let transport: UsageCostTransport = nil
  result = attachCodeZeroUsageCostsEmitter(
    provider = prov,
    cfg = cfg,
    runId = runId,
    scenario = scenario,
    transport = transport,
    endpoint = costsEndpoint,
    queueDir = costsQueueDir,
    project = costsProject
  )

proc main() =
  discard loadDefaultLocalSecrets()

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
  var baseUrl = ""
  var reasoningEffort = ""
  var maxCompletionTokens = 0
  var stopAfter = ""
  var checkpointPath = ""
  var crashPointStr = "none"
  var relaunchUnresolved = false
  var enableTrace = false
  var jsonOut = false
  var queueDir = ""
  var costsEndpoint = ""
  var costsProject = ""
  var disableCosts = false

  for arg in params[1 .. ^1]:
    if arg == "--already-fixed":
      alreadyFixed = true
    elif arg == "--trace":
      enableTrace = true
    elif arg == "--json":
      jsonOut = true
    elif arg == "--no-costs":
      disableCosts = true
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
    elif arg.startsWith("--base-url="):
      baseUrl = arg["--base-url=".len .. ^1]
    elif arg.startsWith("--reasoning-effort="):
      reasoningEffort = arg["--reasoning-effort=".len .. ^1]
    elif arg.startsWith("--max-completion-tokens="):
      maxCompletionTokens = parseInt(arg["--max-completion-tokens=".len .. ^1])
    elif arg.startsWith("--stop-after="):
      stopAfter = arg["--stop-after=".len .. ^1]
    elif arg.startsWith("--checkpoint="):
      checkpointPath = arg["--checkpoint=".len .. ^1]
    elif arg.startsWith("--costs-queue-dir="):
      queueDir = arg["--costs-queue-dir=".len .. ^1]
    elif arg.startsWith("--queue-dir="):
      queueDir = arg["--queue-dir=".len .. ^1]
    elif arg.startsWith("--costs-endpoint="):
      costsEndpoint = arg["--costs-endpoint=".len .. ^1]
    elif arg.startsWith("--costs-project="):
      costsProject = arg["--costs-project=".len .. ^1]
    elif arg == "--relaunch-unresolved-format-retry":
      relaunchUnresolved = true
    elif arg.startsWith("--crash-point="):
      crashPointStr = arg["--crash-point=".len .. ^1]
    elif arg.startsWith("--api-key=") or arg.startsWith("--openai-key=") or
         arg.startsWith("--costs-token=") or arg.startsWith("--costs-write-token="):
      stderr.writeLine("Refusing secret CLI flags; set OPENAI_API_KEY / NIMAGENT_COSTS_WRITE_TOKEN in the environment or a local .envkey file.")
      quit(2)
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
    let prov = buildProvider(
      effProvider, parseScenario(scenarioStr), modelName, ollamaUrl, baseUrl,
      reasoningEffort, maxCompletionTokens
    )
    discard attachUsageCostsIfNeeded(
      prov, cfg, scenarioStr, disableCosts, costsEndpoint, queueDir, costsProject
    )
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
    let prov = buildProvider(
      effProvider, parseScenario(scenarioStr), modelName, ollamaUrl, baseUrl,
      reasoningEffort, maxCompletionTokens
    )
    discard attachUsageCostsIfNeeded(
      prov, cfg, scenarioStr, disableCosts, costsEndpoint, queueDir, costsProject
    )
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

  of "drain-costs", "--drain-costs":
    let q = if queueDir.strip().len > 0: queueDir.strip() else: defaultUsageCostsQueueDir()
    when NimAgentWithUsageCostsHttp:
      quit(drainUsageCostsQueueHttpCli(q, endpoint = costsEndpoint))
    else:
      quit(drainUsageCostsQueueCli(q, endpoint = costsEndpoint))

  else:
    stderr.writeLine("Unknown subcommand: " & subcmd)
    printUsage()
    quit(2)

when isMainModule:
  main()
