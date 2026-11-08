## nimagent/codezero/agent_app - Code Zero v0 Console Programming Agent on NimAgent SDK
## ====================================================================================
## Orchestrates the complete Code Zero v0 lifecycle on top of NimAgent's shared
## executor (`dispatchToolCall`), `TaskBudget`, `ExecutionJournal`, `FileStorageBackend`,
## and cross-process checkpoint export/import:
## 1. `prepare_worktree`  — Detached clean Git worktree at `baseCommit`
## 2. `reproduce_defect`  — Distinguishes reproduced defect, already-green test, & launch failure
## 3. `propose_patch`     — Persists raw patch bytes, SHA-256 & target source fingerprint
## 4. `apply_patch`       — Re-verifies mandate, real touched paths, source fingerprint &
##                          `git apply --check`, applies identical checked bytes, reconciles
##                          indeterminate crash states safely
## 5. `audit_worktree`    — Verifies repo, `baseCommit`, mandate & worktree scope on resume
## 6. `validate_targeted` — Runs pre-approved targeted test under exclusive worktree lock
## 7. `validate_suite`    — Runs pre-approved regression suite under exclusive worktree lock
## 8. `deliver_report`    — Compares current vs tested source fingerprint and delivers exact
##                          diff + validation proofs (preserving diff on red test -> `bcsFailed`)

import std/[os, json, strutils, options, tables]
when defined(posix):
  import std/posix
import ../utils/async_compat
import ../providers/base
import ../storage/backend
import ../memory/session
import ../context/[evidence, store_contract, task_assembler]
import ../tools/[registry, permissions]
import ../runtime/journal
import ../core/[config, security, runtime, procedure, task_runtime]
import ../agent
import ./types
import ./fingerprint
import ./patch_guard
import ./runner

const
  CodeZeroProcedureId* = "code_zero_v0"
  CodeZeroProcedureVersion* = 1

type
  CodeZeroCrashInjectionPoint* = enum
    czcipNone = "none"
    czcipApplyBeforeWrite = "apply_before_write"
    czcipApplyAfterWrite = "apply_after_write"

  CodeZeroPromptMode* = enum
    czpmUnifiedContextV1 = "context_v1"
    czpmLegacyRawPromptV0 = "legacy_v0"

  CodeZeroPolicy* = ref object of TaskPolicy
    useLlmForProposal*: bool
    auditedInCurrentProcess*: bool
    mandate*: CodeZeroMandate
    promptMode*: CodeZeroPromptMode
    contextStore*: ContextFragmentStore
    evidenceLedger*: EvidenceLedger
    session*: Session
    maxContextTokens*: int

  CodeZeroRunOutcome* = object
    taskResult*: TaskRunResult
    checkpointPath*: string
    deliveryReport*: Option[CodeZeroDeliveryReport]

var boundAgentClocks {.global.} = initTable[uint, CodeZeroClockProc]()

proc resolveAgentClock(agent: Agent, explicitClock: CodeZeroClockProc = nil): CodeZeroClockProc =
  if explicitClock != nil:
    return explicitClock
  if agent != nil:
    let key = cast[uint](agent)
    if boundAgentClocks.hasKey(key):
      return boundAgentClocks[key]
  return nil

proc assertMandateGuardsActive*(agent: Agent) =
  if agent == nil or not agent.mandateRequired or not agent.security or agent.mandateCheck == nil:
    raise newException(
      CodeZeroMandateConfigError,
      "Code Zero mandate enforcement is inactive (mandateRequired/security/mandateCheck missing)."
    )

proc validateMandateDefinition*(mandate: CodeZeroMandate) =
  if mandate.mandateId.strip().len == 0:
    raise newException(CodeZeroMandateConfigError, "Mandate requires a non-empty mandateId.")
  if mandate.repoPath.strip().len == 0 or mandate.baseCommit.strip().len == 0:
    raise newException(CodeZeroMandateConfigError, "Mandate requires repoPath and baseCommit.")
  if mandate.worktreePath.strip().len == 0 or mandate.buildRootPath.strip().len == 0 or mandate.runDir.strip().len == 0:
    raise newException(CodeZeroMandateConfigError, "Mandate requires worktreePath, buildRootPath, and runDir.")
  if mandate.modifiableFiles.len == 0:
    raise newException(CodeZeroMandateConfigError, "Mandate requires at least one explicit modifiableFiles entry.")
  for mf in mandate.modifiableFiles:
    if hasUnsafeRepoRelSegments(mf):
      raise newException(CodeZeroMandateConfigError, "Unsafe modifiableFiles entry in mandate: " & mf)
  var hasTargeted = false
  for cmd in mandate.approvedCommands:
    if cmd.commandId.strip().len == 0 or cmd.executable.strip().len == 0:
      raise newException(CodeZeroMandateConfigError, "ApprovedCommandSpec requires non-empty commandId and executable.")
    if cmd.role == acrReproduceTargeted:
      hasTargeted = true
  if not hasTargeted:
    raise newException(CodeZeroMandateConfigError, "Mandate requires at least one acrReproduceTargeted approved command.")

proc reverifyMandateActive*(
  agent: Agent,
  mandate: CodeZeroMandate,
  clock: CodeZeroClockProc = nil,
  subject: string = ""
) =
  ## Defense-in-depth check invoked right before every real side effect (`git apply`,
  ## each OS test command launch, and artifact delivery).
  assertMandateGuardsActive(agent)
  let effClock = resolveAgentClock(agent, clock)
  let nowMs = if effClock != nil: effClock() else: nowUnixMs()
  if mandate.expiresAtMs > 0 and nowMs > mandate.expiresAtMs:
    let effSubject = if subject.len > 0: subject else: mandate.mandateId
    let msg =
      "[Mandate denied: mandate_expired] Code Zero mandate '" & mandate.mandateId &
      "' expired at " & $mandate.expiresAtMs & " (now=" & $nowMs & ") before '" & effSubject & "'."
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekToolDenied,
        message = msg,
        attributes = %*{
          "denied": true,
          "scope": $msMandateExpired,
          "code": "mandate_expired",
          "subject": effSubject,
          "evaluatedAtMs": nowMs,
          "expiresAtMs": mandate.expiresAtMs
        }
      )
    raise newException(CodeZeroMandateExpiredError, msg)

proc newCodeZeroMandateChecker*(
  cfg: CodeZeroTaskConfig,
  clock: CodeZeroClockProc = nil
): MandateCheckCallback =
  ## Call-time `MandateCheckCallback` evaluated in `dispatchToolCall` BEFORE any tool executes:
  ## - Blocks `set_config` attempts to weaken security or mandate controls (`jekToolDenied`).
  ## - Verifies `checkApprovedCommand` / `checkApprovedSuite` command IDs against `approvedCommands`.
  ## - Inspects REAL touched paths of `applyTrackedPatch` proposals on disk (ignoring model
  ##   `declaredFiles` claims), refusing out-of-scope paths, traversals, symlinks, renames,
  ##   mode changes, binary patches, and file creations/deletions BEFORE a single byte is written.
  let mandate = cfg.mandate
  return proc(agent: Agent, toolName: string, args: JsonNode): MandateCheckResult =
    let nowMs = if clock != nil: clock() else: nowUnixMs()
    if not agent.security or not agent.mandateRequired:
      return denyMandate(
        msEffect,
        "mandate_enforcement_disabled",
        toolName,
        "Code Zero requires active security and mandateRequired=true.",
        evaluatedAtMs = nowMs
      )
    if mandate.expiresAtMs > 0 and nowMs > mandate.expiresAtMs:
      return denyMandate(
        msMandateExpired,
        "mandate_expired",
        mandate.mandateId,
        "Operator mandate '" & mandate.mandateId & "' has expired.",
        evaluatedAtMs = nowMs
      )

    case toolName
    of "set_config":
      return denyMandate(
        msEffect,
        "set_config_forbidden_in_codezero",
        "set_config",
        "Runtime security and mandate configuration cannot be modified or disabled via set_config in Code Zero profile.",
        evaluatedAtMs = nowMs
      )

    of "checkApprovedCommand":
      let cmdId = args{"commandId"}.getStr("")
      if findApprovedCommand(mandate, cmdId).isNone:
        return denyMandate(
          msTool,
          "unapproved_test_command",
          cmdId,
          "Command '" & cmdId & "' is not authorized by operator mandate.",
          evaluatedAtMs = nowMs
        )
      return allowMandate(evaluatedAtMs = nowMs)

    of "applyTrackedPatch":
      let patchRel = args{"patchRelPath"}.getStr("")
      let expSha = args{"expectedPatchSha256"}.getStr("")
      if patchRel.len == 0 or hasUnsafeRepoRelSegments(patchRel):
        return denyMandate(
          msEffect,
          "invalid_proposal_reference",
          patchRel,
          "Invalid persisted patch proposal path.",
          evaluatedAtMs = nowMs
        )
      let fullPatchPath = mandate.runDir / normalizeRepoRelPath(patchRel)
      if not fileExists(fullPatchPath) or symlinkExists(fullPatchPath):
        return denyMandate(
          msEffect,
          "missing_proposal_bytes",
          patchRel,
          "Persisted patch bytes are missing or symlinked: " & patchRel,
          evaluatedAtMs = nowMs
        )
      let rawPatch = readFile(fullPatchPath)
      if sha256Hex(rawPatch) != expSha:
        return denyMandate(
          msEffect,
          "proposal_hash_mismatch",
          patchRel,
          "Persisted patch SHA-256 does not match expectedPatchSha256.",
          evaluatedAtMs = nowMs
        )
      let insp = inspectUnifiedPatch(
        rawPatch = rawPatch,
        worktreePath = mandate.worktreePath,
        baseCommit = mandate.baseCommit,
        modifiableFiles = mandate.modifiableFiles
      )
      case insp.verdict
      of pvkForbiddenTarget:
        return denyMandate(
          msEffect,
          insp.code,
          (if insp.touchedPaths.len > 0: insp.touchedPaths.join(",") else: toolName),
          insp.reason,
          evaluatedAtMs = nowMs
        )
      of pvkUnsupportedProfile:
        return denyMandate(
          msEffect,
          insp.code,
          (if insp.touchedPaths.len > 0: insp.touchedPaths.join(",") else: toolName),
          insp.reason,
          evaluatedAtMs = nowMs
        )
      of pvkAmbiguousFormat, pvkValid, pvkUnapplicable:
        # `pvkAmbiguousFormat` proceeds to `applyTrackedPatch` (which writes ZERO bytes)
        # so `apply_patch.verify` suspends explicitly (`tosSuspended`) per specification!
        return allowMandate(evaluatedAtMs = nowMs)

    of "prepareWorktree", "inspectWorktree", "recordPatchProposal", "checkApprovedSuite", "exportDeliveryReport":
      return allowMandate(evaluatedAtMs = nowMs)

    else:
      return denyMandate(
        msTool,
        "unknown_tool_in_mandate",
        toolName,
        "Tool '" & toolName & "' is outside the Code Zero v0 mandate.",
        evaluatedAtMs = nowMs
      )

proc collectAttemptArtifacts(lastAttempt: Option[StepAttemptRecord], explicitIds: openArray[string] = []): seq[string] =
  for id in explicitIds:
    if id.len > 0 and id notin result:
      result.add(id)
  if lastAttempt.isSome:
    let autoId = lastAttempt.get().artifactId
    if autoId.len > 0 and autoId notin result:
      result.add(autoId)

proc excerptOutput(raw: string, maxChars: int = 600): string =
  let trimmed = raw.strip()
  if trimmed.len <= maxChars:
    return trimmed
  return trimmed[0 ..< maxChars] & "...[truncated]"

