## nimagent - Reference Deterministic Diagnostic Procedure (`service_mode_diagnostic`)
## ==================================================================================
## Implements the canonical local synthetic diagnostic procedure used to verify:
##   1. 100% offline deterministic execution (`newOfflineAgent` + `DeterministicPolicy`)
##   2. Seamless LLM-to-deterministic fallback on provider outage (`HybridFallbackPolicy`)
##   3. Controlled stop, explicit-allowlist checkpoint export, and cross-process resume
##      where `writeDiagnosticReport` runs once across two OS processes while Process 2
##      re-reads and verifies `report.json`
##   4. Structured suspension on unknown `service.json` formats and clean distinction
##      between mission completion (`tosCompleted`) and business check status
##      (`bcsPassed` vs `bcsFailed`).

import std/[json, options, os, strutils]
import ../utils/async_compat
import ../core/security
import ../core/procedure
import ../runtime/journal
import ../tools/permissions
import ../tools/registry

const
  ServiceDiagnosticProcedureId* = "service_mode_diagnostic"
  ServiceDiagnosticProcedureVersion* = 1

type
  ServiceDiagnosticCounters* = ref object
    readCalls*: int
    writeCalls*: int
    readPaths*: seq[string]
    writePaths*: seq[string]

proc newServiceDiagnosticCounters*(): ServiceDiagnosticCounters =
  ServiceDiagnosticCounters(
    readCalls: 0,
    writeCalls: 0,
    readPaths: @[],
    writePaths: @[]
  )

proc buildDiagnosticReportPayload*(
  view: TaskStateView,
  configFile: string = "service.json"
): JsonNode =
  let cfgRef = view.getObservationStr("config_ref", configFile)
  let expectedMode = view.getObservationStr("expected_mode", "test")
  let observedMode = view.getObservationStr("observed_mode", "")
  let matches = view.getObservationBool("mode_matches", false)
  %*{
    "schemaVersion": 1,
    "serviceConfigRef": cfgRef,
    "expectedMode": expectedMode,
    "observedMode": observedMode,
    "modeMatches": matches,
    "businessCheckPassed": matches,
    "missionStatus": "diagnostic_complete"
  }

