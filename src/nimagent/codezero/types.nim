## nimagent/codezero/types - Types & Contracts for Code Zero v0
## ============================================================
## Explicit opt-in domain types for Code Zero v0:
## - Operator mandate (`CodeZeroMandate`) and pre-approved argv test commands (`ApprovedCommandSpec`)
## - Worktree state & deterministic source fingerprinting (`WorktreeSnapshot`, `WorktreeAuditStatus`)
## - Patch inspection & proposal provenance (`PatchVerdictKind`, `PatchProposalRecord`)
## - Validation proofs & concordant delivery report (`ValidationEvidenceRecord`, `CodeZeroDeliveryReport`)

import std/[json, options, strutils, algorithm]
import ../core/procedure

type
  CodeZeroClockProc* = proc(): int64 {.closure.}

  CodeZeroMandateConfigError* = object of CatchableError
  CodeZeroMandateExpiredError* = object of CodeZeroMandateConfigError

  ApprovedCommandRole* = enum
    acrReproduceTargeted = "reproduce_targeted"
    acrRegressionSuite = "regression_suite"

  CodeZeroPromptMode* = enum
    czpmUnifiedContextV1 = "context_v1"
    czpmLegacyRawPromptV0 = "legacy_v0"

  ApprovedCommandSpec* = object
    commandId*: string
    role*: ApprovedCommandRole
    executable*: string
    args*: seq[string]
    workingDirRel*: string
    timeoutMs*: int
    envAllowlist*: seq[string]
    expectedFailureMarker*: string

  CodeZeroMandate* = object
    mandateId*: string
    repoPath*: string
    baseCommit*: string
    goal*: string
    worktreePath*: string
    buildRootPath*: string
    runDir*: string
    modifiableFiles*: seq[string]
    readableFiles*: seq[string]
    readablePrefixes*: seq[string]
    approvedCommands*: seq[ApprovedCommandSpec]
    expiresAtMs*: int64

  CodeZeroTaskConfig* = object
    sessionId*: string
    mandate*: CodeZeroMandate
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

  PatchVerdictKind* = enum
    pvkValid = "valid"
    pvkForbiddenTarget = "forbidden_target"
    pvkUnsupportedProfile = "unsupported_profile"
    pvkAmbiguousFormat = "ambiguous_format"
    pvkUnapplicable = "unapplicable"

  PatchInspectionResult* = object
    verdict*: PatchVerdictKind
    code*: string
    reason*: string
    touchedPaths*: seq[string]
    patchSha256*: string
    patchByteLen*: int

  WorktreeAuditStatus* = enum
    wasCleanAtBase = "clean_at_base"
    wasAuthorizedModified = "authorized_modified"
    wasUnauthorizedModified = "unauthorized_modified"
    wasUntrackedPresent = "untracked_present"
    wasSymlinkDetected = "symlink_detected"
    wasHeadMismatch = "head_mismatch"
    wasRepoMismatch = "repo_mismatch"

  TrackedFileDigest* = object
    relPath*: string
    gitMode*: string
    blobSha256*: string
    byteLen*: int

  WorktreeSnapshot* = object
    status*: WorktreeAuditStatus
    reason*: string
    repoCanonicalPath*: string
    headCommit*: string
    baseCommit*: string
    sourceFingerprint*: string
    modifiedFiles*: seq[string]
    unauthorizedFiles*: seq[string]
    untrackedFiles*: seq[string]
    symlinkPaths*: seq[string]
    trackedFiles*: seq[TrackedFileDigest]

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

  CommandExecutionOutcome* = object
    commandId*: string
    commandDigest*: string
    executable*: string
    args*: seq[string]
    workingDir*: string
    exitCode*: int
    timedOut*: bool
    launchFailed*: bool
    launchError*: string
    durationMs*: int64
    combinedOutput*: string
    stdout*: string
    stderr*: string
    stdoutBytes*: int64
    stderrBytes*: int64
    outputLimitExceeded*: bool
    preSourceFingerprint*: string
    postSourceFingerprint*: string
    worktreeExclusiveVerified*: bool
    isolatedHome*: string
    sandboxLimitsApplied*: bool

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

