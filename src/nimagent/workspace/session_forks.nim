## Fork a completed conversation at an explicit Git ref. Only the host control
## can publish a sibling session. The parent retains its original journal.
import std/[json, os, strutils, tempfiles]
import ./[fingerprint, session_binding]
import ../controls/declarations
import ../core/runtime
import ../messages
import ../storage/backend
import ../utils/async_compat
import ../utils/platform
when NimAgentPlatformLinux:
  import std/posix
  proc renameat2(oldfd: cint, src: cstring, newfd: cint, dst: cstring, flags: cuint): cint
    {.importc, header:"<stdio.h>".}

proc branchTip(root, reference: string): string =
  let r = runGit(root, ["rev-parse", "--verify", reference & "^{commit}"], localOnly=true, maxOutputBytes=128)
  let oid = r.output.strip
  if r.exitCode != 0 or oid.len notin [40,64] or not oid.allCharsInSet(HexDigits):
    raise newException(ValueError, "Expected an existing local branch with a commit")
  oid

proc gitForkControl*(channels: set[ControlMode], branches: seq[string]): ControlDeclaration =
  proc fork(agent: Agent, args: JsonNode, channel: ControlMode): Future[string] {.async.} =
    when not NimAgentPlatformLinux:
      raise newException(ValueError, "Git session forks require Linux")
    else:
      if args.kind != JObject: raise newException(ValueError, "Expected session, turn and optional branch")
      for key in args.keys:
        if key notin ["session","turn","branch"]: raise newException(ValueError, "Unknown fork option")
      let id = args{"session"}.getStr
      let turn = args{"turn"}.getInt
      if id.len notin 1..100 or not id.allCharsInSet(IdentChars + {'-'}) or turn <= 0:
        raise newException(ValueError, "Supply a new session identifier and a completed turn number")
      if not (agent.storage of FileStorageBackend): raise newException(ValueError, "Expected durable project session")
      let parent = agent.session
      let owner = agent.journal.newRunId()
      if not parent.tryAcquireSessionRun(owner): raise newException(ValueError, "Session busy")
      defer: parent.releaseSessionRun(owner)
      let store = FileStorageBackend(agent.storage)
      let home = store.sessionDir.parentDir
      let root = requireWorktreeRoot(agent.config.workspaceRoot)
      let binding = parent.getFact("_nimagent.workspace.binding")
      if binding == "" or isSubpathOf(home,root) or parseJson(binding){"root"}.getStr != root or
          parseJson(binding){"repository"}.getStr != resolveCanonicalGitCommonDir(root):
        raise newException(ValueError, "Expected a project session outside its bound Git worktree")
      let live = checkedOutRef(root)
      let requested = args{"branch"}.getStr
      let target = if requested == "": live else: "refs/heads/" & requested
      if not target.startsWith("refs/heads/") or (target != live and requested notin branches) or
          '\0' in target or runGit(root, ["check-ref-format", target], localOnly=true).exitCode != 0:
        raise newException(ValueError, "Branch outside the host policy")
      let oid = branchTip(root,target)
      var history: seq[Message]
      var matched = false
      for slice in parent.computeTurns():
        if slice.turnId > turn: break
        let first = parent.entries[slice.entryIndices[0]].message
        let last = parent.entries[slice.entryIndices[^1]].message
        if first.role != Role.User or last.role != Role.Assistant or last.toolCalls.len > 0:
          raise newException(ValueError, "Selected history contains an unfinished turn")
        history.add(userMsg(first.content, first.images))
        history.add(assistantMsg(last.content))
        matched = slice.turnId == turn
      if not matched: raise newException(ValueError, "Unknown completed turn")
      let ledger = parent.getFact(ProviderBudgetFact)
      if ledger == "": raise newException(ValueError, "Parent budget ledger unavailable")
      let lineage = %*{"parent":parent.sessionId,"turn":turn,"ref":target,"commit":oid}
      let staging = createTempDir(".fork-", "", home)
      defer: removeDir(staging)
      block:
        let backend = newFileStorageBackend(staging,id,retention=store.retention)
        defer: backend.close()
        let child = newSession(sessionId=id, storage=backend)
        child.setFact(ProviderBudgetFact,ledger)
        child.rememberProjectWorkspace(root)
        for message in history: discard child.appendMessage(message)
        child.setFact(GitForkFact,$lineage)
      if branchTip(root,target) != oid: raise newException(ValueError, "Git branch changed during fork")
      const currentDir = -100.cint
      if renameat2(currentDir,(staging/id).cstring,currentDir,(home/id).cstring,1) != 0:
        raiseOSError(osLastError(), "Cannot publish the new session (destination must be unused)")
      let fd = posix.open(home.cstring, O_RDONLY)
      if fd < 0: raiseOSError(osLastError(), "Open session directory for sync")
      defer: discard posix.close(fd)
      if posix.fsync(fd) != 0: raiseOSError(osLastError(), "Sync published session")
      return $(%*{"session":id,"lineage":lineage})
  result = declareControl[JsonNode]("git-fork","Fork conversation at a completed turn on an authorized local branch",channels,fork)
  result.interactiveName = "git fork"