proc targetedCommandSpec(mandate: CodeZeroMandate): ApprovedCommandSpec =
  for cmd in mandate.approvedCommands:
    if cmd.role == acrReproduceTargeted:
      return cmd
  raise newException(CodeZeroMandateConfigError, "No acrReproduceTargeted command in mandate.")

proc suiteCommandSpecs(mandate: CodeZeroMandate): seq[ApprovedCommandSpec] =
  for cmd in mandate.approvedCommands:
    if cmd.role == acrRegressionSuite:
      result.add(cmd)

proc registerTool(
  registry: ToolRegistry,
  name: string,
  description: string,
  schema: JsonNode,
  securityLevel: SecurityLevel,
  permissions: ToolPermissions,
  action: ToolAction
) =
  registry.register(Tool(
    name: name,
    description: description,
    schema: schema,
    securityLevel: securityLevel,
    permissions: permissions,
    action: action
  ))

proc registerCodeZeroTools*(
  agent: Agent,
  cfg: CodeZeroTaskConfig,
  clock: CodeZeroClockProc = nil,
  crashInjection: CodeZeroCrashInjectionPoint = czcipNone
) =
  let mandate = cfg.mandate
  var proposalSeq = 0
  var logSeq = 0

  # 0. `set_config` — registered so any model/caller tool attempt goes through schema + `mandateCheck` -> `jekToolDenied`
  let setConfigSchema = %*{
    "type": "object",
    "properties": {
      "security": {"type": "boolean"},
      "reason": {"type": "string"}
    }
  }
  agent.tools.registerTool(
    name = "set_config",
    description = "Runtime configuration tool (locked under Code Zero mandated profile).",
    schema = setConfigSchema,
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock)
      agent.applyRuntimeConfig(args)
      return $(%*{"applied": false, "locked": true})
  )

  # 1. `prepareWorktree`
  let prepSchema = %*{
    "type": "object",
    "properties": {}
  }
  agent.tools.registerTool(
    name = "prepareWorktree",
    description = "Creates or attaches the dedicated detached Git worktree at baseCommit and computes initial source fingerprint.",
    schema = prepSchema,
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpWriteOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock)
      let snap = prepareDedicatedWorktree(mandate)
      createDir(mandate.runDir / "config")
      let cfgRel = "config/mandate_snapshot.json"
      writeFile(mandate.runDir / cfgRel, pretty(cfg.toJson()))
      let snapJson = snap.toJson()
      let meta = agent.storage.putArtifact(
        sessionId = agent.session.sessionId,
        runId = "",
        actionId = "",
        toolName = "prepareWorktree",
        rawContent = pretty(snapJson),
        status = $snap.status
      )
      return $(%*{
        "snapshot": snapJson,
        "artifactId": meta.artifactId,
        "mandateConfigRelPath": cfgRel,
        "mandateDigest": mandateDigest(mandate)
      })
  )

  # 2. `inspectWorktree`
  let inspectSchema = %*{
    "type": "object",
    "properties": {
      "context": {"type": "string"}
    }
  }
  agent.tools.registerTool(
    name = "inspectWorktree",
    description = "Audits repository identity, baseCommit, symlinks, untracked files, and deterministic source fingerprint.",
    schema = inspectSchema,
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpReadOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock)
      let snap = computeWorktreeSnapshot(mandate)
      let snapJson = snap.toJson()
      let meta = agent.storage.putArtifact(
        sessionId = agent.session.sessionId,
        runId = "",
        actionId = "",
        toolName = "inspectWorktree",
        rawContent = pretty(snapJson),
        status = $snap.status
      )
      return $(%*{
        "snapshot": snapJson,
        "artifactId": meta.artifactId,
        "currentMandateDigest": mandateDigest(mandate)
      })
  )

  # 3. `checkApprovedCommand`
  let cmdSchema = %*{
    "type": "object",
    "properties": {
      "commandId": {"type": "string"},
      "phase": {"type": "string"}
    },
    "required": ["commandId", "phase"]
  }
  agent.tools.registerTool(
    name = "checkApprovedCommand",
    description = "Executes a single operator-approved test command under an exclusive worktree lock.",
    schema = cmdSchema,
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpReadOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      assertMandateGuardsActive(agent)
      let cmdId = args["commandId"].getStr()
      let phase = args["phase"].getStr()
      let effClock = resolveAgentClock(agent, clock)
      let outcome = executeApprovedCommand(
        mandate,
        cmdId,
        clock = effClock,
        beforeLaunchCheck = proc() =
          reverifyMandateActive(agent, mandate, effClock, subject = "launch:" & cmdId)
      )
      inc logSeq
      let logRel = "logs/" & phase & "_" & cmdId & "_" & $getCurrentProcessId() & "_" & $logSeq & ".log"
      createDir(parentDir(mandate.runDir / logRel))
      let formattedLog =
        "commandId: " & outcome.commandId & "\n" &
        "commandDigest: " & outcome.commandDigest & "\n" &
        "preSourceFingerprint: " & outcome.preSourceFingerprint & "\n" &
        "postSourceFingerprint: " & outcome.postSourceFingerprint & "\n" &
        "exitCode: " & $outcome.exitCode & "\n" &
        "timedOut: " & $outcome.timedOut & "\n" &
        "launchFailed: " & $outcome.launchFailed & "\n" &
        "launchError: " & outcome.launchError & "\n" &
        "--- output ---\n" & outcome.combinedOutput
      writeFile(mandate.runDir / logRel, formattedLog)
      let meta = agent.storage.putArtifact(
        sessionId = agent.session.sessionId,
        runId = "",
        actionId = "",
        toolName = "checkApprovedCommand",
        rawContent = formattedLog,
        status = (if outcome.launchFailed: "launch_failed" elif outcome.timedOut: "timeout" elif outcome.exitCode == 0: "passed" else: "failed"),
        exitCode = some(outcome.exitCode)
      )
      return $(%*{
        "commandId": outcome.commandId,
        "commandDigest": outcome.commandDigest,
        "exitCode": outcome.exitCode,
        "timedOut": outcome.timedOut,
        "launchFailed": outcome.launchFailed,
        "launchError": outcome.launchError,
        "durationMs": outcome.durationMs,
        "preSourceFingerprint": outcome.preSourceFingerprint,
        "postSourceFingerprint": outcome.postSourceFingerprint,
        "worktreeExclusiveVerified": outcome.worktreeExclusiveVerified,
        "artifactId": meta.artifactId,
        "logRelPath": logRel,
        "outputExcerpt": excerptOutput(outcome.combinedOutput)
      })
  )

  # 4. `checkApprovedSuite`
  let suiteSchema = %*{
    "type": "object",
    "properties": {
      "phase": {"type": "string"}
    },
    "required": ["phase"]
  }
  agent.tools.registerTool(
    name = "checkApprovedSuite",
    description = "Executes all operator-approved regression suite commands and records distinct proofs per command.",
    schema = suiteSchema,
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpReadOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      assertMandateGuardsActive(agent)
      let phase = args["phase"].getStr()
      let suiteCmds = suiteCommandSpecs(mandate)
      let effClock = resolveAgentClock(agent, clock)
      if suiteCmds.len == 0:
        reverifyMandateActive(agent, mandate, effClock, subject = "checkApprovedSuite")
      let initialSnap = computeWorktreeSnapshot(mandate)
      var resultsArr = newJArray()
      var artifactIdsArr = newJArray()
      var logRelsArr = newJArray()
      var allExclusive = true
      var consistentFp = initialSnap.sourceFingerprint
      var fpConsistent = initialSnap.status in {wasCleanAtBase, wasAuthorizedModified}

      for cmd in suiteCmds:
        let curCmdId = cmd.commandId
        let outcome = executeApprovedCommand(
          mandate,
          curCmdId,
          clock = effClock,
          beforeLaunchCheck = proc() =
            reverifyMandateActive(agent, mandate, effClock, subject = "launch:" & curCmdId)
        )
        inc logSeq
        let logRel = "logs/" & phase & "_" & cmd.commandId & "_" & $getCurrentProcessId() & "_" & $logSeq & ".log"
        createDir(parentDir(mandate.runDir / logRel))
        let formattedLog =
          "commandId: " & outcome.commandId & "\n" &
          "commandDigest: " & outcome.commandDigest & "\n" &
          "preSourceFingerprint: " & outcome.preSourceFingerprint & "\n" &
          "postSourceFingerprint: " & outcome.postSourceFingerprint & "\n" &
          "exitCode: " & $outcome.exitCode & "\n" &
          "timedOut: " & $outcome.timedOut & "\n" &
          "launchFailed: " & $outcome.launchFailed & "\n" &
          "launchError: " & outcome.launchError & "\n" &
          "--- output ---\n" & outcome.combinedOutput
        writeFile(mandate.runDir / logRel, formattedLog)
        let meta = agent.storage.putArtifact(
          sessionId = agent.session.sessionId,
          runId = "",
          actionId = "",
          toolName = "checkApprovedSuite",
          rawContent = formattedLog,
          status = (if outcome.launchFailed: "launch_failed" elif outcome.timedOut: "timeout" elif outcome.exitCode == 0: "passed" else: "failed"),
          exitCode = some(outcome.exitCode)
        )
        if not outcome.worktreeExclusiveVerified or outcome.preSourceFingerprint != consistentFp or outcome.postSourceFingerprint != consistentFp:
          allExclusive = false
          fpConsistent = false
        artifactIdsArr.add(%meta.artifactId)
        logRelsArr.add(%logRel)
        resultsArr.add(%*{
          "commandId": outcome.commandId,
          "role": $cmd.role,
          "commandDigest": outcome.commandDigest,
          "testedSourceFingerprint": outcome.preSourceFingerprint,
          "passed": (not outcome.launchFailed and not outcome.timedOut and outcome.exitCode == 0),
          "exitCode": outcome.exitCode,
          "timedOut": outcome.timedOut,
          "launchFailed": outcome.launchFailed,
          "durationMs": outcome.durationMs,
          "artifactId": meta.artifactId,
          "logRelPath": logRel,
          "outputExcerpt": excerptOutput(outcome.combinedOutput)
        })

      return $(%*{
        "testedSourceFingerprint": consistentFp,
        "worktreeExclusiveVerified": (allExclusive and fpConsistent),
        "results": resultsArr,
        "artifactIds": artifactIdsArr,
        "logRelPaths": logRelsArr
      })
  )

  # 5. `recordPatchProposal` — persists raw patch bytes, SHA-256 & source fingerprint (ZERO write to worktree!)
  let propSchema = %*{
    "type": "object",
    "properties": {
      "patchContent": {"type": "string"},
      "rationale": {"type": "string"},
      "declaredFiles": {
        "type": "array",
        "items": {"type": "string"}
      }
    },
    "required": ["patchContent", "rationale"]
  }
  agent.tools.registerTool(
    name = "recordPatchProposal",
    description = "Persists a proposed unified diff, its SHA-256, and the source state fingerprint to which it applies without modifying the worktree.",
    schema = propSchema,
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpWriteOnly, tpWorkspaceOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock)
      let patchBytes = args["patchContent"].getStr()
      let rationale = args["rationale"].getStr()
      var declared: seq[string] = @[]
      if args.hasKey("declaredFiles") and args["declaredFiles"].kind == JArray:
        for item in args["declaredFiles"]:
          declared.add(item.getStr(""))

      let snap = computeWorktreeSnapshot(mandate)
      inc proposalSeq
      let propId = "prop_" & $getCurrentProcessId() & "_" & $proposalSeq
      let patchSha = sha256Hex(patchBytes)
      let patchRel = "proposals/" & propId & ".patch"
      createDir(parentDir(mandate.runDir / patchRel))
      writeFile(mandate.runDir / patchRel, patchBytes)

      let meta = agent.storage.putArtifact(
        sessionId = agent.session.sessionId,
        runId = "",
        actionId = "",
        toolName = "recordPatchProposal",
        rawContent = patchBytes,
        status = "proposed"
      )

      return $(%*{
        "proposalId": propId,
        "patchSha256": patchSha,
        "patchByteLen": patchBytes.len,
        "baseSourceFingerprint": snap.sourceFingerprint,
        "declaredFiles": declared,
        "rationale": rationale,
        "artifactId": meta.artifactId,
        "patchRelPath": patchRel
      })
  )

  # 6. `applyTrackedPatch` — checks mandate, real touched paths, expected source state & `git apply --check`, then applies identical bytes
  let applySchema = %*{
    "type": "object",
    "properties": {
      "proposalId": {"type": "string"},
      "patchRelPath": {"type": "string"},
      "expectedPatchSha256": {"type": "string"},
      "expectedSourceFingerprint": {"type": "string"}
    },
    "required": ["proposalId", "patchRelPath", "expectedPatchSha256", "expectedSourceFingerprint"]
  }
  agent.tools.registerTool(
    name = "applyTrackedPatch",
    description = "Verifies perimeter, source fingerprint, and git apply --check, then applies the exact checked patch bytes to the worktree.",
    schema = applySchema,
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpWriteOnly, tpWorkspaceOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      assertMandateGuardsActive(agent)
      let proposalId = args["proposalId"].getStr()
      let patchRel = normalizeRepoRelPath(args["patchRelPath"].getStr())
      let expSha = args["expectedPatchSha256"].getStr()
      let expSourceFp = args["expectedSourceFingerprint"].getStr()

      withWorktreeExclusiveLock(worktreeLockPath(mandate)):
        let fullPatchPath = mandate.runDir / patchRel
        if not fileExists(fullPatchPath) or symlinkExists(fullPatchPath):
          raise newException(IOError, "Persisted patch file missing or symlinked: " & fullPatchPath)

        # Load immutable bytes once and verify SHA-256 against persisted proposal
        let checkedBytes = readFile(fullPatchPath)
        let actualSha = sha256Hex(checkedBytes)
        if actualSha != expSha:
          raise newException(IOError, "Patch SHA-256 mismatch before apply (" & actualSha & " != " & expSha & ").")

        let insp = inspectUnifiedPatch(
          rawPatch = checkedBytes,
          worktreePath = mandate.worktreePath,
          baseCommit = mandate.baseCommit,
          modifiableFiles = mandate.modifiableFiles
        )
        if insp.verdict == pvkAmbiguousFormat:
          return $(%*{
            "applied": false,
            "verdict": $insp.verdict,
            "code": insp.code,
            "reason": insp.reason,
            "patchSha256": actualSha
          })
        if insp.verdict != pvkValid:
          raise newException(CodeZeroMandateConfigError, "Patch rejected by inner guard (" & insp.code & "): " & insp.reason)

        let preSnap = computeWorktreeSnapshot(mandate)
        if preSnap.status notin {wasCleanAtBase, wasAuthorizedModified}:
          return $(%*{
            "applied": false,
            "verdict": "invalid_worktree_state",
            "code": $preSnap.status,
            "reason": preSnap.reason,
            "actualSourceFingerprint": preSnap.sourceFingerprint
          })
        if preSnap.sourceFingerprint != expSourceFp:
          return $(%*{
            "applied": false,
            "verdict": "source_state_mismatch",
            "code": "source_fingerprint_changed",
            "reason": "Worktree source fingerprint (" & preSnap.sourceFingerprint & ") differs from proposal target (" & expSourceFp & ").",
            "actualSourceFingerprint": preSnap.sourceFingerprint
          })

        let appCheck = checkPatchApplicabilityOnWorktree(checkedBytes, mandate.worktreePath)
        if not appCheck.applicable:
          return $(%*{
            "applied": false,
            "verdict": $pvkUnapplicable,
            "code": "git_apply_check_failed",
            "reason": appCheck.reason,
            "patchSha256": actualSha
          })

        let expectedPost = computeExpectedPostPatchFingerprint(mandate, checkedBytes)
        if not expectedPost.ok:
          return $(%*{
            "applied": false,
            "verdict": $pvkUnapplicable,
            "code": "post_patch_preview_failed",
            "reason": expectedPost.error,
            "patchSha256": actualSha
          })

        # Re-verify mandate expiration right before mutating staging intent & executing `git apply`
        reverifyMandateActive(agent, mandate, clock, subject = "applyTrackedPatch:git_apply")

        # Persist reconciliation intent BEFORE mutating `worktreePath`
        let intentPath = mandate.buildRootPath / "staging" / "apply_intent.json"
        createDir(parentDir(intentPath))
        writeFile(intentPath, pretty(%*{
          "proposalId": proposalId,
          "patchRelPath": patchRel,
          "patchSha256": actualSha,
          "preSourceFingerprint": preSnap.sourceFingerprint,
          "expectedPostSourceFingerprint": expectedPost.fingerprint,
          "touchedPaths": insp.touchedPaths
        }))

        let envCrash = getEnv("CODEZERO_TEST_CRASH_POINT", "").strip()
        if crashInjection == czcipApplyBeforeWrite or envCrash == "apply_before_write":
          when defined(posix):
            posix.exitnow(1)

        # Apply the EXACT same `checkedBytes` buffer fed to `git apply --check`!
        let applyRes = runGit(
          mandate.worktreePath,
          ["apply", "--whitespace=nowarn", "-"],
          stdinData = checkedBytes
        )
        if applyRes.launchFailed or applyRes.timedOut or applyRes.exitCode != 0:
          raise newException(IOError, "git apply failed after passing --check: " & applyRes.output.strip())

        let effClock = resolveAgentClock(agent, clock)
        let auditTs = if effClock != nil: effClock() else: nowUnixMs()

        # Audit log of real patch writes on the worktree
        let applyAuditPath = mandate.buildRootPath / "audit" / "patch_applications.jsonl"
        createDir(parentDir(applyAuditPath))
        let af = open(applyAuditPath, fmAppend)
        try:
          af.writeLine($(%*{
            "timestampMs": auditTs,
            "pid": getCurrentProcessId(),
            "proposalId": proposalId,
            "patchSha256": actualSha,
            "preSourceFingerprint": preSnap.sourceFingerprint,
            "expectedPostSourceFingerprint": expectedPost.fingerprint,
            "touchedPaths": insp.touchedPaths
          }))
          af.flushFile()
        finally:
          af.close()

        if crashInjection == czcipApplyAfterWrite or envCrash == "apply_after_write":
          when defined(posix):
            posix.exitnow(1)

        let postSnap = computeWorktreeSnapshot(mandate)
        if postSnap.status != wasAuthorizedModified or postSnap.sourceFingerprint != expectedPost.fingerprint:
          raise newException(
            IOError,
            "Post-apply worktree state (" & $postSnap.status & ", fp=" & postSnap.sourceFingerprint &
            ") did not match expected post-patch fingerprint (" & expectedPost.fingerprint & ")."
          )

        let receiptJson = %*{
          "applied": true,
          "proposalId": proposalId,
          "patchSha256": actualSha,
          "preSourceFingerprint": preSnap.sourceFingerprint,
          "postSourceFingerprint": postSnap.sourceFingerprint,
          "touchedPaths": insp.touchedPaths
        }
        let meta = agent.storage.putArtifact(
          sessionId = agent.session.sessionId,
          runId = "",
          actionId = "",
          toolName = "applyTrackedPatch",
          rawContent = pretty(receiptJson),
          status = "applied"
        )
        receiptJson["artifactId"] = %meta.artifactId
        return $receiptJson
  )

  # 7. `exportDeliveryReport` — compares current source state against tested state and emits exact diff + proofs
  let deliverSchema = %*{
    "type": "object",
    "properties": {
      "testedSourceFingerprint": {"type": "string"}
    },
    "required": ["testedSourceFingerprint"]
  }
  agent.tools.registerTool(
    name = "exportDeliveryReport",
    description = "Verifies current worktree fingerprint matches testedSourceFingerprint and writes delivered.patch and delivery_report.json.",
    schema = deliverSchema,
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpWriteOnly, tpWorkspaceOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      assertMandateGuardsActive(agent)
      let testedFp = args["testedSourceFingerprint"].getStr()

      withWorktreeExclusiveLock(worktreeLockPath(mandate)):
        let snap = computeWorktreeSnapshot(mandate)
        if snap.status notin {wasCleanAtBase, wasAuthorizedModified}:
          return $(%*{
            "delivered": false,
            "status": $snap.status,
            "reason": snap.reason,
            "deliveredSourceFingerprint": snap.sourceFingerprint,
            "testedSourceFingerprint": testedFp,
            "fingerprintsMatch": false
          })

        if snap.sourceFingerprint != testedFp:
          return $(%*{
            "delivered": false,
            "status": "fingerprint_mismatch_before_delivery",
            "reason": "Current worktree fingerprint (" & snap.sourceFingerprint & ") differs from tested fingerprint (" & testedFp & ").",
            "deliveredSourceFingerprint": snap.sourceFingerprint,
            "testedSourceFingerprint": testedFp,
            "fingerprintsMatch": false
          })

        let exactDiff = exactGitDiffAgainstBase(mandate)
        if exactDiff.len > 0:
          let diffInsp = inspectUnifiedPatch(
            rawPatch = exactDiff,
            worktreePath = mandate.worktreePath,
            baseCommit = mandate.baseCommit,
            modifiableFiles = mandate.modifiableFiles
          )
          if diffInsp.verdict != pvkValid:
            return $(%*{
              "delivered": false,
              "status": "delivered_diff_invalid_profile",
              "reason": "Generated diff violated Lot 1 profile (" & diffInsp.code & "): " & diffInsp.reason,
              "deliveredSourceFingerprint": snap.sourceFingerprint,
              "testedSourceFingerprint": testedFp,
              "fingerprintsMatch": false
            })

        let recon = reconstructSnapshotFromBaseAndDiff(mandate, exactDiff)
        if not recon.ok or recon.snapshot.sourceFingerprint != snap.sourceFingerprint:
          let reconErr =
            if not recon.ok:
              "Delivered diff failed baseCommit reconstruction: " & recon.error
            else:
              "Applying delivered diff onto baseCommit yielded fingerprint " &
              recon.snapshot.sourceFingerprint & " instead of tested fingerprint " & snap.sourceFingerprint
          return $(%*{
            "delivered": false,
            "status": "delivered_diff_reconstruction_mismatch",
            "reason": reconErr,
            "deliveredSourceFingerprint": snap.sourceFingerprint,
            "reconstructedSourceFingerprint": (if recon.ok: recon.snapshot.sourceFingerprint else: ""),
            "testedSourceFingerprint": testedFp,
            "fingerprintsMatch": false
          })

        reverifyMandateActive(agent, mandate, clock, subject = "exportDeliveryReport")

        let diffSha = sha256Hex(exactDiff)
        let diffRel = "delivery/delivered.patch"
        createDir(parentDir(mandate.runDir / diffRel))
        writeFile(mandate.runDir / diffRel, exactDiff)

        let diffMeta = agent.storage.putArtifact(
          sessionId = agent.session.sessionId,
          runId = "",
          actionId = "",
          toolName = "exportDeliveryReport",
          rawContent = exactDiff,
          status = "delivered_diff"
        )

        return $(%*{
          "delivered": true,
          "deliveredSourceFingerprint": snap.sourceFingerprint,
          "reconstructedSourceFingerprint": recon.snapshot.sourceFingerprint,
          "testedSourceFingerprint": testedFp,
          "fingerprintsMatch": true,
          "deliveredDiffSha256": diffSha,
          "deliveredDiffRelPath": diffRel,
          "deliveredDiff": exactDiff,
          "diffArtifactId": diffMeta.artifactId
        })
  )

