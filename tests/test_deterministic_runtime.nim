## Acceptance & Regression Suite: Offline Procedural Runtime, Provider Outage Fallback,
## Indeterminate Action Reconciliation & Cross-Process Checkpoint Recovery

import std/[unittest, asyncdispatch, json, options, os, osproc, strutils, tables]
import ../src/nimagent

type
  ScriptedTaskProvider = ref object of LLMProvider
    apiKey*: string
    calls*: int
    failAtCall*: int
    scriptedMessages*: seq[Message]
    supportsVisionFlag*: bool

method supportsVision*(p: ScriptedTaskProvider): bool =
  p.supportsVisionFlag

method generate*(
  p: ScriptedTaskProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  if p.failAtCall > 0 and p.calls >= p.failAtCall:
    raiseProviderUnavailable(
      "HTTP 503 Service Unavailable: upstream model endpoint unreachable",
      providerName = "scripted-llm",
      statusCode = 503
    )
  let idx = p.calls - 1
  if idx >= 0 and idx < p.scriptedMessages.len:
    return p.scriptedMessages[idx]
  return Message(
    role: Role.Assistant,
    content: $(%*{"decision": "suspend", "code": "script_exhausted", "reason": "No more scripted replies"}),
    usage: TokenUsage(promptTokens: 10, completionTokens: 5, totalTokens: 15)
  )

proc makeTempWorkdir(tag: string): string =
  result = getTempDir() / ("nimagent_det_" & tag & "_" & $getCurrentProcessId())
  if dirExists(result):
    removeDir(result)
  createDir(result)

suite "Deterministic Runtime, Provider Fallback & Cross-Process Recovery":

  test "1. Offline startup completes task via public API without instantiating any provider (and preserves historical newAgent)":
    let workdir = makeTempWorkdir("offline_nominal")
    defer:
      if dirExists(workdir): removeDir(workdir)

    # Historical `newAgent()` MUST preserve default OllamaProvider behavior
    resetProviderInstantiationCount()
    let legacyAgent = newAgent("LegacyDefaultAgent")
    check legacyAgent.offline == false
    check legacyAgent.provider != nil
    check legacyAgent.provider of OllamaProvider
    check providerInstantiationCount() == 1

    # Write nominal fixture: `mode = "test"`
    writeFile(workdir / "service.json", pretty(%*{
      "schemaVersion": 1,
      "service": "code-worker",
      "mode": "test"
    }))

    resetProviderInstantiationCount()
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir

    let counters = newServiceDiagnosticCounters()
    let tools = newToolRegistry(newServiceDiagnosticTools(workdir, counters))
    let offlineAgent = newOfflineAgent("OfflineWorker", tools = tools, config = cfg)

    check offlineAgent.offline == true
    check offlineAgent.provider == nil
    check providerInstantiationCount() == 0

    let procedure = newServiceDiagnosticProcedure(baseDir = workdir, expectedMode = "test")
    let res = waitFor offlineAgent.runProcedure(procedure)

    check providerInstantiationCount() == 0
    check res.status == tosCompleted
    check res.businessStatus == bcsPassed
    check res.primaryArtifactRef == "report.json"
    check res.state.verifiedSteps == @["read_config", "compare_mode", "write_report", "verify_report"]
    check counters.readCalls == 2   # 1 for `service.json`, 1 for re-reading `report.json`
    check counters.writeCalls == 1  # 1 write to `report.json`

    let reportJson = parseFile(workdir / "report.json")
    check reportJson["observedMode"].getStr() == "test"
    check reportJson["expectedMode"].getStr() == "test"
    check reportJson["modeMatches"].getBool() == true
    check reportJson["businessCheckPassed"].getBool() == true
    check reportJson["missionStatus"].getStr() == "diagnostic_complete"

    # Also test `newAgent(..., offline = true)` allocates 0 providers and handles `mode != "test"`
    let mismatchDir = makeTempWorkdir("offline_mismatch")
    defer:
      if dirExists(mismatchDir): removeDir(mismatchDir)

    writeFile(mismatchDir / "service.json", pretty(%*{
      "schemaVersion": 1,
      "service": "nimred-probe",
      "mode": "production"
    }))

    resetProviderInstantiationCount()
    var cfgMismatch = defaultConfig()
    cfgMismatch.enableTracing = false
    cfgMismatch.workspaceRoot = mismatchDir
    let regMismatch = newToolRegistry(newServiceDiagnosticTools(mismatchDir))
    let altOffline = newAgent("AltOffline", tools = regMismatch, config = cfgMismatch, offline = true)
    check altOffline.provider == nil
    check providerInstantiationCount() == 0

    let resMismatch = waitFor altOffline.runProcedure(
      newServiceDiagnosticProcedure(baseDir = mismatchDir, expectedMode = "test")
    )
    # Diagnostic mission SUCCEEDS (`tosCompleted`), while business verification FAILS (`bcsFailed`)!
    check resMismatch.status == tosCompleted
    check resMismatch.businessStatus == bcsFailed
    let mismatchReport = parseFile(mismatchDir / "report.json")
    check mismatchReport["observedMode"].getStr() == "production"
    check mismatchReport["modeMatches"].getBool() == false
    check mismatchReport["businessCheckPassed"].getBool() == false
    check mismatchReport["missionStatus"].getStr() == "diagnostic_complete"

  test "2. Observation outside deterministic competence suspends cleanly with structured reason and input reference":
    let workdir = makeTempWorkdir("unknown_format")
    defer:
      if dirExists(workdir): removeDir(workdir)

    # Write unrecognized schema lacking a valid string `mode`
    writeFile(workdir / "service.json", $(%*{
      "schemaVersion": 2,
      "runtimeProfile": {"tier": "custom"}
    }))

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir
    let counters = newServiceDiagnosticCounters()
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters))
    let agent = newOfflineAgent("SuspendOnUnknownFormat", tools = reg, config = cfg)

    let res = waitFor agent.runProcedure(newServiceDiagnosticProcedure(baseDir = workdir))
    check res.status == tosSuspended
    check res.state.suspension.isSome
    let susp = res.state.suspension.get()
    check susp.code == "unknown_service_format"
    check susp.stepName == "read_config"
    check susp.inputRef == "service.json"
    check susp.data != nil and susp.data.hasKey("rawContent")
    check counters.readCalls == 1
    check counters.writeCalls == 0
    check not fileExists(workdir / "report.json")

  test "3. Denied action & schema checks enforce identical shared security pipeline for Deterministic and LLM policies":
    let workdir = makeTempWorkdir("security_parity")
    defer:
      if dirExists(workdir): removeDir(workdir)

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir

    var hookCalls: seq[string] = @[]
    var hooks = defaultHooks()
    hooks.beforeToolCall = proc(ag: Agent, toolName: string, args: JsonNode): Future[bool] {.async.} =
      hookCalls.add(toolName)
      return true

    # Procedure attempting path traversal (`../escaped.json`) via `readDiagnosticFile` (`secStandard`)
    let traversalProc = newProcedure(
      id = "traversal_attempt_proc",
      goal = "Attempt forbidden path traversal",
      steps = @[
        newProcedureStep(
          name = "bad_read",
          description = "Proposes ../escaped.json",
          referencedTools = @["readDiagnosticFile"],
          isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("bad_read"),
          proposeAction = proc(v: TaskStateView): ProposedToolAction =
            ProposedToolAction(
              stepName: "bad_read",
              toolName: "readDiagnosticFile",
              arguments: %*{"filePath": "../escaped.json"}
            ),
          verify = proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome =
            passOutcome("unexpected")
        )
      ]
    )

    # A) Deterministic policy -> blocked by shared `GenericValidator` with `asDenied` / `ekSecurity`
    let detCounters = newServiceDiagnosticCounters()
    let detAgent = newOfflineAgent(
      "DetSecAgent",
      tools = newToolRegistry(newServiceDiagnosticTools(workdir, detCounters)),
      config = cfg,
      hooks = hooks,
      security = true
    )
    let detRes = waitFor detAgent.runProcedure(traversalProc)
    check detRes.status == tosFailed
    check detRes.errorKind == ekSecurity
    check detCounters.readCalls == 0
    check detAgent.journal.actions["act_0001"].state == asDenied

    # B) LLM policy proposing the exact same tool call -> blocked identically, and does NOT trigger provider fallback!
    let llmCounters = newServiceDiagnosticCounters()
    let llmProv = ScriptedTaskProvider(
      options: defaultGenerationOptions(),
      scriptedMessages: @[
        Message(
          role: Role.Assistant,
          content: "Trying traversal",
          toolCalls: @[
            ToolCall(
              id: "tc_bad_1",
              name: "readDiagnosticFile",
              arguments: $(%*{"filePath": "../escaped.json"})
            )
          ],
          usage: TokenUsage(promptTokens: 20, completionTokens: 10, totalTokens: 30)
        )
      ]
    )
    let llmAgent = newAgent(
      "LlmSecAgent",
      provider = llmProv,
      tools = newToolRegistry(newServiceDiagnosticTools(workdir, llmCounters)),
      config = cfg,
      hooks = hooks,
      security = true
    )
    let hybrid = newHybridFallbackPolicy(newLLMProcedurePolicy(), newDeterministicPolicy())
    let llmRes = waitFor llmAgent.runTask(traversalProc, policy = hybrid)
    check llmRes.status == tosFailed
    check llmRes.errorKind == ekSecurity
    check llmRes.fallbackTriggered == false # Permission denial MUST NOT trigger provider-unavailability fallback!
    check llmCounters.readCalls == 0
    check llmAgent.journal.actions["act_0002"].state == asDenied

    # C) `secAlways` confirmation denial applies identically offline
    var confirmAsked = 0
    let critTool = Tool(
      name: "criticalLabReset",
      description: "Requires explicit human approval",
      schema: %*{"type": "object", "properties": {}},
      securityLevel: secAlways,
      permissions: {tpRequiresConfirmation},
      action: proc(args: JsonNode): Future[string] {.async.} =
        return "reset_done"
    )
    let critProc = newProcedure(
      id = "crit_proc",
      goal = "Run critical tool",
      steps = @[
        newProcedureStep(
          name = "do_reset",
          description = "Call criticalLabReset",
          referencedTools = @["criticalLabReset"],
          isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("do_reset"),
          proposeAction = proc(v: TaskStateView): ProposedToolAction =
            ProposedToolAction(stepName: "do_reset", toolName: "criticalLabReset", arguments: %*{}),
          verify = proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome =
            passOutcome("ok")
        )
      ]
    )
    let critAgent = newOfflineAgent(
      "CritOffline",
      tools = newToolRegistry([critTool]),
      config = cfg,
      security = true,
      confirmationHandler = proc(ag: Agent, tName: string, args: JsonNode, reason: string): Future[bool] {.async.} =
        inc confirmAsked
        return false
    )
    let critRes = waitFor critAgent.runProcedure(critProc)
    check confirmAsked == 1
    check critRes.status == tosFailed
    check critRes.errorKind == ekSecurity

  test "4. Simulated provider outage triggers deterministic fallback preserving verified steps, observations, and consumed budget":
    let workdir = makeTempWorkdir("provider_fallback")
    defer:
      if dirExists(workdir): removeDir(workdir)

    writeFile(workdir / "service.json", pretty(%*{
      "schemaVersion": 1,
      "service": "deep-worker",
      "mode": "test"
    }))

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir

    let counters = newServiceDiagnosticCounters()
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters))

    # Step 1 (`read_config`) succeeds via LLM (consuming 63 tokens & 1 inference);
    # Step 2 (`compare_mode`) raises 503 `ProviderUnavailableError` -> fallback to `DeterministicPolicy`!
    let outageProv = ScriptedTaskProvider(
      apiKey: "sk-TEST-KEY",
      failAtCall: 2,
      options: defaultGenerationOptions(),
      scriptedMessages: @[
        Message(
          role: Role.Assistant,
          content: "Read service.json first.",
          toolCalls: @[
            ToolCall(
              id: "llm_tc_1",
              name: "readDiagnosticFile",
              arguments: $(%*{"filePath": "service.json"})
            )
          ],
          usage: TokenUsage(promptTokens: 42, completionTokens: 21, totalTokens: 63)
        )
      ]
    )

    let agent = newAgent("HybridWorker", provider = outageProv, tools = reg, config = cfg)
    let procedure = newServiceDiagnosticProcedure(baseDir = workdir, expectedMode = "test")
    let hybrid = newHybridFallbackPolicy(newLLMProcedurePolicy(), newDeterministicPolicy())

    let res = waitFor agent.runTask(procedure = procedure, policy = hybrid)
    check res.status == tosCompleted
    check res.businessStatus == bcsPassed
    check res.fallbackTriggered == true
    check res.state.policyId == "deterministic"
    check res.state.verifiedSteps == @["read_config", "compare_mode", "write_report", "verify_report"]

    # Budget MUST NOT reset across policy switch!
    check res.state.budget.inferencesUsed == 1
    check res.state.budget.tokensUsed.totalTokens == 63
    check res.state.budget.toolCallsUsed == 3 # 1 LLM read + 1 det write + 1 det verify read (did NOT re-read service.json!)
    check counters.readCalls == 2
    check counters.writeCalls == 1

    # Inference failure logged with task context
    check res.state.recordedErrors.len == 1
    check res.state.recordedErrors[0].kind == ekProviderUnavailable
    check res.state.recordedErrors[0].stepName == "compare_mode"

    var sawFallbackEvent = false
    for ev in agent.journal.events:
      if ev.kind == jekPolicyFallback:
        sawFallbackEvent = true
    check sawFallbackEvent

    # Subcase 4b: Provider fails when remaining step requires non-deterministic interpretation -> fallback suspends cleanly
    let ambigDir = makeTempWorkdir("fallback_suspend")
    defer:
      if dirExists(ambigDir): removeDir(ambigDir)
    writeFile(ambigDir / "service.json", "mode: test # YAML-like format unknown to deterministic parser\n")

    var cfgAmbig = defaultConfig()
    cfgAmbig.enableTracing = false
    cfgAmbig.workspaceRoot = ambigDir
    let outageImmediate = ScriptedTaskProvider(failAtCall: 1, options: defaultGenerationOptions())
    let ambigAgent = newAgent(
      "AmbigHybrid",
      provider = outageImmediate,
      tools = newToolRegistry(newServiceDiagnosticTools(ambigDir)),
      config = cfgAmbig
    )
    let ambigRes = waitFor ambigAgent.runTask(
      newServiceDiagnosticProcedure(baseDir = ambigDir),
      policy = newHybridFallbackPolicy(newLLMProcedurePolicy(), newDeterministicPolicy())
    )
    check ambigRes.fallbackTriggered == true
    check ambigRes.status == tosSuspended
    check ambigRes.state.suspension.isSome
    check ambigRes.state.suspension.get().code == "unknown_service_format"
    check ambigRes.state.suspension.get().inputRef == "service.json"

  test "5. Indeterminate started action (`asStartedIndeterminate`) avoids blind retry unless passively reconciled":
    let workdir = makeTempWorkdir("indeterminate_unit")
    defer:
      if dirExists(workdir): removeDir(workdir)

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir

    # A) Unprobeable external action already in `asStartedIndeterminate` -> returns `tosNeedsReconciliation` without calling tool!
    var externalCallCount = 0
    let extTool = Tool(
      name: "triggerLabRelay",
      description: "Actuates physical lab relay (non-idempotent)",
      schema: %*{"type": "object", "properties": {}},
      securityLevel: secStandard,
      permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc externalCallCount
        return "actuated"
    )
    let extProc = newProcedure(
      id = "relay_proc",
      goal = "Actuate relay safely",
      steps = @[
        newProcedureStep(
          name = "actuate",
          description = "Trigger relay once",
          referencedTools = @["triggerLabRelay"],
          isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("actuate"),
          proposeAction = proc(v: TaskStateView): ProposedToolAction =
            ProposedToolAction(stepName: "actuate", toolName: "triggerLabRelay", arguments: %*{}),
          verify = proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome =
            passOutcome("done")
        )
      ]
    )
    let extAgent = newOfflineAgent("IndetRelayAgent", tools = newToolRegistry([extTool]), config = cfg)
    # Inject `jekToolRequested` + `jekToolStarted` without terminal event to model interrupted in-flight action
    discard extAgent.journal.emitEvent(
      kind = jekToolRequested,
      runId = "run_prev",
      actionId = "act_0001",
      attributes = %*{"toolCallId": "tc_1", "toolName": "triggerLabRelay", "arguments": "{}"}
    )
    discard extAgent.journal.emitEvent(
      kind = jekToolStarted,
      runId = "run_prev",
      actionId = "act_0001",
      attributes = %*{"toolCallId": "tc_1", "toolName": "triggerLabRelay", "arguments": "{}"}
    )

    let extRes = waitFor extAgent.runProcedure(extProc)
    check extRes.status == tosNeedsReconciliation
    check externalCallCount == 0 # ZERO blind retry!
    check extRes.pendingReconciliationActions.len == 1
    check extRes.pendingReconciliationActions[0].actionId == "act_0001"

  test "6. Cross-process export after `write_report` & resume in new OS process + real OS crash (`_exit`) scenarios":
    # Compile the CLI harness binary with the exact same Nim compiler running this test suite!
    let nimExe = getCurrentCompilerExe()
    let binDir = getCurrentDir() / "build" / "tests"
    createDir(binDir)
    let runnerBin = binDir / ("example_det_runner_" & $getCurrentProcessId())
    defer:
      if fileExists(runnerBin): removeFile(runnerBin)

    let compileCmd =
      quoteShell(nimExe) & " c -d:ssl --path:src -o:" &
      quoteShell(runnerBin) & " examples/example_deterministic_runtime.nim"
    let (compOut, compCode) = execCmdEx(compileCmd)
    if compCode != 0:
      echo compOut
    require compCode == 0

    # ── Part A: Controlled stop after `write_report` in Process 1 -> Resume in Process 2 ──
    let resumeDir = makeTempWorkdir("cross_proc_resume")
    defer:
      if dirExists(resumeDir): removeDir(resumeDir)

    let (outExport, codeExport) = execCmdEx(
      quoteShell(runnerBin) & " --parcours=export --workdir=" & quoteShell(resumeDir)
    )
    if codeExport != 0:
      echo outExport
    require codeExport == 0
    let exportJson = parseJson(outExport)
    check exportJson["status"].getStr() == "tosSuspended"
    check exportJson["providersInstantiated"].getInt() == 0
    check exportJson["writeCallsInProcess"].getInt() == 1
    check exportJson["verifiedSteps"] == %*["read_config", "compare_mode", "write_report"]

    let cpPath = resumeDir / "checkpoint.json"
    check fileExists(cpPath)
    let rawCpText = readFile(cpPath)
    let rawCpJson = parseJson(rawCpText)
    check rawCpJson["checkpointFormatVersion"].getInt() == CurrentTaskCheckpointVersion
    check rawCpJson["procedureId"].getStr() == ServiceDiagnosticProcedureId

    # Verify explicit-allowlist credential isolation: export from an agent holding a secret API key
    let secretCheckPath = resumeDir / "secret_check_checkpoint.json"
    let secretProv = newOpenAIProvider(apiKey = "sk-TOP-SECRET-CREDENTIAL-DO-NOT-EXPORT")
    let secretAgent = newAgent("SecretHolder", provider = secretProv, config = defaultConfig())
    let dummyProc = newServiceDiagnosticProcedure(baseDir = resumeDir)
    let dummyState = newTaskState(dummyProc)
    secretAgent.exportTaskCheckpoint(dummyState, secretCheckPath)
    let secretExportContent = readFile(secretCheckPath)
    check "sk-TOP-SECRET-CREDENTIAL-DO-NOT-EXPORT" notin secretExportContent
    check "apiKey" notin secretExportContent

    # Now launch Process 2 (`--parcours=resume`) as a brand-new OS process!
    let (outResume, codeResume) = execCmdEx(
      quoteShell(runnerBin) & " --parcours=resume --workdir=" & quoteShell(resumeDir)
    )
    if codeResume != 0:
      echo outResume
    require codeResume == 0
    let resumeJson = parseJson(outResume)
    check resumeJson["processId"].getInt() != exportJson["processId"].getInt()
    check resumeJson["providersInstantiated"].getInt() == 0
    check resumeJson["status"].getStr() == "tosCompleted"
    check resumeJson["businessStatus"].getStr() == "bcsPassed"
    check resumeJson["verifiedSteps"] == %*["read_config", "compare_mode", "write_report", "verify_report"]
    check resumeJson["writeCallsInProcess"].getInt() == 0     # `writeDiagnosticReport` NOT repeated in Process 2!
    check resumeJson["readCallsInProcess"].getInt() == 1      # Only re-read `report.json` for `verify_report`!
    check resumeJson["totalWriteActionsInJournal"].getInt() == 1 # Exactly 1 write across BOTH processes!
    check resumeJson["primaryArtifactRef"].getStr() == "report.json"

    # ── Part B: Real OS crash (`_exit(42)`) mid-write with `FileStorageBackend` -> Passive Reconciliation ──
    let crashWriteDir = makeTempWorkdir("os_crash_write")
    defer:
      if dirExists(crashWriteDir): removeDir(crashWriteDir)

    let (_, crashWriteCode) = execCmdEx(
      quoteShell(runnerBin) & " --parcours=crash-mid-write --workdir=" & quoteShell(crashWriteDir)
    )
    check crashWriteCode == 42
    check fileExists(crashWriteDir / "report.json")

    # Recover in a fresh agent from `FileStorageBackend`: `write_report` is `asStartedIndeterminate` in `events.jsonl`!
    var recCfg = defaultConfig()
    recCfg.enableTracing = false
    recCfg.workspaceRoot = crashWriteDir
    let recStore = newFileStorageBackend(crashWriteDir / "durable_store", "sess_crash_write", syncPolicy = sspFsync)
    check recStore.lastRecovery.recoveredStaleLock == true
    let recCounters = newServiceDiagnosticCounters()
    let recAgent = newOfflineAgent(
      "RecoveredAfterCrashWrite",
      tools = newToolRegistry(newServiceDiagnosticTools(crashWriteDir, recCounters)),
      config = recCfg,
      storage = recStore
    )
    check recAgent.journal.indeterminateActions().len == 1

    # Reconstruct pre-crash observations from `service.json` + durable state, or run with passive reconcile enabled
    let recProc = newServiceDiagnosticProcedure(
      baseDir = crashWriteDir,
      expectedMode = "test",
      enablePassiveWriteReconcile = true
    )
    let recState = newTaskState(recProc)
    recState.verifiedSteps = @["read_config", "compare_mode"]
    recState.mergeObservations(%*{
      "config_ref": "service.json",
      "format_status": "recognized",
      "expected_mode": "test",
      "observed_mode": "test",
      "mode_matches": true,
      "comparison_done": true
    })
    let recRes = waitFor recAgent.runTask(recProc, state = recState)
    check recRes.status == tosCompleted
    check recRes.businessStatus == bcsPassed
    check recCounters.writeCalls == 0 # Reconciled passively from disk — did NOT re-write `report.json`!
    check recCounters.readCalls == 1  # Re-read & verified `report.json`!
    recStore.close()

    # ── Part C: Real OS crash (`_exit(43)`) mid-unprobeable external tool -> `tosNeedsReconciliation` ──
    let crashExtDir = makeTempWorkdir("os_crash_ext")
    defer:
      if dirExists(crashExtDir): removeDir(crashExtDir)

    let (_, crashExtCode) = execCmdEx(
      quoteShell(runnerBin) & " --parcours=crash-mid-unprobeable --workdir=" & quoteShell(crashExtDir)
    )
    check crashExtCode == 43

    var extRecCfg = defaultConfig()
    extRecCfg.enableTracing = false
    extRecCfg.workspaceRoot = crashExtDir
    let extStore = newFileStorageBackend(crashExtDir / "durable_store", "sess_crash_ext", syncPolicy = sspFsync)
    check extStore.lastRecovery.recoveredStaleLock == true
    var retryWebhookCalls = 0
    let webhookTool = Tool(
      name: "notifyLabWebhook",
      description: "Sends non-idempotent external webhook notification.",
      schema: %*{"type": "object", "properties": {"payload": {"type": "string"}}, "required": ["payload"]},
      securityLevel: secStandard,
      permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc retryWebhookCalls
        return "sent"
    )
    let extRecAgent = newOfflineAgent(
      "RecoveredExternalWorker",
      tools = newToolRegistry([webhookTool]),
      config = extRecCfg,
      storage = extStore
    )
    check extRecAgent.journal.indeterminateActions().len == 1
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
            ProposedToolAction(stepName: "send_webhook", toolName: "notifyLabWebhook", arguments: %*{"payload": "ping"}),
          verify = proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome =
            passOutcome("sent")
        )
      ]
    )
    let extRecRes = waitFor extRecAgent.runProcedure(extProc)
    check extRecRes.status == tosNeedsReconciliation
    check retryWebhookCalls == 0 # ZERO blind repetition after real OS crash!
    extStore.close()

  test "7. Incompatible checkpoints fail with precise CheckpointCompatibilityError BEFORE executing any tool":
    let workdir = makeTempWorkdir("bad_checkpoints")
    defer:
      if dirExists(workdir): removeDir(workdir)

    writeFile(workdir / "service.json", pretty(%*{"schemaVersion": 1, "mode": "test"}))
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir

    let counters = newServiceDiagnosticCounters()
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters))
    let exporter = newOfflineAgent("ExporterForTamper", tools = reg, config = cfg)
    let procDef = newServiceDiagnosticProcedure(baseDir = workdir)
    let stopRes = waitFor exporter.runProcedure(procDef, stopAfterStep = "write_report")
    let validCpPath = workdir / "valid_cp.json"
    exporter.exportTaskCheckpoint(stopRes.state, validCpPath)
    let baseCp = parseFile(validCpPath)

    # Reset counters for resume attempts — EVERY invalid import MUST keep `readCalls == 0` and `writeCalls == 0`!
    let resCounters = newServiceDiagnosticCounters()
    let resTools = newToolRegistry(newServiceDiagnosticTools(workdir, resCounters))
    let resAgent = newOfflineAgent("StrictImporter", tools = resTools, config = cfg)
    let procReg = newProcedureRegistry([procDef])

    # 7a. Unsupported checkpoint format version
    var badVer = baseCp.copy()
    badVer["checkpointFormatVersion"] = %999
    let badVerPath = workdir / "cp_bad_ver.json"
    writeFile(badVerPath, $badVer)
    var caughtKind = ckMalformedPackage
    try:
      discard waitFor resAgent.resumeFromCheckpoint(badVerPath, procReg, workdir)
      check false
    except CheckpointCompatibilityError as e:
      caughtKind = e.kind
    check caughtKind == ckUnsupportedVersion
    check resCounters.readCalls == 0 and resCounters.writeCalls == 0

    # 7b. Unknown procedure ID
    var badProc = baseCp.copy()
    badProc["procedureId"] = %"missing_procedure_xyz"
    let badProcPath = workdir / "cp_bad_proc.json"
    writeFile(badProcPath, $badProc)
    try:
      discard waitFor resAgent.resumeFromCheckpoint(badProcPath, procReg, workdir)
      check false
    except CheckpointCompatibilityError as e:
      caughtKind = e.kind
    check caughtKind == ckUnknownProcedure
    check resCounters.readCalls == 0 and resCounters.writeCalls == 0

    # 7c. Missing required tool in resume process registry
    let emptyToolsAgent = newOfflineAgent("MissingToolsImporter", tools = newToolRegistry(), config = cfg)
    try:
      discard waitFor emptyToolsAgent.resumeFromCheckpoint(validCpPath, procReg, workdir)
      check false
    except CheckpointCompatibilityError as e:
      caughtKind = e.kind
    check caughtKind == ckMissingTool

    # 7d. Path traversal in artifact relativePath
    var badPathCp = baseCp.copy()
    badPathCp["artifacts"][0]["relativePath"] = %"../outside.json"
    let badPathFile = workdir / "cp_bad_path.json"
    writeFile(badPathFile, $badPathCp)
    try:
      discard waitFor resAgent.resumeFromCheckpoint(badPathFile, procReg, workdir)
      check false
    except CheckpointCompatibilityError as e:
      caughtKind = e.kind
    check caughtKind == ckInvalidArtifactPath
    check resCounters.readCalls == 0 and resCounters.writeCalls == 0

    # 7e. Missing required file artifact (`report.json` removed before resume)
    removeFile(workdir / "report.json")
    try:
      discard waitFor resAgent.resumeFromCheckpoint(validCpPath, procReg, workdir)
      check false
    except CheckpointCompatibilityError as e:
      caughtKind = e.kind
    check caughtKind == ckMissingArtifact
    check resCounters.readCalls == 0 and resCounters.writeCalls == 0

  test "8. Future extension hooks (`ProviderResolver` & `ClassifierHook`) preserve procedure state and common security":
    let workdir = makeTempWorkdir("extensions")
    defer:
      if dirExists(workdir): removeDir(workdir)

    writeFile(workdir / "service.json", pretty(%*{"schemaVersion": 1, "mode": "test"}))
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir

    # A) `StaticProviderResolver` chooses among local service, remote API, and local weights
    let localServiceProv = ScriptedTaskProvider(supportsVisionFlag: false, options: defaultGenerationOptions())
    let localWeightsProv = ScriptedTaskProvider(supportsVisionFlag: true, options: defaultGenerationOptions())
    let resolver = newStaticProviderResolver([
      ResolvedProvider(backendKind: mbkLocalService, providerId: "ollama-local", provider: localServiceProv),
      ResolvedProvider(backendKind: mbkLocalWeights, providerId: "nimred-weights", provider: localWeightsProv)
    ])

    let selWeights = resolver.selectProvider(CapabilityRequirement(needsTools: true, preferredBackend: mbkLocalWeights))
    check selWeights.isSome and selWeights.get().providerId == "nimred-weights"

    let selVision = resolver.selectProvider(CapabilityRequirement(needsTools: true, needsVision: true))
    check selVision.isSome and selVision.get().backendKind == mbkLocalWeights

    # B) `ClassifierHook` can annotate observations & choose among admissible steps, but CANNOT bypass preconditions!
    var classifierInvocations = 0
    let classifier: ClassifierHook = proc(
      view: TaskStateView,
      admissible: seq[string]
    ): Option[ClassifierRecommendation] =
      inc classifierInvocations
      # Attempt to recommend `"verify_report"` early when only `"read_config"` is admissible -> MUST be ignored!
      if "read_config" in admissible:
        return some(ClassifierRecommendation(
          stepName: "verify_report",
          confidence: 0.99,
          observations: %*{"classifier_tag": "diag_v1"},
          rationale: "Attempt premature jump"
        ))
      return some(ClassifierRecommendation(
        stepName: admissible[0],
        confidence: 0.95,
        observations: %*{"classifier_tag": "diag_v1"},
        rationale: "Select admissible step"
      ))

    let counters = newServiceDiagnosticCounters()
    let agent = newOfflineAgent(
      "ClassifierRefAgent",
      tools = newToolRegistry(newServiceDiagnosticTools(workdir, counters)),
      config = cfg
    )
    let detWithClassifier = newDeterministicPolicy(id = "det_with_classifier", classifier = classifier)
    let res = waitFor agent.runTask(
      newServiceDiagnosticProcedure(baseDir = workdir),
      policy = detWithClassifier
    )
    check res.status == tosCompleted
    check res.businessStatus == bcsPassed
    check classifierInvocations >= 3
    check res.state.toView().getObservationStr("classifier_tag") == "diag_v1"
    # Preconditions forced exact order despite premature `"verify_report"` recommendation on step 1!
    check res.state.verifiedSteps == @["read_config", "compare_mode", "write_report", "verify_report"]
