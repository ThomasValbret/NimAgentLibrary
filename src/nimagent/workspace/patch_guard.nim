## nimagent/workspace/patch_guard - Strict Lot 1 Unified Diff Perimeter & Profile Guard
## ====================================================================================
## Inspects the REAL paths and operations encoded in raw unified diff bytes (ignoring
## any model-supplied path claims):
## - Accepts ONLY pure content hunks on regular text files (`100644`) already tracked
##   at `baseCommit` and explicitly listed in `modifiableFiles`.
## - Rejects (`pvkForbiddenTarget`) out-of-scope paths, path traversals (`..`), absolute
##   paths, symlinks (target or any ancestor directory), and untracked files.
## - Rejects (`pvkUnsupportedProfile`) renames, copies, file creations/deletions,
##   permission/mode changes, binary diffs, and submodules.
## - Classifies malformed or ambiguous diffs as `pvkAmbiguousFormat` so the caller
##   suspends (`tosSuspended`) with zero bytes written.
## - Runs `git apply --check -` on the exact in-memory patch bytes ONLY after perimeter
##   and profile validation succeed.

import std/[os, strutils, sets, options]
import ../utils/platform
when NimAgentPlatformPosix:
  import std/posix
import ../utils/digest
import ./types
import ./fingerprint

proc parseHunkCounts(header: string): tuple[ok: bool, oldCount: int, newCount: int] =
  ## Parses `@@ -oldStart[,oldCount] +newStart[,newCount] @@...` strictly.
  if not header.startsWith("@@ -"):
    return (false, 0, 0)
  let closeIdx = header.find(" @@", 4)
  if closeIdx < 0:
    return (false, 0, 0)
  let rangeSpec = header[3 ..< closeIdx].strip()
  let parts = rangeSpec.split(' ')
  if parts.len != 2 or not parts[0].startsWith("-") or not parts[1].startsWith("+"):
    return (false, 0, 0)

  proc parseSide(spec: string): tuple[ok: bool, count: int] =
    let body = spec[1 .. ^1]
    let comma = body.find(',')
    try:
      if comma < 0:
        discard parseInt(body)
        return (true, 1)
      else:
        discard parseInt(body[0 ..< comma])
        let c = parseInt(body[comma + 1 .. ^1])
        if c < 0:
          return (false, 0)
        return (true, c)
    except ValueError:
      return (false, 0)

  let oldSide = parseSide(parts[0])
  let newSide = parseSide(parts[1])
  if not oldSide.ok or not newSide.ok:
    return (false, 0, 0)
  return (true, oldSide.count, newSide.count)

proc hasSymlinkAlongRelPath*(worktreePath: string, relPath: string): bool =
  ## Checks every path component of `relPath` inside `worktreePath` for symbolic links
  ## without following symlinks.
  if symlinkExists(worktreePath):
    return true
  var cur = worktreePath
  for seg in relPath.split('/'):
    if seg.len == 0 or seg == ".":
      continue
    cur = cur / seg
    if symlinkExists(cur):
      return true
  return false

proc lookupBaseTreeMode*(worktreePath: string, baseCommit: string, relPath: string): tuple[tracked: bool, mode: string] =
  let res = runGit(worktreePath, ["ls-tree", "-z", baseCommit, "--", relPath])
  if res.launchFailed or res.timedOut or res.exitCode != 0:
    return (false, "")
  for chunk in res.output.split('\0'):
    if chunk.len == 0:
      continue
    let tabIdx = chunk.find('\t')
    if tabIdx <= 0:
      continue
    let pathPart = normalizeRepoRelPath(chunk[tabIdx + 1 .. ^1])
    if pathPart == relPath:
      let meta = chunk[0 ..< tabIdx].splitWhitespace()
      if meta.len >= 1:
        return (true, meta[0])
  return (false, "")

