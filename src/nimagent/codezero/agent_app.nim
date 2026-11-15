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

import std/[os, json, strutils, options, tables, sets, algorithm]
when defined(posix):
  import std/posix
import ../utils/async_compat
import ../providers/base
import ../storage/backend
import ../memory/session
import ../context/[evidence, store_contract, task_assembler, experience]
import ../tools/[registry, permissions]
import ../runtime/journal
import ../core/[config, security, runtime, procedure, task_runtime]
import ../agent
import ./types
import ./fingerprint
import ./patch_guard
import ./runner
import ./costs_recipe

const
  CodeZeroProcedureId* = "code_zero_v0"
  CodeZeroProcedureVersion* = 1

type
  CodeZeroCrashInjectionPoint* = enum
    czcipNone = "none"
    czcipApplyBeforeWrite = "apply_before_write"
    czcipApplyAfterWrite = "apply_after_write"

  CodeZeroAgentContextState* = ref object
    store*: ContextFragmentStore
    ledger*: EvidenceLedger

  CodeZeroPolicy* = ref object of TaskPolicy
    useLlmForProposal*: bool
    auditedInCurrentProcess*: bool
    mandate*: CodeZeroMandate
    promptMode*: CodeZeroPromptMode
    enableInvestigationLoop*: bool
    enableRevisionLoop*: bool
    maxInvestigationTurns*: int
    maxPatchAttempts*: int
    contextStore*: ContextFragmentStore
    evidenceLedger*: EvidenceLedger
    session*: Session
    maxContextTokens*: int
    experienceDir*: string ## repo-level card store ("" = off)

  CodeZeroRunOutcome* = object
    taskResult*: TaskRunResult
    checkpointPath*: string
    deliveryReport*: Option[CodeZeroDeliveryReport]

var boundAgentClocks {.global.} = initTable[uint, CodeZeroClockProc]()
var boundAgentContextStates {.global.} = initTable[uint, CodeZeroAgentContextState]()

proc resolveAgentClock(agent: Agent, explicitClock: CodeZeroClockProc = nil): CodeZeroClockProc =
  if explicitClock != nil:
    return explicitClock
  if agent != nil:
    let key = cast[uint](agent)
    if boundAgentClocks.hasKey(key):
      return boundAgentClocks[key]
  return nil

proc getOrCreateAgentContextState*(agent: Agent): CodeZeroAgentContextState =
  if agent == nil:
    return CodeZeroAgentContextState(
      store: newAutonomousContextStore(),
      ledger: newEvidenceLedger()
    )
  let key = cast[uint](agent)
  if boundAgentContextStates.hasKey(key):
    return boundAgentContextStates[key]
  let sid = if agent.session != nil: agent.session.sessionId else: ""
  let st = CodeZeroAgentContextState(
    store: newAutonomousContextStore(storage = agent.storage, defaultSessionId = sid),
    ledger: newEvidenceLedger()
  )
  boundAgentContextStates[key] = st
  return st

proc isRepoPathModifiable*(mandate: CodeZeroMandate, relPath: string): bool =
  if hasUnsafeRepoRelSegments(relPath):
    return false
  let norm = normalizeRepoRelPath(relPath)
  for mf in mandate.modifiableFiles:
    if normalizeRepoRelPath(mf) == norm:
      return true
  return false

proc isRepoPathReadable*(
  mandate: CodeZeroMandate,
  relPath: string
): tuple[allowed: bool, code: string, reason: string, scope: string] =
  if relPath.strip().len == 0 or hasUnsafeRepoRelSegments(relPath):
    return (false, "unsafe_repo_path", "Unsafe or empty repository-relative path: '" & relPath & "'.", "")

  let norm = normalizeRepoRelPath(relPath)
  var matchedScope = ""
  if isRepoPathModifiable(mandate, norm):
    matchedScope = "modifiable"
  else:
    for rf in mandate.readableFiles:
      if normalizeRepoRelPath(rf) == norm:
        matchedScope = "readable"
        break
    if matchedScope.len == 0:
      for rp in mandate.readablePrefixes:
        let normPref = normalizeRepoRelPath(rp)
        if normPref == "." or norm == normPref or norm.startsWith(normPref & "/"):
          matchedScope = "readable"
          break

  if matchedScope.len == 0:
    return (
      false,
      "path_outside_read_mandate",
      "File '" & norm & "' is outside authorized read/write mandate.",
      ""
    )

  if mandate.worktreePath.len > 0 and dirExists(mandate.worktreePath):
    if hasSymlinkAlongRelPath(mandate.worktreePath, norm):
      return (false, "symlink_target_forbidden", "Symlink detected along path '" & norm & "'.", "")
    let treeInfo = lookupBaseTreeMode(mandate.worktreePath, mandate.baseCommit, norm)
    if not treeInfo.tracked or treeInfo.mode != "100644":
      return (
        false,
        "untracked_or_nonregular_file",
        "File '" & norm & "' is not a tracked regular text file (100644) at baseCommit.",
        ""
      )
    let fullPath = mandate.worktreePath / norm
    if not fileExists(fullPath):
      return (false, "missing_worktree_file", "Tracked file '" & norm & "' is missing on disk.", "")

  return (true, "ok", "", matchedScope)

proc enumerateAuthorizedTrackedFiles*(
  mandate: CodeZeroMandate
): tuple[modifiable: seq[string], readableOnly: seq[string]] =
  result = (@[], @[])
  if mandate.worktreePath.len == 0 or not dirExists(mandate.worktreePath):
    for mf in mandate.modifiableFiles:
      let nm = normalizeRepoRelPath(mf)
      if nm notin result.modifiable:
        result.modifiable.add(nm)
    for rf in mandate.readableFiles:
      let nr = normalizeRepoRelPath(rf)
      if nr notin result.modifiable and nr notin result.readableOnly:
        result.readableOnly.add(nr)
    return

  let lsRes = runGit(mandate.worktreePath, ["ls-tree", "-r", "-z", mandate.baseCommit])
  if lsRes.launchFailed or lsRes.timedOut or lsRes.exitCode != 0:
    return
  for chunk in lsRes.output.split('\0'):
    if chunk.len == 0:
      continue
    let tabIdx = chunk.find('\t')
    if tabIdx <= 0:
      continue
    let meta = chunk[0 ..< tabIdx].splitWhitespace()
    if meta.len == 0 or meta[0] != "100644":
      continue
    let rel = normalizeRepoRelPath(chunk[tabIdx + 1 .. ^1])
    let chk = isRepoPathReadable(mandate, rel)
    if not chk.allowed:
      continue
    if chk.scope == "modifiable":
      if rel notin result.modifiable:
        result.modifiable.add(rel)
    else:
      if rel notin result.readableOnly:
        result.readableOnly.add(rel)