proc normalizeRepoRelPath*(raw: string): string =
  ## Normalizes a POSIX repo-relative path without collapsing `..` silently.
  result = raw.strip().replace('\\', '/')
  while result.startsWith("./"):
    result = result[2 .. ^1]
  while result.len > 1 and result.endsWith("/"):
    result = result[0 .. ^2]

proc hasUnsafeRepoRelSegments*(raw: string): bool =
  let trimmed = raw.strip()
  if trimmed.len == 0:
    return true
  if '\0' in trimmed or '\n' in trimmed or '\r' in trimmed:
    return true
  if trimmed.startsWith("/") or trimmed.startsWith("\\"):
    return true
  if trimmed.len >= 2 and trimmed[1] == ':':
    return true
  let norm = trimmed.replace('\\', '/')
  for seg in norm.split('/'):
    if seg == ".." or seg == ".git":
      return true
  return false

proc parseApprovedCommandRole*(raw: string): ApprovedCommandRole =
  case raw.strip().toLowerAscii()
  of "reproduce_targeted", "acrreproducetargeted", "targeted":
    acrReproduceTargeted
  of "regression_suite", "acrregressionsuite", "suite":
    acrRegressionSuite
  else:
    raise newException(ValueError, "Unknown ApprovedCommandRole: " & raw)

proc parseDefectReproductionKind*(raw: string): DefectReproductionKind =
  for k in DefectReproductionKind:
    if $k == raw:
      return k
  return drkUnknown

proc toJson*(cmd: ApprovedCommandSpec): JsonNode =
  %*{
    "commandId": cmd.commandId,
    "role": $cmd.role,
    "executable": cmd.executable,
    "args": cmd.args,
    "workingDirRel": cmd.workingDirRel,
    "timeoutMs": cmd.timeoutMs,
    "envAllowlist": cmd.envAllowlist,
    "expectedFailureMarker": cmd.expectedFailureMarker
  }

proc approvedCommandFromJson*(node: JsonNode): ApprovedCommandSpec =
  var argsSeq: seq[string] = @[]
  if node.hasKey("args") and node["args"].kind == JArray:
    for item in node["args"]:
      argsSeq.add(item.getStr(""))
  var envSeq: seq[string] = @[]
  if node.hasKey("envAllowlist") and node["envAllowlist"].kind == JArray:
    for item in node["envAllowlist"]:
      envSeq.add(item.getStr(""))
  ApprovedCommandSpec(
    commandId: node{"commandId"}.getStr(""),
    role: parseApprovedCommandRole(node{"role"}.getStr("reproduce_targeted")),
    executable: node{"executable"}.getStr(""),
    args: argsSeq,
    workingDirRel: node{"workingDirRel"}.getStr(""),
    timeoutMs: node{"timeoutMs"}.getInt(30_000),
    envAllowlist: envSeq,
    expectedFailureMarker: node{"expectedFailureMarker"}.getStr("")
  )

proc commandSpecDigest*(cmd: ApprovedCommandSpec): string =
  var envSorted = cmd.envAllowlist
  envSorted.sort()
  let canonical = %*{
    "commandId": cmd.commandId,
    "role": $cmd.role,
    "executable": cmd.executable,
    "args": cmd.args,
    "workingDirRel": normalizeRepoRelPath(cmd.workingDirRel),
    "timeoutMs": cmd.timeoutMs,
    "envAllowlist": envSorted,
    "expectedFailureMarker": cmd.expectedFailureMarker
  }
  sha256Hex($canonical)

proc parseCodeZeroPromptMode*(raw: string): CodeZeroPromptMode =
  case raw.strip().toLowerAscii()
  of "legacy_v0", "v0", "czpmlegacyrawpromptv0":
    czpmLegacyRawPromptV0
  else:
    czpmUnifiedContextV1

