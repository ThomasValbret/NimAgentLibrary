## Acceptance & Regression Suite: Offline Procedural Runtime, Provider Outage Fallback,
## Indeterminate Action Reconciliation & Cross-Process Checkpoint Recovery

import std/[unittest, asyncdispatch, json, options, os, osproc, streams, strutils, tables]
import ../src/nimagent
import ../examples/procedures/service_diagnostic

type
  ScriptedTaskProvider = ref object of LLMProvider
    apiKey*: string
    calls*: int
    failAtCall*: int
    scriptedMessages*: seq[Message]
    seenPrompts*: seq[string]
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
  if messages.len > 0:
    p.seenPrompts.add(messages[^1].content)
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

type
  PreSendDiskProbeProvider = ref object of LLMProvider
    calls*: int
    recordsPath*: string
    sawPersistedAttemptBeforeSend*: bool
    sawStartedEventBeforeSend*: bool

method generate*(
  p: PreSendDiskProbeProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  if p.recordsPath.len > 0 and fileExists(p.recordsPath):
    let raw = readFile(p.recordsPath)
    for line in raw.splitLines():
      if line.strip().len == 0:
        continue
      let rec = parseJson(line)
      if rec{"kind"}.getStr("") == "srkWorkingMemory":
        let tsRaw = rec{"payload"}{"structuredFacts"}{"task_state_json"}.getStr("")
        if tsRaw.len > 0:
          let tsNode = parseJson(tsRaw)
          if tsNode{"budget"}{"inferenceAttempts"}.getInt(0) == p.calls:
            p.sawPersistedAttemptBeforeSend = true
      elif rec{"kind"}.getStr("") == "srkJournalEvent":
        if rec{"payload"}{"kind"}.getStr("") == "jekInferenceStarted" and
           rec{"payload"}{"attributes"}{"inferenceAttempt"}.getInt(0) == p.calls:
          p.sawStartedEventBeforeSend = true
  raiseProviderUnavailable(
    "HTTP 503 Service Unavailable during probed request",
    providerName = "disk-probe-llm",
    statusCode = 503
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
    let offlineAgent = newAgent("OfflineWorker", tools = tools, config = cfg, offline = true, executionMode = emDirect)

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
      "service": "fixture-probe",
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
    let agent = newAgent("SuspendOnUnknownFormat", tools = reg, config = cfg, offline = true, executionMode = emDirect)

    let res = waitFor agent.runProcedure(newServiceDiagnosticProcedure(baseDir = workdir))
    check res.status == tosSuspended
    check res.state.verifiedSteps == @["read_config"]
    check res.state.suspension.isSome
    let susp = res.state.suspension.get()
    check susp.code == "unknown_service_format"
    check susp.stepName == "compare_mode"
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
    let detAgent = newAgent(
      "DetSecAgent",
      tools = newToolRegistry(newServiceDiagnosticTools(workdir, detCounters)),
      config = cfg,
      hooks = hooks,
      security = true,
      offline = true, executionMode = emDirect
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
    let critAgent = newAgent(
      "CritOffline",
      tools = newToolRegistry([critTool]),
      config = cfg,
      security = true,
      confirmationHandler = proc(ag: Agent, tName: string, args: JsonNode, reason: string): Future[bool] {.async.} =
        inc confirmAsked
        return false,
      offline = true, executionMode = emDirect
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

    # Budget MUST NOT reset across policy switch: 2 generate attempts (1 success + 1 503), 1 successful response, 63 reported tokens!
    check res.state.budget.inferenceAttempts == 2
    check res.state.budget.inferencesUsed == 1
    check res.state.budget.tokensUsed.totalTokens == 63
    check res.state.toView().budget.inferenceAttempts == 2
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
    check ambigRes.state.budget.inferenceAttempts == 1
    check ambigRes.state.budget.inferencesUsed == 0
    check ambigRes.state.budget.tokensUsed.totalTokens == 0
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
    let extAgent = newAgent("IndetRelayAgent", tools = newToolRegistry([extTool]), config = cfg, offline = true, executionMode = emDirect)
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
    let recAgent = newAgent(
      "RecoveredAfterCrashWrite",
      tools = newToolRegistry(newServiceDiagnosticTools(crashWriteDir, recCounters)),
      config = recCfg,
      storage = recStore,
      offline = true, executionMode = emDirect
    )
    check recAgent.journal.indeterminateActions().len == 1

    # Recover pre-crash TaskState (`taskId`, `verifiedSteps`, `config_sha256`, `budget`) from durable `FileStorageBackend`!
    let recProc = newServiceDiagnosticProcedure(
      baseDir = crashWriteDir,
      expectedMode = "test",
      enablePassiveWriteReconcile = true
    )
    let recStateOpt = recAgent.recoverTaskState(recProc, crashWriteDir)
    require recStateOpt.isSome
    check recStateOpt.get().verifiedSteps == @["read_config", "compare_mode"]
    let recRes = waitFor recAgent.runProcedure(recProc)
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
    let extRecAgent = newAgent(
      "RecoveredExternalWorker",
      tools = newToolRegistry([webhookTool]),
      config = extRecCfg,
      storage = extStore,
      offline = true, executionMode = emDirect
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
    let exporter = newAgent("ExporterForTamper", tools = reg, config = cfg, offline = true, executionMode = emDirect)
    let procDef = newServiceDiagnosticProcedure(baseDir = workdir)
    let stopRes = waitFor exporter.runProcedure(procDef, stopAfterStep = "write_report")
    let validCpPath = workdir / "valid_cp.json"
    exporter.exportTaskCheckpoint(stopRes.state, validCpPath)
    let baseCp = parseFile(validCpPath)

    # Reset counters for resume attempts — EVERY invalid import MUST keep `readCalls == 0` and `writeCalls == 0`!
    let resCounters = newServiceDiagnosticCounters()
    let resTools = newToolRegistry(newServiceDiagnosticTools(workdir, resCounters))
    let resAgent = newAgent("StrictImporter", tools = resTools, config = cfg, offline = true, executionMode = emDirect)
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
    let emptyToolsAgent = newAgent("MissingToolsImporter", tools = newToolRegistry(), config = cfg, offline = true, executionMode = emDirect)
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
      ResolvedProvider(backendKind: mbkLocalWeights, providerId: "fixture-weights", provider: localWeightsProv)
    ])

    let selWeights = resolver.selectProvider(CapabilityRequirement(needsTools: true, preferredBackend: mbkLocalWeights))
    check selWeights.isSome and selWeights.get().providerId == "fixture-weights"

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
    let agent = newAgent(
      "ClassifierRefAgent",
      tools = newToolRegistry(newServiceDiagnosticTools(workdir, counters)),
      config = cfg,
      offline = true, executionMode = emDirect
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

  test "9. [Revue Point 1 — Portabilité réelle] Relocated package resumes in another directory after origin directory is rendered inaccessible and deleted":
    let nimExe = getCurrentCompilerExe()
    let binDir = getCurrentDir() / "build" / "tests"
    createDir(binDir)
    let runnerBin = binDir / ("example_portable_runner_" & $getCurrentProcessId())
    defer:
      if fileExists(runnerBin): removeFile(runnerBin)

    let (compOut, compCode) = execCmdEx(
      quoteShell(nimExe) & " c -d:ssl --path:src -o:" &
      quoteShell(runnerBin) & " examples/example_deterministic_runtime.nim"
    )
    if compCode != 0:
      echo compOut
    require compCode == 0

    let originDir = makeTempWorkdir("portable_origin")
    let relocatedDir = makeTempWorkdir("portable_relocated")
    defer:
      if dirExists(originDir):
        try: setFilePermissions(originDir, {fpUserRead, fpUserWrite, fpUserExec}) except CatchableError: discard
        removeDir(originDir)
      if dirExists(relocatedDir):
        removeDir(relocatedDir)

    # 1. Export in `originDir` (Process 1)
    let (outExport, codeExport) = execCmdEx(
      quoteShell(runnerBin) & " --parcours=export --workdir=" & quoteShell(originDir)
    )
    if codeExport != 0:
      echo outExport
    require codeExport == 0
    let exportJson = parseJson(outExport)
    check exportJson["status"].getStr() == "tosSuspended"
    check exportJson["writeCallsInProcess"].getInt() == 1

    # 2. Verify NO absolute path to `originDir` leaked into `checkpoint.json` or `report.json`
    let rawCp = readFile(originDir / "checkpoint.json")
    let rawReport = readFile(originDir / "report.json")
    check originDir notin rawCp
    check originDir notin rawReport

    # 3. Copy ONLY the portable package (`checkpoint.json`, `service.json`, `report.json`) to `relocatedDir`
    copyFile(originDir / "checkpoint.json", relocatedDir / "checkpoint.json")
    copyFile(originDir / "service.json", relocatedDir / "service.json")
    copyFile(originDir / "report.json", relocatedDir / "report.json")

    # 4. Render `originDir` completely inaccessible (`chmod 000` + delete entirely so even uid=0 cannot read it!)
    setFilePermissions(originDir, {})
    setFilePermissions(originDir, {fpUserRead, fpUserWrite, fpUserExec})
    removeDir(originDir)
    check not dirExists(originDir)

    # 5. Resume in Process 2 strictly from `relocatedDir`
    let (outResume, codeResume) = execCmdEx(
      quoteShell(runnerBin) & " --parcours=resume --workdir=" & quoteShell(relocatedDir)
    )
    if codeResume != 0:
      echo outResume
    require codeResume == 0
    let resumeJson = parseJson(outResume)
    check resumeJson["processId"].getInt() != exportJson["processId"].getInt()
    check resumeJson["status"].getStr() == "tosCompleted"
    check resumeJson["businessStatus"].getStr() == "bcsPassed"
    check resumeJson["writeCallsInProcess"].getInt() == 0
    check resumeJson["readCallsInProcess"].getInt() == 1
    check resumeJson["totalWriteActionsInJournal"].getInt() == 1
    check resumeJson["verifiedSteps"] == %*["read_config", "compare_mode", "write_report", "verify_report"]

  test "10. [Revue Point 2 — Verrou orphelin] Simultaneous multi-process resumers after writer crash allow strictly ONE lock winner":
    let nimExe = getCurrentCompilerExe()
    let binDir = getCurrentDir() / "build" / "tests"
    createDir(binDir)
    let runnerBin = binDir / ("example_lock_race_" & $getCurrentProcessId())
    defer:
      if fileExists(runnerBin): removeFile(runnerBin)

    let (compOut, compCode) = execCmdEx(
      quoteShell(nimExe) & " c -d:ssl --path:src -o:" &
      quoteShell(runnerBin) & " examples/example_deterministic_runtime.nim"
    )
    if compCode != 0:
      echo compOut
    require compCode == 0

    let raceDir = makeTempWorkdir("orphan_lock_race")
    defer:
      if dirExists(raceDir): removeDir(raceDir)

    # 1. Crash writer abruptly (`_exit(42)`), leaving `writer.lock` orphaned on disk
    let (_, crashCode) = execCmdEx(
      quoteShell(runnerBin) & " --parcours=crash-mid-write --workdir=" & quoteShell(raceDir)
    )
    check crashCode == 42
    check fileExists(raceDir / "durable_store" / "sess_crash_write" / "writer.lock")

    # 2. Launch THREE real OS resumers simultaneously (`startProcess` without waiting between spawns!)
    const NumConcurrentResumers = 3
    var procs: array[NumConcurrentResumers, Process]
    for i in 0 ..< NumConcurrentResumers:
      procs[i] = startProcess(
        command = runnerBin,
        args = @[
          "--parcours=hold-lock-after-crash",
          "--workdir=" & raceDir,
          "--session=sess_crash_write",
          "--hold-ms=450"
        ],
        options = {poUsePath}
      )

    var winners = 0
    var rejected = 0
    for i in 0 ..< NumConcurrentResumers:
      let outStr = procs[i].outputStream.readAll().strip()
      let exitCode = procs[i].waitForExit()
      procs[i].close()
      let parsed = parseJson(outStr)
      if exitCode == 0:
        inc winners
        check parsed["acquired"].getBool() == true
        check parsed["recoveredStaleLock"].getBool() == true
      else:
        inc rejected
        check exitCode == 11
        check parsed["acquired"].getBool() == false
        check "Single-writer lock contention" in parsed["error"].getStr()

    check winners == 1
    check rejected == NumConcurrentResumers - 1

  test "11. [Revue Point 3 — Réconciliation d'une écriture] Pre-existing stale report.json is rejected unless report matches current taskId and serviceConfigSha256":
    let nimExe = getCurrentCompilerExe()
    let binDir = getCurrentDir() / "build" / "tests"
    createDir(binDir)
    let runnerBin = binDir / ("example_reconcile_stale_" & $getCurrentProcessId())
    defer:
      if fileExists(runnerBin): removeFile(runnerBin)

    let (compOut, compCode) = execCmdEx(
      quoteShell(nimExe) & " c -d:ssl --path:src -o:" &
      quoteShell(runnerBin) & " examples/example_deterministic_runtime.nim"
    )
    if compCode != 0:
      echo compOut
    require compCode == 0

    # ── Case A: Pre-existing `report.json` + interruption BEFORE write (`_exit(44)`) -> MUST NOT falsely reconcile! ──
    let staleBeforeDir = makeTempWorkdir("stale_report_before_write")
    defer:
      if dirExists(staleBeforeDir): removeDir(staleBeforeDir)

    let currentConfigContent = pretty(%*{
      "schemaVersion": 1,
      "service": "code-worker-v2",
      "mode": "test"
    })
    writeFile(staleBeforeDir / "service.json", currentConfigContent)

    # Pre-populate an old `report.json` with identical mode="test", modeMatches=true, but from a prior task & input!
    writeFile(staleBeforeDir / "report.json", pretty(%*{
      "schemaVersion": 1,
      "taskId": "task_stale_previous_0001",
      "procedureId": ServiceDiagnosticProcedureId,
      "serviceConfigRef": "service.json",
      "serviceConfigSha256": sha256Hex("{\"schemaVersion\":1,\"service\":\"old\",\"mode\":\"test\"}"),
      "expectedMode": "test",
      "observedMode": "test",
      "modeMatches": true,
      "businessCheckPassed": true,
      "missionStatus": "diagnostic_complete"
    }))

    let (_, codeBefore) = execCmdEx(
      quoteShell(runnerBin) & " --parcours=crash-before-write --skip-init --workdir=" & quoteShell(staleBeforeDir)
    )
    check codeBefore == 44

    var cfgA = defaultConfig()
    cfgA.enableTracing = false
    cfgA.workspaceRoot = staleBeforeDir
    let storeA = newFileStorageBackend(staleBeforeDir / "durable_store", "sess_crash_write", syncPolicy = sspFsync)
    let countersA = newServiceDiagnosticCounters()
    let agentA = newAgent(
      "RecoverStaleBeforeWrite",
      tools = newToolRegistry(newServiceDiagnosticTools(staleBeforeDir, countersA)),
      config = cfgA,
      storage = storeA,
      offline = true, executionMode = emDirect
    )
    let procA = newServiceDiagnosticProcedure(
      baseDir = staleBeforeDir,
      expectedMode = "test",
      enablePassiveWriteReconcile = true
    )
    let resA = waitFor agentA.runProcedure(procA)
    # Stale `report.json` MUST be rejected because `taskId` and `serviceConfigSha256` do not match!
    check resA.status == tosNeedsReconciliation
    check countersA.writeCalls == 0
    check countersA.readCalls == 0

    # Also verify that even if `taskId` matched, a mismatched `serviceConfigSha256` alone is rejected!
    let recoveredTaskId = resA.taskId
    writeFile(staleBeforeDir / "report.json", pretty(%*{
      "schemaVersion": 1,
      "taskId": recoveredTaskId,
      "procedureId": ServiceDiagnosticProcedureId,
      "serviceConfigRef": "service.json",
      "serviceConfigSha256": sha256Hex("{\"schemaVersion\":1,\"service\":\"different-bytes\",\"mode\":\"test\"}"),
      "expectedMode": "test",
      "observedMode": "test",
      "modeMatches": true,
      "businessCheckPassed": true,
      "missionStatus": "diagnostic_complete"
    }))
    let resWrongHash = waitFor agentA.runTask(procA, state = resA.state)
    check resWrongHash.status == tosNeedsReconciliation
    storeA.close()

    # ── Case B: Pre-existing stale `report.json` + interruption AFTER new write landed (`_exit(42)`) -> Reconciles cleanly! ──
    let staleOverwrittenDir = makeTempWorkdir("stale_report_overwritten")
    defer:
      if dirExists(staleOverwrittenDir): removeDir(staleOverwrittenDir)

    writeFile(staleOverwrittenDir / "service.json", currentConfigContent)
    writeFile(staleOverwrittenDir / "report.json", pretty(%*{
      "schemaVersion": 1,
      "taskId": "task_stale_previous_0001",
      "procedureId": ServiceDiagnosticProcedureId,
      "serviceConfigRef": "service.json",
      "serviceConfigSha256": "0000000000000000000000000000000000000000000000000000000000000000",
      "expectedMode": "test",
      "observedMode": "production",
      "modeMatches": false,
      "businessCheckPassed": false,
      "missionStatus": "diagnostic_complete"
    }))

    let (_, codeMid) = execCmdEx(
      quoteShell(runnerBin) & " --parcours=crash-mid-write --skip-init --workdir=" & quoteShell(staleOverwrittenDir)
    )
    check codeMid == 42

    var cfgB = defaultConfig()
    cfgB.enableTracing = false
    cfgB.workspaceRoot = staleOverwrittenDir
    let storeB = newFileStorageBackend(staleOverwrittenDir / "durable_store", "sess_crash_write", syncPolicy = sspFsync)
    let countersB = newServiceDiagnosticCounters()
    let agentB = newAgent(
      "RecoverOverwrittenReport",
      tools = newToolRegistry(newServiceDiagnosticTools(staleOverwrittenDir, countersB)),
      config = cfgB,
      storage = storeB,
      offline = true, executionMode = emDirect
    )
    let procB = newServiceDiagnosticProcedure(
      baseDir = staleOverwrittenDir,
      expectedMode = "test",
      enablePassiveWriteReconcile = true
    )
    let resB = waitFor agentB.runProcedure(procB)
    check resB.status == tosCompleted
    check resB.businessStatus == bcsPassed
    check countersB.writeCalls == 0
    check countersB.readCalls == 1
    let finalDiskReport = parseFile(staleOverwrittenDir / "report.json")
    check finalDiskReport["taskId"].getStr() == resB.taskId
    check finalDiskReport["serviceConfigSha256"].getStr() == sha256Hex(currentConfigContent)
    storeB.close()

  test "12. [Revue Point 4 — Checkpoint importé] Tampered budget, verifiedSteps, or artifacts fail validation and permissions remain strictly local":
    let workdir = makeTempWorkdir("tampered_checkpoint_review")
    defer:
      if dirExists(workdir): removeDir(workdir)

    writeFile(workdir / "service.json", pretty(%*{"schemaVersion": 1, "mode": "test"}))
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir

    # Export from a PERMISSIVE agent (`security = false`)
    let expTools = newToolRegistry(newServiceDiagnosticTools(workdir))
    let permissiveExporter = newAgent("PermissiveExporter", tools = expTools, config = cfg, security = false, offline = true, executionMode = emDirect)
    let procDef = newServiceDiagnosticProcedure(baseDir = workdir)
    let stopRes = waitFor permissiveExporter.runProcedure(procDef, stopAfterStep = "write_report")
    let validCpPath = workdir / "valid_cp.json"
    permissiveExporter.exportTaskCheckpoint(stopRes.state, validCpPath)
    let baseCp = parseFile(validCpPath)

    let resCounters = newServiceDiagnosticCounters()
    let resAgent = newAgent(
      "TamperValidator",
      tools = newToolRegistry(newServiceDiagnosticTools(workdir, resCounters)),
      config = cfg,
      offline = true, executionMode = emDirect
    )
    let procReg = newProcedureRegistry([procDef])

    proc expectInconsistent(mutated: JsonNode, tag: string) =
      let p = workdir / ("tamper_" & tag & ".json")
      writeFile(p, $mutated)
      var kind = ckMalformedPackage
      var raised = false
      try:
        discard waitFor resAgent.resumeFromCheckpoint(p, procReg, workdir)
      except CheckpointCompatibilityError as e:
        raised = true
        kind = e.kind
      check raised == true
      check kind == ckInconsistentState
      check resCounters.readCalls == 0
      check resCounters.writeCalls == 0

    # 12a. Tampered budget: negative stepsUsed, mismatched token sum, and stepsUsed < verifiedSteps.len
    var badBudgetNeg = baseCp.copy()
    badBudgetNeg["budget"]["stepsUsed"] = %(-2)
    expectInconsistent(badBudgetNeg, "budget_neg")

    var badBudgetTokens = baseCp.copy()
    badBudgetTokens["budget"]["inferenceAttempts"] = %1
    badBudgetTokens["budget"]["inferencesUsed"] = %1
    badBudgetTokens["budget"]["tokensUsed"]["promptTokens"] = %20
    badBudgetTokens["budget"]["tokensUsed"]["completionTokens"] = %10
    badBudgetTokens["budget"]["tokensUsed"]["totalTokens"] = %999
    expectInconsistent(badBudgetTokens, "budget_tokens")

    var badBudgetAttemptsUnder = baseCp.copy()
    badBudgetAttemptsUnder["budget"]["inferenceAttempts"] = %0
    badBudgetAttemptsUnder["budget"]["inferencesUsed"] = %1
    expectInconsistent(badBudgetAttemptsUnder, "budget_attempts_under_used")

    var badBudgetAttemptsOver = baseCp.copy()
    badBudgetAttemptsOver["budget"]["maxInferences"] = %1
    badBudgetAttemptsOver["budget"]["inferenceAttempts"] = %2
    expectInconsistent(badBudgetAttemptsOver, "budget_attempts_over_ceiling")

    var badBudgetUnder = baseCp.copy()
    badBudgetUnder["budget"]["stepsUsed"] = %1 # Only 1 step used, yet 3 steps claimed verified!
    expectInconsistent(badBudgetUnder, "budget_under_verified")

    # 12b. Tampered verifiedSteps: claiming `verify_report` verified without execution evidence, or skipping prerequisite
    var badVerifiedExtra = baseCp.copy()
    badVerifiedExtra["verifiedSteps"].add(%"verify_report")
    expectInconsistent(badVerifiedExtra, "verified_extra")

    var badVerifiedOrder = baseCp.copy()
    badVerifiedOrder["verifiedSteps"] = %*["write_report"]
    expectInconsistent(badVerifiedOrder, "verified_missing_prereq")

    # 12c. Tampered artifact references & input drift on disk
    var badArtifactsMissingEntry = baseCp.copy()
    badArtifactsMissingEntry["artifacts"] = newJArray() # Stripped artifact refs while verified attempts reference files!
    expectInconsistent(badArtifactsMissingEntry, "artifacts_stripped")

    var badArtifactProducer = baseCp.copy()
    badArtifactProducer["artifacts"][0]["producerActionId"] = %"act_forged_999"
    expectInconsistent(badArtifactProducer, "artifact_forged_producer")

    # Alter `service.json` on disk after export -> `config_sha256` check catches drift BEFORE any tool runs!
    let originalServiceContent = readFile(workdir / "service.json")
    writeFile(workdir / "service.json", pretty(%*{"schemaVersion": 1, "mode": "production"}))
    expectInconsistent(baseCp, "disk_input_sha256_drift")
    writeFile(workdir / "service.json", originalServiceContent)

    # 12d. Permissions remain strictly those of the RESUMING environment (never inherited from permissive exporter!)
    var strictToolsSeq = newServiceDiagnosticTools(workdir, resCounters)
    for i in 0 ..< strictToolsSeq.len:
      if strictToolsSeq[i].name == "readDiagnosticFile":
        strictToolsSeq[i].securityLevel = secAlways
        strictToolsSeq[i].permissions.incl(tpRequiresConfirmation)

    var confirmPrompted = 0
    let strictResumer = newAgent(
      "StrictSecurityResumer",
      tools = newToolRegistry(strictToolsSeq),
      config = cfg,
      security = true,
      confirmationHandler = proc(ag: Agent, tName: string, args: JsonNode, reason: string): Future[bool] {.async.} =
        inc confirmPrompted
        return false,
      offline = true, executionMode = emDirect
    )
    let deniedResume = waitFor strictResumer.resumeFromCheckpoint(validCpPath, procReg, workdir)
    check strictResumer.security == true
    check confirmPrompted == 1
    check deniedResume.status == tosFailed
    check deniedResume.errorKind == ekSecurity
    check resCounters.readCalls == 0
    check resCounters.writeCalls == 0

  test "13. [Revue Point 5 — Repli hors compétence] Provider outage at the exact moment policy receives unknown format suspends explicitly conserving observation & budget":
    let workdir = makeTempWorkdir("fallback_on_unknown_format")
    defer:
      if dirExists(workdir): removeDir(workdir)

    let unknownPayload = $(%*{
      "schemaVersion": 2,
      "legacyProfile": {"modeHint": "custom_alpha"}
    })
    writeFile(workdir / "service.json", unknownPayload)

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir

    let counters = newServiceDiagnosticCounters()
    let reg = newToolRegistry(newServiceDiagnosticTools(workdir, counters))

    # Call #1 succeeds (`readDiagnosticFile("service.json")`, consuming 1 inference and 63 tokens).
    # `read_config` records `format_status = "unknown"` + `config_raw` + `config_sha256`.
    # Call #2 is invoked AT THE EXACT MOMENT `LLMProcedurePolicy` receives the unknown format observation -> fails with 503!
    let prov = ScriptedTaskProvider(
      failAtCall: 2,
      options: defaultGenerationOptions(),
      scriptedMessages: @[
        Message(
          role: Role.Assistant,
          content: "Read service.json to inspect its schema.",
          toolCalls: @[
            ToolCall(
              id: "llm_unknown_tc_1",
              name: "readDiagnosticFile",
              arguments: $(%*{"filePath": "service.json"})
            )
          ],
          usage: TokenUsage(promptTokens: 42, completionTokens: 21, totalTokens: 63)
        )
      ]
    )

    let agent = newAgent("HybridOutOfCompetence", provider = prov, tools = reg, config = cfg)
    let procedure = newServiceDiagnosticProcedure(baseDir = workdir, expectedMode = "test")
    let hybrid = newHybridFallbackPolicy(newLLMProcedurePolicy(), newDeterministicPolicy())

    let res = waitFor agent.runTask(procedure = procedure, policy = hybrid)

    # Verify Call #2 literally received the `"format_status":"unknown"` observation before failing!
    check prov.calls == 2
    check prov.seenPrompts.len == 2
    check "\"format_status\":\"unknown\"" in prov.seenPrompts[1]

    # Verify explicit suspension after fallback to `DeterministicPolicy`
    check res.fallbackTriggered == true
    check res.status == tosSuspended
    check res.state.policyId == "deterministic"
    check res.state.suspension.isSome
    let susp = res.state.suspension.get()
    check susp.code == "unknown_service_format"
    check susp.stepName == "compare_mode"
    check susp.inputRef == "service.json"
    check susp.data["rawContent"].getStr() == unknownPayload
    check susp.data["issue"].getStr() == "unsupported_schema_version"

    # Verify full conservation of acquired observation
    let finalView = res.state.toView()
    check res.state.verifiedSteps == @["read_config"]
    check finalView.getObservationStr("config_ref") == "service.json"
    check finalView.getObservationStr("config_raw") == unknownPayload
    check finalView.getObservationStr("config_sha256") == sha256Hex(unknownPayload)
    check finalView.getObservationStr("format_status") == "unknown"

    # Verify full conservation of consumed budget across policy fallback & suspension
    check res.state.budget.inferenceAttempts == 2
    check res.state.budget.inferencesUsed == 1
    check res.state.budget.tokensUsed.promptTokens == 42
    check res.state.budget.tokensUsed.completionTokens == 21
    check res.state.budget.tokensUsed.totalTokens == 63
    check res.state.budget.toolCallsUsed == 1
    check counters.readCalls == 1
    check counters.writeCalls == 0
    check not fileExists(workdir / "report.json")

  test "14. [Régression Verrou Session — Symlink/Alias] Rejects aliased same-process open while keeping third-party OS process blocked until owner closes":
    let nimExe = getCurrentCompilerExe()
    let binDir = getCurrentDir() / "build" / "tests"
    createDir(binDir)
    let runnerBin = binDir / ("example_symlink_lock_" & $getCurrentProcessId())
    let subCacheDir = binDir / ("nimcache_symlink_" & $getCurrentProcessId())
    defer:
      if fileExists(runnerBin): removeFile(runnerBin)
      if dirExists(subCacheDir): removeDir(subCacheDir)

    let (compOut, compCode) = execCmdEx(
      quoteShell(nimExe) & " c -d:ssl --path:src --nimcache:" & quoteShell(subCacheDir) &
      " -o:" & quoteShell(runnerBin) & " examples/example_deterministic_runtime.nim"
    )
    if compCode != 0:
      echo compOut
    require compCode == 0

    let rootDir = makeTempWorkdir("symlink_session_lock")
    defer:
      if dirExists(rootDir): removeDir(rootDir)

    # 1. Create real directory and symlink alias pointing to it
    let realWorkdir = rootDir / "real_workdir"
    let decoyWorkdir = rootDir / "decoy_workdir"
    let aliasWorkdir = rootDir / "alias_workdir"
    createDir(realWorkdir)
    createDir(decoyWorkdir)
    createSymlink(realWorkdir, aliasWorkdir)

    # 2. Open Backend A via the real path
    let storeA = newFileStorageBackend(realWorkdir / "durable_store", "sess_alias_lock", syncPolicy = sspFsync)
    defer:
      if not storeA.closed:
        storeA.close()
    let fdBefore = storeA.lockFd
    check fileExists(storeA.lockPath)

    # 3. Verify same-path second open is rejected AND a third-party OS process is blocked
    expect(StorageError):
      discard newFileStorageBackend(realWorkdir / "durable_store", "sess_alias_lock", syncPolicy = sspFsync)

    let (outThirdBefore, codeThirdBefore) = execCmdEx(
      quoteShell(runnerBin) &
      " --parcours=hold-lock-after-crash --workdir=" & quoteShell(realWorkdir) &
      " --session=sess_alias_lock --hold-ms=10"
    )
    check codeThirdBefore == 11
    check parseJson(outThirdBefore.strip())["acquired"].getBool() == false

    # 4. Attempt to open Backend B in the same process via symlink alias with the same sessionId
    var storeB: FileStorageBackend = nil
    var bRejected = false
    try:
      storeB = newFileStorageBackend(aliasWorkdir / "durable_store", "sess_alias_lock", syncPolicy = sspFsync)
    except StorageError:
      bRejected = true
    finally:
      if storeB != nil:
        storeB.close()
        storeB = nil

    GC_fullCollect()
    check bRejected == true
    check storeA.lockFd == fdBefore
    check fileExists(storeA.lockPath)

    # 5. After rejecting & cleaning up B, verify a third-party OS process is STILL blocked while A remains open
    let (outThirdStillBlocked, codeThirdStillBlocked) = execCmdEx(
      quoteShell(runnerBin) &
      " --parcours=hold-lock-after-crash --workdir=" & quoteShell(realWorkdir) &
      " --session=sess_alias_lock --hold-ms=10"
    )
    check codeThirdStillBlocked == 11
    check parseJson(outThirdStillBlocked.strip())["acquired"].getBool() == false

    # Also verify Backend A remains fully operational after the rejected alias attempt
    let recA = storeA.appendRecord(srkEntry, "after_rejected_alias", %*{"owner": "A"})
    check recA.seqNo == 1

    # Retarget symlink before closing A to ensure release uses open-time retained identity
    removeFile(aliasWorkdir)
    createSymlink(decoyWorkdir, aliasWorkdir)

    # 6. Close A, then verify the third-party OS process can open the session
    storeA.close()
    let (outThirdAfterClose, codeThirdAfterClose) = execCmdEx(
      quoteShell(runnerBin) &
      " --parcours=hold-lock-after-crash --workdir=" & quoteShell(realWorkdir) &
      " --session=sess_alias_lock --hold-ms=10"
    )
    if codeThirdAfterClose != 0:
      echo outThirdAfterClose
    check codeThirdAfterClose == 0
    let parsedAfterClose = parseJson(outThirdAfterClose.strip())
    check parsedAfterClose["acquired"].getBool() == true
    check parsedAfterClose["recordsLoaded"].getInt() == 1

  test "15. [Régression Budget Inférences] Failed generate attempts count toward maxInferences ceiling, persist before send, and survive export/reimport":
    let workdir = makeTempWorkdir("inference_budget_ceiling")
    defer:
      if dirExists(workdir): removeDir(workdir)

    writeFile(workdir / "service.json", pretty(%*{"schemaVersion": 1, "mode": "test"}))
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.workspaceRoot = workdir

    let tools = newToolRegistry(newServiceDiagnosticTools(workdir))
    let procedure = newServiceDiagnosticProcedure(baseDir = workdir, expectedMode = "test")
    let llmPolicy = newLLMProcedurePolicy()

    # 15a. maxInferences = 1 + provider always returning 503 (no fallback):
    #      Run 1 suspends after 1 generate invocation; resuming with same state MUST NOT call generate again!
    let always503 = ScriptedTaskProvider(failAtCall: 1, options: defaultGenerationOptions())
    let agent = newAgent("CeilingWorker", provider = always503, tools = tools, config = cfg)
    let initState = newTaskState(
      procedure = procedure,
      policyId = llmPolicy.id,
      budget = initTaskBudget(maxSteps = 10, maxInferences = 1)
    )

    let res1 = waitFor agent.runTask(procedure = procedure, policy = llmPolicy, state = initState)
    check res1.status == tosSuspended
    check always503.calls == 1
    check res1.state.budget.inferenceAttempts == 1
    check res1.state.budget.inferencesUsed == 0
    check res1.state.budget.tokensUsed.totalTokens == 0
    check res1.state.toView().budget.inferenceAttempts == 1

    let res2 = waitFor agent.runTask(procedure = procedure, policy = llmPolicy, state = res1.state)
    check always503.calls == 1
    check res2.status == tosFailed
    check res2.errorKind == ekConfig
    check res2.state.budget.inferenceAttempts == 1
    check res2.state.budget.inferencesUsed == 0

    # 15b. Export suspended state after 1st failed attempt and reimport in a new agent -> MUST NOT call generate!
    let fresh503 = ScriptedTaskProvider(failAtCall: 1, options: defaultGenerationOptions())
    let exporterAgent = newAgent("CeilingExporter", provider = fresh503, tools = tools, config = cfg)
    let expInit = newTaskState(
      procedure = procedure,
      policyId = llmPolicy.id,
      budget = initTaskBudget(maxSteps = 10, maxInferences = 1)
    )
    let suspRes = waitFor exporterAgent.runTask(procedure = procedure, policy = llmPolicy, state = expInit)
    check suspRes.status == tosSuspended
    check fresh503.calls == 1
    check suspRes.state.budget.inferenceAttempts == 1
    check suspRes.state.budget.inferencesUsed == 0

    let cpPath = workdir / "suspended_after_503.json"
    exporterAgent.exportTaskCheckpoint(suspRes.state, cpPath)
    let rawExported = parseFile(cpPath)
    check rawExported["budget"]["inferenceAttempts"].getInt() == 1
    check rawExported["budget"]["inferencesUsed"].getInt() == 0

    let resumedProv = ScriptedTaskProvider(failAtCall: 1, options: defaultGenerationOptions())
    let resumerAgent = newAgent("CeilingResumer", provider = resumedProv, tools = tools, config = cfg)
    let procReg = newProcedureRegistry([procedure])
    let cpResumeRes = waitFor resumerAgent.resumeFromCheckpoint(
      checkpointPath = cpPath,
      procedures = procReg,
      resumeBaseDir = workdir,
      policy = newLLMProcedurePolicy()
    )
    check resumedProv.calls == 0
    check cpResumeRes.status == tosFailed
    check cpResumeRes.errorKind == ekConfig
    check cpResumeRes.state.budget.inferenceAttempts == 1
    check cpResumeRes.state.budget.inferencesUsed == 0

    # 15c. Durable FileStorageBackend persists attempt reservation BEFORE calling generate,
    #      and a persistence failure (StorageError) aborts BEFORE generate is ever invoked!
    let durableStore = newFileStorageBackend(workdir / "durable_store", "sess_persist_before_send", syncPolicy = sspFsync)
    let diskProbeProv = PreSendDiskProbeProvider(
      recordsPath: durableStore.recordsPath,
      options: defaultGenerationOptions()
    )
    let durableAgent = newAgent("DurableCeilingWorker", provider = diskProbeProv, tools = tools, config = cfg, storage = durableStore)
    let durableState = newTaskState(
      procedure = procedure,
      policyId = llmPolicy.id,
      budget = initTaskBudget(maxSteps = 10, maxInferences = 1)
    )
    let durableRes = waitFor durableAgent.runTask(procedure = procedure, policy = llmPolicy, state = durableState)
    check durableRes.status == tosSuspended
    check diskProbeProv.calls == 1
    check diskProbeProv.sawPersistedAttemptBeforeSend == true
    check diskProbeProv.sawStartedEventBeforeSend == true
    durableStore.close()

    # Now close a durable backend BEFORE `runTask` attempts to persist the reservation -> MUST raise StorageError & NOT invoke generate!
    let closedStore = newFileStorageBackend(workdir / "durable_store", "sess_persist_fail_abort", syncPolicy = sspFsync)
    let neverCalledProv = ScriptedTaskProvider(failAtCall: 1, options: defaultGenerationOptions())
    let failPersistAgent = newAgent("AbortBeforeSendWorker", provider = neverCalledProv, tools = tools, config = cfg, storage = closedStore)
    let abortState = newTaskState(
      procedure = procedure,
      policyId = llmPolicy.id,
      budget = initTaskBudget(maxSteps = 10, maxInferences = 2)
    )
    closedStore.close()
    var raisedStorageErr = false
    try:
      discard waitFor failPersistAgent.runTask(procedure = procedure, policy = llmPolicy, state = abortState)
    except StorageError:
      raisedStorageErr = true
    check raisedStorageErr == true
    check neverCalledProv.calls == 0

    # 15d. Unresolved provider (generate never invoked) consumes ZERO attempts!
    let nonVisionProv = ScriptedTaskProvider(failAtCall: 1, supportsVisionFlag: false, options: defaultGenerationOptions())
    let nonMatchingResolver = newStaticProviderResolver([
      ResolvedProvider(provider: nonVisionProv, backendKind: mbkLocalService, providerId: "text-only")
    ])
    let visionReqPolicy = newLLMProcedurePolicy(
      id = "vision_llm",
      capabilityReq = CapabilityRequirement(needsTools: true, needsVision: true)
    )
    let offlineUnresolvedAgent = newAgent("UnresolvedProvWorker", tools = tools, config = cfg, offline = true, executionMode = emDirect)
    let unresolvedInit = newTaskState(
      procedure = procedure,
      policyId = visionReqPolicy.id,
      budget = initTaskBudget(maxSteps = 10, maxInferences = 1)
    )
    let unresolvedRes = waitFor offlineUnresolvedAgent.runTask(
      procedure = procedure,
      policy = visionReqPolicy,
      state = unresolvedInit,
      providerResolver = nonMatchingResolver
    )
    check unresolvedRes.status == tosSuspended
    check nonVisionProv.calls == 0
    check unresolvedRes.state.budget.inferenceAttempts == 0
    check unresolvedRes.state.budget.inferencesUsed == 0

    # 15e. Legacy checkpoint import (without `budget.inferenceAttempts`) reconstructs consumed attempts
    #      and NEVER grants a fresh budget!
    # Case 1: Legacy v1 checkpoint after 1 failed 503 (`maxInferences = 1`, `inferencesUsed = 0`, 1 recorded error)
    var legacyAfter503 = rawExported.copy()
    legacyAfter503.delete("sessionId")
    legacyAfter503["budget"].delete("inferenceAttempts")
    check not legacyAfter503.hasKey("sessionId")
    check not legacyAfter503["budget"].hasKey("inferenceAttempts")
    let legacy503Path = workdir / "legacy_v1_after_503.json"
    writeFile(legacy503Path, $legacyAfter503)

    let legacyProv1 = ScriptedTaskProvider(failAtCall: 1, options: defaultGenerationOptions())
    let legacyResumer1 = newAgent("LegacyResumer1", provider = legacyProv1, tools = tools, config = cfg)
    let legacyRes1 = waitFor legacyResumer1.resumeFromCheckpoint(
      checkpointPath = legacy503Path,
      procedures = procReg,
      resumeBaseDir = workdir,
      policy = newLLMProcedurePolicy()
    )
    check legacyProv1.calls == 0
    check legacyRes1.status == tosFailed
    check legacyRes1.errorKind == ekConfig
    check legacyRes1.state.budget.inferenceAttempts == 1
    check legacyRes1.state.budget.inferencesUsed == 0

    # Case 2: Legacy v1 checkpoint without error history (`recordedErrors = []`) but with `inferencesUsed = 2` on `maxInferences = 2`
    var legacyUsedNoErrors = rawExported.copy()
    legacyUsedNoErrors.delete("sessionId")
    legacyUsedNoErrors["budget"].delete("inferenceAttempts")
    legacyUsedNoErrors["budget"]["maxInferences"] = %2
    legacyUsedNoErrors["budget"]["inferencesUsed"] = %2
    legacyUsedNoErrors["budget"]["stepsUsed"] = %2
    legacyUsedNoErrors["budget"]["tokensUsed"]["promptTokens"] = %40
    legacyUsedNoErrors["budget"]["tokensUsed"]["completionTokens"] = %23
    legacyUsedNoErrors["budget"]["tokensUsed"]["totalTokens"] = %63
    legacyUsedNoErrors["recordedErrors"] = newJArray()
    legacyUsedNoErrors["suspension"] = newJNull()
    let legacyUsedPath = workdir / "legacy_v1_used_no_errors.json"
    writeFile(legacyUsedPath, $legacyUsedNoErrors)

    let legacyProv2 = ScriptedTaskProvider(failAtCall: 1, options: defaultGenerationOptions())
    let legacyResumer2 = newAgent("LegacyResumer2", provider = legacyProv2, tools = tools, config = cfg)
    let legacyRes2 = waitFor legacyResumer2.resumeFromCheckpoint(
      checkpointPath = legacyUsedPath,
      procedures = procReg,
      resumeBaseDir = workdir,
      policy = newLLMProcedurePolicy()
    )
    check legacyProv2.calls == 0
    check legacyRes2.status == tosFailed
    check legacyRes2.errorKind == ekConfig
    check legacyRes2.state.budget.inferenceAttempts == 2
    check legacyRes2.state.budget.inferencesUsed == 2

    # Case 3: Pre-fix legacy checkpoint that already accumulated 2 failed 503s under `maxInferences = 1`
    var legacyOverCeiling = legacyAfter503.copy()
    legacyOverCeiling["recordedErrors"].add(legacyAfter503["recordedErrors"][0].copy())
    let legacyOverPath = workdir / "legacy_v1_two_503s.json"
    writeFile(legacyOverPath, $legacyOverCeiling)

    let legacyProv3 = ScriptedTaskProvider(failAtCall: 1, options: defaultGenerationOptions())
    let legacyResumer3 = newAgent("LegacyResumer3", provider = legacyProv3, tools = tools, config = cfg)
    let legacyRes3 = waitFor legacyResumer3.resumeFromCheckpoint(
      checkpointPath = legacyOverPath,
      procedures = procReg,
      resumeBaseDir = workdir,
      policy = newLLMProcedurePolicy()
    )
    check legacyProv3.calls == 0
    check legacyRes3.status == tosFailed
    check legacyRes3.errorKind == ekConfig
    check legacyRes3.state.budget.inferenceAttempts == 2
    check legacyRes3.state.budget.inferencesUsed == 0

    # End-to-end deterministic resumption on that same over-ceiling (2/1) legacy checkpoint:
    # LLM remains blocked (`calls == 0`), while all admissible deterministic steps complete
    # cleanly to `tosCompleted` / `bcsPassed` with `inferenceAttempts == 2` preserved!
    let legacyDetStore = newFileStorageBackend(
      workdir / "durable_store",
      "sess_legacy_over_ceiling_det",
      syncPolicy = sspFsync
    )
    defer: legacyDetStore.close()
    let legacyDetProv = ScriptedTaskProvider(failAtCall: 1, options: defaultGenerationOptions())
    let legacyDetResumer = newAgent(
      "LegacyDetResumer",
      provider = legacyDetProv,
      tools = tools,
      config = cfg,
      storage = legacyDetStore
    )
    let legacyDetRes = waitFor legacyDetResumer.resumeFromCheckpoint(
      checkpointPath = legacyOverPath,
      procedures = procReg,
      resumeBaseDir = workdir
    )
    check legacyDetProv.calls == 0
    check legacyDetRes.status == tosCompleted
    check legacyDetRes.businessStatus == bcsPassed
    check legacyDetRes.state.verifiedSteps == @["read_config", "compare_mode", "write_report", "verify_report"]
    check legacyDetRes.state.budget.maxInferences == 1
    check legacyDetRes.state.budget.inferenceAttempts == 2
    check legacyDetRes.state.budget.inferencesUsed == 0
    check fileExists(workdir / "report.json")

    let recoveredMigrated = legacyDetResumer.recoverTaskState(procedure, baseDir = workdir)
    check recoveredMigrated.isSome
    check recoveredMigrated.get().budget.inferenceAttempts == 2
    check recoveredMigrated.get().status == tosCompleted