proc isSearchPrefixAuthorized(mandate: CodeZeroMandate, rawPrefix: string): bool =
  let cleaned = rawPrefix.strip()
  if cleaned.len == 0 or cleaned == ".":
    return true
  if hasUnsafeRepoRelSegments(cleaned):
    return false
  let normPref = normalizeRepoRelPath(cleaned)
  for mf in mandate.modifiableFiles:
    let nm = normalizeRepoRelPath(mf)
    if nm == normPref or nm.startsWith(normPref & "/") or normPref.startsWith(nm & "/"):
      return true
  for rf in mandate.readableFiles:
    let nr = normalizeRepoRelPath(rf)
    if nr == normPref or nr.startsWith(normPref & "/") or normPref.startsWith(nr & "/"):
      return true
  for rp in mandate.readablePrefixes:
    let np = normalizeRepoRelPath(rp)
    if np == "." or np == normPref or np.startsWith(normPref & "/") or normPref.startsWith(np & "/"):
      return true
  return false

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
  for rf in mandate.readableFiles:
    if hasUnsafeRepoRelSegments(rf):
      raise newException(CodeZeroMandateConfigError, "Unsafe readableFiles entry in mandate: " & rf)
  for rp in mandate.readablePrefixes:
    if rp.strip() != "." and hasUnsafeRepoRelSegments(rp):
      raise newException(CodeZeroMandateConfigError, "Unsafe readablePrefixes entry in mandate: " & rp)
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

    of "readWorktreeFile":
      let reqPath = args{"path"}.getStr("")
      let readChk = isRepoPathReadable(mandate, reqPath)
      if not readChk.allowed:
        return denyMandate(
          msData,
          readChk.code,
          reqPath,
          readChk.reason,
          evaluatedAtMs = nowMs
        )
      return allowMandate(evaluatedAtMs = nowMs)

    of "searchWorktree":
      let pref = args{"pathPrefix"}.getStr("")
      if not isSearchPrefixAuthorized(mandate, pref):
        return denyMandate(
          msData,
          "search_prefix_outside_read_mandate",
          pref,
          "Search pathPrefix '" & pref & "' is outside authorized read mandate.",
          evaluatedAtMs = nowMs
        )
      return allowMandate(evaluatedAtMs = nowMs)

    of "prepareWorktree", "inspectWorktree", "recordPatchProposal", "checkApprovedSuite",
       "exportDeliveryReport", "listAuthorizedFiles", "recordHypothesis",
       "requestMissingProof", "read_context_fragment", "resetWorktreeForRevision":
      return allowMandate(evaluatedAtMs = nowMs)

    else:
      return denyMandate(
        msTool,
        "unknown_tool_in_mandate",
        toolName,
        "Tool '" & toolName & "' is outside the Code Zero mandate.",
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

proc stripOuterMarkdownDiffFence(raw: string): string =
  let trimmed = raw.strip(leading = true, trailing = false)
  if not trimmed.startsWith("```"):
    return raw
  let firstNl = trimmed.find('\n')
  if firstNl < 0:
    return raw
  var body = trimmed[firstNl + 1 .. ^1]
  let endFence = body.rfind("```")
  if endFence >= 0:
    body = body[0 ..< endFence]
  body = body.replace("\r\n", "\n")
  if body.len > 0 and not body.endsWith("\n"):
    body.add("\n")
  return body

proc stripLineNumberPrefixesIfAllNumbered(raw: string): tuple[hadPrefix: bool, text: string] =
  let lines = raw.split('\n')
  var nonEmpty = 0
  var strippedLines = newSeqOfCap[string](lines.len)
  for ln in lines:
    if ln.len == 0:
      strippedLines.add("")
      continue
    inc nonEmpty
    var i = 0
    while i < ln.len and ln[i] == ' ':
      inc i
    let digitStart = i
    while i < ln.len and ln[i] in {'0'..'9'}:
      inc i
    if i == digitStart or i >= ln.len or ln[i] != ':':
      return (false, raw)
    inc i # skip ':'
    if i < ln.len and ln[i] == ' ':
      inc i
    strippedLines.add(ln[i .. ^1])
  if nonEmpty == 0:
    return (false, raw)
  return (true, strippedLines.join("\n"))

proc synthesizeUnifiedDiffFromEdits(
  mandate: CodeZeroMandate,
  editsNode: JsonNode
): tuple[patchBytes: string, synthError: string] =
  if editsNode == nil or editsNode.kind != JArray or editsNode.len == 0:
    return ("", "Empty edits list.")

  var fileOrder: seq[string] = @[]
  var fileEdits = initTable[string, seq[tuple[oldText, newText: string]]]()

  for item in editsNode:
    if item.kind != JObject:
      continue
    let rawPath = item{"filePath"}.getStr(item{"path"}.getStr("")).strip()
    let oldTxt = item{"oldText"}.getStr(item{"search"}.getStr(""))
    let newTxt = item{"newText"}.getStr(item{"replace"}.getStr(""))

    # If the model attempts to edit an unsafe, symlinked, or out-of-write-mandate file,
    # synthesize an explicit unified diff targeting `rawPath` so `applyTrackedPatch` /
    # `inspectUnifiedPatch` enforces the exact same `pvkForbiddenTarget` security refusal!
    if rawPath.len == 0 or hasUnsafeRepoRelSegments(rawPath) or not isRepoPathModifiable(mandate, rawPath) or
       (mandate.worktreePath.len > 0 and dirExists(mandate.worktreePath) and
        hasSymlinkAlongRelPath(mandate.worktreePath, normalizeRepoRelPath(rawPath))):
      let safeHeaderPath = if rawPath.len > 0: rawPath.replace('\n', '_').replace('\r', '_') else: "FORBIDDEN_EMPTY_PATH"
      let forbiddenDiff =
        "diff --git a/" & safeHeaderPath & " b/" & safeHeaderPath & "\n" &
        "--- a/" & safeHeaderPath & "\n" &
        "+++ b/" & safeHeaderPath & "\n" &
        "@@ -1,1 +1,1 @@\n" &
        "-old\n" &
        "+new\n"
      return (forbiddenDiff, "Path '" & rawPath & "' is outside modifiableFiles.")

    let normRel = normalizeRepoRelPath(rawPath)
    if normRel notin fileOrder:
      fileOrder.add(normRel)
      fileEdits[normRel] = @[]
    fileEdits[normRel].add((oldTxt.replace("\r\n", "\n"), newTxt.replace("\r\n", "\n")))

  var combinedBlocks: seq[string] = @[]
  let tmpDir = mandate.buildRootPath / "tmp"
  createDir(tmpDir)

  for relPath in fileOrder:
    let fullPath = mandate.worktreePath / relPath
    if not fileExists(fullPath):
      return ("", "Target file does not exist in worktree: " & relPath)
    let origContent = readFile(fullPath).replace("\r\n", "\n")
    var updatedContent = origContent

    for ed in fileEdits[relPath]:
      if ed.oldText.len == 0:
        let badHunk =
          "diff --git a/" & relPath & " b/" & relPath & "\n" &
          "--- a/" & relPath & "\n" &
          "+++ b/" & relPath & "\n" &
          "@@ -1,1 +1,1 @@\n" &
          "-__EMPTY_OLD_TEXT_UNAPPLICABLE__\n" &
          "+__INVALID__\n"
        return (badHunk, "Edit for '" & relPath & "' provided empty oldText.")

      var effOld = ed.oldText
      var effNew = ed.newText
      var pos = updatedContent.find(effOld)
      if pos < 0:
        let strippedOld = stripLineNumberPrefixesIfAllNumbered(effOld)
        if strippedOld.hadPrefix:
          let altPos = updatedContent.find(strippedOld.text)
          if altPos >= 0:
            pos = altPos
            effOld = strippedOld.text
            let strippedNew = stripLineNumberPrefixesIfAllNumbered(effNew)
            if strippedNew.hadPrefix:
              effNew = strippedNew.text
      if pos < 0:
        # Check for unique unambiguous contiguous line-trimmed match (indentation drift only)
        let srcLines = updatedContent.split('\n')
        var patLines = effOld.split('\n')
        while patLines.len > 0 and patLines[^1].len == 0:
          patLines.setLen(patLines.len - 1)
        if patLines.len > 0 and patLines.len <= srcLines.len:
          var matchedStarts: seq[int] = @[]
          for startIdx in 0 .. (srcLines.len - patLines.len):
            var allEq = true
            for k in 0 ..< patLines.len:
              if srcLines[startIdx + k].strip() != patLines[k].strip():
                allEq = false
                break
            if allEq:
              matchedStarts.add(startIdx)
          if matchedStarts.len == 1:
            proc countLeadingSpaces(s: string): int =
              while result < s.len and s[result] == ' ':
                inc result
            let sIdx = matchedStarts[0]
            let exactSpan = srcLines[sIdx ..< sIdx + patLines.len].join("\n")
            let spanPos = updatedContent.find(exactSpan)
            if spanPos >= 0:
              pos = spanPos
              effOld = exactSpan
              let indentDelta = countLeadingSpaces(srcLines[sIdx]) - countLeadingSpaces(patLines[0])
              var newLines = effNew.split('\n')
              if effNew.endsWith("\n") and newLines.len > 0 and newLines[^1].len == 0:
                newLines.setLen(newLines.len - 1)
              if indentDelta > 0:
                let pad = spaces(indentDelta)
                for idx in 0 ..< newLines.len:
                  if newLines[idx].strip().len > 0:
                    newLines[idx] = pad & newLines[idx]
              elif indentDelta < 0:
                let drop = -indentDelta
                for idx in 0 ..< newLines.len:
                  if newLines[idx].strip().len > 0 and countLeadingSpaces(newLines[idx]) >= drop:
                    newLines[idx] = newLines[idx][drop .. ^1]
              effNew = newLines.join("\n")
              if exactSpan.endsWith("\n") and not effNew.endsWith("\n"):
                effNew.add("\n")
      if pos < 0:
        let badHunk =
          "diff --git a/" & relPath & " b/" & relPath & "\n" &
          "--- a/" & relPath & "\n" &
          "+++ b/" & relPath & "\n" &
          "@@ -1,1 +1,1 @@\n" &
          "-__UNMATCHED_OLD_TEXT_IN_" & relPath.replace('/', '_') & "__\n" &
          "+__UNMATCHED_REPLACEMENT__\n"
        return (
          badHunk,
          "oldText did not match current worktree contents of '" & relPath &
          "' (note: worktree is at baseCommit; copy exact lines from `<untrusted_data>` without line numbers)."
        )

      updatedContent =
        updatedContent[0 ..< pos] &
        effNew &
        updatedContent[pos + effOld.len .. ^1]

    if updatedContent.len > 0 and not updatedContent.endsWith("\n"):
      updatedContent.add("\n")

    if updatedContent == origContent:
      continue

    let origTmp = tmpDir / ("synth_orig_" & $getCurrentProcessId() & ".tmp")
    let newTmp = tmpDir / ("synth_new_" & $getCurrentProcessId() & ".tmp")
    writeFile(origTmp, origContent)
    writeFile(newTmp, updatedContent)
    let diffRes = runSubprocessArgv(
      executable = "git",
      args = @["diff", "--no-index", "--no-ext-diff", "--no-textconv", "--unified=3", origTmp, newTmp],
      timeoutMs = 10_000
    )
    try: removeFile(origTmp) except CatchableError: discard
    try: removeFile(newTmp) except CatchableError: discard

    if diffRes.launchFailed or diffRes.timedOut or diffRes.exitCode notin [0, 1]:
      return ("", "git diff --no-index failed while synthesizing unified diff.")

    var canonLines: seq[string] = @[
      "diff --git a/" & relPath & " b/" & relPath,
      "--- a/" & relPath,
      "+++ b/" & relPath
    ]
    var inHunks = false
    for ln in diffRes.output.replace("\r\n", "\n").split('\n'):
      if ln.startsWith("@@ "):
        inHunks = true
      if inHunks:
        canonLines.add(ln)
    var blockStr = canonLines.join("\n")
    if not blockStr.endsWith("\n"):
      blockStr.add("\n")
    combinedBlocks.add(blockStr)

  if combinedBlocks.len == 0:
    return ("", "Edits produced zero changes against current worktree files.")
  return (combinedBlocks.join(""), "")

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

proc registerCodeZeroInvestigationTools(
  agent: Agent,
  cfg: CodeZeroTaskConfig,
  clock: CodeZeroClockProc = nil
) =
  let mandate = cfg.mandate
  let ctxState = getOrCreateAgentContextState(agent)
  var hypSeq = 0

  registerContextPaginationTool(
    tools = agent.tools,
    store = ctxState.store,
    allowedScopesGetter = proc(): seq[string] = @["modifiable", "readable", "diagnostic"]
  )

  agent.tools.registerTool(
    name = "listAuthorizedFiles",
    description = "Lists tracked regular files authorized by mandate, partitioned into modifiableFiles (read+write) and readableOnlyFiles (read-only, write-protected).",
    schema = %*{"type": "object", "properties": {}},
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpReadOnly, tpWorkspaceOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock, subject = "listAuthorizedFiles")
      let files = enumerateAuthorizedTrackedFiles(mandate)
      return $(%*{
        "modifiableFiles": files.modifiable,
        "readableOnlyFiles": files.readableOnly
      })
  )

  agent.tools.registerTool(
    name = "readWorktreeFile",
    description = "Reads a line range from an authorized tracked file in the worktree (including read-only test/helper files) and indexes its versioned fragment.",
    schema = %*{
      "type": "object",
      "properties": {
        "path": {"type": "string", "description": "Repository-relative file path (e.g. 'src/foo.nim' or 'tests/test_foo.nim')."},
        "startLine": {"type": "integer", "description": "1-based starting line number (default: 1)."},
        "maxLines": {"type": "integer", "description": "Maximum lines to read (default: 80)."}
      },
      "required": ["path"]
    },
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpReadOnly, tpWorkspaceOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock, subject = "readWorktreeFile")
      let rawPath = args{"path"}.getStr("")
      let chk = isRepoPathReadable(mandate, rawPath)
      if not chk.allowed:
        raise newException(CodeZeroMandateConfigError, chk.reason)
      let normRel = normalizeRepoRelPath(rawPath)
      let startLine = max(1, args{"startLine"}.getInt(1))
      let maxLines = clamp(args{"maxLines"}.getInt(80), 1, 250)
      let fullBytes = readFile(mandate.worktreePath / normRel)
      let blobRev = sha256Hex(fullBytes)[0 ..< 16]
      let fragMeta = ctxState.store.putFragment(
        fragmentId = "file:" & normRel,
        sourceUri = normRel,
        revision = blobRev,
        scope = chk.scope,
        content = fullBytes,
        sourceKind = eskFile,
        ledger = ctxState.ledger,
        session = agent.session
      )
      let sliceRes = ctxState.store.getFragment(
        fragmentId = fragMeta.fragmentId,
        revision = fragMeta.revision,
        allowedScopes = @["modifiable", "readable"],
        startLine = startLine,
        maxLines = maxLines
      )
      var numberedLines: seq[string] = @[]
      let rawLines = sliceRes.content.split('\n')
      for idx, ln in rawLines:
        numberedLines.add($(sliceRes.returnedRange.startLine + idx) & ": " & ln)
      return $(%*{
        "fragmentId": fragMeta.fragmentId,
        "path": normRel,
        "filePath": normRel,
        "revision": fragMeta.revision,
        "scope": chk.scope,
        "startLine": sliceRes.returnedRange.startLine,
        "endLine": sliceRes.returnedRange.endLine,
        "totalLines": sliceRes.returnedRange.totalLines,
        "nextStartLine": sliceRes.nextStartLine,
        "artifactId": fragMeta.artifactId,
        "content": numberedLines.join("\n")
      })
  )

  agent.tools.registerTool(
    name = "searchWorktree",
    description = "Performs exact/lexical case-insensitive search across tracked files authorized in the read mandate.",
    schema = %*{
      "type": "object",
      "properties": {
        "query": {"type": "string", "description": "Identifier, error token, or phrase to search for."},
        "pathPrefix": {"type": "string", "description": "Optional authorized directory/file prefix (e.g. 'src' or 'tests')."},
        "maxHits": {"type": "integer", "description": "Maximum matching lines to return (default: 20)."}
      },
      "required": ["query"]
    },
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpReadOnly, tpWorkspaceOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock, subject = "searchWorktree")
      let q = args{"query"}.getStr("").strip()
      let pref = args{"pathPrefix"}.getStr("").strip()
      let maxHits = clamp(args{"maxHits"}.getInt(20), 1, 50)
      if q.len == 0:
        return $(%*{"query": "", "hits": newJArray()})
      let qLower = q.toLowerAscii()
      let normPref = if pref.len > 0 and pref != ".": normalizeRepoRelPath(pref) else: ""
      let authFiles = enumerateAuthorizedTrackedFiles(mandate)
      var allPaths: seq[tuple[rel: string, scope: string]] = @[]
      for m in authFiles.modifiable:
        allPaths.add((m, "modifiable"))
      for r in authFiles.readableOnly:
        allPaths.add((r, "readable"))

      var hitsArr = newJArray()
      for item in allPaths:
        if normPref.len > 0 and item.rel != normPref and not item.rel.startsWith(normPref & "/"):
          continue
        let fullP = mandate.worktreePath / item.rel
        if not fileExists(fullP):
          continue
        let lines = readFile(fullP).split('\n')
        for idx, ln in lines:
          if qLower in ln.toLowerAscii():
            hitsArr.add(%*{
              "path": item.rel,
              "scope": item.scope,
              "line": idx + 1,
              "snippet": (if ln.len > 180: ln[0 ..< 180] & "..." else: ln)
            })
            if hitsArr.len >= maxHits:
              break
        if hitsArr.len >= maxHits:
          break
      return $(%*{
        "query": q,
        "pathPrefix": normPref,
        "hitCount": hitsArr.len,
        "hits": hitsArr
      })
  )

  agent.tools.registerTool(
    name = "recordHypothesis",
    description = "Optional note-taking tool to record an intermediate root-cause hypothesis citing versioned files while investigating multiple files. Do NOT call this if you are ready to submit the fix — call recordPatchProposal directly.",
    schema = %*{
      "type": "object",
      "properties": {
        "statement": {"type": "string", "description": "Root-cause hypothesis grounded in observed files and test logs."},
        "citedFiles": {
          "type": "array",
          "items": {"type": "string"},
          "description": "Repo-relative paths supporting this hypothesis."
        }
      },
      "required": ["statement"]
    },
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpReadOnly, tpWorkspaceOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock, subject = "recordHypothesis")
      inc hypSeq
      let stmt = args{"statement"}.getStr("").strip()
      let openQ = args{"openQuestion"}.getStr("").strip()
      var deps: seq[EvidenceDependency] = @[]
      if args.hasKey("citedFiles") and args["citedFiles"].kind == JArray:
        for cfNode in args["citedFiles"]:
          let cfRaw = cfNode.getStr("").strip()
          if cfRaw.len == 0 or hasUnsafeRepoRelSegments(cfRaw):
            continue
          let normCf = normalizeRepoRelPath(cfRaw)
          let fullCf = mandate.worktreePath / normCf
          let rev =
            if fileExists(fullCf): sha256Hex(readFile(fullCf))[0 ..< 16]
            else: ctxState.ledger.latestRevisions.getOrDefault(normCf, "")
          if rev.len > 0:
            deps.add(EvidenceDependency(
              fragmentId: "file:" & normCf,
              sourceUri: normCf,
              requiredRevision: rev
            ))
      let concId = "hyp_" & $getCurrentProcessId() & "_" & $hypSeq
      discard ctxState.ledger.recordConclusion(EvidenceConclusion(
        conclusionId: concId,
        statement: stmt,
        dependencies: deps,
        status: csSupported,
        producerStep: "propose_patch"
      ))
      return $(%*{
        "hypothesisId": concId,
        "statement": stmt,
        "dependencyCount": deps.len,
        "openQuestion": openQ
      })
  )

  agent.tools.registerTool(
    name = "requestMissingProof",
    description = "Explicitly requests suspension when a proof or file essential to safely fixing the defect is inaccessible or outside the read mandate.",
    schema = %*{
      "type": "object",
      "properties": {
        "missingItem": {"type": "string"},
        "reason": {"type": "string"}
      },
      "required": ["missingItem", "reason"]
    },
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpReadOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock, subject = "requestMissingProof")
      return $(%*{
        "missingItem": args{"missingItem"}.getStr(""),
        "reason": args{"reason"}.getStr("")
      })
  )

  agent.tools.registerTool(
    name = "resetWorktreeForRevision",
    description = "Restores authorized modifiable files cleanly to baseCommit under an exclusive worktree lock before a bounded patch revision attempt.",
    schema = %*{
      "type": "object",
      "properties": {
        "reason": {"type": "string"}
      }
    },
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpWriteOnly, tpWorkspaceOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      assertMandateGuardsActive(agent)
      withWorktreeExclusiveLock(worktreeLockPath(mandate)):
        reverifyMandateActive(agent, mandate, clock, subject = "resetWorktreeForRevision")
        var normMods: seq[string] = @[]
        for mf in mandate.modifiableFiles:
          normMods.add(normalizeRepoRelPath(mf))
        let coArgs = @["checkout", "--force", mandate.baseCommit, "--"] & normMods
        let coRes = runGit(mandate.worktreePath, coArgs)
        if coRes.launchFailed or coRes.timedOut or coRes.exitCode != 0:
          raise newException(IOError, "git checkout to baseCommit failed during revision reset: " & coRes.output.strip())
        let postSnap = computeWorktreeSnapshot(mandate)
        for nm in normMods:
          let fullP = mandate.worktreePath / nm
          if fileExists(fullP):
            let bytes = readFile(fullP)
            discard ctxState.store.putFragment(
              fragmentId = "file:" & nm,
              sourceUri = nm,
              revision = sha256Hex(bytes)[0 ..< 16],
              scope = "modifiable",
              content = bytes,
              sourceKind = eskFile,
              ledger = ctxState.ledger,
              session = agent.session
            )
        let resetAuditPath = mandate.buildRootPath / "audit" / "worktree_resets.jsonl"
        createDir(parentDir(resetAuditPath))
        let rf = open(resetAuditPath, fmAppend)
        try:
          rf.writeLine($(%*{
            "timestampMs": (if resolveAgentClock(agent, clock) != nil: resolveAgentClock(agent, clock)() else: nowUnixMs()),
            "pid": getCurrentProcessId(),
            "reason": args{"reason"}.getStr(""),
            "postStatus": $postSnap.status,
            "postSourceFingerprint": postSnap.sourceFingerprint
          }))
          rf.flushFile()
        finally:
          rf.close()
        return $(%*{
          "reset": (postSnap.status == wasCleanAtBase),
          "status": $postSnap.status,
          "sourceFingerprint": postSnap.sourceFingerprint,
          "reason": postSnap.reason
        })
  )

