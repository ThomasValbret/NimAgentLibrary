## Code Zero task and delivery contracts. Workspace types retain their historical names.
import std/[json, options, strutils]
import nimagent/core/procedure
import nimagent/workspace/types as workspace_types
export workspace_types

type
  CodeZeroClockProc* = WorkspaceClockProc
  CodeZeroMandateConfigError* = WorkspaceMandateError
  CodeZeroMandateExpiredError* = WorkspaceMandateExpiredError
  CodeZeroPromptMode* = enum
    czpmUnifiedContextV1 = "context_v1"
    czpmLegacyRawPromptV0 = "legacy_v0"

  CodeZeroTaskConfig* = object
    sessionId*: string
    mandate*: WorkspaceMandate
    budget*: TaskBudget
    diagnosticJsonlPath*: string
    enableConsoleTrace*: bool
    promptMode*: CodeZeroPromptMode
    enableInvestigationLoop*: bool
    enableRevisionLoop*: bool
    maxInvestigationTurns*: int
    maxPatchAttempts*: int
    maxContextTokens*: int
    experienceDir*: string ## "" (default) = no cross-session experience; else repo-level card store directory

  DefectReproductionKind* = enum
    drkUnknown = "unknown"
    drkReproduced = "reproduced"
    drkUnexpectedFailure = "unexpected_failure"
    drkAlreadyGreen = "already_green"
    drkLaunchFailed = "launch_failed"

  PatchProposalRecord* = object
    proposalId*: string
    patchSha256*: string
    patchByteLen*: int
    baseSourceFingerprint*: string
    expectedPostSourceFingerprint*: string
    touchedFiles*: seq[string]
    declaredFiles*: seq[string]
    rationale*: string
    artifactId*: string
    patchRelPath*: string
    actionId*: string

  ValidationEvidenceRecord* = object
    commandId*: string
    role*: ApprovedCommandRole
    commandDigest*: string
    testedSourceFingerprint*: string
    passed*: bool
    exitCode*: int
    timedOut*: bool
    launchFailed*: bool
    durationMs*: int64
    actionId*: string
    artifactId*: string
    logRelPath*: string
    outputExcerpt*: string

  CodeZeroDeliveryReport* = object
    sessionId*: string
    taskId*: string
    mandateId*: string
    mandateDigest*: string
    repoPath*: string
    worktreePath*: string
    baseCommit*: string
    initialSourceFingerprint*: string
    appliedSourceFingerprint*: string
    testedSourceFingerprint*: string
    deliveredSourceFingerprint*: string
    fingerprintsMatch*: bool
    reproductionKind*: DefectReproductionKind
    reproductionActionId*: string
    reproductionArtifactId*: string
    proposal*: Option[PatchProposalRecord]
    applyActionId*: string
    postApplyDriftDetected*: bool
    staleProofsInvalidated*: int
    patchAttemptsUsed*: int
    investigationReads*: seq[string]
    hypothesesCount*: int
    deliveredDiffSha256*: string
    deliveredDiffRelPath*: string
    deliveredDiff*: string
    validations*: seq[ValidationEvidenceRecord]
    allValidationsPassed*: bool
    businessVerdict*: string
    reportRelPath*: string

proc parseDefectReproductionKind*(raw: string): DefectReproductionKind =
  for k in DefectReproductionKind:
    if $k == raw:
      return k
  return drkUnknown

proc parseCodeZeroPromptMode*(raw: string): CodeZeroPromptMode =
  case raw.strip().toLowerAscii()
  of "legacy_v0", "v0", "czpmlegacyrawpromptv0":
    czpmLegacyRawPromptV0
  else:
    czpmUnifiedContextV1

proc toJson*(cfg: CodeZeroTaskConfig): JsonNode =
  %*{
    "sessionId": cfg.sessionId,
    "mandate": cfg.mandate.toJson(),
    "budget": {
      "maxSteps": cfg.budget.maxSteps,
      "maxToolCalls": cfg.budget.maxToolCalls,
      "maxInferences": cfg.budget.maxInferences,
      "maxTotalTokens": cfg.budget.maxTotalTokens
    },
    "diagnosticJsonlPath": cfg.diagnosticJsonlPath,
    "enableConsoleTrace": cfg.enableConsoleTrace,
    "promptMode": $cfg.promptMode,
    "enableInvestigationLoop": cfg.enableInvestigationLoop,
    "enableRevisionLoop": cfg.enableRevisionLoop,
    "maxInvestigationTurns": cfg.maxInvestigationTurns,
    "maxPatchAttempts": cfg.maxPatchAttempts,
    "maxContextTokens": cfg.maxContextTokens,
    "experienceDir": cfg.experienceDir
  }

proc taskConfigFromJson*(node: JsonNode): CodeZeroTaskConfig =
  let b = if node.hasKey("budget"): node["budget"] else: newJObject()
  CodeZeroTaskConfig(
    sessionId: node{"sessionId"}.getStr(""),
    mandate: mandateFromJson(node["mandate"]),
    budget: initTaskBudget(
      maxSteps = b{"maxSteps"}.getInt(40),
      maxToolCalls = b{"maxToolCalls"}.getInt(24),
      maxInferences = b{"maxInferences"}.getInt(6),
      maxTotalTokens = b{"maxTotalTokens"}.getInt(64_000)
    ),
    diagnosticJsonlPath: node{"diagnosticJsonlPath"}.getStr(""),
    enableConsoleTrace: node{"enableConsoleTrace"}.getBool(false),
    promptMode: parseCodeZeroPromptMode(node{"promptMode"}.getStr("context_v1")),
    enableInvestigationLoop: node{"enableInvestigationLoop"}.getBool(false),
    enableRevisionLoop: node{"enableRevisionLoop"}.getBool(false),
    maxInvestigationTurns: node{"maxInvestigationTurns"}.getInt(0),
    maxPatchAttempts: node{"maxPatchAttempts"}.getInt(0),
    maxContextTokens: node{"maxContextTokens"}.getInt(0),
    experienceDir: node{"experienceDir"}.getStr("")
  )

