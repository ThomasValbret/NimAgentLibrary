## Shared workspace read/write mandate guards, independent of the demo lifecycle.
import std/[os, strutils]
import ./types
import ./fingerprint
import ./patch_guard

proc isRepoPathModifiable*(mandate: WorkspaceMandate, relPath: string): bool =
  if hasUnsafeRepoRelSegments(relPath):
    return false
  let norm = normalizeRepoRelPath(relPath)
  for mf in mandate.modifiableFiles:
    if normalizeRepoRelPath(mf) == norm:
      return true
  return false

proc isRepoPathReadable*(
  mandate: WorkspaceMandate,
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
  mandate: WorkspaceMandate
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