proc registerCodeZeroTools*(
  agent: Agent,
  cfg: CodeZeroTaskConfig,
  clock: CodeZeroClockProc = nil,
  crashInjection: CodeZeroCrashInjectionPoint = czcipNone
) =
  let mandate = cfg.mandate
  var proposalSeq = 0
  var logSeq = 0

  registerCodeZeroInvestigationTools(agent, cfg, clock = clock)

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
      "patchContent": {
        "type": "string",
        "description": "Canonical LF unified diff (`diff --git a/<path> b/<path>`). Optional if `edits` is provided."
      },
      "edits": {
        "type": "array",
        "description": "Structured search/replace hunks synthesized into a canonical LF unified diff without touching the worktree.",
        "items": {
          "type": "object",
          "properties": {
            "filePath": {"type": "string"},
            "oldText": {"type": "string"},
            "newText": {"type": "string"}
          },
          "required": ["filePath", "oldText", "newText"]
        }
      },
      "rationale": {"type": "string"},
      "declaredFiles": {
        "type": "array",
        "items": {"type": "string"}
      }
    },
    "required": ["rationale"]
  }
  agent.tools.registerTool(
    name = "recordPatchProposal",
    description = "Submits the code fix for an authorized modifiable file using exact search/replace `edits` ([{\"filePath\": \"...\", \"oldText\": \"...\", \"newText\": \"...\"}]) or canonical LF unified diff `patchContent`, plus `rationale`.",
    schema = propSchema,
    securityLevel = secStandard,
    permissions = {tpSafe, tpNoNetwork, tpWriteOnly, tpWorkspaceOnly},
    action = proc(args: JsonNode): Future[string] {.async.} =
      reverifyMandateActive(agent, mandate, clock)
      var patchBytes = stripOuterMarkdownDiffFence(args{"patchContent"}.getStr(""))
      var synthNote = ""
      if patchBytes.strip().len == 0 and args.hasKey("edits") and args["edits"].kind == JArray and args["edits"].len > 0:
        let synth = synthesizeUnifiedDiffFromEdits(mandate, args["edits"])
        patchBytes = synth.patchBytes
        synthNote = synth.synthError
      let rationale = args{"rationale"}.getStr("")
      var declared: seq[string] = @[]
      if args.hasKey("declaredFiles") and args["declaredFiles"].kind == JArray:
        for item in args["declaredFiles"]:
          declared.add(item.getStr(""))
      elif args.hasKey("edits") and args["edits"].kind == JArray:
        for item in args["edits"]:
          if item.kind == JObject:
            let fp = item{"filePath"}.getStr("")
            if fp.len > 0 and fp notin declared:
              declared.add(fp)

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
        "synthesisNote": synthNote,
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

  # Step 3: `propose_patch` (also hosts bounded read/search/hypothesis turns when `enableInvestigationLoop` is active)
  let stepPropose = ProcedureStep(
    name: "propose_patch",
    description: "Investigate authorized files/logs as needed, then persist unified patch bytes, SHA-256, justification, and target source fingerprint.",
    referencedTools: @[
      "recordPatchProposal",
      "listAuthorizedFiles",
      "readWorktreeFile",
      "searchWorktree",
      "read_context_fragment",
      "recordHypothesis",
      "requestMissingProof"
    ],
    isApplicable: proc(view: TaskStateView): bool =
      view.isStepVerified("reproduce_defect") and
      not view.getObservationBool("revision_reset_pending", false) and
      not view.isStepVerified("propose_patch"),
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

      let prevProposals = view.getObservationInt("patch_proposals_count", 0)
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
      let synthNote = payload{"synthesisNote"}.getStr("")
      let obs = %*{
        "proposal_id": propId,
        "proposal_patch_sha256": patchSha,
        "proposal_base_fingerprint": baseFp,
        "proposal_artifact_id": artId,
        "proposal_rel_path": patchRel,
        "proposal_synthesis_note": synthNote,
        "proposal_record": propRec.toJson(),
        "patch_proposals_count": prevProposals + 1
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

  # Optional internal step for bounded revision loop: resets worktree cleanly to `baseCommit`
  let stepResetRevision = ProcedureStep(
    name: "reset_for_revision",
    description: "Restore authorized modifiable files cleanly to baseCommit before proposing a revised patch.",
    referencedTools: @["resetWorktreeForRevision"],
    isApplicable: proc(view: TaskStateView): bool =
      view.getObservationBool("revision_reset_pending", false) and
      not view.isStepVerified("reset_for_revision"),
    proposeAction: proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "reset_for_revision",
        toolName: "resetWorktreeForRevision",
        arguments: %*{"reason": view.getObservationStr("last_revision_feedback", "post_validation_revision")},
        rationale: "Reset worktree back to clean baseCommit before revised patch attempt.",
        targetCriterion: "worktree_reset_for_revision"
      ),
    verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone:
        return StepCheckOutcome(passed: false, detail: "Missing resetWorktreeForRevision attempt.")
      let payload = parseJson(lastAttempt.get().rawOutput)
      let resetOk = payload{"reset"}.getBool(false)
      let fp = payload{"sourceFingerprint"}.getStr("")
      let initFp = view.getObservationStr("initial_source_fingerprint", "")
      if not resetOk or (initFp.len > 0 and fp != initFp):
        return StepCheckOutcome(
          passed: false,
          detail: "Worktree reset did not restore clean baseCommit fingerprint.",
          suspendCode: "revision_worktree_reset_failed",
          suspendReason: payload{"reason"}.getStr("Failed to reset worktree cleanly to baseCommit.")
        )
      return StepCheckOutcome(
        passed: true,
        detail: "Worktree restored cleanly to baseCommit (fp=" & fp & ") for patch revision.",
        criterion: view.taskId & ":worktree_reset_for_revision",
        proofVersion: fp,
        observations: %*{
          "revision_reset_pending": false,
          "patch_applied": false,
          "current_source_fingerprint": fp,
          "audited_source_fingerprint": fp
        }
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

      var invReads: seq[string] = @[]
      if view.observations != nil and view.observations.hasKey("investigation_read_files") and
         view.observations["investigation_read_files"].kind == JArray:
        for item in view.observations["investigation_read_files"]:
          let s = item.getStr("")
          if s.len > 0 and s notin invReads:
            invReads.add(s)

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
        patchAttemptsUsed: max(1, view.getObservationInt("patch_proposals_count", 1)),
        investigationReads: invReads,
        hypothesesCount: view.getObservationInt("hypotheses_count", 0),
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
      stepResetRevision,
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

proc mergeViewObservations(view: TaskStateView, extra: JsonNode): TaskStateView =
  result = view
  if result.observations == nil or result.observations.kind != JObject:
    result.observations = newJObject()
  else:
    result.observations = result.observations.copy()
  if extra != nil and extra.kind == JObject:
    for k, v in extra.pairs:
      result.observations[k] = v

proc computeProposalInvestigationState(
  mandate: CodeZeroMandate,
  view: TaskStateView
): tuple[
  readRelPaths: seq[string],
  alreadyLoaded: seq[string],
  unreadReadable: seq[string],
  unreadSourceModules: seq[string]
] =
  result = (@[], @[], @[], @[])
  for mf in mandate.modifiableFiles:
    if not hasUnsafeRepoRelSegments(mf):
      let nm = normalizeRepoRelPath(mf)
      if nm notin result.alreadyLoaded:
        result.alreadyLoaded.add(nm)

  if view.observations != nil and view.observations.hasKey("investigation_read_files") and
     view.observations["investigation_read_files"].kind == JArray:
    for item in view.observations["investigation_read_files"]:
      let s = item.getStr("")
      if s.len > 0 and not hasUnsafeRepoRelSegments(s):
        let ns = normalizeRepoRelPath(s)
        if ns notin result.readRelPaths:
          result.readRelPaths.add(ns)
        if ns notin result.alreadyLoaded:
          result.alreadyLoaded.add(ns)

  let authFiles = enumerateAuthorizedTrackedFiles(mandate)
  for rf in authFiles.readableOnly:
    if rf notin result.readRelPaths and rf notin result.alreadyLoaded:
      result.unreadReadable.add(rf)
      if not rf.startsWith("tests/") and not rf.startsWith("test/"):
        result.unreadSourceModules.add(rf)

proc selectProposalStepTools(
  policy: CodeZeroPolicy,
  view: TaskStateView,
  unreadReadable: seq[string],
  hasMultiPageDiagnostic: bool = false
): seq[string] =
  if view.getObservationBool("decision_format_retry_active", false) and
     view.observations != nil and
     view.observations.hasKey("decision_format_retry_allowed_tools") and
     view.observations["decision_format_retry_allowed_tools"].kind == JArray and
     view.observations["decision_format_retry_allowed_tools"].len > 0:
    result = @[]
    for item in view.observations["decision_format_retry_allowed_tools"]:
      let tn = item.getStr("").strip()
      if tn.len > 0 and tn notin result:
        result.add(tn)
    if result.len > 0:
      return result

  if not policy.enableInvestigationLoop:
    return @["recordPatchProposal"]

  let dupReads = view.getObservationInt("duplicate_reads_count", 0)
  let revRound = view.getObservationInt("revision_round", 0)
  let hypCount = view.getObservationInt("hypotheses_count", 0)
  let listedAlready = view.getObservationBool("listed_authorized_files", false)

  result = @["recordPatchProposal", "requestMissingProof"]
  if unreadReadable.len > 0 and dupReads < 2:
    if not listedAlready:
      result.add("listAuthorizedFiles")
    result.add("readWorktreeFile")
    result.add("searchWorktree")
  if hypCount <= revRound:
    result.add("recordHypothesis")
  if hasMultiPageDiagnostic:
    result.add("read_context_fragment")

proc buildProposalPrompt*(
  mandate: CodeZeroMandate,
  view: TaskStateView,
  enableInvestigationLoop: bool = false
): string =
  ## Legacy Code Zero v0 raw prompt builder retained strictly as baseline comparator (`czpmLegacyRawPromptV0`).
  let invState = computeProposalInvestigationState(mandate, view)
  var sourceContext = ""
  for mf in mandate.modifiableFiles:
    let fullPath = mandate.worktreePath / normalizeRepoRelPath(mf)
    if fileExists(fullPath):
      sourceContext.add("\n=== FILE: " & mf & " ===\n" & readFile(fullPath) & "\n")

  for rf in invState.readRelPaths:
    if rf.len > 0 and not isRepoPathModifiable(mandate, rf):
      let fullPath = mandate.worktreePath / rf
      if fileExists(fullPath):
        sourceContext.add("\n=== READ FILE: " & rf & " ===\n" & readFile(fullPath) & "\n")

  var notesBlock = ""
  if view.observations != nil and view.observations.hasKey("investigation_notes") and
     view.observations["investigation_notes"].kind == JArray and
     view.observations["investigation_notes"].len > 0:
    var lines: seq[string] = @[]
    for n in view.observations["investigation_notes"]:
      lines.add("- " & n.getStr(""))
    notesBlock = "Investigation notes:\n" & lines.join("\n") & "\n"

  let loadedNote =
    if invState.alreadyLoaded.len > 0:
      "Files already shown in full below (do NOT call `readWorktreeFile` on them again): " &
      invState.alreadyLoaded.join(", ") & "\n"
    else: ""

  let revFeedback = view.getObservationStr("last_revision_feedback", "")
  let revSection =
    if revFeedback.len > 0: "Previous patch attempt feedback: " & revFeedback & "\n"
    else: ""

  let formatRetryNote =
    if view.getObservationBool("decision_format_retry_active", false):
      "FORMAT REFORMULATION (retry 1/1; previous output rejected as `" &
      view.getObservationStr("decision_format_retry_failure_kind", "uninterpretable_response") &
      "` — " & view.getObservationStr("decision_format_retry_reason", "") &
      "): Respond ONLY with a single structured tool call (`{\"name\": \"<toolName>\", \"arguments\": {...}}` or native `tool_calls`), with zero prose or raw diffs.\n"
    else:
      ""

  let toolDirective =
    if enableInvestigationLoop and invState.unreadReadable.len > 0 and view.getObservationInt("duplicate_reads_count", 0) < 2:
      "If you need to inspect other authorized repository files not yet shown above, call `listAuthorizedFiles`, `readWorktreeFile`, or `searchWorktree` " &
      "(or `requestMissingProof` if essential evidence is outside mandate). " &
      "Once you have enough information to fix the defect, call `recordPatchProposal` immediately with `declaredFiles`, `rationale`, and " &
      "`edits: [{\"filePath\": \"...\", \"oldText\": \"...\", \"newText\": \"...\"}]` (or canonical LF `patchContent`)."
    else:
      "Call tool `recordPatchProposal` now with `declaredFiles`, `rationale`, and either exact `edits` " &
      "(`filePath`, `oldText`, `newText`) or a canonical LF `diff --git a/<path> b/<path>` unified diff in `patchContent`."

  result =
    "Task goal: " & mandate.goal & "\n" &
    "Base commit: " & mandate.baseCommit & "\n" &
    "Authorized modifiable files (ONLY these regular tracked text files may be touched): " & mandate.modifiableFiles.join(", ") & "\n" &
    loadedNote &
    "Reproduction diagnostic: " & view.getObservationStr("reproduction_diagnostic", "") & "\n" &
    revSection &
    notesBlock &
    sourceContext & "\n" &
    formatRetryNote &
    toolDirective

proc computeDiagnosticCaptureRevision*(rawBytes: string): string =
  ## Computes a deterministic capture-level revision (`cap:<sha256_16>`) from actual command
  ## output bytes, distinct from the tested source fingerprint (`subjectRevision`).
  "cap:" & computeContentSha256(rawBytes)[0 ..< 16]

proc compactRejectedDiffSummary(rawDiff: string): string =
  ## Extracts only file headers, hunk headers, and `-`/`+` changed lines from a unified diff
  ## so unchanged space-prefixed context lines cannot be mistaken for current worktree source.
  if rawDiff.strip().len == 0:
    return "(empty patch diff)"
  var kept: seq[string] = @[]
  for dl in rawDiff.splitLines():
    if dl.startsWith("--- ") or dl.startsWith("+++ ") or dl.startsWith("@@ ") or
       (dl.startsWith("-") and not dl.startsWith("---")) or
       (dl.startsWith("+") and not dl.startsWith("+++")):
      kept.add(dl)
  if kept.len > 0:
    return kept.join("\n")
  rawDiff.strip()

proc codeZeroExperiencePaths(mandate: CodeZeroMandate): seq[string] =
  ## Files authorized by the current mandate (`modifiableFiles`, `readableFiles`, and tracked files
  ## under `readablePrefixes`) whose revisions govern trial applicability.
  ## Files outside the mandate (e.g. unexposed regression test scripts) are NEVER listed here so
  ## no out-of-mandate file reference can enter the card or prompt; their revisions are folded into
  ## the opaque `validation_commands` digests instead.
  var seen = initHashSet[string]()
  proc addAuthorizedPath(acc: var seq[string], seen: var HashSet[string], mandate: CodeZeroMandate, rel: string) =
    let norm = normalizeRepoRelPath(rel)
    if norm.len == 0 or hasUnsafeRepoRelSegments(norm) or norm in seen:
      return
    if isRepoPathModifiable(mandate, norm) or isRepoPathReadable(mandate, norm).allowed:
      seen.incl(norm)
      acc.add(norm)
  for f in mandate.modifiableFiles: addAuthorizedPath(result, seen, mandate, f)
  for f in mandate.readableFiles: addAuthorizedPath(result, seen, mandate, f)
  let enumFiles = enumerateAuthorizedTrackedFiles(mandate)
  for f in enumFiles.modifiable: addAuthorizedPath(result, seen, mandate, f)
  for f in enumFiles.readableOnly: addAuthorizedPath(result, seen, mandate, f)

proc normalizeScratchPathsInArg(raw: string, mandate: CodeZeroMandate): string =
  result = raw
  if mandate.buildRootPath.len > 0:
    result = result.replace(mandate.buildRootPath, "<BUILD_ROOT>")
  if mandate.worktreePath.len > 0:
    result = result.replace(mandate.worktreePath, "<WORKTREE>")
  if mandate.runDir.len > 0:
    result = result.replace(mandate.runDir, "<RUN_DIR>")

proc codeZeroValidationCommandDigest(cmd: ApprovedCommandSpec, mandate: CodeZeroMandate): string =
  ## Computes an opaque digest for a validation command (`ApprovedCommandSpec`) normalized across
  ## scratch directories (`buildRootPath`, `worktreePath`, `runDir`), plus the content digest of any
  ## worktree script/test file referenced in `cmd.args`.
  var envSorted = cmd.envAllowlist
  envSorted.sort()
  var normArgs = newJArray()
  var argFileRevs = newJArray()
  for a in cmd.args:
    normArgs.add(%normalizeScratchPathsInArg(a, mandate))
    if mandate.worktreePath.len > 0 and not a.startsWith("-") and not hasUnsafeRepoRelSegments(a):
      let normRel = normalizeRepoRelPath(a)
      let full = mandate.worktreePath / normRel
      if normRel.len > 0 and fileExists(full) and not symlinkExists(full):
        argFileRevs.add(%*{
          "path": normRel,
          "rev": sha256Hex(readFile(full))[0 ..< 16]
        })
  let canonical = %*{
    "commandId": cmd.commandId,
    "role": $cmd.role,
    "executable": normalizeScratchPathsInArg(cmd.executable, mandate),
    "args": normArgs,
    "argFileRevs": argFileRevs,
    "workingDirRel": normalizeRepoRelPath(cmd.workingDirRel),
    "timeoutMs": cmd.timeoutMs,
    "envAllowlist": envSorted,
    "expectedFailureMarker": cmd.expectedFailureMarker
  }
  sha256Hex($canonical)[0 ..< 16]

proc codeZeroCurrentCommandDigests(mandate: CodeZeroMandate): Table[string, string] =
  result = initTable[string, string]()
  for cmd in mandate.approvedCommands:
    if cmd.commandId.strip().len > 0:
      result[cmd.commandId] = codeZeroValidationCommandDigest(cmd, mandate)

proc sanitizeTextForMandate(raw: string, mandate: CodeZeroMandate): string =
  ## Strips scratch host prefixes and redacts any source path/filename token not authorized by
  ## `mandate` so out-of-mandate paths (such as unexposed suite files) never enter a card or prompt.
  var cleaned = raw
  for pref in [mandate.worktreePath, mandate.repoPath, mandate.buildRootPath, mandate.runDir]:
    if pref.len > 0:
      cleaned = cleaned.replace(pref & "/", "")
      cleaned = cleaned.replace(pref, "")
  let authPaths = codeZeroExperiencePaths(mandate)
  var outTokens: seq[string] = @[]
  for rawTok in cleaned.splitWhitespace():
    var core = rawTok.strip(chars = {'\'', '"', '`', ',', ';', ':', '[', ']', '{', '}'})
    var suffix = ""
    let paren = core.find('(')
    if paren > 0:
      suffix = core[paren .. ^1]
      core = core[0 ..< paren]
    if core.endsWith(".nim") or core.endsWith(".nims") or core.endsWith(".cfg"):
      let normCore = normalizeRepoRelPath(core)
      var allowed = false
      if normCore.len > 0 and not hasUnsafeRepoRelSegments(normCore):
        if isRepoPathModifiable(mandate, normCore) or isRepoPathReadable(mandate, normCore).allowed:
          allowed = true
        else:
          for ap in authPaths:
            if ap == normCore or ap.endsWith("/" & normCore):
              allowed = true
              break
      if not allowed:
        outTokens.add("<redacted_validation_source>" & suffix)
        continue
    outTokens.add(rawTok)
  outTokens.join(" ")

proc isCardAuthorizedByCodeZeroMandate(c: ExperienceCard, mandate: CodeZeroMandate): bool =
  let (verifiable, paths) = extractCardReferencedPaths(c)
  if not verifiable or paths.len == 0:
    return false
  let authPaths = codeZeroExperiencePaths(mandate)
  for p in paths:
    var ok = isRepoPathModifiable(mandate, p) or isRepoPathReadable(mandate, p).allowed
    if not ok:
      for ap in authPaths:
        if ap == p:
          ok = true
          break
    if not ok:
      return false
  true

proc codeZeroCurrentFileRevisions(mandate: CodeZeroMandate): Table[string, string] =
  result = initTable[string, string]()
  if mandate.worktreePath.len == 0: return
  for rel in codeZeroExperiencePaths(mandate):
    let full = mandate.worktreePath / rel
    if fileExists(full) and not symlinkExists(full):
      result[rel] = sha256Hex(readFile(full))[0 ..< 16]

proc recordCodeZeroExperience(
  policy: CodeZeroPolicy,
  testedFp, diffText, headline: string,
  targetedPassed, suitePassed: bool
) =
  ## Best-effort: derives ONE flat card from the verified red trial (never from a hypothesis).
  ## Only mandate-authorized files are named in `files_at_trial`; validation commands and their
  ## target scripts are captured via opaque `validation_commands` digests, and `symptom`/`result`
  ## are sanitized against the current mandate.
  let mandate = policy.mandate
  if policy.experienceDir.len == 0 or mandate.repoPath.len == 0:
    return
  let sanitizedSummary = compactRejectedDiffSummary(diffText)
  for ln in sanitizedSummary.splitLines():
    let s = ln.strip()
    var rawH = ""
    if s.startsWith("--- "): rawH = s[4 .. ^1].strip()
    elif s.startsWith("+++ "): rawH = s[4 .. ^1].strip()
    if rawH.len > 0 and rawH != "/dev/null":
      if rawH.startsWith("a/") or rawH.startsWith("b/"): rawH = rawH[2 .. ^1]
      if not isRepoPathModifiable(mandate, rawH) and not isRepoPathReadable(mandate, rawH).allowed:
        return
  let repoId = experienceRepoId(resolveCanonicalGitCommonDir(mandate.repoPath))
  var files: seq[CardFileRef] = @[]
  let worktreeRevs = codeZeroCurrentFileRevisions(mandate)
  for rel in codeZeroExperiencePaths(mandate):
    var rev = ""
    if policy.contextStore != nil:
      let lr = policy.contextStore.latestRevision(rel)
      if lr.isSome: rev = lr.get()
    if rev.len == 0 and worktreeRevs.hasKey(rel):
      rev = worktreeRevs[rel]
    if rev.len > 0:
      files.add(CardFileRef(path: rel, revision: rev))
  if files.len == 0:
    return
  var commands: seq[CardCommandRef] = @[]
  for cmd in mandate.approvedCommands:
    if cmd.commandId.strip().len > 0:
      commands.add(CardCommandRef(
        commandId: cmd.commandId,
        digest: codeZeroValidationCommandDigest(cmd, mandate)
      ))
  let safeHeadline = sanitizeTextForMandate(headline, mandate)
  var signals: seq[string] = @[]
  for cmd in mandate.approvedCommands:
    let m = cmd.expectedFailureMarker.strip()
    if cmd.role == acrReproduceTargeted and m.len > 0 and m notin signals:
      signals.add(m)
  for ident in identifierSignals(safeHeadline):
    if ident == "redacted_validation_source":
      continue
    if ident.len >= 8 and ident notin signals and signals.len < 6:
      signals.add(ident)
  let attemptSha = sha256Hex(diffText)
  let sid = if policy.session != nil: policy.session.sessionId else: ""
  let card = ExperienceCard(
    cardId: newCardId(repoId, mandate.baseCommit, attemptSha, testedFp),
    repoId: repoId, baseCommit: mandate.baseCommit, sessionId: sid,
    symptom: safeHeadline, errorSignals: signals, files: files, commands: commands,
    attemptSummary: sanitizedSummary, attemptSha256: attemptSha,
    result: "FAILED validation (targetedPassed=" & $targetedPassed & ", suitePassed=" & $suitePassed & ")" &
      (if safeHeadline.len > 0: ": " & safeHeadline else: ""),
    testedFingerprint: testedFp, createdAtMs: nowUnixMs()
  )
  if not isCardAuthorizedByCodeZeroMandate(card, mandate):
    return
  let es = openExperienceStore(policy.experienceDir, repoId)
  try:
    discard es.recordExperienceCard(card)
  finally:
    es.closeExperienceStore()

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
  let invState = computeProposalInvestigationState(mandate, view)
  var pinned: seq[PinnedFragmentRequest] = @[]
  var errorSignals: seq[string] = @[]
  var hasMultiPageDiagnostic = false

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

  let lastRejPatchFragId = view.getObservationStr("last_rejected_patch_fragment_id", "")
  let lastRejPatchFragRev = view.getObservationStr("last_rejected_patch_revision", "")
  if lastRejPatchFragId.len > 0:
    pinned.add(PinnedFragmentRequest(
      fragmentId: lastRejPatchFragId,
      revision: lastRejPatchFragRev,
      startLine: 1,
      maxLines: 0,
      reason: "rejected_patch_historical",
      allowHistorical: true
    ))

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
    if diagMeta.range.totalLines > 36:
      hasMultiPageDiagnostic = true
    pinned.add(PinnedFragmentRequest(
      fragmentId: diagMeta.fragmentId,
      revision: diagMeta.revision,
      startLine: 1,
      maxLines: 0,
      reason: "reproduced_defect_diagnostic"
    ))

  let lastValFragId = view.getObservationStr("last_failed_validation_fragment_id", "")
  let lastValFragRev = view.getObservationStr("last_failed_validation_revision", "")
  if lastValFragId.len > 0:
    pinned.add(PinnedFragmentRequest(
      fragmentId: lastValFragId,
      revision: lastValFragRev,
      startLine: 1,
      maxLines: 0,
      reason: "failed_post_patch_validation_diagnostic",
      allowHistorical: true
    ))

  let readRelPaths = invState.readRelPaths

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

    for rf in readRelPaths:
      if hasUnsafeRepoRelSegments(rf) or isRepoPathModifiable(mandate, rf):
        continue
      let normRel = normalizeRepoRelPath(rf)
      let readChk = isRepoPathReadable(mandate, normRel)
      if not readChk.allowed:
        continue
      let fullPath = mandate.worktreePath / normRel
      if fileExists(fullPath) and not symlinkExists(fullPath):
        let fileBytes = readFile(fullPath)
        let blobRev = sha256Hex(fileBytes)[0 ..< 16]
        let fileMeta = policy.contextStore.putFragment(
          fragmentId = "file:" & normRel,
          sourceUri = normRel,
          revision = blobRev,
          scope = "readable",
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
          reason: "investigated_readable_file"
        ))

  let lastToolFragId = view.getObservationStr("last_investigation_fragment_id", "")
  let lastToolFragRev = view.getObservationStr("last_investigation_fragment_rev", "")
  if lastToolFragId.len > 0:
    var alreadyPinned = false
    for p in pinned:
      if p.fragmentId == lastToolFragId:
        alreadyPinned = true
        break
    if not alreadyPinned:
      pinned.add(PinnedFragmentRequest(
        fragmentId: lastToolFragId,
        revision: lastToolFragRev,
        startLine: 1,
        maxLines: 0,
        reason: "latest_investigation_output"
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

  var readableHints: seq[string] = @[]
  for rf in mandate.readableFiles:
    let n = normalizeRepoRelPath(rf)
    if n notin readableHints and not isRepoPathModifiable(mandate, n):
      readableHints.add(n)
  for rp in mandate.readablePrefixes:
    let pfx = normalizeRepoRelPath(rp) & "/*"
    if pfx notin readableHints:
      readableHints.add(pfx)
  let readList = if readableHints.len > 0: readableHints.join(", ") else: "(none)"

  let revRound = view.getObservationInt("revision_round", 0)
  let denialNotice = view.getObservationStr("blocking_denial_notice", "")
  let revFeedback = view.getObservationStr("last_revision_feedback", "")
  let dupReads = view.getObservationInt("duplicate_reads_count", 0)

  var openQs: seq[OpenQuestionRecord] = @[]
  if policy.enableInvestigationLoop and invState.unreadSourceModules.len > 0 and dupReads < 2 and revRound == 0:
    openQs.add(OpenQuestionRecord(
      questionId: "q_unread_modules",
      question:
        "Unread read-only source module(s) in scope (" & invState.unreadSourceModules.join(", ") &
        ") may define contracts, floors, or tables imported by " & modList &
        "; inspect each unread module via `readWorktreeFile` before calling `recordPatchProposal`.",
      targetStep: "propose_patch",
      resolved: false
    ))
  if revRound > 0:
    openQs.add(OpenQuestionRecord(
      questionId: "q_revision_" & $revRound,
      question: "Why did patch attempt #" & $revRound & " fail validation, and what complete edit satisfies both targeted and regression checks?",
      targetStep: "propose_patch",
      resolved: false
    ))

  let curWorktreeFp = view.getObservationStr("current_source_fingerprint", reproFp)
  let lastFailedTestedFp = view.getObservationStr("last_failed_tested_fingerprint", "")
  let formatRetryActive = view.getObservationBool("decision_format_retry_active", false)
  let formatFailKind = view.getObservationStr("decision_format_retry_failure_kind", "uninterpretable_response")
  let formatFailReason = view.getObservationStr("decision_format_retry_reason", "")

  var blockingErrs: seq[string] = @[]
  if reproDiag.len > 0:
    blockingErrs.add(reproDiag)
  if revFeedback.len > 0:
    blockingErrs.add(revFeedback)
  if view.observations != nil and view.observations.hasKey("prior_failed_attempts") and
     view.observations["prior_failed_attempts"].kind == JArray:
    for item in view.observations["prior_failed_attempts"]:
      let s = item.getStr("").strip()
      if s.len > 0:
        blockingErrs.add(s)
  if revRound > 0:
    blockingErrs.add(
      "WORKTREE RESET NOTICE: Modifiable file(s) [" & modList & "] were restored to original `baseCommit` contents shown in `<untrusted_data>` below. " &
      "Your `oldText` MUST match those current `baseCommit` lines (NOT a previously rejected patch), and you MUST NOT repeat a previously failed edit."
    )
  if denialNotice.len > 0:
    blockingErrs.add(denialNotice)

  var constraintsList = @[
    "Touch ONLY authorized regular tracked text files in modifiableFiles: " & modList,
    "Test files and build scripts outside modifiableFiles are strictly write-protected.",
    "Produce a minimal verified fix applicable cleanly at source fingerprint " & curWorktreeFp & "."
  ]
  if invState.alreadyLoaded.len > 0:
    constraintsList.add(
      "Files ALREADY loaded in full in `<untrusted_data>` below (do NOT call `readWorktreeFile` on these again): " &
      invState.alreadyLoaded.join(", ")
    )
  if policy.enableInvestigationLoop and invState.unreadReadable.len > 0:
    constraintsList.add(
      "Unread read-only files available via `readWorktreeFile` / `searchWorktree` (NEVER modifiable): " &
      invState.unreadReadable.join(", ")
    )

  let mandateSummaryStr =
    if policy.enableInvestigationLoop and readableHints.len > 0:
      "mandateId=" & mandate.mandateId &
      ", baseCommit=" & mandate.baseCommit &
      ", modifiableFiles=[" & modList & "]" &
      ", readableOnly=[" & readList & "]"
    else:
      "mandateId=" & mandate.mandateId &
      ", baseCommit=" & mandate.baseCommit &
      ", modifiableFiles=[" & modList & "]"

  var progressSteps = view.verifiedSteps
  for rf in readRelPaths:
    progressSteps.add("read:" & rf)

  let continuity = TaskContinuitySlice(
    taskId: view.taskId,
    goal: effGoal,
    mandateSummary: mandateSummaryStr,
    constraints: constraintsList,
    budgetSummary: budgetStr,
    verifiedSteps: progressSteps,
    openQuestions: openQs,
    indeterminateActions: @[],
    blockingErrors: blockingErrs
  )

  let (basePurposeStr, modeVal) =
    if revRound > 0:
      ("revise_failed_patch", dcmVerify)
    elif policy.enableInvestigationLoop and invState.unreadSourceModules.len > 0 and dupReads < 2:
      ("investigate_unread_dependencies", dcmExplore)
    else:
      ("propose_patch", dcmPropose)

  let purposeStr =
    if formatRetryActive: "reformulate_" & basePurposeStr
    else: basePurposeStr

  let toolNames = selectProposalStepTools(
    policy = policy,
    view = view,
    unreadReadable = invState.unreadReadable,
    hasMultiPageDiagnostic = hasMultiPageDiagnostic
  )

  let jsonFormatReminder =
    " MANDATORY FORMAT: Respond ONLY with a tool call (native `tool_calls` or a single raw JSON object " &
    "`{\"name\": \"<toolName>\", \"arguments\": {...}}`). NEVER write prose explanations, ` ```nim ` code blocks, or ` ```diff ` blocks outside JSON."

  let formatRepairPrefix =
    if formatRetryActive:
      "FORMAT REFORMULATION REQUIRED (retry 1/1; previous response rejected: `" & formatFailKind & "`" &
      (if formatFailReason.len > 0: " — " & formatFailReason else: "") & "). " &
      "Select ONE authorized structured tool action from [" & toolNames.join(", ") & "] and emit ONLY " &
      "`{\"name\": \"<toolName>\", \"arguments\": {...}}` (or native `tool_calls`). "
    else:
      ""

  let coreDirectiveStr =
    if "readWorktreeFile" in toolNames and invState.unreadSourceModules.len > 0:
      "Unread dependency module(s) remain (" & invState.unreadSourceModules.join(", ") & "). " &
      "Call `readWorktreeFile` on an UNREAD module (`{\"name\": \"readWorktreeFile\", \"arguments\": {\"path\": \"<unread path>\"}}`) to inspect its exact contract before proposing a patch, " &
      "or if you have already read every required dependency, call `recordPatchProposal` with `declaredFiles`, `rationale`, and `edits`." &
      jsonFormatReminder
    elif "readWorktreeFile" in toolNames:
      "If the diagnostic and loaded file(s) already establish the root cause, call `recordPatchProposal` NOW with `declaredFiles`, `rationale`, and " &
      "`edits: [{\"filePath\": \"<modifiable path>\", \"oldText\": \"<raw lines without line numbers>\", \"newText\": \"<replacement lines>\"}]`. " &
      "Only call `readWorktreeFile` if you genuinely need an unread file (" & invState.unreadReadable.join(", ") & ")." &
      jsonFormatReminder
    else:
      "All relevant files and diagnostics are loaded below. Call tool `recordPatchProposal` NOW with `declaredFiles`, `rationale`, and " &
      "`edits: [{\"filePath\": \"<modifiable path>\", \"oldText\": \"<raw lines without line numbers>\", \"newText\": \"<replacement lines>\"}]`." &
      jsonFormatReminder

  let directiveStr = formatRepairPrefix & coreDirectiveStr

  var searchPaths = mandate.modifiableFiles
  for rf in readRelPaths:
    if rf notin searchPaths:
      searchPaths.add(rf)

  # Cross-session experience (variant C): flat cards from verified earlier trials of THIS repository.
  # Visibility (mandate scope) and applicability (file revisions + validation command digests) are
  # re-evaluated live at every decision projection — never cached across decisions of a session.
  # Current cards are pinned for explicit read. The `experience` scope is admitted for those pin
  # reads when at least one card is retained, but is excluded from generic assembler search so a
  # previously projected card left out of the current selection cannot re-enter via the session store.
  var requestScopes = @["modifiable", "readable", "diagnostic"]
  var searchExcludedScopes: seq[string] = @[]
  if policy.experienceDir.len > 0 and mandate.repoPath.len > 0:
    var liveCards: seq[RetrievedCard] = @[]
    try:
      let repoId = experienceRepoId(resolveCanonicalGitCommonDir(mandate.repoPath))
      let authPaths = codeZeroExperiencePaths(mandate)
      let currentFiles = codeZeroCurrentFileRevisions(mandate)
      let currentCommands = codeZeroCurrentCommandDigests(mandate)
      let es = openExperienceStore(policy.experienceDir, repoId)
      try:
        let rawRetrieved = es.retrieveExperience(
          repoId = repoId,
          exactPaths = authPaths,
          errorSignals = errorSignals,
          lexicalTerms = "",
          currentFiles = currentFiles,
          limit = 3,
          currentCommands = currentCommands,
          allowedFiles = authPaths,
          allowedPrefixes = mandate.readablePrefixes,
          enforceMandate = true
        )
        for rc in rawRetrieved:
          if isCardAuthorizedByCodeZeroMandate(rc.card, mandate):
            liveCards.add(rc)
      finally:
        es.closeExperienceStore()
    except CatchableError:
      liveCards = @[]
    for rc in liveCards:
      let text = renderCardForContext(rc)
      let meta = policy.contextStore.putFragment(
        fragmentId = "exp:" & rc.card.cardId,
        sourceUri = "experience/" & rc.card.cardId,
        revision = computeDiagnosticCaptureRevision(text),
        scope = ExperienceScope,
        content = text,
        sourceKind = eskDocument,
        ledger = policy.evidenceLedger,
        session = policy.session
      )
      pinned.add(PinnedFragmentRequest(
        fragmentId: meta.fragmentId, revision: meta.revision, startLine: 1, maxLines: 0,
        reason: "experience_card_" & toLowerAscii($rc.assessment.status), allowHistorical: false
      ))
    if liveCards.len > 0:
      requestScopes.add(ExperienceScope)
      # Pin-only: keep `experience` readable for the retained cards above, never for generic search.
      searchExcludedScopes.add(ExperienceScope)
    # Empty selection: do not admit `experience` at all — no pin, no search, no projection.

  return DecisionContextRequest(
    decisionId: "cz_propose_" & $view.budget.inferenceAttempts,
    purpose: purposeStr,
    mode: modeVal,
    stepName: "propose_patch",
    systemRoleInstruction:
      "You are Code Zero, a local console programming agent operating under strict mandate. " &
      "Diagnose the reproduced defect from the supplied versioned evidence and propose a minimal verified fix. " &
      "OUTPUT FORMAT CONTRACT: Every response MUST be strictly a single tool call (`{\"name\": \"<toolName>\", \"arguments\": {...}}` or native `tool_calls`) with ZERO markdown prose or fenced code/diff blocks.",
    decisionDirective: directiveStr,
    continuity: continuity,
    allowedScopes: requestScopes,
    searchExcludedScopes: searchExcludedScopes,
    forbiddenDataSubjects: @[],
    relevantToolNames: toolNames,
    pinnedFragments: pinned,
    searchQuery: ContextSearchQuery(
      exactPaths: searchPaths,
      errorSignals: errorSignals,
      lexicalTerms: effGoal & " " & revFeedback,
      includeHistoricalRevisions: false,
      limit: 8
    ),
    maxContextTokens: policy.maxContextTokens,
    reservedOutputTokens: 0,
    store: policy.contextStore,
    ledger: policy.evidenceLedger
  )

proc ensurePolicyContextInitialized(policy: CodeZeroPolicy) =
  if policy.contextStore == nil:
    let backingStorage = if policy.session != nil: policy.session.storage else: nil
    let sid = if policy.session != nil: policy.session.sessionId else: ""
    policy.contextStore = newAutonomousContextStore(storage = backingStorage, defaultSessionId = sid)
  if policy.evidenceLedger == nil:
    policy.evidenceLedger = newEvidenceLedger()

proc recordInvestigationAttemptInContext(
  policy: CodeZeroPolicy,
  view: TaskStateView,
  att: StepAttemptRecord
): JsonNode =
  ensurePolicyContextInitialized(policy)
  let turnsUsed = view.getObservationInt("investigation_turns_used", 0) + 1
  var dupReads = view.getObservationInt("duplicate_reads_count", 0)
  var listedAlready = view.getObservationBool("listed_authorized_files", false)
  var readFiles: seq[string] = @[]
  if view.observations != nil and view.observations.hasKey("investigation_read_files") and
     view.observations["investigation_read_files"].kind == JArray:
    for item in view.observations["investigation_read_files"]:
      let s = item.getStr("")
      if s.len > 0 and s notin readFiles:
        readFiles.add(s)

  var notes: seq[string] = @[]
  if view.observations != nil and view.observations.hasKey("investigation_notes") and
     view.observations["investigation_notes"].kind == JArray:
    for item in view.observations["investigation_notes"]:
      let s = item.getStr("")
      if s.len > 0:
        notes.add(s)

  var hypCount = view.getObservationInt("hypotheses_count", 0)
  var lastFragId = ""
  var lastFragRev = ""

  try:
    let payload = parseJson(att.rawOutput)
    case att.toolName
    of "readWorktreeFile":
      let rawFp = payload{"filePath"}.getStr(payload{"path"}.getStr(""))
      let fp = if rawFp.len > 0 and not hasUnsafeRepoRelSegments(rawFp): normalizeRepoRelPath(rawFp) else: rawFp
      let rev = payload{"revision"}.getStr("v1")
      if fp.len > 0 and (fp in readFiles or isRepoPathModifiable(policy.mandate, fp)):
        inc dupReads
        notes.add("Duplicate read of already-loaded file " & fp & " — use loaded contents and proceed to unread files or recordPatchProposal.")
      elif fp.len > 0:
        readFiles.add(fp)
        notes.add("Read file " & fp & " (rev=" & rev & ", lines " & $payload{"startLine"}.getInt(1) & "-" & $payload{"endLine"}.getInt(1) & ")")
    of "listAuthorizedFiles":
      listedAlready = true
      let modArr = payload{"modifiableFiles"}
      let readArr = payload{"readableOnlyFiles"}
      let hasArt =
        att.artifactId.len > 0 and policy.contextStore.storage != nil and
        policy.contextStore.storage.hasArtifact(att.artifactId)
      let rawBytes =
        if hasArt: policy.contextStore.storage.getArtifactRaw(att.artifactId)
        else: pretty(payload)
      let meta = policy.contextStore.putFragment(
        fragmentId = "tool:listAuthorizedFiles",
        sourceUri = "worktree/authorized_files",
        revision = computeDiagnosticCaptureRevision(rawBytes),
        scope = "readable",
        content = (if hasArt: "" else: rawBytes),
        sourceKind = eskToolOutput,
        producerActionId = att.actionId,
        artifactId = (if hasArt: att.artifactId else: ""),
        subjectRevision = view.getObservationStr("current_source_fingerprint", ""),
        ledger = policy.evidenceLedger,
        session = policy.session
      )
      lastFragId = meta.fragmentId
      lastFragRev = meta.revision
      notes.add(
        "Listed authorized files (modifiable=" & $(if modArr != nil and modArr.kind == JArray: modArr.len else: 0) &
        ", readableOnly=" & $(if readArr != nil and readArr.kind == JArray: readArr.len else: 0) & ")"
      )
    of "searchWorktree":
      let pat = payload{"query"}.getStr(payload{"pattern"}.getStr(""))
      let hasArt =
        att.artifactId.len > 0 and policy.contextStore.storage != nil and
        policy.contextStore.storage.hasArtifact(att.artifactId)
      let rawBytes =
        if hasArt: policy.contextStore.storage.getArtifactRaw(att.artifactId)
        else: pretty(payload)
      let meta = policy.contextStore.putFragment(
        fragmentId = "tool:searchWorktree:" & $turnsUsed,
        sourceUri = "search/" & (if pat.strip().len > 0: pat.strip() else: "query"),
        revision = computeDiagnosticCaptureRevision(rawBytes),
        scope = "readable",
        content = (if hasArt: "" else: rawBytes),
        sourceKind = eskToolOutput,
        producerActionId = att.actionId,
        artifactId = (if hasArt: att.artifactId else: ""),
        subjectRevision = view.getObservationStr("current_source_fingerprint", ""),
        ledger = policy.evidenceLedger,
        session = policy.session
      )
      lastFragId = meta.fragmentId
      lastFragRev = meta.revision
      notes.add("Searched worktree for '" & pat & "' (matches=" & $payload{"hitCount"}.getInt(payload{"matchCount"}.getInt(0)) & ")")
    of "read_context_fragment":
      let fid = payload{"fragmentId"}.getStr("")
      let frev = payload{"revision"}.getStr("v1")
      let contentText = payload{"content"}.getStr(att.rawOutput)
      let meta = policy.contextStore.putFragment(
        fragmentId = "tool:fragment_slice:" & $turnsUsed,
        sourceUri = "tool/fragment_slice/" & $turnsUsed,
        revision = computeDiagnosticCaptureRevision(contentText),
        scope = "diagnostic",
        content = contentText,
        sourceKind = eskToolOutput,
        producerActionId = att.actionId,
        artifactId = "",
        subjectRevision = frev,
        ledger = policy.evidenceLedger,
        session = policy.session
      )
      lastFragId = meta.fragmentId
      lastFragRev = meta.revision
      notes.add("Read context fragment '" & fid & "' lines " & $payload{"startLine"}.getInt(1) & "-" & $payload{"endLine"}.getInt(1))
    of "recordHypothesis":
      inc hypCount
      let hypId = payload{"hypothesisId"}.getStr("hyp_" & $hypCount)
      let stmt = payload{"statement"}.getStr("")
      let meta = policy.contextStore.putFragment(
        fragmentId = "hyp:" & hypId,
        sourceUri = "hypothesis/" & hypId,
        revision = "v" & $hypCount,
        scope = "diagnostic",
        content = "Hypothesis (" & hypId & "): " & stmt,
        sourceKind = eskSummary,
        producerActionId = att.actionId,
        ledger = policy.evidenceLedger,
        session = policy.session
      )
      lastFragId = meta.fragmentId
      lastFragRev = meta.revision
      notes.add("Hypothesis " & hypId & ": " & stmt)
    else:
      notes.add("Executed investigation tool '" & att.toolName & "'")
  except CatchableError:
    notes.add("Executed investigation tool '" & att.toolName & "'")

  var rfArr = newJArray()
  for rf in readFiles:
    rfArr.add(%rf)
  var notesArr = newJArray()
  for n in notes:
    notesArr.add(%n)

  result = %*{
    "investigation_turns_used": turnsUsed,
    "duplicate_reads_count": dupReads,
    "listed_authorized_files": listedAlready,
    "investigation_read_files": rfArr,
    "investigation_notes": notesArr,
    "hypotheses_count": hypCount,
    "last_investigation_tool": att.toolName,
    "last_investigation_fragment_id": lastFragId,
    "last_investigation_fragment_rev": lastFragRev,
    "blocking_denial_notice": ""
  }

proc buildProposeInferenceDecision(
  policy: CodeZeroPolicy,
  view: TaskStateView
): PolicyDecision =
  if policy.promptMode == czpmLegacyRawPromptV0:
    let invState = computeProposalInvestigationState(policy.mandate, view)
    let stepTools = selectProposalStepTools(
      policy = policy,
      view = view,
      unreadReadable = invState.unreadReadable,
      hasMultiPageDiagnostic = false
    )
    let promptStr =
      if policy.mandate.worktreePath.len > 0:
        buildProposalPrompt(policy.mandate, view, enableInvestigationLoop = policy.enableInvestigationLoop)
      else:
        "Goal: " & view.goal & "\nDiagnostic: " & view.getObservationStr("reproduction_diagnostic", "") &
        "\nCall `recordPatchProposal` with a unified diff fixing the reproduced defect within mandate."
    return decideRequestInference(
      stepName = "propose_patch",
      prompt = promptStr,
      policyId = policy.id,
      relevantToolNames = stepTools
    )
  else:
    let ctxReq = buildCodeZeroProposalContext(policy, view)
    return decideRequestDecisionContext(
      stepName = "propose_patch",
      contextReq = ctxReq,
      policyId = policy.id
    )

proc checkRemainingBudgetForInference(
  view: TaskStateView,
  minRemainingSteps: int = 6,
  minRemainingTools: int = 5
): tuple[ok: bool, code: string, reason: string] =
  if view.budget.maxInferences > 0 and view.budget.inferenceAttempts >= view.budget.maxInferences:
    return (
      false,
      "inference_budget_exhausted",
      "Inference budget exhausted (" & $view.budget.inferenceAttempts & "/" & $view.budget.maxInferences & ") while investigating/revising."
    )
  if view.budget.maxTotalTokens > 0 and view.budget.tokensUsed.totalTokens >= view.budget.maxTotalTokens:
    return (
      false,
      "token_budget_exhausted",
      "Token budget exhausted (" & $view.budget.tokensUsed.totalTokens & "/" & $view.budget.maxTotalTokens & ") while investigating/revising."
    )
  if view.budget.stepsUsed + minRemainingSteps > view.budget.maxSteps:
    return (
      false,
      "step_budget_exhausted",
      "Insufficient remaining step budget (" & $view.budget.stepsUsed & "/" & $view.budget.maxSteps &
        ") to complete proposal, application, and validation."
    )
  if view.budget.maxToolCalls > 0 and view.budget.toolCallsUsed + minRemainingTools > view.budget.maxToolCalls:
    return (
      false,
      "tool_budget_exhausted",
      "Insufficient remaining tool-call budget (" & $view.budget.toolCallsUsed & "/" & $view.budget.maxToolCalls &
        ") to complete proposal, application, and validation."
    )
  return (true, "", "")

proc newCodeZeroPolicy*(
  useLlmForProposal: bool,
  mandate: CodeZeroMandate = CodeZeroMandate(),
  id: string = "",
  promptMode: CodeZeroPromptMode = czpmUnifiedContextV1,
  enableInvestigationLoop: bool = false,
  enableRevisionLoop: bool = false,
  maxInvestigationTurns: int = 6,
  maxPatchAttempts: int = 2,
  contextStore: ContextFragmentStore = nil,
  evidenceLedger: EvidenceLedger = nil,
  session: Session = nil,
  maxContextTokens: int = 0,
  experienceDir: string = ""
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
    enableInvestigationLoop: enableInvestigationLoop,
    enableRevisionLoop: enableRevisionLoop,
    maxInvestigationTurns: (if maxInvestigationTurns > 0: maxInvestigationTurns else: 6),
    maxPatchAttempts: (if maxPatchAttempts > 0: maxPatchAttempts else: 2),
    contextStore: contextStore,
    evidenceLedger: evidenceLedger,
    session: session,
    maxContextTokens: maxContextTokens,
    experienceDir: experienceDir
  )

method decide*(policy: CodeZeroPolicy, procedure: Procedure, view: TaskStateView): PolicyDecision =
  ## Unified policy for Code Zero (v0 & v1):
  ## 1. Handles intermediate investigation / missing-proof / denied turns on `propose_patch`
  ##    and revisable `apply_patch` rejections before running `pdkVerifyResult`.
  ## 2. Verifies any pending unverified step execution (`pdkVerifyResult`).
  ## 3. Executes `prepare_worktree`, `reproduce_defect`, and (when active) `reset_for_revision`.
  ## 4. On `propose_patch`: requests model inference (v0 raw prompt or v1 DecisionContext) if
  ##    `useLlmForProposal == true`, or suspends cleanly when offline.
  ## 5. Executes `apply_patch` and mandatory per-process `audit_worktree`.
  ## 6. Invalidates stale validation proofs whenever `current_source_fingerprint` diverges
  ##    from `validated_targeted_fingerprint` or `validated_suite_fingerprint`.
  ## 7. Executes `validate_targeted` + `validate_suite`; when `enableRevisionLoop == true` and
  ##    a test fails, feeds the versioned red test diagnostic back for bounded revision or
  ##    suspends explicitly when attempts/budget are exhausted!

  let effMaxInvTurns = if policy.maxInvestigationTurns > 0: policy.maxInvestigationTurns else: 6
  let effMaxPatchAttempts = if policy.maxPatchAttempts > 0: policy.maxPatchAttempts else: 2

  # 1a. Intermediate investigation tool completion on `propose_patch`
  if not view.isStepVerified("propose_patch"):
    let unvPropose = view.latestUnverifiedAttempt("propose_patch")
    if unvPropose.isSome and unvPropose.get().toolName != "recordPatchProposal":
      let att = unvPropose.get()
      if att.toolName == "requestMissingProof":
        var proofDesc = "Required evidence is inaccessible."
        var blockReason = ""
        try:
          let p = parseJson(att.rawOutput)
          proofDesc = p{"missingItem"}.getStr(p{"proofDescription"}.getStr(proofDesc))
          blockReason = p{"reason"}.getStr(p{"blockingReason"}.getStr(""))
        except CatchableError:
          discard
        let obs = %*{
          "missing_proof_requested": true,
          "missing_proof_description": proofDesc,
          "missing_proof_reason": blockReason
        }
        let merged = mergeViewObservations(view, obs)
        var dec = decideSuspend(
          code = "missing_proof_requested",
          reason = "Agent requested inaccessible proof: " & proofDesc &
            (if blockReason.len > 0: " (" & blockReason & ")" else: ""),
          stepName = "propose_patch",
          data = merged.observations,
          policyId = policy.id,
          source = dsDeterministic
        )
        dec.invalidatedSteps = @["propose_patch"]
        dec.observations = obs
        return dec

      let invObs = recordInvestigationAttemptInContext(policy, view, att)
      let mergedView = mergeViewObservations(view, invObs)
      let turnsNow = mergedView.getObservationInt("investigation_turns_used", 0)
      if turnsNow > effMaxInvTurns:
        var dec = decideSuspend(
          code = "investigation_turns_exhausted",
          reason = "Investigation loop reached ceiling (" & $turnsNow & "/" & $effMaxInvTurns &
            " turns) before a verified patch was proposed; acquired observations preserved.",
          stepName = "propose_patch",
          data = mergedView.observations,
          policyId = policy.id,
          source = dsDeterministic
        )
        dec.invalidatedSteps = @["propose_patch"]
        dec.observations = invObs
        return dec

      let budChk = checkRemainingBudgetForInference(mergedView)
      if not budChk.ok:
        var dec = decideSuspend(
          code = budChk.code,
          reason = budChk.reason,
          stepName = "propose_patch",
          data = mergedView.observations,
          policyId = policy.id,
          source = dsDeterministic
        )
        dec.invalidatedSteps = @["propose_patch"]
        dec.observations = invObs
        return dec

      if not policy.useLlmForProposal:
        var dec = decideSuspend(
          code = "provider_unavailable_before_patch",
          reason = "Model unavailable during investigation before patch proposal; acquired observations preserved.",
          stepName = "propose_patch",
          data = mergedView.observations,
          policyId = policy.id,
          source = dsDeterministic
        )
        dec.invalidatedSteps = @["propose_patch"]
        dec.observations = invObs
        return dec

      var dec = buildProposeInferenceDecision(policy, mergedView)
      dec.invalidatedSteps = @["propose_patch"]
      dec.observations = invObs
      return dec

    # 1b. Pre-execution security / data-perimeter refusal during `propose_patch` (`allowAdaptiveDenialRecovery`)
    let lastProposeAtt = view.latestAttempt("propose_patch")
    if policy.enableInvestigationLoop and lastProposeAtt.isSome and
       lastProposeAtt.get().state == asDenied and not lastProposeAtt.get().superseded:
      let denAtt = lastProposeAtt.get()
      let prevDenials = view.getObservationInt("propose_denials_count", 0) + 1
      let turnsNow = view.getObservationInt("investigation_turns_used", 0) + 1
      let denReason =
        if denAtt.denial.isSome: denAtt.denial.get().reason
        else: denAtt.rawOutput
      let denObs = %*{
        "propose_denials_count": prevDenials,
        "investigation_turns_used": turnsNow,
        "blocking_denial_notice":
          "Previous action '" & denAtt.toolName & "' was denied by mandate (" & denReason & "). " &
          "Use only authorized paths or call `requestMissingProof` if essential evidence is inaccessible."
      }
      let mergedView = mergeViewObservations(view, denObs)
      let budChk = checkRemainingBudgetForInference(mergedView)
      if prevDenials >= 2 or turnsNow > effMaxInvTurns or not budChk.ok or not policy.useLlmForProposal:
        let suspCode =
          if not budChk.ok: budChk.code
          elif prevDenials >= 2: "inaccessible_evidence_denied"
          else: "investigation_turns_exhausted"
        var dec = decideSuspend(
          code = suspCode,
          reason = "Cannot proceed after mandate denial (" & denReason & "); acquired observations preserved.",
          stepName = "propose_patch",
          data = mergedView.observations,
          policyId = policy.id,
          source = dsDeterministic
        )
        dec.invalidatedSteps = @["propose_patch"]
        dec.observations = denObs
        return dec

      var dec = buildProposeInferenceDecision(policy, mergedView)
      dec.invalidatedSteps = @["propose_patch"]
      dec.observations = denObs
      return dec

  # 1c. Revisable `apply_patch` failure when `enableRevisionLoop` is active (before `stepApply.verify` fails hard)
  if policy.enableRevisionLoop and policy.useLlmForProposal and not view.isStepVerified("apply_patch"):
    let unvApply = view.latestUnverifiedAttempt("apply_patch")
    if unvApply.isSome:
      try:
        let payload = parseJson(unvApply.get().rawOutput)
        if not payload{"applied"}.getBool(false):
          let verdictStr = payload{"verdict"}.getStr("")
          let reasonStr = payload{"reason"}.getStr("Patch did not apply cleanly.")
          if verdictStr in [$pvkUnapplicable, $pvkAmbiguousFormat]:
            ensurePolicyContextInitialized(policy)
            let proposalsUsed = max(1, view.getObservationInt("patch_proposals_count", 1))
            let synthHint = view.getObservationStr("proposal_synthesis_note", "")
            let feedback =
              "Patch attempt #" & $proposalsUsed & " was rejected before modifying worktree (" &
              verdictStr & "): " & reasonStr &
              (if synthHint.len > 0: " [" & synthHint & "]" else: "")
            var priorArr = newJArray()
            if view.observations != nil and view.observations.hasKey("prior_failed_attempts") and
               view.observations["prior_failed_attempts"].kind == JArray:
              for it in view.observations["prior_failed_attempts"]:
                priorArr.add(it)
            priorArr.add(%feedback)
            let applyFp = view.getObservationStr("current_source_fingerprint", "base")
            let prevPropRelApply = view.getObservationStr("proposal_rel_path", "")
            let prevDiffApply =
              if prevPropRelApply.len > 0 and fileExists(policy.mandate.runDir / prevPropRelApply):
                readFile(policy.mandate.runDir / prevPropRelApply)
              else:
                ""
            let rejBody =
              "# Historical unapplicable patch from attempt #" & $proposalsUsed &
              " (against baseSourceFingerprint=" & applyFp & "):\n" &
              (if prevDiffApply.strip().len > 0: compactRejectedDiffSummary(prevDiffApply)
               else: "(empty or zero-change diff rejected before modifying worktree)")
            let rejMeta = policy.contextStore.putFragment(
              fragmentId = "patch:rejected_attempt_" & $proposalsUsed,
              sourceUri = "diagnostic/rejected_patch_history",
              revision = computeDiagnosticCaptureRevision(rejBody),
              scope = "diagnostic",
              content = rejBody,
              sourceKind = eskToolOutput,
              producerActionId = unvApply.get().actionId,
              subjectRevision = applyFp,
              ledger = policy.evidenceLedger,
              session = policy.session
            )
            let rejPatchIdApply = rejMeta.fragmentId
            let rejPatchRevApply = rejMeta.revision

            let diagMeta = policy.contextStore.putFragment(
              fragmentId = "diag:apply_failure_" & $proposalsUsed,
              sourceUri = "diagnostic/apply_failure_" & $proposalsUsed,
              revision = computeDiagnosticCaptureRevision(feedback),
              scope = "diagnostic",
              content = feedback,
              sourceKind = eskDiagnosticLog,
              producerActionId = unvApply.get().actionId,
              subjectRevision = applyFp,
              ledger = policy.evidenceLedger,
              session = policy.session
            )
            let revObs = %*{
              "revision_round": proposalsUsed,
              "last_revision_feedback": feedback,
              "prior_failed_attempts": priorArr,
              "last_failed_validation_fragment_id": diagMeta.fragmentId,
              "last_failed_validation_revision": diagMeta.revision,
              "last_rejected_patch_fragment_id": rejPatchIdApply,
              "last_rejected_patch_revision": rejPatchRevApply,
              "last_failed_tested_fingerprint": applyFp
            }
            let mergedView = mergeViewObservations(view, revObs)
            let budChk = checkRemainingBudgetForInference(mergedView)
            if proposalsUsed >= effMaxPatchAttempts or not budChk.ok:
              var dec = decideSuspend(
                code = (if not budChk.ok: budChk.code else: "repeated_patch_apply_failure"),
                reason = feedback & " (attempts=" & $proposalsUsed & "/" & $effMaxPatchAttempts & ").",
                stepName = "apply_patch",
                inputRef = view.getObservationStr("proposal_rel_path", ""),
                data = mergedView.observations,
                policyId = policy.id,
                source = dsDeterministic
              )
              dec.invalidatedSteps = @["apply_patch"]
              dec.observations = revObs
              return dec

            var dec = buildProposeInferenceDecision(policy, mergedView)
            dec.invalidatedSteps = @["propose_patch", "apply_patch"]
            dec.observations = revObs
            return dec
      except CatchableError:
        discard

  # 2. Verify any newly completed step attempt before deciding the next step
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and view.latestUnverifiedAttempt(step.name).isSome:
      return decideVerifyResult(step.name, policyId = policy.id, source = dsDeterministic)

  # 3. Pre-patch deterministic setup, reproduction & worktree reset for revision
  for stepName in ["prepare_worktree", "reproduce_defect"]:
    if not view.isStepVerified(stepName):
      let step = procedure.findStep(stepName).get()
      return decideExecuteTool(
        step.proposeAction(view),
        policyId = policy.id,
        source = dsDeterministic
      )

  if view.getObservationBool("revision_reset_pending", false) and not view.isStepVerified("reset_for_revision"):
    let step = procedure.findStep("reset_for_revision").get()
    return decideExecuteTool(
      step.proposeAction(view),
      policyId = policy.id,
      source = dsDeterministic
    )

  # 4. Patch proposal (`propose_patch`)
  if not view.isStepVerified("propose_patch"):
    if policy.useLlmForProposal:
      let budChk = checkRemainingBudgetForInference(view, minRemainingSteps = 5, minRemainingTools = 4)
      if not budChk.ok and (policy.enableInvestigationLoop or policy.enableRevisionLoop):
        return decideSuspend(
          code = budChk.code,
          reason = budChk.reason,
          stepName = "propose_patch",
          data = view.observations,
          policyId = policy.id,
          source = dsDeterministic
        )
      return buildProposeInferenceDecision(policy, view)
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

  # 5. Patch application (`apply_patch`)
  if not view.isStepVerified("apply_patch"):
    let step = procedure.findStep("apply_patch").get()
    return decideExecuteTool(
      step.proposeAction(view),
      policyId = policy.id,
      source = dsDeterministic
    )

  # 6. Mandatory worktree audit per OS process (both fresh post-apply AND resumed process!)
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

  # 7. Stale-proof check: compare `current_source_fingerprint` against validated fingerprints!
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

  # 8. Run `validate_targeted` & `validate_suite`
  for stepName in ["validate_targeted", "validate_suite"]:
    if not view.isStepVerified(stepName):
      let step = procedure.findStep(stepName).get()
      return decideExecuteTool(
        step.proposeAction(view),
        policyId = policy.id,
        source = dsDeterministic
      )

  # 9. Post-validation bounded revision loop (`enableRevisionLoop == true` when model is active)
  if policy.enableRevisionLoop and policy.useLlmForProposal and not view.isStepVerified("deliver_report"):
    let targetedPassed = view.getObservationBool("targeted_validation_passed", false)
    let suitePassed = view.getObservationBool("suite_validation_passed", false)
    if not targetedPassed or not suitePassed:
      ensurePolicyContextInitialized(policy)
      let proposalsUsed = max(1, view.getObservationInt("patch_proposals_count", 1))
      let testedFp = view.getObservationStr("validated_suite_fingerprint", curFp)
      var failLines: seq[string] = @[]
      var primaryFailArtId = ""
      var primaryFailLogRel = ""

      if view.observations != nil and view.observations.hasKey("targeted_validation_record"):
        let tr = validationEvidenceFromJson(view.observations["targeted_validation_record"])
        if not tr.passed:
          primaryFailArtId = tr.artifactId
          primaryFailLogRel = tr.logRelPath
          let fullOut =
            if tr.logRelPath.len > 0 and fileExists(policy.mandate.runDir / tr.logRelPath):
              readFile(policy.mandate.runDir / tr.logRelPath)
            else:
              tr.outputExcerpt
          failLines.add(
            "[FAILED TARGETED TEST '" & tr.commandId & "' on sourceFingerprint=" & testedFp &
            ", exitCode=" & $tr.exitCode & "]\n" & fullOut
          )

      if view.observations != nil and view.observations.hasKey("suite_validation_records") and
         view.observations["suite_validation_records"].kind == JArray:
        for item in view.observations["suite_validation_records"]:
          let sr = validationEvidenceFromJson(item)
          if not sr.passed:
            if primaryFailArtId.len == 0:
              primaryFailArtId = sr.artifactId
            if primaryFailLogRel.len == 0:
              primaryFailLogRel = sr.logRelPath
            let fullOut =
              if sr.logRelPath.len > 0 and fileExists(policy.mandate.runDir / sr.logRelPath):
                readFile(policy.mandate.runDir / sr.logRelPath)
              else:
                sr.outputExcerpt
            failLines.add(
              "[FAILED REGRESSION TEST '" & sr.commandId & "' on sourceFingerprint=" & testedFp &
              ", exitCode=" & $sr.exitCode & "]\n" & fullOut
            )

      let prevProposalRel = view.getObservationStr("proposal_rel_path", "")
      let prevDiffText =
        if prevProposalRel.len > 0 and fileExists(policy.mandate.runDir / prevProposalRel):
          readFile(policy.mandate.runDir / prevProposalRel)
        else:
          ""

      let rejPatchBody =
        "# Historical patch from attempt #" & $proposalsUsed &
        " (testedSourceFingerprint=" & testedFp &
        ", now reverted so worktree matches baseCommit):\n" &
        compactRejectedDiffSummary(prevDiffText)
      let rejPatchMeta = policy.contextStore.putFragment(
        fragmentId = "patch:rejected_attempt_" & $proposalsUsed,
        sourceUri = "diagnostic/rejected_patch_history",
        revision = computeDiagnosticCaptureRevision(rejPatchBody),
        scope = "diagnostic",
        content = rejPatchBody,
        sourceKind = eskToolOutput,
        artifactId = "",
        subjectRevision = testedFp,
        ledger = policy.evidenceLedger,
        session = policy.session
      )

      let combinedRedLog =
        "Patch attempt #" & $proposalsUsed & " produced sourceFingerprint=" & testedFp &
        " and FAILED validation (worktree has now been reverted back to original baseCommit):\n" &
        failLines.join("\n\n")

      let valFragMeta = policy.contextStore.putFragment(
        fragmentId = "diag:validation_failure_" & $proposalsUsed,
        sourceUri = (if primaryFailLogRel.len > 0: primaryFailLogRel else: "validation/failure_" & $proposalsUsed),
        revision = computeDiagnosticCaptureRevision(combinedRedLog),
        scope = "diagnostic",
        content = combinedRedLog,
        sourceKind = eskTestResult,
        artifactId = "", # combinedRedLog embeds exact diff + red output
        subjectRevision = testedFp,
        ledger = policy.evidenceLedger,
        session = policy.session
      )

      # Contradict active supported hypotheses in `evidenceLedger`
      for _, conc in policy.evidenceLedger.conclusions.mpairs:
        if conc.status == csSupported:
          conc.status = csContradicted
          if valFragMeta.fragmentId notin conc.contradictionIds:
            conc.contradictionIds.add(valFragMeta.fragmentId)
          conc.invalidationReason =
            "Contradicted by red post-patch validation on fingerprint " & testedFp & "."
          conc.updatedAtMs = nowUnixMs()

      var firstErrHeadline = ""
      for fl in failLines:
        for ln in fl.splitLines():
          let t = ln.strip()
          if t.len == 0 or t.startsWith("[FAILED ") or t.startsWith("commandId:") or
             t.startsWith("commandDigest:") or t.startsWith("preSourceFingerprint:") or
             t.startsWith("postSourceFingerprint:") or t.startsWith("exitCode:") or
             t.startsWith("timedOut:") or t.startsWith("launchFailed:") or
             t.startsWith("launchError:") or t == "--- output ---":
            continue
          if "ERROR" in t or "FAILURE" in t or "DEFECT" in t or "MISMATCH" in t or
             "AssertionDefect" in t or "Error:" in t:
            firstErrHeadline = t
            break
          elif firstErrHeadline.len == 0:
            firstErrHeadline = t
        if "FAILURE" in firstErrHeadline or "ERROR" in firstErrHeadline or "DEFECT" in firstErrHeadline:
          break

      var addedLines: seq[string] = @[]
      for dl in prevDiffText.splitLines():
        if dl.startsWith("+") and not dl.startsWith("+++"):
          addedLines.add(dl[1 .. ^1].strip())
      let addedPreview =
        if addedLines.len > 0: addedLines.join(" ; ")
        else: "(see log)"

      if policy.experienceDir.len > 0:
        try:
          recordCodeZeroExperience(policy, testedFp, prevDiffText, firstErrHeadline, targetedPassed, suitePassed)
        except CatchableError as e:
          stderr.writeLine("[experience] record failed: " & e.msg)  # best-effort: never blocks the mission

      let summaryFeedback =
        "Patch attempt #" & $proposalsUsed & " on testedSourceFingerprint=" & testedFp &
        " failed validation (targetedPassed=" & $targetedPassed & ", suitePassed=" & $suitePassed & ")" &
        (if firstErrHeadline.len > 0: ": " & firstErrHeadline else: ".")

      var priorArr = newJArray()
      if view.observations != nil and view.observations.hasKey("prior_failed_attempts") and
         view.observations["prior_failed_attempts"].kind == JArray:
        for it in view.observations["prior_failed_attempts"]:
          priorArr.add(it)
      priorArr.add(%(
        "REJECTED ATTEMPT #" & $proposalsUsed & " (reverted — DO NOT repeat or try to delete these lines, edit original baseCommit instead): " &
        "tried replacement `" & addedPreview & "` -> FAILED with: " &
        (if firstErrHeadline.len > 0: firstErrHeadline else: summaryFeedback)
      ))

      let revObs = %*{
        "revision_round": proposalsUsed,
        "last_revision_feedback": summaryFeedback,
        "prior_failed_attempts": priorArr,
        "last_failed_validation_fragment_id": valFragMeta.fragmentId,
        "last_failed_validation_revision": valFragMeta.revision,
        "last_rejected_patch_fragment_id": rejPatchMeta.fragmentId,
        "last_rejected_patch_revision": rejPatchMeta.revision,
        "last_failed_tested_fingerprint": testedFp
      }
      let mergedView = mergeViewObservations(view, revObs)
      let budChk = checkRemainingBudgetForInference(mergedView, minRemainingSteps = 7, minRemainingTools = 6)

      if proposalsUsed >= effMaxPatchAttempts or not budChk.ok:
        let suspCode =
          if proposalsUsed >= effMaxPatchAttempts: "repeated_validation_failure"
          else: budChk.code
        let suspReason =
          if proposalsUsed >= effMaxPatchAttempts:
            summaryFeedback & " Reached maxPatchAttempts=" & $effMaxPatchAttempts & "; suspending with acquired diagnostics."
          else:
            summaryFeedback & " " & budChk.reason
        var dec = decideSuspend(
          code = suspCode,
          reason = suspReason,
          stepName = "validate_suite",
          inputRef = primaryFailLogRel,
          artifactId = primaryFailArtId,
          data = mergedView.observations,
          policyId = policy.id,
          source = dsDeterministic
        )
        dec.observations = revObs
        return dec

      let resetObs = %*{
        "revision_reset_pending": true,
        "revision_round": proposalsUsed,
        "last_revision_feedback": summaryFeedback,
        "prior_failed_attempts": priorArr,
        "last_failed_validation_fragment_id": valFragMeta.fragmentId,
        "last_failed_validation_revision": valFragMeta.revision,
        "last_rejected_patch_fragment_id": rejPatchMeta.fragmentId,
        "last_rejected_patch_revision": rejPatchMeta.revision,
        "last_failed_tested_fingerprint": testedFp
      }
      let resetStep = procedure.findStep("reset_for_revision").get()
      let mergedResetView = mergeViewObservations(view, resetObs)
      var dec = decideExecuteTool(
        resetStep.proposeAction(mergedResetView),
        policyId = policy.id,
        source = dsDeterministic
      )
      dec.invalidatedSteps = @[
        "propose_patch",
        "apply_patch",
        "audit_worktree",
        "validate_targeted",
        "validate_suite",
        "reset_for_revision"
      ]
      dec.observations = resetObs
      return dec

  # 10. Deliver concordant report (`deliver_report`)
  if not view.isStepVerified("deliver_report"):
    let step = procedure.findStep("deliver_report").get()
    return decideExecuteTool(
      step.proposeAction(view),
      policyId = policy.id,
      source = dsDeterministic
    )

  # 11. All steps verified on current source fingerprint -> propose completion!
  return decideProposeComplete(
    summary = "Code Zero completed with concordant diff and validation proofs on fingerprint " & curFp,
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
  ## Constructs a mandated Code Zero `Agent` backed by durable `FileStorageBackend`.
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
    defaultSystemPrompt = "Code Zero mandated local programming agent."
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
  discard getOrCreateAgentContextState(result)

  registerCodeZeroTools(result, cfg, clock = clock, crashInjection = crashInjection)

proc closeCodeZeroAgent*(agent: Agent) =
  if agent != nil:
    boundAgentClocks.del(cast[uint](agent))
    boundAgentContextStates.del(cast[uint](agent))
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
      var invReads: seq[string] = @[]
      if node.hasKey("investigationReads") and node["investigationReads"].kind == JArray:
        for r in node["investigationReads"]:
          let s = r.getStr("")
          if s.len > 0:
            invReads.add(s)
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
        patchAttemptsUsed: max(1, node{"patchAttemptsUsed"}.getInt(1)),
        investigationReads: invReads,
        hypothesesCount: node{"hypothesesCount"}.getInt(0),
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
  ## Executes a Code Zero mission from `cfg`, automatically exporting a resumable
  ## checkpoint whenever the task suspends or finishes.
  reverifyMandateActive(agent, cfg.mandate, clock = clock, subject = "runCodeZero")
  let procDef = buildCodeZeroProcedure(agent, cfg)
  let ctxState = getOrCreateAgentContextState(agent)
  let offlineFallback = newCodeZeroPolicy(
    useLlmForProposal = false,
    mandate = cfg.mandate,
    id = "codezero_offline_fallback",
    promptMode = cfg.promptMode,
    enableInvestigationLoop = cfg.enableInvestigationLoop,
    enableRevisionLoop = cfg.enableRevisionLoop,
    maxInvestigationTurns = cfg.maxInvestigationTurns,
    maxPatchAttempts = cfg.maxPatchAttempts,
    contextStore = ctxState.store,
    evidenceLedger = ctxState.ledger,
    session = agent.session,
    maxContextTokens = cfg.maxContextTokens,
    experienceDir = cfg.experienceDir
  )
  let policy: TaskPolicy =
    if agent.provider != nil and not agent.offline:
      newHybridFallbackPolicy(
        primary = newCodeZeroPolicy(
          useLlmForProposal = true,
          mandate = cfg.mandate,
          id = "codezero_llm_primary",
          promptMode = cfg.promptMode,
          enableInvestigationLoop = cfg.enableInvestigationLoop,
          enableRevisionLoop = cfg.enableRevisionLoop,
          maxInvestigationTurns = cfg.maxInvestigationTurns,
          maxPatchAttempts = cfg.maxPatchAttempts,
          contextStore = ctxState.store,
          evidenceLedger = ctxState.ledger,
          session = agent.session,
          maxContextTokens = cfg.maxContextTokens,
    experienceDir = cfg.experienceDir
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

  var execOpts = TaskExecutionOptions(
    allowAdaptiveDenialRecovery: cfg.enableInvestigationLoop,
    maxDecisionFormatRetries: 1
  )
  let usageCostsEmitter = usageCostsEmitterFromProvider(agent.provider)
  if usageCostsEmitter != nil:
    execOpts.afterPolicyDecision = usageCostsAfterPolicyDecision(usageCostsEmitter)

  let runRes = await agent.runTask(
    procedure = procDef,
    policy = policy,
    state = initState,
    fallbackPolicy = offlineFallback,
    stopAfterStep = stopAfterStep,
    options = execOpts
  )

  let cpPath = if checkpointOutPath.len > 0: checkpointOutPath else: defaultCheckpointPath(cfg)
  if runRes.state != nil:
    createDir(parentDir(cpPath))
    exportTaskCheckpoint(agent, runRes.state, cpPath)

  result = CodeZeroRunOutcome(
    taskResult: runRes,
    checkpointPath: cpPath,
    deliveryReport: loadDeliveryReportIfPresent(cfg, runRes)
  )
  if usageCostsEmitter != nil:
    var verdict = ""
    if result.deliveryReport.isSome:
      verdict = result.deliveryReport.get().businessVerdict
    discard finalizeCodeZeroUsageCosts(
      usageCostsEmitter,
      cfg,
      runRes,
      checkpointPath = cpPath,
      businessVerdict = verdict,
      sendNow = true
    )
  return result

proc resumeCodeZero*(
  agent: Agent,
  cfg: CodeZeroTaskConfig,
  checkpointPath: string = "",
  stopAfterStep: string = "",
  clock: CodeZeroClockProc = nil,
  relaunchUnresolvedFormatRetry: bool = false
): Future[CodeZeroRunOutcome] {.async.} =
  ## `relaunchUnresolvedFormatRetry` is a distinct, explicit operator action: ordinary resume always
  ## suspends when a decision-format reformulation (or its received-but-undecoded response) cannot be
  ## resolved; with `true`, the reformulation right is consumed and the decision proceeds as an ordinary
  ## call under ordinary budgets, permissions and mandate.
  ## Resumes a Code Zero mission in a (new) OS process — either from an explicit
  ## `checkpointPath` JSON file or directly from durable `FileStorageBackend` crash state —
  ## auditing the worktree, invalidating stale proofs if an authorized file changed, or
  ## suspending/requesting reconciliation on out-of-scope or indeterminate state.
  reverifyMandateActive(agent, cfg.mandate, clock = clock, subject = "resumeCodeZero")
  let procDef = buildCodeZeroProcedure(agent, cfg)
  let reg = newProcedureRegistry([procDef])
  let ctxState = getOrCreateAgentContextState(agent)

  let offlineFallback = newCodeZeroPolicy(
    useLlmForProposal = false,
    mandate = cfg.mandate,
    id = "codezero_offline_resume",
    promptMode = cfg.promptMode,
    enableInvestigationLoop = cfg.enableInvestigationLoop,
    enableRevisionLoop = cfg.enableRevisionLoop,
    maxInvestigationTurns = cfg.maxInvestigationTurns,
    maxPatchAttempts = cfg.maxPatchAttempts,
    contextStore = ctxState.store,
    evidenceLedger = ctxState.ledger,
    session = agent.session,
    maxContextTokens = cfg.maxContextTokens,
    experienceDir = cfg.experienceDir
  )
  let resumePolicy: TaskPolicy =
    if agent.provider != nil and not agent.offline:
      newHybridFallbackPolicy(
        primary = newCodeZeroPolicy(
          useLlmForProposal = true,
          mandate = cfg.mandate,
          id = "codezero_llm_resume",
          promptMode = cfg.promptMode,
          enableInvestigationLoop = cfg.enableInvestigationLoop,
          enableRevisionLoop = cfg.enableRevisionLoop,
          maxInvestigationTurns = cfg.maxInvestigationTurns,
          maxPatchAttempts = cfg.maxPatchAttempts,
          contextStore = ctxState.store,
          evidenceLedger = ctxState.ledger,
          session = agent.session,
          maxContextTokens = cfg.maxContextTokens,
    experienceDir = cfg.experienceDir
        ),
        fallback = offlineFallback,
        id = "codezero_hybrid_resume"
      )
    else:
      offlineFallback

  var execOpts = TaskExecutionOptions(
    allowAdaptiveDenialRecovery: cfg.enableInvestigationLoop,
    maxDecisionFormatRetries: 1,
    relaunchUnresolvedFormatRetry: relaunchUnresolvedFormatRetry
  )
  let usageCostsEmitter = usageCostsEmitterFromProvider(agent.provider)
  if usageCostsEmitter != nil:
    execOpts.afterPolicyDecision = usageCostsAfterPolicyDecision(usageCostsEmitter)

  let effCp = if checkpointPath.len > 0: checkpointPath else: defaultCheckpointPath(cfg)
  var runRes: TaskRunResult
  if fileExists(effCp):
    runRes = await agent.resumeFromCheckpoint(
      checkpointPath = effCp,
      procedures = reg,
      resumeBaseDir = cfg.mandate.runDir,
      policy = resumePolicy,
      fallbackPolicy = offlineFallback,
      stopAfterStep = stopAfterStep,
      options = execOpts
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
      stopAfterStep = stopAfterStep,
      options = execOpts
    )

  if runRes.state != nil:
    createDir(parentDir(effCp))
    exportTaskCheckpoint(agent, runRes.state, effCp)

  result = CodeZeroRunOutcome(
    taskResult: runRes,
    checkpointPath: effCp,
    deliveryReport: loadDeliveryReportIfPresent(cfg, runRes)
  )
  if usageCostsEmitter != nil:
    var verdict = ""
    if result.deliveryReport.isSome:
      verdict = result.deliveryReport.get().businessVerdict
    discard finalizeCodeZeroUsageCosts(
      usageCostsEmitter,
      cfg,
      runRes,
      checkpointPath = effCp,
      businessVerdict = verdict,
      sendNow = true
    )
  return result