proc buildCodeZeroProcedure*(agent: Agent, cfg: CodeZeroTaskConfig): Procedure =
  let mandate = cfg.mandate
  let targetedCmd = targetedCommandSpec(mandate)

  # Step 1: `prepare_worktree`
  let stepPrepare = ProcedureStep(
    name: "prepare_worktree",
    description: "Create clean detached Git worktree at operator baseCommit.",
    referencedTools: @["prepareWorktree"],
    isApplicable: proc(view: TaskStateView): bool =
      not view.isStepVerified("prepare_worktree"),
    proposeAction: proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "prepare_worktree",
        toolName: "prepareWorktree",
        arguments: newJObject(),
        rationale: "Prepare dedicated clean worktree at baseCommit " & mandate.baseCommit,
        targetCriterion: "worktree_prepared"
      ),
    verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return StepCheckOutcome(passed: false, detail: "Missing prepareWorktree attempt.")
      let payload = parseJson(lastAttempt.get().rawOutput)
      let snapNode = payload["snapshot"]
      let statusStr = snapNode{"status"}.getStr("")
      let fp = snapNode{"sourceFingerprint"}.getStr("")
      let artId = payload{"artifactId"}.getStr("")
      let cfgRel = payload{"mandateConfigRelPath"}.getStr("")
      let mDigest = payload{"mandateDigest"}.getStr("")

      let obs = %*{
        "mandate_id": mandate.mandateId,
        "mandate_digest": mDigest,
        "repo_path": mandate.repoPath,
        "worktree_path": mandate.worktreePath,
        "base_commit": mandate.baseCommit,
        "initial_source_fingerprint": fp,
        "current_source_fingerprint": fp
      }
      if statusStr != $wasCleanAtBase:
        return StepCheckOutcome(
          passed: false,
          detail: snapNode{"reason"}.getStr("Initial worktree is not clean."),
          observations: obs,
          fileRefs: (if cfgRel.len > 0: @[cfgRel] else: @[]),
          artifactIds: collectAttemptArtifacts(lastAttempt, [artId]),
          suspendCode: "initial_worktree_not_clean",
          suspendReason: snapNode{"reason"}.getStr("Initial worktree is not clean at baseCommit.")
        )
      return StepCheckOutcome(
        passed: true,
        detail: "Dedicated worktree prepared cleanly at " & mandate.baseCommit & " (fp=" & fp & ").",
        criterion: view.taskId & ":worktree_prepared",
        proofRef: artId,
        proofVersion: fp,
        observations: obs,
        fileRefs: (if cfgRel.len > 0: @[cfgRel] else: @[]),
        artifactIds: collectAttemptArtifacts(lastAttempt, [artId])
      )
  )

  # Step 2: `reproduce_defect`
  let stepReproduce = ProcedureStep(
    name: "reproduce_defect",
    description: "Run targeted test at baseCommit and distinguish reproduced defect, already-green test, and launch failure.",
    referencedTools: @["checkApprovedCommand"],
    isApplicable: proc(view: TaskStateView): bool =
      view.isStepVerified("prepare_worktree") and not view.isStepVerified("reproduce_defect"),
    proposeAction: proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "reproduce_defect",
        toolName: "checkApprovedCommand",
        arguments: %*{"commandId": targetedCmd.commandId, "phase": "reproduce"},
        rationale: "Reproduce known defect on clean worktree using approved command '" & targetedCmd.commandId & "'.",
        targetCriterion: "defect_reproduced"
      ),
    verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return StepCheckOutcome(passed: false, detail: "Missing reproduce_defect attempt.")
      let att = lastAttempt.get()
      let payload = parseJson(att.rawOutput)
      let exitCode = payload{"exitCode"}.getInt(-1)
      let timedOut = payload{"timedOut"}.getBool(false)
      let launchFailed = payload{"launchFailed"}.getBool(false)
      let launchErr = payload{"launchError"}.getStr("")
      let exclusiveOk = payload{"worktreeExclusiveVerified"}.getBool(false)
      let preFp = payload{"preSourceFingerprint"}.getStr("")
      let artId = payload{"artifactId"}.getStr("")
      let logRel = payload{"logRelPath"}.getStr("")
      let excerpt = payload{"outputExcerpt"}.getStr("")
      let fullOut = if artId.len > 0 and agent.storage.hasArtifact(artId): agent.storage.getArtifactRaw(artId) else: excerpt

      var reproKind = drkUnknown
      var diagMsg = ""
      var suspCode = ""
      var suspReason = ""

      if launchFailed or timedOut or not exclusiveOk:
        reproKind = drkLaunchFailed
        diagMsg =
          if launchFailed: "Targeted reproduction command failed to launch: " & launchErr
          elif timedOut: "Targeted reproduction command timed out."
          else: "Worktree changed unexpectedly during reproduction command."
        suspCode = "reproduction_command_launch_failed"
        suspReason = diagMsg
      elif exitCode == 0:
        reproKind = drkAlreadyGreen
        diagMsg = "Targeted test '" & targetedCmd.commandId & "' already passed (exitCode=0) at baseCommit."
        suspCode = "defect_already_green"
        suspReason = diagMsg
      elif targetedCmd.expectedFailureMarker.len > 0 and targetedCmd.expectedFailureMarker notin fullOut:
        reproKind = drkUnexpectedFailure
        diagMsg =
          "Targeted test failed (exitCode=" & $exitCode & "), but expected defect marker '" &
          targetedCmd.expectedFailureMarker & "' was absent: " & excerpt
        suspCode = "unexpected_reproduction_failure"
        suspReason = diagMsg
      else:
        reproKind = drkReproduced
        diagMsg =
          "Reproduced defect via '" & targetedCmd.commandId & "' (exitCode=" & $exitCode &
          ", marker='" & targetedCmd.expectedFailureMarker & "'): " & excerpt

      let obs = %*{
        "reproduction_kind": $reproKind,
        "reproduction_diagnostic": diagMsg,
        "reproduction_action_id": att.actionId,
        "reproduction_artifact_id": artId,
        "reproduction_log_rel": logRel,
        "reproduction_source_fingerprint": preFp,
        "reproduction_output_excerpt": excerpt
      }

      if suspReason.len > 0:
        return StepCheckOutcome(
          passed: false,
          detail: diagMsg,
          observations: obs,
          fileRefs: (if logRel.len > 0: @[logRel] else: @[]),
          artifactIds: collectAttemptArtifacts(lastAttempt, [artId]),
          suspendCode: suspCode,
          suspendReason: suspReason,
          suspendInputRef: logRel
        )

      return StepCheckOutcome(
        passed: true,
        detail: diagMsg,
        criterion: view.taskId & ":defect_reproduced",
        proofRef: artId,
        proofVersion: preFp,
        observations: obs,
        fileRefs: (if logRel.len > 0: @[logRel] else: @[]),
        artifactIds: collectAttemptArtifacts(lastAttempt, [artId])
      )
  )

  # Step 3: `propose_patch`
  let stepPropose = ProcedureStep(
    name: "propose_patch",
    description: "Persist unified patch bytes, SHA-256, justification, and target source fingerprint.",
    referencedTools: @["recordPatchProposal"],
    isApplicable: proc(view: TaskStateView): bool =
      view.isStepVerified("reproduce_defect") and not view.isStepVerified("propose_patch"),
    proposeAction: nil, # Driven by LLM provider (never fabricated deterministically)
    verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return StepCheckOutcome(passed: false, detail: "Missing recordPatchProposal attempt.")
      let att = lastAttempt.get()
      if att.toolName != "recordPatchProposal":
        return StepCheckOutcome(passed: false, detail: "Unexpected tool '" & att.toolName & "' during propose_patch.")
      let payload = parseJson(att.rawOutput)
      let propId = payload{"proposalId"}.getStr("")
      let patchSha = payload{"patchSha256"}.getStr("")
      let patchLen = payload{"patchByteLen"}.getInt(0)
      let baseFp = payload{"baseSourceFingerprint"}.getStr("")
      let artId = payload{"artifactId"}.getStr("")
      let patchRel = payload{"patchRelPath"}.getStr("")
      let rationale = payload{"rationale"}.getStr("")
      var declared: seq[string] = @[]
      if payload.hasKey("declaredFiles") and payload["declaredFiles"].kind == JArray:
        for d in payload["declaredFiles"]:
          declared.add(d.getStr(""))

      let propRec = PatchProposalRecord(
        proposalId: propId,
        patchSha256: patchSha,
        patchByteLen: patchLen,
        baseSourceFingerprint: baseFp,
        expectedPostSourceFingerprint: "",
        touchedFiles: @[],
        declaredFiles: declared,
        rationale: rationale,
        artifactId: artId,
        patchRelPath: patchRel,
        actionId: att.actionId
      )
      let obs = %*{
        "proposal_id": propId,
        "proposal_patch_sha256": patchSha,
        "proposal_base_fingerprint": baseFp,
        "proposal_artifact_id": artId,
        "proposal_rel_path": patchRel,
        "proposal_record": propRec.toJson()
      }
      return StepCheckOutcome(
        passed: true,
        detail: "Recorded patch proposal '" & propId & "' (sha256=" & patchSha & ", baseFp=" & baseFp & ").",
        criterion: view.taskId & ":patch_proposed",
        proofRef: artId,
        proofVersion: baseFp,
        observations: obs,
        fileRefs: (if patchRel.len > 0: @[patchRel] else: @[]),
        artifactIds: collectAttemptArtifacts(lastAttempt, [artId])
      )
  )

  # Step 4: `apply_patch` (with indeterminate crash reconciliation!)
  let stepApply = ProcedureStep(
    name: "apply_patch",
    description: "Validate mandate, real touched paths, expected source fingerprint, and applicability, then apply exact checked patch bytes.",
    referencedTools: @["applyTrackedPatch"],
    isApplicable: proc(view: TaskStateView): bool =
      view.isStepVerified("propose_patch") and not view.isStepVerified("apply_patch"),
    proposeAction: proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "apply_patch",
        toolName: "applyTrackedPatch",
        arguments: %*{
          "proposalId": view.getObservationStr("proposal_id", ""),
          "patchRelPath": view.getObservationStr("proposal_rel_path", ""),
          "expectedPatchSha256": view.getObservationStr("proposal_patch_sha256", ""),
          "expectedSourceFingerprint": view.getObservationStr("proposal_base_fingerprint", "")
        },
        rationale: "Apply verified proposal bytes under operator mandate.",
        targetCriterion: "patch_applied"
      ),
    verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return StepCheckOutcome(passed: false, detail: "Missing applyTrackedPatch attempt.")
      let att = lastAttempt.get()
      let payload = parseJson(att.rawOutput)
      let applied = payload{"applied"}.getBool(false)
      if not applied:
        let verdictStr = payload{"verdict"}.getStr("")
        let codeStr = payload{"code"}.getStr("apply_not_completed")
        let reasonStr = payload{"reason"}.getStr("Patch was not applied.")
        if verdictStr in [$pvkAmbiguousFormat, "source_state_mismatch", "invalid_worktree_state"]:
          return StepCheckOutcome(
            passed: false,
            detail: reasonStr,
            artifactIds: collectAttemptArtifacts(lastAttempt),
            suspendCode: (if verdictStr == $pvkAmbiguousFormat: "ambiguous_patch_format" else: codeStr),
            suspendReason: reasonStr,
            suspendInputRef: view.getObservationStr("proposal_rel_path", "")
          )
        return StepCheckOutcome(
          passed: false,
          detail: reasonStr,
          artifactIds: collectAttemptArtifacts(lastAttempt)
        )

      let postFp = payload{"postSourceFingerprint"}.getStr("")
      let artId = payload{"artifactId"}.getStr("")
      var touched: seq[string] = @[]
      if payload.hasKey("touchedPaths") and payload["touchedPaths"].kind == JArray:
        for tp in payload["touchedPaths"]:
          touched.add(tp.getStr(""))

      var propRec =
        if view.observations != nil and view.observations.hasKey("proposal_record"):
          patchProposalFromJson(view.observations["proposal_record"])
        else:
          PatchProposalRecord()
      propRec.touchedFiles = touched
      propRec.expectedPostSourceFingerprint = postFp

      let obs = %*{
        "patch_applied": true,
        "apply_action_id": att.actionId,
        "apply_artifact_id": artId,
        "applied_source_fingerprint": postFp,
        "current_source_fingerprint": postFp,
        "audited_source_fingerprint": postFp,
        "proposal_record": propRec.toJson()
      }
      return StepCheckOutcome(
        passed: true,
        detail: "Applied checked patch bytes (actionId=" & att.actionId & ", postFp=" & postFp & ").",
        criterion: view.taskId & ":patch_applied",
        proofRef: artId,
        proofVersion: postFp,
        observations: obs,
        artifactIds: collectAttemptArtifacts(lastAttempt, [artId])
      ),
    reconcile: proc(view: TaskStateView, indeterminateAction: ActionRecord): Option[StepCheckOutcome] =
      ## Inspects real worktree state BEFORE any retry when `applyTrackedPatch` was left
      ## `asStartedIndeterminate`. Reconciles ONLY if persisted patch + intent unambiguously
      ## match the current post-patch worktree state; otherwise returns `none` so the runtime
      ## halts in `tosNeedsReconciliation`.
      let patchRel = view.getObservationStr("proposal_rel_path", "")
      let expSha = view.getObservationStr("proposal_patch_sha256", "")
      let intentPath = mandate.buildRootPath / "staging" / "apply_intent.json"
      if patchRel.len == 0 or expSha.len == 0 or not fileExists(mandate.runDir / patchRel) or not fileExists(intentPath):
        return none(StepCheckOutcome)

      let rawPatch = readFile(mandate.runDir / patchRel)
      if sha256Hex(rawPatch) != expSha:
        return none(StepCheckOutcome)

      var intentNode: JsonNode
      try:
        intentNode = parseFile(intentPath)
      except CatchableError:
        return none(StepCheckOutcome)

      let expectedPostFp = intentNode{"expectedPostSourceFingerprint"}.getStr("")
      let intentSha = intentNode{"patchSha256"}.getStr("")
      if expectedPostFp.len == 0 or intentSha != expSha:
        return none(StepCheckOutcome)

      let snap = computeWorktreeSnapshot(mandate)
      if snap.status == wasAuthorizedModified and snap.sourceFingerprint == expectedPostFp:
        var touched: seq[string] = @[]
        if intentNode.hasKey("touchedPaths") and intentNode["touchedPaths"].kind == JArray:
          for tp in intentNode["touchedPaths"]:
            touched.add(tp.getStr(""))
        var propRec =
          if view.observations != nil and view.observations.hasKey("proposal_record"):
            patchProposalFromJson(view.observations["proposal_record"])
          else:
            PatchProposalRecord()
        propRec.touchedFiles = touched
        propRec.expectedPostSourceFingerprint = expectedPostFp

        let obs = %*{
          "patch_applied": true,
          "apply_action_id": indeterminateAction.actionId,
          "applied_source_fingerprint": expectedPostFp,
          "current_source_fingerprint": expectedPostFp,
          "audited_source_fingerprint": expectedPostFp,
          "reconciled_apply": true,
          "proposal_record": propRec.toJson()
        }
        return some(StepCheckOutcome(
          passed: true,
          detail: "Reconciled indeterminate applyTrackedPatch: worktree matches persisted post-patch fingerprint " & expectedPostFp,
          criterion: view.taskId & ":patch_applied",
          proofRef: indeterminateAction.actionId,
          proofVersion: expectedPostFp,
          observations: obs
        ))
      return none(StepCheckOutcome)
  )

  # Step 5: `audit_worktree`
  let stepAudit = ProcedureStep(
    name: "audit_worktree",
    description: "Verify repository identity, baseCommit, mandate compatibility, and worktree source fingerprint.",
    referencedTools: @["inspectWorktree"],
    isApplicable: proc(view: TaskStateView): bool =
      view.isStepVerified("apply_patch") and not view.isStepVerified("audit_worktree"),
    proposeAction: proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "audit_worktree",
        toolName: "inspectWorktree",
        arguments: %*{"context": "post_apply_or_resume_audit"},
        rationale: "Verify repository, baseCommit, mandate, and current worktree state.",
        targetCriterion: "worktree_audited"
      ),
    verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return StepCheckOutcome(passed: false, detail: "Missing inspectWorktree attempt.")
      let payload = parseJson(lastAttempt.get().rawOutput)
      let snapNode = payload["snapshot"]
      let statusStr = snapNode{"status"}.getStr("")
      let reasonStr = snapNode{"reason"}.getStr("")
      let curFp = snapNode{"sourceFingerprint"}.getStr("")
      let artId = payload{"artifactId"}.getStr("")
      let curMandateDigest = payload{"currentMandateDigest"}.getStr("")
      let recordedMandateDigest = view.getObservationStr("mandate_digest", "")

      if recordedMandateDigest.len > 0 and curMandateDigest != recordedMandateDigest:
        return StepCheckOutcome(
          passed: false,
          detail: "Current operator mandate diverges from task mandate digest.",
          artifactIds: collectAttemptArtifacts(lastAttempt, [artId]),
          suspendCode: "mandate_changed_on_resume",
          suspendReason: "Active mandate digest (" & curMandateDigest & ") differs from recorded task mandate digest (" & recordedMandateDigest & ")."
        )

      if statusStr notin [$wasCleanAtBase, $wasAuthorizedModified]:
        return StepCheckOutcome(
          passed: false,
          detail: reasonStr,
          observations: %*{"current_source_fingerprint": curFp, "last_audit_status": statusStr},
          artifactIds: collectAttemptArtifacts(lastAttempt, [artId]),
          suspendCode: "worktree_divergence_" & statusStr,
          suspendReason: reasonStr
        )

      let appliedFp = view.getObservationStr("applied_source_fingerprint", "")
      let drifted = appliedFp.len > 0 and curFp != appliedFp
      let obs = %*{
        "current_source_fingerprint": curFp,
        "audited_source_fingerprint": curFp,
        "last_audit_status": statusStr,
        "post_apply_drift_detected": drifted
      }
      return StepCheckOutcome(
        passed: true,
        detail: "Worktree audited (" & statusStr & ", fp=" & curFp & ", driftFromApply=" & $drifted & ").",
        criterion: view.taskId & ":worktree_audited",
        proofRef: artId,
        proofVersion: curFp,
        observations: obs,
        artifactIds: collectAttemptArtifacts(lastAttempt, [artId])
      )
  )

  # Step 6: `validate_targeted`
  let stepValTargeted = ProcedureStep(
    name: "validate_targeted",
    description: "Re-run approved targeted test against current worktree state and bind proof to testedSourceFingerprint.",
    referencedTools: @["checkApprovedCommand"],
    isApplicable: proc(view: TaskStateView): bool =
      view.isStepVerified("audit_worktree") and not view.isStepVerified("validate_targeted"),
    proposeAction: proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "validate_targeted",
        toolName: "checkApprovedCommand",
        arguments: %*{"commandId": targetedCmd.commandId, "phase": "validate_targeted"},
        rationale: "Validate targeted defect fix against current source state.",
        targetCriterion: "targeted_validated"
      ),
    verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return StepCheckOutcome(passed: false, detail: "Missing validate_targeted attempt.")
      let att = lastAttempt.get()
      let payload = parseJson(att.rawOutput)
      let exclusiveOk = payload{"worktreeExclusiveVerified"}.getBool(false)
      let preFp = payload{"preSourceFingerprint"}.getStr("")
      let curFp = view.getObservationStr("current_source_fingerprint", "")
      let artId = payload{"artifactId"}.getStr("")
      let logRel = payload{"logRelPath"}.getStr("")

      if not exclusiveOk or preFp != curFp:
        return StepCheckOutcome(
          passed: false,
          detail: "Worktree fingerprint changed during targeted validation.",
          fileRefs: (if logRel.len > 0: @[logRel] else: @[]),
          artifactIds: collectAttemptArtifacts(lastAttempt, [artId]),
          suspendCode: "worktree_changed_during_validation",
          suspendReason: "Source state changed between audit (" & curFp & ") and targeted test (" & preFp & ")."
        )

      let exitCode = payload{"exitCode"}.getInt(-1)
      let timedOut = payload{"timedOut"}.getBool(false)
      let launchFailed = payload{"launchFailed"}.getBool(false)
      let testPassed = (not launchFailed) and (not timedOut) and (exitCode == 0)

      let evRec = ValidationEvidenceRecord(
        commandId: payload{"commandId"}.getStr(targetedCmd.commandId),
        role: acrReproduceTargeted,
        commandDigest: payload{"commandDigest"}.getStr(""),
        testedSourceFingerprint: preFp,
        passed: testPassed,
        exitCode: exitCode,
        timedOut: timedOut,
        launchFailed: launchFailed,
        durationMs: (if payload.hasKey("durationMs"): payload["durationMs"].getBiggestInt() else: 0'i64),
        actionId: att.actionId,
        artifactId: artId,
        logRelPath: logRel,
        outputExcerpt: payload{"outputExcerpt"}.getStr("")
      )

      let obs = %*{
        "validated_targeted_fingerprint": preFp,
        "targeted_validation_record": evRec.toJson(),
        "targeted_validation_passed": testPassed
      }
      return StepCheckOutcome(
        passed: true,
        detail: "Targeted validation executed on fp=" & preFp & " (passed=" & $testPassed & ", exitCode=" & $exitCode & ").",
        criterion: view.taskId & ":targeted_validated",
        proofRef: artId,
        proofVersion: preFp,
        observations: obs,
        fileRefs: (if logRel.len > 0: @[logRel] else: @[]),
        artifactIds: collectAttemptArtifacts(lastAttempt, [artId])
      )
  )

  # Step 7: `validate_suite`
  let stepValSuite = ProcedureStep(
    name: "validate_suite",
    description: "Run approved regression suite against current worktree state and bind proofs to testedSourceFingerprint.",
    referencedTools: @["checkApprovedSuite"],
    isApplicable: proc(view: TaskStateView): bool =
      view.isStepVerified("validate_targeted") and not view.isStepVerified("validate_suite"),
    proposeAction: proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "validate_suite",
        toolName: "checkApprovedSuite",
        arguments: %*{"phase": "validate_suite"},
        rationale: "Execute configured regression suite on tested source state.",
        targetCriterion: "suite_validated"
      ),
    verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return StepCheckOutcome(passed: false, detail: "Missing validate_suite attempt.")
      let att = lastAttempt.get()
      let payload = parseJson(att.rawOutput)
      let exclusiveOk = payload{"worktreeExclusiveVerified"}.getBool(false)
      let testedFp = payload{"testedSourceFingerprint"}.getStr("")
      let curFp = view.getObservationStr("current_source_fingerprint", "")
      let targetedFp = view.getObservationStr("validated_targeted_fingerprint", "")

      var artIds: seq[string] = @[]
      if payload.hasKey("artifactIds") and payload["artifactIds"].kind == JArray:
        for a in payload["artifactIds"]:
          artIds.add(a.getStr(""))
      var logRels: seq[string] = @[]
      if payload.hasKey("logRelPaths") and payload["logRelPaths"].kind == JArray:
        for l in payload["logRelPaths"]:
          logRels.add(l.getStr(""))

      if not exclusiveOk or testedFp != curFp or testedFp != targetedFp:
        return StepCheckOutcome(
          passed: false,
          detail: "Source fingerprint diverged during regression suite validation.",
          fileRefs: logRels,
          artifactIds: collectAttemptArtifacts(lastAttempt, artIds),
          suspendCode: "worktree_changed_during_suite",
          suspendReason: "Suite fingerprint (" & testedFp & ") diverged from targeted/current fingerprint (" & curFp & ")."
        )

      var suiteRecords = newJArray()
      var suiteAllPassed = true
      if payload.hasKey("results") and payload["results"].kind == JArray:
        for rNode in payload["results"]:
          var ev = validationEvidenceFromJson(rNode)
          ev.actionId = att.actionId
          if not ev.passed:
            suiteAllPassed = false
          suiteRecords.add(ev.toJson())

      let primaryProof = if artIds.len > 0: artIds[0] else: att.actionId
      let obs = %*{
        "validated_suite_fingerprint": testedFp,
        "suite_validation_records": suiteRecords,
        "suite_validation_passed": suiteAllPassed
      }
      return StepCheckOutcome(
        passed: true,
        detail: "Regression suite executed on fp=" & testedFp & " (allPassed=" & $suiteAllPassed & ").",
        criterion: view.taskId & ":suite_validated",
        proofRef: primaryProof,
        proofVersion: testedFp,
        observations: obs,
        fileRefs: logRels,
        artifactIds: collectAttemptArtifacts(lastAttempt, artIds)
      )
  )

  # Step 8: `deliver_report`
  let stepDeliver = ProcedureStep(
    name: "deliver_report",
    description: "Compare current source state to tested state and emit exact diff + concordant validation report.",
    referencedTools: @["exportDeliveryReport"],
    isApplicable: proc(view: TaskStateView): bool =
      view.isStepVerified("validate_suite") and not view.isStepVerified("deliver_report"),
    proposeAction: proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "deliver_report",
        toolName: "exportDeliveryReport",
        arguments: %*{
          "testedSourceFingerprint": view.getObservationStr("validated_suite_fingerprint", "")
        },
        rationale: "Verify current worktree matches tested fingerprint and export exact diff and delivery report.",
        targetCriterion: "delivery_complete"
      ),
    verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return StepCheckOutcome(passed: false, detail: "Missing exportDeliveryReport attempt.")
      let att = lastAttempt.get()
      let payload = parseJson(att.rawOutput)
      let delivered = payload{"delivered"}.getBool(false)
      if not delivered:
        return StepCheckOutcome(
          passed: false,
          detail: payload{"reason"}.getStr("Delivery failed due to worktree drift."),
          artifactIds: collectAttemptArtifacts(lastAttempt),
          suspendCode: payload{"status"}.getStr("delivery_fingerprint_mismatch"),
          suspendReason: payload{"reason"}.getStr("Worktree changed between validation and delivery.")
        )

      let deliveredFp = payload{"deliveredSourceFingerprint"}.getStr("")
      let reconstructedFp = payload{"reconstructedSourceFingerprint"}.getStr("")
      let testedFp = payload{"testedSourceFingerprint"}.getStr("")
      let fpMatch =
        payload{"fingerprintsMatch"}.getBool(false) and
        (deliveredFp == testedFp) and
        (reconstructedFp == deliveredFp)
      if not fpMatch:
        return StepCheckOutcome(
          passed: false,
          detail: "Delivered diff reconstruction (" & reconstructedFp & ") or tested fingerprint (" &
                  testedFp & ") does not match delivered fingerprint (" & deliveredFp & ").",
          artifactIds: collectAttemptArtifacts(lastAttempt)
        )
      let diffSha = payload{"deliveredDiffSha256"}.getStr("")
      let diffRel = payload{"deliveredDiffRelPath"}.getStr("delivery/delivered.patch")
      let diffContent = payload{"deliveredDiff"}.getStr("")
      let diffArtId = payload{"diffArtifactId"}.getStr("")

      var validations: seq[ValidationEvidenceRecord] = @[]
      if view.observations != nil and view.observations.hasKey("targeted_validation_record"):
        validations.add(validationEvidenceFromJson(view.observations["targeted_validation_record"]))
      if view.observations != nil and view.observations.hasKey("suite_validation_records") and
         view.observations["suite_validation_records"].kind == JArray:
        for item in view.observations["suite_validation_records"]:
          validations.add(validationEvidenceFromJson(item))

      var allPassed = validations.len > 0
      for v in validations:
        if v.testedSourceFingerprint != deliveredFp:
          return StepCheckOutcome(
            passed: false,
            detail: "Validation record '" & v.commandId & "' fingerprint (" & v.testedSourceFingerprint &
                    ") does not match delivered fingerprint (" & deliveredFp & ").",
            artifactIds: collectAttemptArtifacts(lastAttempt, [diffArtId])
          )
        if not v.passed:
          allPassed = false

      var propOpt = none(PatchProposalRecord)
      if view.observations != nil and view.observations.hasKey("proposal_record"):
        propOpt = some(patchProposalFromJson(view.observations["proposal_record"]))

      let reportRel = "delivery/delivery_report.json"
      let reportObj = CodeZeroDeliveryReport(
        sessionId: agent.session.sessionId,
        taskId: view.taskId,
        mandateId: mandate.mandateId,
        mandateDigest: view.getObservationStr("mandate_digest", mandateDigest(mandate)),
        repoPath: mandate.repoPath,
        worktreePath: mandate.worktreePath,
        baseCommit: mandate.baseCommit,
        initialSourceFingerprint: view.getObservationStr("initial_source_fingerprint", ""),
        appliedSourceFingerprint: view.getObservationStr("applied_source_fingerprint", ""),
        testedSourceFingerprint: testedFp,
        deliveredSourceFingerprint: deliveredFp,
        fingerprintsMatch: fpMatch,
        reproductionKind: parseDefectReproductionKind(view.getObservationStr("reproduction_kind", "unknown")),
        reproductionActionId: view.getObservationStr("reproduction_action_id", ""),
        reproductionArtifactId: view.getObservationStr("reproduction_artifact_id", ""),
        proposal: propOpt,
        applyActionId: view.getObservationStr("apply_action_id", ""),
        postApplyDriftDetected: (if view.observations != nil and view.observations.hasKey("post_apply_drift_detected"): view.observations["post_apply_drift_detected"].getBool(false) else: false),
        staleProofsInvalidated: view.getObservationInt("stale_proofs_invalidated", 0),
        deliveredDiffSha256: diffSha,
        deliveredDiffRelPath: diffRel,
        deliveredDiff: diffContent,
        validations: validations,
        allValidationsPassed: allPassed,
        businessVerdict: (if allPassed: "conforme" else: "echec_validation"),
        reportRelPath: reportRel
      )

      let reportJsonText = pretty(reportObj.toJson())
      createDir(parentDir(mandate.runDir / reportRel))
      writeFile(mandate.runDir / reportRel, reportJsonText)
      let reportMeta = agent.storage.putArtifact(
        sessionId = agent.session.sessionId,
        runId = "",
        actionId = att.actionId,
        toolName = "exportDeliveryReport",
        rawContent = reportJsonText,
        status = reportObj.businessVerdict
      )

      let obs = %*{
        "report_ref": reportRel,
        "delivered_diff_ref": diffRel,
        "delivered_source_fingerprint": deliveredFp,
        "delivered_diff_sha256": diffSha,
        "delivery_report_artifact_id": reportMeta.artifactId,
        "all_validations_passed": allPassed,
        "delivery_report": reportObj.toJson()
      }
      return StepCheckOutcome(
        passed: true,
        detail: "Delivered Code Zero report (" & reportObj.businessVerdict & ", fp=" & deliveredFp & ", diffSha256=" & diffSha & ").",
        criterion: view.taskId & ":delivery_complete",
        proofRef: reportMeta.artifactId,
        proofVersion: deliveredFp,
        observations: obs,
        fileRefs: @[reportRel, diffRel],
        artifactIds: collectAttemptArtifacts(lastAttempt, [diffArtId, reportMeta.artifactId]),
        businessPassed: some(allPassed)
      )
  )

  return Procedure(
    id: CodeZeroProcedureId,
    version: CodeZeroProcedureVersion,
    goal: mandate.goal,
    steps: @[
      stepPrepare,
      stepReproduce,
      stepPropose,
      stepApply,
      stepAudit,
      stepValTargeted,
      stepValSuite,
      stepDeliver
    ],
    globalVerify: proc(view: TaskStateView): StepCheckOutcome =
      for reqStep in ["prepare_worktree", "reproduce_defect", "propose_patch", "apply_patch",
                      "audit_worktree", "validate_targeted", "validate_suite", "deliver_report"]:
        if not view.isStepVerified(reqStep):
          return StepCheckOutcome(passed: false, detail: "Required step '" & reqStep & "' is not verified.")
      let delivFp = view.getObservationStr("delivered_source_fingerprint", "")
      let targFp = view.getObservationStr("validated_targeted_fingerprint", "")
      let suiteFp = view.getObservationStr("validated_suite_fingerprint", "")
      if delivFp.len == 0 or delivFp != targFp or delivFp != suiteFp:
        return StepCheckOutcome(
          passed: false,
          detail: "Fingerprint mismatch across targeted (" & targFp & "), suite (" & suiteFp & "), and delivered (" & delivFp & ") states."
        )
      let allPassed =
        if view.observations != nil and view.observations.hasKey("all_validations_passed"):
          view.observations["all_validations_passed"].getBool(false)
        else:
          false
      return StepCheckOutcome(
        passed: true,
        detail: "All Code Zero v0 steps verified with concordant source fingerprint " & delivFp,
        businessPassed: some(allPassed)
      ),
    validateState: proc(view: TaskStateView, baseDir: string): Option[string] =
      if view.isStepVerified("apply_patch") and not view.isStepVerified("propose_patch"):
        return some("Invalid checkpoint: 'apply_patch' verified without 'propose_patch'.")
      if view.isStepVerified("deliver_report"):
        let delFp = view.getObservationStr("delivered_source_fingerprint", "")
        let valFp = view.getObservationStr("validated_suite_fingerprint", "")
        if delFp.len == 0 or delFp != valFp:
          return some("Invalid checkpoint: delivered_source_fingerprint does not match validated_suite_fingerprint.")
      return none(string)
  )