proc inspectUnifiedPatch*(
  rawPatch: string,
  worktreePath: string,
  baseCommit: string,
  modifiableFiles: openArray[string],
  allowContentCRLF: bool = false
): PatchInspectionResult =
  ## Validates `rawPatch` strictly against the Lot 1 patch profile and mandate perimeter.
  let digest = sha256Hex(rawPatch)
  let byteLen = rawPatch.len

  proc verdict(v: PatchVerdictKind, code, reason: string, paths: seq[string] = @[]): PatchInspectionResult =
    PatchInspectionResult(
      verdict: v,
      code: code,
      reason: reason,
      touchedPaths: paths,
      patchSha256: digest,
      patchByteLen: byteLen
    )

  if rawPatch.strip().len == 0:
    return verdict(pvkAmbiguousFormat, "empty_patch", "Proposed patch is empty or whitespace-only.")

  if '\0' in rawPatch:
    return verdict(pvkUnsupportedProfile, "binary_patch_out_of_profile", "Proposed patch contains NUL bytes (binary content).")

  # Normalize CRLF only for line tokenization if no CR tricks exist; reject bare CR or CRLF ambiguity!
  if '\r' in rawPatch and not allowContentCRLF:
    return verdict(pvkAmbiguousFormat, "ambiguous_crlf_line_endings", "Patch contains CR characters; Lot 1 requires canonical LF unified diffs.")

  if not rawPatch.endsWith("\n"):
    return verdict(pvkAmbiguousFormat, "missing_trailing_newline", "Unified diff is truncated or missing trailing LF newline.")

  var lines = rawPatch.split('\n')
  # Drop the single trailing empty string after the final '\n'
  if lines.len > 0 and lines[^1].len == 0:
    lines.setLen(lines.len - 1)

  if lines.len == 0 or not lines[0].startsWith("diff --git "):
    return verdict(
      pvkAmbiguousFormat,
      "missing_git_diff_header",
      "Unified diff must begin directly with an explicit 'diff --git a/<path> b/<path>' header."
    )

  if allowContentCRLF:
    var inHunk = false
    for line in lines:
      if line.startsWith("diff --git "): inHunk = false
      if line.startsWith("@@ "): inHunk = true
      if '\r' in line and not (inHunk and line[0] in {' ', '+', '-'} and
          line.find('\r') == line.high):
        return verdict(pvkAmbiguousFormat, "ambiguous_crlf_line_endings", "CR outside hunk content")

  var touchedOrdered: seq[string] = @[]
  var touchedSeen = initHashSet[string]()

  var idx = 0
  while idx < lines.len:
    let headerLine = lines[idx]
    if not headerLine.startsWith("diff --git "):
      return verdict(
        pvkAmbiguousFormat,
        "unexpected_top_level_line",
        "Unexpected line outside diff block at line " & $(idx + 1) & ": " & headerLine
      )

    let rest = headerLine["diff --git ".len .. ^1]
    if '"' in rest or '\t' in rest:
      return verdict(
        pvkAmbiguousFormat,
        "quoted_or_tab_path_ambiguous",
        "Quoted or tab-escaped paths in diff header are ambiguous: " & headerLine
      )
    if not rest.startsWith("a/"):
      return verdict(
        pvkAmbiguousFormat,
        "non_standard_diff_prefix",
        "Diff header must use standard 'a/<path> b/<path>' prefixes: " & headerLine
      )

    # Scan ahead in metadata lines first so explicit git rename/copy/mode/new/delete headers
    # are classified deterministically even before splitting `a/... b/...`.
    var scanIdx = idx + 1
    while scanIdx < lines.len and not lines[scanIdx].startsWith("diff --git ") and not lines[scanIdx].startsWith("@@ "):
      let ml = lines[scanIdx]
      if ml.startsWith("old mode ") or ml.startsWith("new mode "):
        return verdict(pvkUnsupportedProfile, "mode_change_out_of_profile", "File mode change is forbidden in Lot 1: " & ml)
      if ml.startsWith("new file mode "):
        return verdict(pvkUnsupportedProfile, "new_file_out_of_profile", "Creating new files is forbidden in Lot 1: " & ml)
      if ml.startsWith("deleted file mode "):
        return verdict(pvkUnsupportedProfile, "delete_file_out_of_profile", "Deleting files is forbidden in Lot 1: " & ml)
      if ml.startsWith("rename from ") or ml.startsWith("rename to ") or
         ml.startsWith("similarity index ") or ml.startsWith("dissimilarity index "):
        return verdict(pvkUnsupportedProfile, "rename_out_of_profile", "File rename is forbidden in Lot 1: " & ml)
      if ml.startsWith("copy from ") or ml.startsWith("copy to "):
        return verdict(pvkUnsupportedProfile, "copy_out_of_profile", "File copy is forbidden in Lot 1: " & ml)
      if ml.startsWith("GIT binary patch") or ml.startsWith("Binary files "):
        return verdict(pvkUnsupportedProfile, "binary_patch_out_of_profile", "Binary patch is forbidden in Lot 1.")
      inc scanIdx

    # Unambiguously split `a/<old> b/<new>`: count occurrences of `" b/"`
    var splitPositions: seq[int] = @[]
    var searchPos = 2
    while true:
      let found = rest.find(" b/", searchPos)
      if found < 0:
        break
      splitPositions.add(found)
      searchPos = found + 3

    if splitPositions.len != 1:
      return verdict(
        pvkAmbiguousFormat,
        "ambiguous_git_header_paths",
        "Cannot unambiguously parse old/new paths from header: " & headerLine
      )

    let sepPos = splitPositions[0]
    let gitOldRaw = rest[2 ..< sepPos]
    let gitNewRaw = rest[sepPos + 3 .. ^1]

    if hasUnsafeRepoRelSegments(gitOldRaw) or hasUnsafeRepoRelSegments(gitNewRaw):
      return verdict(
        pvkForbiddenTarget,
        "path_traversal_forbidden",
        "Diff header contains unsafe or traversal path segment: " & headerLine,
        @[gitOldRaw, gitNewRaw]
      )

    let gitOld = normalizeRepoRelPath(gitOldRaw)
    let gitNew = normalizeRepoRelPath(gitNewRaw)
    if gitOld != gitNew:
      return verdict(
        pvkUnsupportedProfile,
        "rename_out_of_profile",
        "Diff header changes path from '" & gitOld & "' to '" & gitNew & "' (rename forbidden).",
        @[gitOld, gitNew]
      )

    inc idx
    var sawMinus = false
    var sawPlus = false
    var minusPath = ""
    var plusPath = ""

    while idx < lines.len and not lines[idx].startsWith("@@ ") and not lines[idx].startsWith("diff --git "):
      let ml = lines[idx]
      if ml.startsWith("index "):
        let idxParts = ml["index ".len .. ^1].strip().splitWhitespace()
        if idxParts.len >= 2:
          let modeStr = idxParts[1]
          if modeStr == "120000":
            return verdict(pvkForbiddenTarget, "symlink_target_forbidden", "Patch targets a symlink mode (120000): " & gitOld, @[gitOld])
          elif modeStr == "160000":
            return verdict(pvkUnsupportedProfile, "submodule_out_of_profile", "Patch targets a gitlink/submodule (160000): " & gitOld, @[gitOld])
          elif modeStr != "100644":
            return verdict(pvkUnsupportedProfile, "mode_change_out_of_profile", "Unsupported file mode '" & modeStr & "' in index line: " & ml, @[gitOld])
      elif ml.startsWith("--- "):
        if sawMinus:
          return verdict(pvkAmbiguousFormat, "duplicate_minus_header", "Duplicate '---' line in diff block for " & gitOld)
        let spec = ml[4 .. ^1]
        if '\t' in spec or '"' in spec:
          return verdict(pvkAmbiguousFormat, "ambiguous_minus_header", "Quoted or tab metadata in '---' header: " & ml)
        if spec == "/dev/null":
          return verdict(pvkUnsupportedProfile, "new_file_out_of_profile", "New file '/dev/null' source is forbidden in Lot 1.", @[gitOld])
        if not spec.startsWith("a/"):
          return verdict(pvkAmbiguousFormat, "non_standard_minus_prefix", "'---' header must start with 'a/': " & ml)
        let rawM = spec[2 .. ^1]
        if hasUnsafeRepoRelSegments(rawM):
          return verdict(pvkForbiddenTarget, "path_traversal_forbidden", "Unsafe path in '---' header: " & rawM, @[rawM])
        minusPath = normalizeRepoRelPath(rawM)
        sawMinus = true
      elif ml.startsWith("+++ "):
        if not sawMinus or sawPlus:
          return verdict(pvkAmbiguousFormat, "misordered_plus_header", "Invalid or duplicate '+++' line in diff block for " & gitOld)
        let spec = ml[4 .. ^1]
        if '\t' in spec or '"' in spec:
          return verdict(pvkAmbiguousFormat, "ambiguous_plus_header", "Quoted or tab metadata in '+++' header: " & ml)
        if spec == "/dev/null":
          return verdict(pvkUnsupportedProfile, "delete_file_out_of_profile", "Deleted file '/dev/null' target is forbidden in Lot 1.", @[gitOld])
        if not spec.startsWith("b/"):
          return verdict(pvkAmbiguousFormat, "non_standard_plus_prefix", "'+++' header must start with 'b/': " & ml)
        let rawP = spec[2 .. ^1]
        if hasUnsafeRepoRelSegments(rawP):
          return verdict(pvkForbiddenTarget, "path_traversal_forbidden", "Unsafe path in '+++' header: " & rawP, @[rawP])
        plusPath = normalizeRepoRelPath(rawP)
        sawPlus = true
      else:
        return verdict(pvkAmbiguousFormat, "unknown_diff_metadata", "Unrecognized diff metadata header: " & ml)
      inc idx

    if not sawMinus or not sawPlus:
      return verdict(pvkAmbiguousFormat, "missing_unified_file_headers", "Diff block for '" & gitOld & "' is missing '---' or '+++' file headers.")
    if minusPath != plusPath:
      return verdict(
        pvkUnsupportedProfile,
        "rename_out_of_profile",
        "Unified headers rename '" & minusPath & "' to '" & plusPath & "'.",
        @[minusPath, plusPath]
      )
    if minusPath != gitOld:
      return verdict(
        pvkAmbiguousFormat,
        "header_path_mismatch",
        "Mismatch between 'diff --git' path ('" & gitOld & "') and '---/+++' path ('" & minusPath & "')."
      )

    if idx >= lines.len or not lines[idx].startsWith("@@ "):
      return verdict(pvkAmbiguousFormat, "missing_hunks", "Diff block for '" & gitOld & "' contains zero hunks.")

    if gitOld in touchedSeen:
      return verdict(
        pvkAmbiguousFormat,
        "duplicate_file_diff_block",
        "Patch contains multiple 'diff --git' blocks targeting the same file '" & gitOld & "'."
      )
    touchedSeen.incl(gitOld)
    touchedOrdered.add(gitOld)

    var hunkCount = 0
    while idx < lines.len and lines[idx].startsWith("@@ "):
      let hc = parseHunkCounts(lines[idx])
      if not hc.ok:
        return verdict(pvkAmbiguousFormat, "malformed_hunk_header", "Malformed hunk header: " & lines[idx])
      inc hunkCount
      inc idx

      var seenOld = 0
      var seenNew = 0
      while idx < lines.len and not lines[idx].startsWith("@@ ") and not lines[idx].startsWith("diff --git "):
        let hl = lines[idx]
        if hl.len == 0:
          return verdict(pvkAmbiguousFormat, "empty_unprefixed_hunk_line", "Empty unprefixed line inside hunk for '" & gitOld & "'.")
        if hl.startsWith("+Subproject commit ") or hl.startsWith("-Subproject commit "):
          return verdict(pvkUnsupportedProfile, "submodule_out_of_profile", "Submodule commit change forbidden in Lot 1.", @[gitOld])
        case hl[0]
        of ' ':
          inc seenOld
          inc seenNew
        of '-':
          inc seenOld
        of '+':
          inc seenNew
        of '\\':
          if hl != "\\ No newline at end of file":
            return verdict(pvkAmbiguousFormat, "invalid_backslash_hunk_line", "Unexpected backslash marker in hunk: " & hl)
        else:
          return verdict(pvkAmbiguousFormat, "invalid_hunk_line_prefix", "Invalid line prefix inside hunk: " & hl)
        inc idx

      if seenOld != hc.oldCount or seenNew != hc.newCount:
        return verdict(
          pvkAmbiguousFormat,
          "hunk_line_count_mismatch",
          "Hunk line count mismatch for '" & gitOld & "' (expected -" & $hc.oldCount & "/+" & $hc.newCount &
          ", got -" & $seenOld & "/+" & $seenNew & ")."
        )

    if hunkCount == 0:
      return verdict(pvkAmbiguousFormat, "missing_hunks", "Zero hunks parsed for '" & gitOld & "'.")

  # Now validate every real touched path against symlinks, operator mandate, Git tree & regular text file rules!
  var modifiableSet = initHashSet[string]()
  for mf in modifiableFiles:
    modifiableSet.incl(normalizeRepoRelPath(mf))

  for relPath in touchedOrdered:
    # 1. Symlink check along the real worktree path (checked even before mandate membership so symlink tricks are explicitly reported!)
    if dirExists(worktreePath) and hasSymlinkAlongRelPath(worktreePath, relPath):
      return verdict(
        pvkForbiddenTarget,
        "symlink_target_forbidden",
        "Patch touches symbolic link or symlinked directory path: " & relPath,
        touchedOrdered
      )

    # 2. Check Git tree mode at baseCommit if worktree exists (catches tracked `120000` symlinks too!)
    if dirExists(worktreePath) and baseCommit.strip().len > 0:
      let (tracked, gitMode) = lookupBaseTreeMode(worktreePath, baseCommit, relPath)
      if tracked and gitMode == "120000":
        return verdict(
          pvkForbiddenTarget,
          "symlink_target_forbidden",
          "Patch targets a tracked Git symlink (120000): " & relPath,
          touchedOrdered
        )
      if tracked and gitMode == "160000":
        return verdict(
          pvkUnsupportedProfile,
          "submodule_out_of_profile",
          "Patch targets a tracked Git submodule (160000): " & relPath,
          touchedOrdered
        )
      if tracked and gitMode != "100644":
        return verdict(
          pvkUnsupportedProfile,
          "non_regular_git_mode",
          "Patch targets tracked file '" & relPath & "' with non-100644 Git mode '" & gitMode & "'.",
          touchedOrdered
        )
      if relPath notin modifiableSet:
        return verdict(
          pvkForbiddenTarget,
          "path_outside_mandate",
          "Patch touches file '" & relPath & "' outside authorized modifiableFiles.",
          touchedOrdered
        )
      if not tracked:
        return verdict(
          pvkForbiddenTarget,
          "untracked_target_forbidden",
          "Patch targets untracked file '" & relPath & "' (not tracked at baseCommit).",
          touchedOrdered
        )
    else:
      if relPath notin modifiableSet:
        return verdict(
          pvkForbiddenTarget,
          "path_outside_mandate",
          "Patch touches file '" & relPath & "' outside authorized modifiableFiles.",
          touchedOrdered
        )

    # 3. Verify regular text file on disk inside `worktreePath`
    if dirExists(worktreePath):
      let fullPath = worktreePath / relPath
      if not fileExists(fullPath):
        return verdict(
          pvkForbiddenTarget,
          "missing_tracked_target",
          "Authorized tracked file '" & relPath & "' is missing on disk in worktree.",
          touchedOrdered
        )
      when NimAgentPlatformPosix:
        var st: Stat
        if lstat(fullPath.cstring, st) != 0 or not S_ISREG(st.st_mode):
          return verdict(
            pvkForbiddenTarget,
            "non_regular_disk_file",
            "Target '" & relPath & "' is not a regular file on disk.",
            touchedOrdered
          )
      let currentBytes = readFile(fullPath)
      if '\0' in currentBytes:
        return verdict(
          pvkUnsupportedProfile,
          "binary_target_out_of_profile",
          "Target '" & relPath & "' contains binary NUL bytes on disk.",
          touchedOrdered
        )

  return PatchInspectionResult(
    verdict: pvkValid,
    code: "ok",
    reason: "Patch complies with Lot 1 profile and operator modifiableFiles.",
    touchedPaths: touchedOrdered,
    patchSha256: digest,
    patchByteLen: byteLen
  )

