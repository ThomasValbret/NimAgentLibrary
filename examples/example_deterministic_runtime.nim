## example_deterministic_runtime.nim
## =================================
## Reproducible CLI harness demonstrating all three deterministic & hybrid runtime
## workflows in NimAgent (plus real OS-process crash modes for integration tests):
##
##   1. Parcours 1 (100% Offline Deterministic):
##      ./build/examples/example_deterministic_runtime --parcours=offline --workdir=/tmp/nimagent_demo_offline
##
##   2. Parcours 2 (Simulated Provider Outage -> Deterministic Fallback):
##      ./build/examples/example_deterministic_runtime --parcours=fallback --workdir=/tmp/nimagent_demo_fallback
##
##   3. Parcours 3 (Controlled Stop + Export in Process 1 -> Cross-Process Resume in Process 2):
##      ./build/examples/example_deterministic_runtime --parcours=export --workdir=/tmp/nimagent_demo_resume && \
##      ./build/examples/example_deterministic_runtime --parcours=resume --workdir=/tmp/nimagent_demo_resume

import std/[json, options, os, parseopt, strutils, tables]
import ../src/nimagent
import ./procedures/service_diagnostic

proc c_exit(status: cint) {.importc: "_exit", header: "<unistd.h>", noreturn.}

type
  SimulatedOutageProvider = ref object of LLMProvider
    apiKey*: string
    callCount*: int
    failFromCall*: int