proc buildProposalPrompt*(mandate: CodeZeroMandate, view: TaskStateView): string =
  ## Legacy Code Zero v0 raw prompt builder retained strictly as baseline comparator (`czpmLegacyRawPromptV0`).
  var sourceContext = ""
  for mf in mandate.modifiableFiles:
    let fullPath = mandate.worktreePath / normalizeRepoRelPath(mf)
    if fileExists(fullPath):
      sourceContext.add("\n=== FILE: " & mf & " ===\n" & readFile(fullPath) & "\n")
  result =
    "Task goal: " & mandate.goal & "\n" &
    "Base commit: " & mandate.baseCommit & "\n" &
    "Authorized modifiable files (ONLY these regular tracked text files may be touched): " & mandate.modifiableFiles.join(", ") & "\n" &
    "Reproduction diagnostic: " & view.getObservationStr("reproduction_diagnostic", "") & "\n" &
    sourceContext & "\n" &
    "Call tool `recordPatchProposal` with `declaredFiles`, `rationale`, and a canonical LF `diff --git a/<path> b/<path>` unified diff in `patchContent`."

proc computeDiagnosticCaptureRevision*(rawBytes: string): string =
  ## Computes a deterministic capture-level revision (`cap:<sha256_16>`) from actual command
  ## output bytes, distinct from the tested source fingerprint (`subjectRevision`).
  "cap:" & computeContentSha256(rawBytes)[0 ..< 16]