proc checkPatchApplicabilityOnWorktree*(
  rawPatch: string,
  worktreePath: string
): tuple[applicable: bool, reason: string] =
  ## Runs `git -C <worktreePath> apply --check --whitespace=nowarn -` using `rawPatch`
  ## fed directly on stdin (zero temporary file TOCTOU). Must ONLY be called after
  ## `inspectUnifiedPatch` returns `pvkValid`.
  let res = runGit(
    worktreePath,
    ["apply", "--check", "--whitespace=nowarn", "-"],
    stdinData = rawPatch
  )
  if res.launchFailed:
    return (false, "git apply --check failed to launch: " & res.launchError)
  if res.timedOut:
    return (false, "git apply --check timed out.")
  if res.exitCode != 0:
    return (false, "git apply --check rejected patch: " & res.output.strip())
  return (true, "Patch applies cleanly according to git apply --check.")

proc confirmAppliedPatch*(mandate: WorkspaceMandate, patchBytes, expectedDigest,
    expectedPostFingerprint: string): Option[PatchInspectionResult] =
  ## Compare a persisted patch intent to the real worktree during reconciliation.
  ## The caller supplies the trusted digest and post-state recorded before the write.
  ## The result identifies the touched paths. The runtime owns the action transition.
  if expectedPostFingerprint.len == 0 or expectedDigest != sha256Hex(patchBytes):
    return none(PatchInspectionResult)
  let inspection = inspectUnifiedPatch(patchBytes, mandate.worktreePath,
    mandate.baseCommit, mandate.modifiableFiles)
  if inspection.verdict != pvkValid:
    return none(PatchInspectionResult)
  let snap = computeWorktreeSnapshot(mandate)
  if snap.status == wasAuthorizedModified and snap.sourceFingerprint == expectedPostFingerprint:
    return some(inspection)
  return none(PatchInspectionResult)