proc newServiceDiagnosticTools*(
  baseDir: string,
  counters: ServiceDiagnosticCounters = nil,
  afterWriteStartedHook: proc(absPath: string) {.closure.} = nil
): seq[Tool] =
  ## Registers workspace-scoped diagnostic file tools sharing the common security,
  ## permission, JSON Schema, hook, and journal pipeline (`secStandard`).
  let rootDir = absolutePath(if baseDir.len > 0: baseDir else: getCurrentDir())

  let readSchema = %*{
    "type": "object",
    "properties": {
      "filePath": {
        "type": "string",
        "description": "Relative path inside the diagnostic workspace directory."
      }
    },
    "required": ["filePath"]
  }

  let writeSchema = %*{
    "type": "object",
    "properties": {
      "filePath": {
        "type": "string",
        "description": "Relative path for the output report inside the diagnostic workspace."
      },
      "content": {
        "type": "string",
        "description": "Serialized JSON report payload."
      }
    },
    "required": ["filePath", "content"]
  }

  let readTool = Tool(
    name: "readDiagnosticFile",
    description: "Reads a JSON diagnostic fixture or generated report inside the workspace.",
    schema: readSchema,
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let relPath = args{"filePath"}.getStr("")
      var absPath: string
      try:
        absPath = resolveSafeRelativePath(rootDir, relPath)
      except CatchableError as e:
        return "Error: " & e.msg
      if counters != nil:
        inc counters.readCalls
        counters.readPaths.add(relPath)
      if not fileExists(absPath):
        return "Error: File not found: " & relPath
      try:
        return readFile(absPath)
      except CatchableError as e:
        return "Error: Failed to read '" & relPath & "': " & e.msg
  )

  let writeTool = Tool(
    name: "writeDiagnosticReport",
    description: "Atomically writes the structured diagnostic report JSON inside the workspace.",
    schema: writeSchema,
    securityLevel: secStandard,
    permissions: {tpWorkspaceOnly, tpNoNetwork, tpWriteOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let relPath = args{"filePath"}.getStr("")
      let content = args{"content"}.getStr("")
      var absPath: string
      try:
        absPath = resolveSafeRelativePath(rootDir, relPath)
      except CatchableError as e:
        return "Error: " & e.msg
      if counters != nil:
        inc counters.writeCalls
        counters.writePaths.add(relPath)
      try:
        let pDir = parentDir(absPath)
        if pDir.len > 0 and not dirExists(pDir):
          createDir(pDir)
        let tmpPath = absPath & ".tmp"
        writeFile(tmpPath, content)
        moveFile(tmpPath, absPath)
        if afterWriteStartedHook != nil:
          afterWriteStartedHook(absPath)
        return $(%*{
          "written": true,
          "filePath": relPath,
          "bytes": content.len
        })
      except CatchableError as e:
        return "Error: Failed to write '" & relPath & "': " & e.msg
  )

  @[readTool, writeTool]

proc newServiceDiagnosticProcedure*(
  baseDir: string = "",
  expectedMode: string = "test",
  configFile: string = "service.json",
  reportFile: string = "report.json",
  enablePassiveWriteReconcile: bool = false
): Procedure =
  ## Builds the 4-step verified procedure (`read_config` -> `compare_mode` ->
  ## `write_report` -> `verify_report`) for inspecting `service.json` and producing
  ## a verified `report.json`.
  let stepReadConfig = newProcedureStep(
    name = "read_config",
    description = "Read the diagnostic configuration fixture (" & configFile & ") and extract 'mode'.",
    referencedTools = @["readDiagnosticFile"],
    isApplicable = proc(view: TaskStateView): bool =
      not view.hasObservation("config_raw") and view.getObservationStr("format_status") == "",
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "read_config",
        toolName: "readDiagnosticFile",
        arguments: %*{"filePath": configFile},
        rationale: "Configuration not yet read; read fixture '" & configFile & "'."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return failCheckOutcome("No readDiagnosticFile attempt found for 'read_config'.")
      let att = lastAttempt.get()
      let raw = att.rawOutput
      if raw.startsWith("Error:"):
        return failCheckOutcome("Failed to read '" & configFile & "': " & raw)

      var parsed: JsonNode
      try:
        parsed = parseJson(raw)
      except CatchableError as e:
        return suspendCheckOutcome(
          code = "unknown_service_format",
          reason = "Fixture '" & configFile & "' is not valid JSON (" & e.msg & "); deterministic parser cannot interpret it.",
          inputRef = configFile,
          observations = %*{
            "config_ref": configFile,
            "config_read_action_id": att.actionId,
            "format_status": "unknown"
          },
          data = %*{
            "inputRef": configFile,
            "rawContent": raw,
            "issue": "invalid_json"
          }
        )

      if parsed == nil or parsed.kind != JObject:
        return suspendCheckOutcome(
          code = "unknown_service_format",
          reason = "Fixture '" & configFile & "' must be a JSON object containing string field 'mode'.",
          inputRef = configFile,
          observations = %*{
            "config_ref": configFile,
            "config_read_action_id": att.actionId,
            "format_status": "unknown"
          },
          data = %*{
            "inputRef": configFile,
            "rawContent": raw,
            "issue": "non_object_root"
          }
        )

      if parsed.hasKey("schemaVersion"):
        if parsed["schemaVersion"].kind != JInt or parsed["schemaVersion"].getInt() != 1:
          return suspendCheckOutcome(
            code = "unknown_service_format",
            reason = "Unsupported schemaVersion in '" & configFile & "'; deterministic procedure only supports schemaVersion=1.",
            inputRef = configFile,
            observations = %*{
              "config_ref": configFile,
              "config_read_action_id": att.actionId,
              "format_status": "unknown"
            },
            data = %*{
              "inputRef": configFile,
              "rawContent": raw,
              "issue": "unsupported_schema_version"
            }
          )

      if not parsed.hasKey("mode") or parsed["mode"].kind != JString or parsed["mode"].getStr().strip().len == 0:
        return suspendCheckOutcome(
          code = "unknown_service_format",
          reason = "Fixture '" & configFile & "' lacks a recognized non-empty string 'mode' field; external interpretation required.",
          inputRef = configFile,
          observations = %*{
            "config_ref": configFile,
            "config_read_action_id": att.actionId,
            "format_status": "unknown"
          },
          data = %*{
            "inputRef": configFile,
            "rawContent": raw,
            "issue": "missing_or_invalid_mode"
          }
        )

      let modeVal = parsed["mode"].getStr()
      var artifactIds: seq[string] = @[]
      if att.artifactId.len > 0:
        artifactIds.add(att.artifactId)

      passOutcome(
        detail = "Read '" & configFile & "' and extracted mode='" & modeVal & "'.",
        observations = %*{
          "config_raw": raw,
          "config_ref": configFile,
          "config_read_action_id": att.actionId,
          "config_artifact_id": att.artifactId,
          "format_status": "recognized",
          "observed_mode": modeVal
        },
        fileRefs = @[configFile],
        artifactIds = artifactIds
      )
  )

  let stepCompareMode = newProcedureStep(
    name = "compare_mode",
    description = "Compare observed 'mode' against expected mode '" & expectedMode & "'.",
    referencedTools = @[],
    isApplicable = proc(view: TaskStateView): bool =
      view.isStepVerified("read_config") and
      view.getObservationStr("format_status") == "recognized" and
      not view.getObservationBool("comparison_done"),
    proposeAction = nil,
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      let observed = view.getObservationStr("observed_mode")
      if observed.len == 0:
        return failCheckOutcome("Cannot compare mode: 'observed_mode' observation is empty.")
      let matches = (observed == expectedMode)
      let detail =
        if matches:
          "Observed mode '" & observed & "' matches expected mode '" & expectedMode & "'."
        else:
          "Observed mode '" & observed & "' differs from expected mode '" & expectedMode & "'."
      passOutcome(
        detail = detail,
        observations = %*{
          "expected_mode": expectedMode,
          "observed_mode": observed,
          "mode_matches": matches,
          "comparison_done": true
        },
        businessPassed = some(matches)
      )
  )

  var writeReconcileHook: proc(view: TaskStateView, act: ActionRecord): Option[StepCheckOutcome] {.closure.} = nil
  if enablePassiveWriteReconcile and baseDir.len > 0:
    let rootDir = absolutePath(baseDir)
    writeReconcileHook = proc(view: TaskStateView, act: ActionRecord): Option[StepCheckOutcome] =
      try:
        let absReport = resolveSafeRelativePath(rootDir, reportFile)
        if not fileExists(absReport):
          return none(StepCheckOutcome)
        let diskNode = parseJson(readFile(absReport))
        if diskNode.kind == JObject and
           diskNode{"expectedMode"}.getStr("") == view.getObservationStr("expected_mode", expectedMode) and
           diskNode{"observedMode"}.getStr("") == view.getObservationStr("observed_mode") and
           diskNode.hasKey("modeMatches") and
           diskNode["modeMatches"].getBool() == view.getObservationBool("mode_matches"):
          return some(passOutcome(
            detail = "Passively reconciled report '" & reportFile & "' from disk after interrupted write action '" & act.actionId & "'.",
            observations = %*{
              "report_ref": reportFile,
              "report_write_action_id": act.actionId,
              "report_reconciled": true
            },
            fileRefs = @[reportFile]
          ))
      except CatchableError:
        discard
      return none(StepCheckOutcome)

  let stepWriteReport = newProcedureStep(
    name = "write_report",
    description = "Write diagnostic report JSON to '" & reportFile & "'.",
    referencedTools = @["writeDiagnosticReport"],
    isApplicable = proc(view: TaskStateView): bool =
      view.isStepVerified("compare_mode") and
      view.getObservationBool("comparison_done") and
      view.getObservationStr("report_ref") == "",
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      let payload = buildDiagnosticReportPayload(view, configFile)
      ProposedToolAction(
        stepName: "write_report",
        toolName: "writeDiagnosticReport",
        arguments: %*{
          "filePath": reportFile,
          "content": pretty(payload)
        },
        rationale: "Mode comparison finished; persist structured report to '" & reportFile & "'."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return failCheckOutcome("No writeDiagnosticReport attempt found for 'write_report'.")
      let att = lastAttempt.get()
      if att.rawOutput.startsWith("Error:"):
        return failCheckOutcome("Report write failed: " & att.rawOutput)
      passOutcome(
        detail = "Wrote diagnostic report '" & reportFile & "' (actionId=" & att.actionId & ").",
        observations = %*{
          "report_ref": reportFile,
          "report_write_action_id": att.actionId
        },
        fileRefs = @[reportFile]
      ),
    reconcile = writeReconcileHook
  )

  let stepVerifyReport = newProcedureStep(
    name = "verify_report",
    description = "Re-read '" & reportFile & "' and verify its fields match recorded observations.",
    referencedTools = @["readDiagnosticFile"],
    isApplicable = proc(view: TaskStateView): bool =
      view.isStepVerified("write_report") and
      view.getObservationStr("report_ref").len > 0 and
      not view.getObservationBool("report_verified"),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      let targetReport = view.getObservationStr("report_ref", reportFile)
      ProposedToolAction(
        stepName: "verify_report",
        toolName: "readDiagnosticFile",
        arguments: %*{"filePath": targetReport},
        rationale: "Report written; re-read '" & targetReport & "' to verify persisted contents."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return failCheckOutcome("No readDiagnosticFile attempt found for 'verify_report'.")
      let att = lastAttempt.get()
      if att.rawOutput.startsWith("Error:"):
        return failCheckOutcome("Failed to re-read report '" & reportFile & "': " & att.rawOutput)

      var parsed: JsonNode
      try:
        parsed = parseJson(att.rawOutput)
      except CatchableError as e:
        return failCheckOutcome("Report '" & reportFile & "' is not valid JSON: " & e.msg)

      let expCfg = view.getObservationStr("config_ref", configFile)
      let expMode = view.getObservationStr("expected_mode", expectedMode)
      let obsMode = view.getObservationStr("observed_mode")
      let obsMatches = view.getObservationBool("mode_matches")
      let targetReport = view.getObservationStr("report_ref", reportFile)

      if parsed.kind != JObject:
        return failCheckOutcome("Report '" & targetReport & "' root must be a JSON object.")
      if parsed{"serviceConfigRef"}.getStr("") != expCfg:
        return failCheckOutcome("Report serviceConfigRef mismatch.")
      if parsed{"expectedMode"}.getStr("") != expMode:
        return failCheckOutcome("Report expectedMode mismatch.")
      if parsed{"observedMode"}.getStr("") != obsMode:
        return failCheckOutcome("Report observedMode mismatch.")
      if not parsed.hasKey("modeMatches") or parsed["modeMatches"].kind != JBool or
         parsed["modeMatches"].getBool() != obsMatches:
        return failCheckOutcome("Report modeMatches mismatch.")
      if not parsed.hasKey("businessCheckPassed") or parsed["businessCheckPassed"].kind != JBool or
         parsed["businessCheckPassed"].getBool() != obsMatches:
        return failCheckOutcome("Report businessCheckPassed mismatch.")

      let detail =
        if obsMatches:
          "Verified report '" & targetReport & "': mode='" & obsMode & "' matches expected '" & expMode & "'."
        else:
          "Verified report '" & targetReport & "': diagnostic complete, business check failed (observed='" & obsMode & "', expected='" & expMode & "')."

      passOutcome(
        detail = detail,
        observations = %*{
          "report_verified": true,
          "report_verify_action_id": att.actionId,
          "verified_report_content": parsed
        },
        fileRefs = @[targetReport],
        businessPassed = some(obsMatches)
      )
  )

  newProcedure(
    id = ServiceDiagnosticProcedureId,
    version = ServiceDiagnosticProcedureVersion,
    goal = "Inspect '" & configFile & "', compare 'mode' against '" & expectedMode & "', and produce verified report '" & reportFile & "'.",
    steps = @[stepReadConfig, stepCompareMode, stepWriteReport, stepVerifyReport],
    globalVerify = proc(view: TaskStateView): StepCheckOutcome =
      for reqStep in ["read_config", "compare_mode", "write_report", "verify_report"]:
        if not view.isStepVerified(reqStep):
          return failCheckOutcome("Global check failed: step '" & reqStep & "' is not verified.")
      if not view.getObservationBool("report_verified"):
        return failCheckOutcome("Global check failed: 'report_verified' is false.")
      let repRef = view.getObservationStr("report_ref")
      if repRef.len == 0:
        return failCheckOutcome("Global check failed: missing 'report_ref'.")
      let matches = view.getObservationBool("mode_matches")
      passOutcome(
        detail = "Diagnostic procedure '" & ServiceDiagnosticProcedureId & "' verified with report '" & repRef & "'.",
        businessPassed = some(matches)
      )
  )