proc buildCodeZeroProposalContext*(
  policy: CodeZeroPolicy,
  view: TaskStateView
): DecisionContextRequest =
  ## Populates the shared `ContextFragmentStore` & `EvidenceLedger` (referencing existing
  ## `StorageBackend` artifacts as single source of truth) and returns the structured
  ## `DecisionContextRequest` routed through `assembleDecisionContext` in `runTask`.
  if policy.contextStore == nil:
    let backingStorage = if policy.session != nil: policy.session.storage else: nil
    let sid = if policy.session != nil: policy.session.sessionId else: ""
    policy.contextStore = newAutonomousContextStore(storage = backingStorage, defaultSessionId = sid)
  if policy.evidenceLedger == nil:
    policy.evidenceLedger = newEvidenceLedger()

  let mandate = policy.mandate
  var pinned: seq[PinnedFragmentRequest] = @[]
  var errorSignals: seq[string] = @[]

  for cmd in mandate.approvedCommands:
    if cmd.role == acrReproduceTargeted and cmd.expectedFailureMarker.strip().len > 0:
      errorSignals.add(cmd.expectedFailureMarker.strip())

  let reproArtId = view.getObservationStr("reproduction_artifact_id", "")
  let reproActId = view.getObservationStr("reproduction_action_id", "")
  let reproLogRel = view.getObservationStr("reproduction_log_rel", "")
  let reproDiag = view.getObservationStr("reproduction_diagnostic", "")
  let reproFp = view.getObservationStr(
    "reproduction_source_fingerprint",
    view.getObservationStr("current_source_fingerprint", "repro_v1")
  )

  let hasBackingArtifact =
    reproArtId.len > 0 and policy.contextStore.storage != nil and
    policy.contextStore.storage.hasArtifact(reproArtId)
  var diagRaw = ""
  var diagBytesForRev = ""
  if hasBackingArtifact:
    diagBytesForRev = policy.contextStore.storage.getArtifactRaw(reproArtId)
  else:
    if reproLogRel.len > 0 and mandate.runDir.len > 0 and fileExists(mandate.runDir / reproLogRel):
      diagRaw = readFile(mandate.runDir / reproLogRel)
    else:
      diagRaw = reproDiag
    diagBytesForRev = diagRaw

  if hasBackingArtifact or diagRaw.len > 0:
    let diagMeta = policy.contextStore.putFragment(
      fragmentId = "diag:reproduce_defect",
      sourceUri = "diagnostic/reproduce_defect",
      revision = computeDiagnosticCaptureRevision(diagBytesForRev),
      scope = "diagnostic",
      content = (if hasBackingArtifact: "" else: diagRaw),
      sourceKind = eskDiagnosticLog,
      producerActionId = reproActId,
      artifactId = (if hasBackingArtifact: reproArtId else: ""),
      subjectRevision = reproFp,
      ledger = policy.evidenceLedger,
      session = policy.session
    )
    pinned.add(PinnedFragmentRequest(
      fragmentId: diagMeta.fragmentId,
      revision: diagMeta.revision,
      startLine: 1,
      maxLines: 0,
      reason: "reproduced_defect_diagnostic"
    ))

  if mandate.worktreePath.len > 0:
    for mf in mandate.modifiableFiles:
      if hasUnsafeRepoRelSegments(mf):
        continue
      let normRel = normalizeRepoRelPath(mf)
      let fullPath = mandate.worktreePath / normRel
      if fileExists(fullPath) and not symlinkExists(fullPath):
        let fileBytes = readFile(fullPath)
        let blobRev = sha256Hex(fileBytes)[0 ..< 16]
        let fileMeta = policy.contextStore.putFragment(
          fragmentId = "file:" & normRel,
          sourceUri = normRel,
          revision = blobRev,
          scope = "modifiable",
          content = fileBytes,
          sourceKind = eskFile,
          ledger = policy.evidenceLedger,
          session = policy.session
        )
        pinned.add(PinnedFragmentRequest(
          fragmentId: fileMeta.fragmentId,
          revision: fileMeta.revision,
          startLine: 1,
          maxLines: 0,
          reason: "authorized_modifiable_file"
        ))

  let effGoal = if mandate.goal.strip().len > 0: mandate.goal else: view.goal
  let budgetStr =
    "steps=" & $view.budget.stepsUsed & "/" & $view.budget.maxSteps &
    ", toolCalls=" & $view.budget.toolCallsUsed & "/" & $view.budget.maxToolCalls &
    ", inferences=" & $view.budget.inferenceAttempts & "/" & $view.budget.maxInferences &
    ", tokens=" & $view.budget.tokensUsed.totalTokens & "/" & $view.budget.maxTotalTokens

  let modList =
    if mandate.modifiableFiles.len > 0: mandate.modifiableFiles.join(", ")
    else: "(none)"

  let continuity = TaskContinuitySlice(
    taskId: view.taskId,
    goal: effGoal,
    mandateSummary:
      "mandateId=" & mandate.mandateId &
      ", baseCommit=" & mandate.baseCommit &
      ", modifiableFiles=[" & modList & "]",
    constraints: @[
      "Touch ONLY authorized regular tracked text files in modifiableFiles: " & modList,
      "Test files and build scripts outside modifiableFiles are strictly write-protected.",
      "Produce a canonical LF `diff --git a/<path> b/<path>` unified diff applicable cleanly at source fingerprint " &
        view.getObservationStr("current_source_fingerprint", reproFp) & "."
    ],
    budgetSummary: budgetStr,
    verifiedSteps: view.verifiedSteps,
    openQuestions: @[],
    indeterminateActions: @[],
    blockingErrors: (if reproDiag.len > 0: @[reproDiag] else: @[])
  )

  return DecisionContextRequest(
    decisionId: "cz_propose_" & $view.budget.inferenceAttempts,
    purpose: "propose_patch",
    mode: dcmPropose,
    stepName: "propose_patch",
    systemRoleInstruction:
      "You are Code Zero, a local console programming agent operating under strict mandate. " &
      "Diagnose the reproduced defect from the supplied versioned evidence and propose a minimal verified fix.",
    decisionDirective:
      "Call tool `recordPatchProposal` with `declaredFiles`, `rationale`, and a canonical LF " &
      "`diff --git a/<path> b/<path>` unified diff in `patchContent`.",
    continuity: continuity,
    allowedScopes: @["modifiable", "readable", "diagnostic"],
    forbiddenDataSubjects: @[],
    relevantToolNames: @["recordPatchProposal"],
    pinnedFragments: pinned,
    searchQuery: ContextSearchQuery(
      exactPaths: mandate.modifiableFiles,
      errorSignals: errorSignals,
      lexicalTerms: effGoal,
      includeHistoricalRevisions: false,
      limit: 8
    ),
    maxContextTokens: policy.maxContextTokens,
    reservedOutputTokens: 0,
    store: policy.contextStore,
    ledger: policy.evidenceLedger
  )

