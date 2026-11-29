## Durable binding of an ordinary project session to a Git worktree.
import std/[os, json, strutils]
import ../storage/backend
import ../memory/session
import ./fingerprint

const GitForkFact* = "_nimagent.session.gitFork"

proc checkedOutRef*(root: string): string =
  let r = runGit(root, ["symbolic-ref", "-q", "HEAD"], maxOutputBytes=512, localOnly=true)
  if r.exitCode == 0 and not r.outputLimitExceeded: result = r.output.strip

proc openProjectSession*(root: string, storage: StorageBackend,
    legacyWorkspaceKey = "", legacyRepositoryKey = ""): Session =
  ## Bind an ordinary project session to its worktree and Git directory, across commits.
  let canonical = requireWorktreeRoot(root)
  let repository = resolveCanonicalGitCommonDir(canonical)
  if repository.len == 0:
    raise newException(ValueError, "Project root must be the top of a Git working tree")
  let existing = storage.hasStoredState()
  result = recoverSession(storage)
  let oldRoot = if legacyWorkspaceKey.len > 0: result.getFact(legacyWorkspaceKey) else: ""
  let oldRepository = if legacyRepositoryKey.len > 0: result.getFact(legacyRepositoryKey) else: ""
  if existing:
    let binding = result.getFact("_nimagent.workspace.binding")
    let identity = if binding.len > 0: parseJson(binding) else: %*{"root":oldRoot,"repository":oldRepository}
    if identity{"root"}.getStr != canonical or identity{"repository"}.getStr != repository:
      raise newException(ValueError, "Session belongs to a different workspace")
    let lineage = result.getFact(GitForkFact)
    if lineage.len > 0:
      let source = parseJson(lineage)
      let oid = source{"commit"}.getStr
      if source{"ref"}.getStr != checkedOutRef(canonical) or oid.len notin [40,64] or
          not oid.allCharsInSet(HexDigits) or
          runGit(canonical, ["merge-base", "--is-ancestor", oid, "HEAD"], localOnly=true).exitCode != 0:
        raise newException(ValueError, "Reopen the session on its Git branch and history")

proc rememberProjectWorkspace*(session: Session, root: string) =
  ## Initialize the workspace binding after the constructor installs the budget ledger.
  let canonical = expandFilename(root)
  let repository = resolveCanonicalGitCommonDir(canonical)
  if repository.len == 0: raise newException(ValueError, "Missing Git workspace")
  if session.getFact("_nimagent.workspace.binding").len > 0:
    raise newException(ValueError, "Workspace binding already exists")
  session.setFact("_nimagent.workspace.binding", $(%*{"root":canonical,"repository":repository}))