proc toJson*(prop: PatchProposalRecord): JsonNode =
  %*{
    "proposalId": prop.proposalId,
    "patchSha256": prop.patchSha256,
    "patchByteLen": prop.patchByteLen,
    "baseSourceFingerprint": prop.baseSourceFingerprint,
    "expectedPostSourceFingerprint": prop.expectedPostSourceFingerprint,
    "touchedFiles": prop.touchedFiles,
    "declaredFiles": prop.declaredFiles,
    "rationale": prop.rationale,
    "artifactId": prop.artifactId,
    "patchRelPath": prop.patchRelPath,
    "actionId": prop.actionId
  }

proc patchProposalFromJson*(node: JsonNode): PatchProposalRecord =
  var touched: seq[string] = @[]
  if node.hasKey("touchedFiles") and node["touchedFiles"].kind == JArray:
    for x in node["touchedFiles"]:
      touched.add(x.getStr(""))
  var declared: seq[string] = @[]
  if node.hasKey("declaredFiles") and node["declaredFiles"].kind == JArray:
    for x in node["declaredFiles"]:
      declared.add(x.getStr(""))
  PatchProposalRecord(
    proposalId: node{"proposalId"}.getStr(""),
    patchSha256: node{"patchSha256"}.getStr(""),
    patchByteLen: node{"patchByteLen"}.getInt(0),
    baseSourceFingerprint: node{"baseSourceFingerprint"}.getStr(""),
    expectedPostSourceFingerprint: node{"expectedPostSourceFingerprint"}.getStr(""),
    touchedFiles: touched,
    declaredFiles: declared,
    rationale: node{"rationale"}.getStr(""),
    artifactId: node{"artifactId"}.getStr(""),
    patchRelPath: node{"patchRelPath"}.getStr(""),
    actionId: node{"actionId"}.getStr("")
  )

proc toJson*(ev: ValidationEvidenceRecord): JsonNode =
  %*{
    "commandId": ev.commandId,
    "role": $ev.role,
    "commandDigest": ev.commandDigest,
    "testedSourceFingerprint": ev.testedSourceFingerprint,
    "passed": ev.passed,
    "exitCode": ev.exitCode,
    "timedOut": ev.timedOut,
    "launchFailed": ev.launchFailed,
    "durationMs": ev.durationMs,
    "actionId": ev.actionId,
    "artifactId": ev.artifactId,
    "logRelPath": ev.logRelPath,
    "outputExcerpt": ev.outputExcerpt
  }

proc validationEvidenceFromJson*(node: JsonNode): ValidationEvidenceRecord =
  ValidationEvidenceRecord(
    commandId: node{"commandId"}.getStr(""),
    role: parseApprovedCommandRole(node{"role"}.getStr("reproduce_targeted")),
    commandDigest: node{"commandDigest"}.getStr(""),
    testedSourceFingerprint: node{"testedSourceFingerprint"}.getStr(""),
    passed: node{"passed"}.getBool(false),
    exitCode: node{"exitCode"}.getInt(-1),
    timedOut: node{"timedOut"}.getBool(false),
    launchFailed: node{"launchFailed"}.getBool(false),
    durationMs: (if node.hasKey("durationMs"): node["durationMs"].getBiggestInt() else: 0'i64),
    actionId: node{"actionId"}.getStr(""),
    artifactId: node{"artifactId"}.getStr(""),
    logRelPath: node{"logRelPath"}.getStr(""),
    outputExcerpt: node{"outputExcerpt"}.getStr("")
  )

proc toJson*(rep: CodeZeroDeliveryReport): JsonNode =
  var vals = newJArray()
  for v in rep.validations:
    vals.add(v.toJson())
  result = %*{
    "sessionId": rep.sessionId,
    "taskId": rep.taskId,
    "mandateId": rep.mandateId,
    "mandateDigest": rep.mandateDigest,
    "repoPath": rep.repoPath,
    "worktreePath": rep.worktreePath,
    "baseCommit": rep.baseCommit,
    "initialSourceFingerprint": rep.initialSourceFingerprint,
    "appliedSourceFingerprint": rep.appliedSourceFingerprint,
    "testedSourceFingerprint": rep.testedSourceFingerprint,
    "deliveredSourceFingerprint": rep.deliveredSourceFingerprint,
    "fingerprintsMatch": rep.fingerprintsMatch,
    "reproductionKind": $rep.reproductionKind,
    "reproductionActionId": rep.reproductionActionId,
    "reproductionArtifactId": rep.reproductionArtifactId,
    "applyActionId": rep.applyActionId,
    "postApplyDriftDetected": rep.postApplyDriftDetected,
    "staleProofsInvalidated": rep.staleProofsInvalidated,
    "patchAttemptsUsed": rep.patchAttemptsUsed,
    "investigationReads": rep.investigationReads,
    "hypothesesCount": rep.hypothesesCount,
    "deliveredDiffSha256": rep.deliveredDiffSha256,
    "deliveredDiffRelPath": rep.deliveredDiffRelPath,
    "deliveredDiff": rep.deliveredDiff,
    "validations": vals,
    "allValidationsPassed": rep.allValidationsPassed,
    "businessVerdict": rep.businessVerdict,
    "reportRelPath": rep.reportRelPath
  }
  if rep.proposal.isSome:
    result["proposal"] = rep.proposal.get().toJson()
  else:
    result["proposal"] = newJNull()