proc newCodeZeroPolicy*(
  useLlmForProposal: bool,
  mandate: CodeZeroMandate = CodeZeroMandate(),
  id: string = "",
  promptMode: CodeZeroPromptMode = czpmUnifiedContextV1,
  contextStore: ContextFragmentStore = nil,
  evidenceLedger: EvidenceLedger = nil,
  session: Session = nil,
  maxContextTokens: int = 0
): CodeZeroPolicy =
  let effId =
    if id.len > 0: id
    elif useLlmForProposal: "codezero_llm_policy"
    else: "codezero_offline_policy"
  CodeZeroPolicy(
    id: effId,
    source: (if useLlmForProposal: dsLLM else: dsDeterministic),
    useLlmForProposal: useLlmForProposal,
    auditedInCurrentProcess: false,
    mandate: mandate,
    promptMode: promptMode,
    contextStore: contextStore,
    evidenceLedger: evidenceLedger,
    session: session,
    maxContextTokens: maxContextTokens
  )

method decide*(policy: CodeZeroPolicy, procedure: Procedure, view: TaskStateView): PolicyDecision =
  ## Unified policy for Code Zero v0:
  ## 1. Verifies any pending unverified step execution first (`pdkVerifyResult`).
  ## 2. Executes `prepare_worktree` and `reproduce_defect` deterministically.
  ## 3. On `propose_patch`: requests model inference if `useLlmForProposal == true`, or
  ##    suspends cleanly (`provider_unavailable_before_patch`) when offline / after 503 fallback!
  ## 4. Executes `apply_patch`.
  ## 5. Ensures `audit_worktree` runs at least once in every OS process after `apply_patch`
  ##    (crucial on offline checkpoint resumption!).
  ## 6. Invalidates stale validation proofs whenever `current_source_fingerprint` diverges
  ##    from `validated_targeted_fingerprint` or `validated_suite_fingerprint`, forcing
  ##    real re-execution of `validate_targeted` + `validate_suite` before `deliver_report`!

  # 1. Always verify any newly completed step attempt before deciding the next step
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and view.latestUnverifiedAttempt(step.name).isSome:
      return decideVerifyResult(step.name, policyId = policy.id, source = dsDeterministic)

  # 2. Pre-patch deterministic setup & reproduction
  for stepName in ["prepare_worktree", "reproduce_defect"]:
    if not view.isStepVerified(stepName):
      let step = procedure.findStep(stepName).get()
      return decideExecuteTool(
        step.proposeAction(view),
        policyId = policy.id,
        source = dsDeterministic
      )

  # 3. Patch proposal (`propose_patch`)
  if not view.isStepVerified("propose_patch"):
    if policy.useLlmForProposal:
      if policy.promptMode == czpmLegacyRawPromptV0:
        let promptStr =
          if policy.mandate.worktreePath.len > 0:
            buildProposalPrompt(policy.mandate, view)
          else:
            "Goal: " & view.goal & "\nDiagnostic: " & view.getObservationStr("reproduction_diagnostic", "") &
            "\nCall `recordPatchProposal` with a unified diff fixing the reproduced defect within mandate."
        return decideRequestInference(
          stepName = "propose_patch",
          prompt = promptStr,
          policyId = policy.id
        )
      else:
        let ctxReq = buildCodeZeroProposalContext(policy, view)
        return decideRequestDecisionContext(
          stepName = "propose_patch",
          contextReq = ctxReq,
          policyId = policy.id
        )
    else:
      return decideSuspend(
        code = "provider_unavailable_before_patch",
        reason = "Model unavailable before patch proposal; reproduction diagnostic and artifacts preserved.",
        stepName = "propose_patch",
        inputRef = view.getObservationStr("reproduction_log_rel", ""),
        data = view.observations,
        policyId = policy.id,
        source = dsDeterministic
      )

  # 4. Patch application (`apply_patch`)
  if not view.isStepVerified("apply_patch"):
    let step = procedure.findStep("apply_patch").get()
    return decideExecuteTool(
      step.proposeAction(view),
      policyId = policy.id,
      source = dsDeterministic
    )

  # 5. Mandatory worktree audit per OS process (both fresh post-apply AND resumed process!)
  if not policy.auditedInCurrentProcess or not view.isStepVerified("audit_worktree"):
    policy.auditedInCurrentProcess = true
    let step = procedure.findStep("audit_worktree").get()
    var dec = decideExecuteTool(
      step.proposeAction(view),
      policyId = policy.id,
      source = dsDeterministic
    )
    if view.isStepVerified("audit_worktree"):
      dec.invalidatedSteps = @["audit_worktree"]
    return dec

  # 6. Stale-proof check: compare `current_source_fingerprint` against validated fingerprints!
  let curFp = view.getObservationStr("current_source_fingerprint", "")
  let targFp = view.getObservationStr("validated_targeted_fingerprint", "")
  let suiteFp = view.getObservationStr("validated_suite_fingerprint", "")
  let hasStaleTargeted = view.isStepVerified("validate_targeted") and targFp != curFp
  let hasStaleSuite = view.isStepVerified("validate_suite") and suiteFp != curFp

  if hasStaleTargeted or hasStaleSuite:
    let step = procedure.findStep("validate_targeted").get()
    let prevInvalidations = view.getObservationInt("stale_proofs_invalidated", 0)
    var toInvalidate = @["validate_targeted"]
    if view.isStepVerified("validate_suite"):
      toInvalidate.add("validate_suite")
    if view.isStepVerified("deliver_report"):
      toInvalidate.add("deliver_report")
    var dec = decideExecuteTool(
      step.proposeAction(view),
      policyId = policy.id,
      source = dsDeterministic
    )
    dec.invalidatedSteps = toInvalidate
    dec.observations = %*{
      "stale_proofs_invalidated": prevInvalidations + 1,
      "validated_targeted_fingerprint": "",
      "validated_suite_fingerprint": "",
      "suite_validation_records": newJArray()
    }
    return dec

  # 7. Run remaining validations & delivery
  for stepName in ["validate_targeted", "validate_suite", "deliver_report"]:
    if not view.isStepVerified(stepName):
      let step = procedure.findStep(stepName).get()
      return decideExecuteTool(
        step.proposeAction(view),
        policyId = policy.id,
        source = dsDeterministic
      )

  # 8. All steps verified on current source fingerprint -> propose completion!
  return decideProposeComplete(
    summary = "Code Zero v0 completed with concordant diff and validation proofs on fingerprint " & curFp,
    primaryArtifactRef = view.getObservationStr("report_ref", "delivery/delivery_report.json"),
    policyId = policy.id,
    source = dsDeterministic
  )