method generate*(
  p: SimulatedOutageProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.callCount
  if p.callCount >= p.failFromCall:
    raiseProviderUnavailable(
      "HTTP 503 Service Unavailable: upstream inference endpoint unreachable",
      providerName = "simulated-remote-llm",
      statusCode = 503
    )

  return Message(
    role: Role.Assistant,
    content: "Reading service.json to inspect configured runtime mode.",
    toolCalls: @[
      ToolCall(
        id: "sim_tc_" & $p.callCount,
        name: "readDiagnosticFile",
        arguments: $(%*{"filePath": "service.json"})
      )
    ],
    usage: TokenUsage(promptTokens: 42, completionTokens: 21, totalTokens: 63)
  )

proc writeFixture(workdir: string, modeVal: string, unknownFormat: bool) =
  createDir(workdir)
  let cfgPath = workdir / "service.json"
  if unknownFormat:
    writeFile(cfgPath, $(%*{
      "schemaVersion": 99,
      "legacyFlags": ["alpha", "beta"]
    }))
  else:
    writeFile(cfgPath, pretty(%*{
      "schemaVersion": 1,
      "service": "fixture-lab-collector",
      "mode": modeVal
    }))

proc countWriteActionsInJournal(j: ExecutionJournal): int =
  if j == nil:
    return 0
  for _, rec in j.actions.pairs:
    if rec.toolName == "writeDiagnosticReport" and rec.state in {asCompleted, asReconciled}:
      inc result

proc main() {.async.} =
  var parcours = "offline"
  var workdir = getTempDir() / "nimagent_deterministic_demo"
  var checkpointOverride = ""
  var sessionId = "sess_crash_write"
  var holdMs = 350
  var modeVal = "test"
  var unknownFormat = false
  var skipInit = false

  for kind, key, val in getopt():
    case kind
    of cmdLongOption, cmdShortOption:
      case key.toLowerAscii()
      of "parcours", "p": parcours = val.toLowerAscii()
      of "workdir", "w": workdir = val
      of "checkpoint", "c": checkpointOverride = val
      of "session", "s": sessionId = val
      of "hold-ms":
        try: holdMs = max(10, parseInt(val))
        except ValueError: discard
      of "mode-value", "mode": modeVal = val
      of "unknown-format": unknownFormat = (val.len == 0 or val.toLowerAscii() in ["1", "true", "yes"])
      of "skip-init": skipInit = (val.len == 0 or val.toLowerAscii() in ["1", "true", "yes"])
      else: discard
    else:
      discard

  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = workdir

  case parcours
  of "offline":
    if not skipInit:
      if dirExists(workdir): removeDir(workdir)
      writeFixture(workdir, modeVal, unknownFormat)

    resetProviderInstantiationCount()
    let counters = newServiceDiagnosticCounters()
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters))
    let agent = newAgent("DiagOfflineWorker", tools = reg, config = cfg, offline = true, executionMode = emDirect)
    let procedure = newServiceDiagnosticProcedure(baseDir = workdir, expectedMode = "test")

    let res = await agent.runProcedure(procedure)
    let outJson = %*{
      "parcours": "offline",
      "offline": agent.offline,
      "providerIsNil": (agent.provider == nil),
      "providersInstantiated": providerInstantiationCount(),
      "status": $res.status,
      "businessStatus": $res.businessStatus,
      "businessDetail": res.businessDetail,
      "verifiedSteps": res.state.verifiedSteps,
      "readCallsInProcess": counters.readCalls,
      "writeCallsInProcess": counters.writeCalls,
      "primaryArtifactRef": res.primaryArtifactRef,
      "stepsUsed": res.state.budget.stepsUsed,
      "toolCallsUsed": res.state.budget.toolCallsUsed
    }
    echo pretty(outJson)

  of "fallback":
    if not skipInit:
      if dirExists(workdir): removeDir(workdir)
      writeFixture(workdir, modeVal, unknownFormat)

    let counters = newServiceDiagnosticCounters()
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters))
    let prov = SimulatedOutageProvider(
      apiKey: "sk-SIMULATED-DO-NOT-EXPORT",
      failFromCall: 2,
      options: defaultGenerationOptions()
    )
    let agent = newAgent("DiagHybridWorker", provider = prov, tools = reg, config = cfg)
    let procedure = newServiceDiagnosticProcedure(baseDir = workdir, expectedMode = "test")
    let hybrid = newHybridFallbackPolicy(
      primary = newLLMProcedurePolicy(),
      fallback = newDeterministicPolicy()
    )

    let res = await agent.runTask(procedure = procedure, policy = hybrid)
    let outJson = %*{
      "parcours": "fallback",
      "fallbackTriggered": res.fallbackTriggered,
      "activePolicyAfterRun": res.state.policyId,
      "status": $res.status,
      "businessStatus": $res.businessStatus,
      "verifiedSteps": res.state.verifiedSteps,
      "inferenceAttempts": res.state.budget.inferenceAttempts,
      "inferencesUsed": res.state.budget.inferencesUsed,
      "tokensUsed": res.state.budget.tokensUsed.totalTokens,
      "stepsUsed": res.state.budget.stepsUsed,
      "toolCallsUsed": res.state.budget.toolCallsUsed,
      "recordedErrorsCount": res.state.recordedErrors.len,
      "writeCallsInProcess": counters.writeCalls,
      "primaryArtifactRef": res.primaryArtifactRef
    }
    echo pretty(outJson)

  of "export":
    if not skipInit:
      if dirExists(workdir): removeDir(workdir)
      writeFixture(workdir, modeVal, unknownFormat)

    resetProviderInstantiationCount()
    let counters = newServiceDiagnosticCounters()
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters))
    let agent = newAgent("DiagExporter", tools = reg, config = cfg, offline = true, executionMode = emDirect)
    let procedure = newServiceDiagnosticProcedure(baseDir = workdir, expectedMode = "test")

    # Stop cleanly right after `write_report` and BEFORE `verify_report`
    let res = await agent.runProcedure(procedure, stopAfterStep = "write_report")
    let cpPath = if checkpointOverride.len > 0: checkpointOverride else: workdir / "checkpoint.json"
    agent.exportTaskCheckpoint(res.state, cpPath)

    let outJson = %*{
      "parcours": "export",
      "processId": getCurrentProcessId(),
      "providersInstantiated": providerInstantiationCount(),
      "status": $res.status,
      "verifiedSteps": res.state.verifiedSteps,
      "readCallsInProcess": counters.readCalls,
      "writeCallsInProcess": counters.writeCalls,
      "totalWriteActionsInJournal": countWriteActionsInJournal(agent.journal),
      "checkpointPath": cpPath
    }
    echo pretty(outJson)

  of "resume":
    resetProviderInstantiationCount()
    let counters = newServiceDiagnosticCounters()
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters))
    let agent = newAgent("DiagResumer", tools = reg, config = cfg, offline = true, executionMode = emDirect)
    let procedure = newServiceDiagnosticProcedure(baseDir = workdir, expectedMode = "test")
    let procReg = newProcedureRegistry([procedure])
    let cpPath = if checkpointOverride.len > 0: checkpointOverride else: workdir / "checkpoint.json"

    let res = await agent.resumeFromCheckpoint(
      checkpointPath = cpPath,
      procedures = procReg,
      resumeBaseDir = workdir
    )

    let outJson = %*{
      "parcours": "resume",
      "processId": getCurrentProcessId(),
      "providersInstantiated": providerInstantiationCount(),
      "status": $res.status,
      "businessStatus": $res.businessStatus,
      "verifiedSteps": res.state.verifiedSteps,
      "readCallsInProcess": counters.readCalls,
      "writeCallsInProcess": counters.writeCalls,
      "totalWriteActionsInJournal": countWriteActionsInJournal(agent.journal),
      "primaryArtifactRef": res.primaryArtifactRef
    }
    echo pretty(outJson)

  of "crash-mid-write":
    if not skipInit:
      if dirExists(workdir): removeDir(workdir)
      writeFixture(workdir, modeVal, false)

    let store = newFileStorageBackend(workdir / "durable_store", sessionId, syncPolicy = sspFsync)
    let counters = newServiceDiagnosticCounters()
    let crashHook = proc(absPath: string) =
      # Crash OS process abruptly right after bytes hit disk, BEFORE `jekToolCompleted` is logged!
      c_exit(42)
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters, afterWriteStartedHook = crashHook))
    let agent = newAgent("CrashMidWriteWorker", tools = reg, config = cfg, storage = store, offline = true, executionMode = emDirect)
    let procedure = newServiceDiagnosticProcedure(
      baseDir = workdir,
      expectedMode = "test",
      enablePassiveWriteReconcile = true
    )
    discard await agent.runProcedure(procedure)

  of "crash-before-write":
    if not skipInit:
      if dirExists(workdir): removeDir(workdir)
      writeFixture(workdir, modeVal, false)

    let store = newFileStorageBackend(workdir / "durable_store", sessionId, syncPolicy = sspFsync)
    let counters = newServiceDiagnosticCounters()
    let crashBeforeHook = proc(absPath: string) =
      # Crash OS process right after `jekToolStarted` was fsynced, BEFORE overwriting any existing `report.json`!
      c_exit(44)
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters, beforeWriteDiskHook = crashBeforeHook))
    let agent = newAgent("CrashBeforeWriteWorker", tools = reg, config = cfg, storage = store, offline = true, executionMode = emDirect)
    let procedure = newServiceDiagnosticProcedure(
      baseDir = workdir,
      expectedMode = "test",
      enablePassiveWriteReconcile = true
    )
    discard await agent.runProcedure(procedure)

  of "hold-lock-after-crash":
    try:
      let store = newFileStorageBackend(workdir / "durable_store", sessionId, syncPolicy = sspFsync)
      os.sleep(holdMs)
      let outJson = %*{
        "processId": getCurrentProcessId(),
        "acquired": true,
        "recoveredStaleLock": store.lastRecovery.recoveredStaleLock,
        "recordsLoaded": store.lastRecovery.recordsLoaded
      }
      store.close()
      echo($outJson)
    except StorageError as e:
      let outJson = %*{
        "processId": getCurrentProcessId(),
        "acquired": false,
        "error": e.msg
      }
      echo($outJson)
      quit(11)

  of "crash-mid-unprobeable":
    createDir(workdir)
    let store = newFileStorageBackend(workdir / "durable_store", "sess_crash_ext", syncPolicy = sspFsync)
    let extTool = Tool(
      name: "notifyLabWebhook",
      description: "Sends non-idempotent external webhook notification.",
      schema: %*{
        "type": "object",
        "properties": {"payload": {"type": "string"}},
        "required": ["payload"]
      },
      securityLevel: secStandard,
      permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} =
        # Crash OS process right after `jekToolStarted` was durably fsynced to `FileStorageBackend`!
        c_exit(43)
    )
    let reg = newToolRegistry([extTool])
    let agent = newAgent("CrashExternalWorker", tools = reg, config = cfg, storage = store, offline = true, executionMode = emDirect)
    let extProc = newProcedure(
      id = "external_notify_proc",
      goal = "Notify external lab webhook once.",
      steps = @[
        newProcedureStep(
          name = "send_webhook",
          description = "Invoke external webhook.",
          referencedTools = @["notifyLabWebhook"],
          isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("send_webhook"),
          proposeAction = proc(v: TaskStateView): ProposedToolAction =
            ProposedToolAction(
              stepName: "send_webhook",
              toolName: "notifyLabWebhook",
              arguments: %*{"payload": "ping"}
            ),
          verify = proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome =
            passOutcome("sent")
        )
      ]
    )
    discard await agent.runProcedure(extProc)

  else:
    stderr.writeLine("Unknown --parcours=" & parcours)
    quit(2)

when isMainModule:
  waitFor main()
