## Host mandates, tracked-worktree snapshots and approved argv commands.
import std/[json, strutils, algorithm]
import ../core/procedure

type
  WorkspaceClockProc* = proc(): int64 {.closure.}

  WorkspaceMandateError* = object of CatchableError
  WorkspaceMandateExpiredError* = object of WorkspaceMandateError

  ApprovedCommandRole* = enum
    acrReproduceTargeted = "reproduce_targeted"
    acrRegressionSuite = "regression_suite"

  ApprovedCommandSpec* = object
    commandId*: string
    role*: ApprovedCommandRole
    executable*: string
    args*: seq[string]
    workingDirRel*: string
    timeoutMs*: int
    envAllowlist*: seq[string]
    expectedFailureMarker*: string

  WorkspaceMandate* = object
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

proc mandateDigest*(mandate: WorkspaceMandate): string =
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

proc toJson*(mandate: WorkspaceMandate): JsonNode =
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

proc mandateFromJson*(node: JsonNode): WorkspaceMandate =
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
  WorkspaceMandate(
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


type CodeZeroMandate* = WorkspaceMandate ## Historical spelling of the public workspace contract.