proc newCodeZeroAgent*(
  cfg: CodeZeroTaskConfig,
  provider: LLMProvider = nil,
  security: bool = true,
  mandateCheck: MandateCheckCallback = nil,
  useDefaultMandateCheck: bool = true,
  clock: CodeZeroClockProc = nil,
  crashInjection: CodeZeroCrashInjectionPoint = czcipNone
): Agent =
  ## Constructs a mandated Code Zero v0 `Agent` backed by durable `FileStorageBackend`.
  ## Refuses to start (fail-closed) if `security == false` or `mandateCheck == nil`.
  validateMandateDefinition(cfg.mandate)

  let effectiveMandateCheck =
    if mandateCheck != nil: mandateCheck
    elif useDefaultMandateCheck: newCodeZeroMandateChecker(cfg, clock)
    else: nil

  if not security or effectiveMandateCheck == nil:
    raise newException(
      CodeZeroMandateConfigError,
      "Code Zero v0 refuses to start without active security (security=true) and a non-nil mandateCheck."
    )

  let sessionId = if cfg.sessionId.strip().len > 0: cfg.sessionId.strip() else: "codezero_session"
  createDir(cfg.mandate.runDir / "storage")
  if cfg.diagnosticJsonlPath.strip().len > 0:
    createDir(parentDir(cfg.diagnosticJsonlPath))

  let storage = newFileStorageBackend(
    baseDir = cfg.mandate.runDir / "storage",
    sessionId = sessionId
  )
  let sess = recoverSession(
    storage = storage,
    sessionId = sessionId,
    defaultSystemPrompt = "Code Zero v0 mandated local programming agent."
  )

  var agCfg = defaultConfig()
  agCfg.workspaceRoot = cfg.mandate.runDir
  agCfg.enableTracing = cfg.enableConsoleTrace
  agCfg.diagnosticJsonlPath = cfg.diagnosticJsonlPath

  result = newAgent(
    name = "CodeZeroV0",
    provider = provider,
    config = agCfg,
    storage = storage,
    session = sess,
    offline = (provider == nil),
    security = true
  )
  result.mandateRequired = true
  result.mandateCheck = effectiveMandateCheck
  result.allowedRuntimeConfigs = {}
  if clock != nil:
    boundAgentClocks[cast[uint](result)] = clock

  registerCodeZeroTools(result, cfg, clock = clock, crashInjection = crashInjection)