proc mandateDigest*(mandate: CodeZeroMandate): string =
  var modSorted: seq[string] = @[]
  for f in mandate.modifiableFiles:
    modSorted.add(normalizeRepoRelPath(f))
  modSorted.sort()
  var cmdDigests = newJArray()
  for c in mandate.approvedCommands:
    cmdDigests.add(%*{
      "commandId": c.commandId,
      "digest": commandSpecDigest(c)
    })
  let canonical = %*{
    "mandateId": mandate.mandateId,
    "repoPath": mandate.repoPath,
    "baseCommit": mandate.baseCommit,
    "goal": mandate.goal,
    "worktreePath": mandate.worktreePath,
    "modifiableFiles": modSorted,
    "approvedCommands": cmdDigests,
    "expiresAtMs": mandate.expiresAtMs
  }
  if mandate.readableFiles.len > 0:
    var readSorted: seq[string] = @[]
    for rf in mandate.readableFiles:
      readSorted.add(normalizeRepoRelPath(rf))
    readSorted.sort()
    canonical["readableFiles"] = %readSorted
  if mandate.readablePrefixes.len > 0:
    var prefSorted: seq[string] = @[]
    for rp in mandate.readablePrefixes:
      prefSorted.add(normalizeRepoRelPath(rp))
    prefSorted.sort()
    canonical["readablePrefixes"] = %prefSorted
  sha256Hex($canonical)

proc toJson*(mandate: CodeZeroMandate): JsonNode =
  var cmds = newJArray()
  for c in mandate.approvedCommands:
    cmds.add(c.toJson())
  %*{
    "mandateId": mandate.mandateId,
    "repoPath": mandate.repoPath,
    "baseCommit": mandate.baseCommit,
    "goal": mandate.goal,
    "worktreePath": mandate.worktreePath,
    "buildRootPath": mandate.buildRootPath,
    "runDir": mandate.runDir,
    "modifiableFiles": mandate.modifiableFiles,
    "readableFiles": mandate.readableFiles,
    "readablePrefixes": mandate.readablePrefixes,
    "approvedCommands": cmds,
    "expiresAtMs": mandate.expiresAtMs
  }

proc mandateFromJson*(node: JsonNode): CodeZeroMandate =
  var modSeq: seq[string] = @[]
  if node.hasKey("modifiableFiles") and node["modifiableFiles"].kind == JArray:
    for item in node["modifiableFiles"]:
      modSeq.add(normalizeRepoRelPath(item.getStr("")))
  var readSeq: seq[string] = @[]
  if node.hasKey("readableFiles") and node["readableFiles"].kind == JArray:
    for item in node["readableFiles"]:
      readSeq.add(normalizeRepoRelPath(item.getStr("")))
  var prefSeq: seq[string] = @[]
  if node.hasKey("readablePrefixes") and node["readablePrefixes"].kind == JArray:
    for item in node["readablePrefixes"]:
      prefSeq.add(normalizeRepoRelPath(item.getStr("")))
  var cmds: seq[ApprovedCommandSpec] = @[]
  if node.hasKey("approvedCommands") and node["approvedCommands"].kind == JArray:
    for item in node["approvedCommands"]:
      cmds.add(approvedCommandFromJson(item))
  CodeZeroMandate(
    mandateId: node{"mandateId"}.getStr(""),
    repoPath: node{"repoPath"}.getStr(""),
    baseCommit: node{"baseCommit"}.getStr(""),
    goal: node{"goal"}.getStr(""),
    worktreePath: node{"worktreePath"}.getStr(""),
    buildRootPath: node{"buildRootPath"}.getStr(""),
    runDir: node{"runDir"}.getStr(""),
    modifiableFiles: modSeq,
    readableFiles: readSeq,
    readablePrefixes: prefSeq,
    approvedCommands: cmds,
    expiresAtMs: (if node.hasKey("expiresAtMs"): node["expiresAtMs"].getBiggestInt() else: 0'i64)
  )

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

proc toJson*(snap: WorktreeSnapshot): JsonNode =
  var trackedArr = newJArray()
  for tf in snap.trackedFiles:
    trackedArr.add(%*{
      "relPath": tf.relPath,
      "gitMode": tf.gitMode,
      "blobSha256": tf.blobSha256,
      "byteLen": tf.byteLen
    })
  %*{
    "status": $snap.status,
    "reason": snap.reason,
    "repoCanonicalPath": snap.repoCanonicalPath,
    "headCommit": snap.headCommit,
    "baseCommit": snap.baseCommit,
    "sourceFingerprint": snap.sourceFingerprint,
    "modifiedFiles": snap.modifiedFiles,
    "unauthorizedFiles": snap.unauthorizedFiles,
    "untrackedFiles": snap.untrackedFiles,
    "symlinkPaths": snap.symlinkPaths,
    "trackedFiles": trackedArr
  }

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