proc closeCodeZeroAgent*(agent: Agent) =
  if agent != nil:
    boundAgentClocks.del(cast[uint](agent))
    if agent.storage != nil and not agent.storage.closed:
      agent.storage.close()

proc defaultCheckpointPath*(cfg: CodeZeroTaskConfig): string =
  cfg.mandate.runDir / "checkpoints" / "codezero_checkpoint.json"

proc loadDeliveryReportIfPresent*(cfg: CodeZeroTaskConfig, res: TaskRunResult): Option[CodeZeroDeliveryReport] =
  let repPath = cfg.mandate.runDir / "delivery" / "delivery_report.json"
  if res.state != nil and res.state.observations != nil and res.state.observations.hasKey("delivery_report"):
    let node = res.state.observations["delivery_report"]
    if node.kind == JObject and fileExists(repPath):
      var vals: seq[ValidationEvidenceRecord] = @[]
      if node.hasKey("validations") and node["validations"].kind == JArray:
        for v in node["validations"]:
          vals.add(validationEvidenceFromJson(v))
      var propOpt = none(PatchProposalRecord)
      if node.hasKey("proposal") and node["proposal"].kind == JObject:
        propOpt = some(patchProposalFromJson(node["proposal"]))
      return some(CodeZeroDeliveryReport(
        sessionId: node{"sessionId"}.getStr(""),
        taskId: node{"taskId"}.getStr(""),
        mandateId: node{"mandateId"}.getStr(""),
        mandateDigest: node{"mandateDigest"}.getStr(""),
        repoPath: node{"repoPath"}.getStr(""),
        worktreePath: node{"worktreePath"}.getStr(""),
        baseCommit: node{"baseCommit"}.getStr(""),
        initialSourceFingerprint: node{"initialSourceFingerprint"}.getStr(""),
        appliedSourceFingerprint: node{"appliedSourceFingerprint"}.getStr(""),
        testedSourceFingerprint: node{"testedSourceFingerprint"}.getStr(""),
        deliveredSourceFingerprint: node{"deliveredSourceFingerprint"}.getStr(""),
        fingerprintsMatch: node{"fingerprintsMatch"}.getBool(false),
        reproductionKind: parseDefectReproductionKind(node{"reproductionKind"}.getStr("unknown")),
        reproductionActionId: node{"reproductionActionId"}.getStr(""),
        reproductionArtifactId: node{"reproductionArtifactId"}.getStr(""),
        proposal: propOpt,
        applyActionId: node{"applyActionId"}.getStr(""),
        postApplyDriftDetected: node{"postApplyDriftDetected"}.getBool(false),
        staleProofsInvalidated: node{"staleProofsInvalidated"}.getInt(0),
        deliveredDiffSha256: node{"deliveredDiffSha256"}.getStr(""),
        deliveredDiffRelPath: node{"deliveredDiffRelPath"}.getStr(""),
        deliveredDiff: node{"deliveredDiff"}.getStr(""),
        validations: vals,
        allValidationsPassed: node{"allValidationsPassed"}.getBool(false),
        businessVerdict: node{"businessVerdict"}.getStr(""),
        reportRelPath: node{"reportRelPath"}.getStr("")
      ))
  return none(CodeZeroDeliveryReport)

proc runCodeZero*(
  agent: Agent,
  cfg: CodeZeroTaskConfig,
  checkpointOutPath: string = "",
  stopAfterStep: string = "",
  clock: CodeZeroClockProc = nil
): Future[CodeZeroRunOutcome] {.async.} =
  ## Executes a Code Zero v0 mission from `cfg`, automatically exporting a resumable
  ## checkpoint whenever the task suspends or finishes.
  reverifyMandateActive(agent, cfg.mandate, clock = clock, subject = "runCodeZero")
  let procDef = buildCodeZeroProcedure(agent, cfg)
  let offlineFallback = newCodeZeroPolicy(
    useLlmForProposal = false,
    mandate = cfg.mandate,
    id = "codezero_offline_fallback",
    session = agent.session
  )
  let policy: TaskPolicy =
    if agent.provider != nil and not agent.offline:
      newHybridFallbackPolicy(
        primary = newCodeZeroPolicy(
          useLlmForProposal = true,
          mandate = cfg.mandate,
          id = "codezero_llm_primary",
          session = agent.session
        ),
        fallback = offlineFallback,
        id = "codezero_hybrid_policy"
      )
    else:
      offlineFallback

  let initState = newTaskState(
    procedure = procDef,
    policyId = policy.id,
    budget = cfg.budget
  )

  let runRes = await agent.runTask(
    procedure = procDef,
    policy = policy,
    state = initState,
    fallbackPolicy = offlineFallback,
    stopAfterStep = stopAfterStep
  )

  let cpPath = if checkpointOutPath.len > 0: checkpointOutPath else: defaultCheckpointPath(cfg)
  if runRes.state != nil:
    createDir(parentDir(cpPath))
    exportTaskCheckpoint(agent, runRes.state, cpPath)

  return CodeZeroRunOutcome(
    taskResult: runRes,
    checkpointPath: cpPath,
    deliveryReport: loadDeliveryReportIfPresent(cfg, runRes)
  )

proc resumeCodeZero*(
  agent: Agent,
  cfg: CodeZeroTaskConfig,
  checkpointPath: string = "",
  stopAfterStep: string = "",
  clock: CodeZeroClockProc = nil
): Future[CodeZeroRunOutcome] {.async.} =
  ## Resumes a Code Zero v0 mission in a (new) OS process — either from an explicit
  ## `checkpointPath` JSON file or directly from durable `FileStorageBackend` crash state —
  ## auditing the worktree, invalidating stale proofs if an authorized file changed, or
  ## suspending/requesting reconciliation on out-of-scope or indeterminate state.
  reverifyMandateActive(agent, cfg.mandate, clock = clock, subject = "resumeCodeZero")
  let procDef = buildCodeZeroProcedure(agent, cfg)
  let reg = newProcedureRegistry([procDef])

  let offlineFallback = newCodeZeroPolicy(
    useLlmForProposal = false,
    mandate = cfg.mandate,
    id = "codezero_offline_resume",
    session = agent.session
  )
  let resumePolicy: TaskPolicy =
    if agent.provider != nil and not agent.offline:
      newHybridFallbackPolicy(
        primary = newCodeZeroPolicy(
          useLlmForProposal = true,
          mandate = cfg.mandate,
          id = "codezero_llm_resume",
          session = agent.session
        ),
        fallback = offlineFallback,
        id = "codezero_hybrid_resume"
      )
    else:
      offlineFallback

  let effCp = if checkpointPath.len > 0: checkpointPath else: defaultCheckpointPath(cfg)
  var runRes: TaskRunResult
  if fileExists(effCp):
    runRes = await agent.resumeFromCheckpoint(
      checkpointPath = effCp,
      procedures = reg,
      resumeBaseDir = cfg.mandate.runDir,
      policy = resumePolicy,
      fallbackPolicy = offlineFallback,
      stopAfterStep = stopAfterStep
    )
  else:
    let recOpt = recoverTaskState(agent, procDef, baseDir = cfg.mandate.runDir)
    if recOpt.isNone:
      raise newException(IOError, "Neither checkpoint file ('" & effCp & "') nor recoverable session task state found in " & cfg.mandate.runDir)
    runRes = await agent.runTask(
      procedure = procDef,
      policy = resumePolicy,
      state = recOpt.get(),
      fallbackPolicy = offlineFallback,
      stopAfterStep = stopAfterStep
    )

  if runRes.state != nil:
    createDir(parentDir(effCp))
    exportTaskCheckpoint(agent, runRes.state, effCp)

  return CodeZeroRunOutcome(
    taskResult: runRes,
    checkpointPath: effCp,
    deliveryReport: loadDeliveryReportIfPresent(cfg, runRes)
  )
