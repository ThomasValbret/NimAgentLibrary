## Local Git in a host-selected, trusted working tree. No user-supplied Git options.
import std/[json, os, strutils, algorithm]
import ./[fingerprint, project_files, session_forks]
import ../context/store_contract
import ../tools/registry
import ../runtime/errors
import ../core/runtime
import ../controls/tool_controls
import ../controls/declarations

type
  GitOperation* = enum
    status, diff, history, show, files, worktrees, stage, unstage, commit, branch, switch, worktree, init
  GitPolicy* = object
    operations*: set[GitOperation]
    confirm*: set[GitOperation] = {stage..init}
    branches*: seq[string]     ## Existing/new local branch names the host authorizes.
    destinations*: seq[string] ## Exact absolute destinations for an additional worktree.
    outputBytes*: int = 65536

const reads* = {status..worktrees}

proc local(root: string, args: openArray[string], limit: int, input = ""): SubprocessRunResult =
  var argv = @["--no-optional-locks", "--literal-pathspecs", "-c", "core.hooksPath=/dev/null",
    "-c", "core.fsmonitor=false", "-c", "commit.gpgSign=false", "-c", "submodule.recurse=false",
    "-c", "protocol.allow=never", "-c", "maintenance.auto=false", "-c", "gc.auto=0"]
  argv.add(args)
  runGit(root, argv, stdinData = input, separateOutput = true, maxOutputBytes = limit,localOnly=true)

proc response(code: string, detail = ""): string =
  $(%*{"status": code, "detail": detail})

proc succeeded(r: SubprocessRunResult): bool =
  r.exitCode == 0 and not (r.timedOut or r.outputLimitExceeded or r.launchFailed)

proc gitReport(r: SubprocessRunResult, mutation: bool): string =
  if mutation and (r.timedOut or r.outputLimitExceeded):
    raise newException(ToolOutcomeUnknownError, "Inspect Git state after interrupted operation")
  let outcome = if r.launchFailed: "inaccessible"
                elif r.timedOut: "timeout"
                elif r.outputLimitExceeded: "output_limit"
                elif r.exitCode == 0: "ok"
                elif "index.lock" in r.stderr: "concurrent_change"
                elif "conflict" in r.stderr.toLowerAscii: "conflict"
                else: "git_error"
  $(%*{"status": outcome, "exitCode": r.exitCode, "stdout": r.stdout, "stderr": r.stderr})

proc treeDigest(raw: string, fromIndex: bool): string =
  ## Compare the captured commit tree with the exact reviewed index including modes.
  var entries: seq[string]
  for line in raw.split('\0'):
    if line.len == 0: continue
    let sep = line.find('\t')
    if sep < 0: raise newException(ValueError, "Malformed Git entry")
    let fields = line[0..<sep].split(' ')
    if fields.len != 3 or (fromIndex and fields[2] != "0"):
      raise newException(ValueError, "Unmerged index")
    entries.add(fields[0] & " " & fields[if fromIndex: 1 else: 2] & line[sep..^1])
  entries.sort()
  computeContentSha256(entries.join("\0"))

proc newLocalGitTools*(workspace: string, policy: GitPolicy): seq[Tool] =
  let root = expandFilename(workspace)
  let identity = getFileInfo(root).id
  if policy.outputBytes <= 0: raise newException(ValueError, "Set a positive Git output bound")
  proc build(op: GitOperation): Tool =
    let writing = op notin reads
    var props = newJObject()
    var required = newJArray()
    template field(k: string, needed: bool) =
      props[k] = %*{"type": "string", "minLength": 1}
      if needed: required.add(%k)
    if writing and op != init:
      field("expectedHead", true)
      field("expectedIndex", true)
    if op in {diff, stage, unstage}: field("path", op != diff)
    if op == stage: field("revision", true)
    if op == show: field("oid", true)
    if op in {branch, switch, worktree}: field("branch", true)
    if op == worktree: field("destination", true)
    if op == commit:
      field("message", true)
      props["paths"] = %*{"type": "array", "items": {"type": "string"}}
      required.add(%"paths")
    proc action(a: JsonNode): Future[string] {.async.} =
      if not dirExists(root) or expandFilename(root) != root or getFileInfo(root).id != identity:
        return response("inaccessible")
      # Git filters can launch arbitrary external processes, including over the
      # network. Fail closed in repositories with configured filter drivers.
      let filters = local(root, ["config", "--get-regexp", "^filter\\..*\\.(clean|smudge|process)$"],
          policy.outputBytes)
      if filters.exitCode == 0 and op in {status, diff, stage, switch, worktree}:
        return response("refused", "External Git filters are configured")
      if filters.exitCode notin [0, 1] or filters.timedOut or filters.launchFailed: return response("inaccessible")
      template git(args: untyped): untyped = local(root, args, policy.outputBytes)
      let top = git(["rev-parse", "--show-toplevel"])
      if op == init:
        if top.succeeded or fileExists(root / ".git") or dirExists(root / ".git") or symlinkExists(root / ".git"):
          return response("refused", "Repository already exists or contains Git metadata")
        if "not a git repository" notin top.stderr: return response("inaccessible", top.stderr)
        let created = git(["init", "--template=", "--initial-branch=main", "."])
        if not created.succeeded: raise newException(ToolOutcomeUnknownError, "Inspect repository initialization")
        return gitReport(created, true)
      if not top.succeeded:
        return response(if "not a git repository" in top.stderr: "no_repository" else: "inaccessible", top.stderr)
      if top.stdout.strip != root: return response("refused", "Expected the bound worktree root")
      if writing:
        let dir = git(["rev-parse", "--absolute-git-dir"])
        if not dir.succeeded: return response("inaccessible")
        for marker in ["MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-merge", "rebase-apply", "sequencer", "index.lock"]:
          let file = dir.stdout.strip / marker
          if fileExists(file) or dirExists(file):
            return response(if marker == "index.lock": "concurrent_change" else: "conflict", marker)
      let head = git(["rev-parse", "--verify", "--quiet", "HEAD"])
      let branchName = git(["symbolic-ref", "--short", "-q", "HEAD"]).stdout.strip
      let index = git(["ls-files", "--stage", "-z"])
      if not index.succeeded: return gitReport(index, false)
      var digest: string
      try: digest = treeDigest(index.stdout, true)
      except ValueError: return response("conflict")
      let oid = head.stdout.strip
      let unborn = not head.succeeded and head.exitCode == 1 and branchName.len > 0 and
        git(["show-ref", "--verify", "--quiet", "refs/heads/" & branchName]).exitCode == 1
      if not head.succeeded and not unborn: return gitReport(head, false)
      let observedHead = if unborn: "unborn" else: oid
      var args: seq[string]
      let path = a{"path"}.getStr
      if path.len > 0:
        try: checkProjectPath(path, true)
        except ProjectFileError: return response("refused", "Invalid repository path")
      if writing and (observedHead != a{"expectedHead"}.getStr or digest != a{"expectedIndex"}.getStr):
        return response("concurrent_change")
      let name = a{"branch"}.getStr
      if op in {branch, switch, worktree} and (name notin policy.branches or name.startsWith("-") or
          not git(["check-ref-format", "refs/heads/" & name]).succeeded):
        return response("refused", "Branch outside policy")
      case op
      of init: raise newException(ValueError, "Initialization already handled")
      of status:
        let r = git(["status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=all"])
        if not r.succeeded: return gitReport(r, false)
        return $(%*{"status": "ok", "root": root, "branch": branchName, "head": observedHead, "index": digest,
            "changes": r.stdout})
      of diff:
        args = @["diff", "--no-ext-diff", "--no-textconv", "--ignore-submodules=all"]
        if head.succeeded: args.add("HEAD")
        args.add("--")
        if path.len > 0: args.add(path)
      of files: args = @["ls-files", "--cached", "--others", "--exclude-standard"]
      of worktrees: args = @["worktree", "list", "--porcelain"]
      of history: args = @["log", "-20", "--oneline", "--no-decorate"]
      of show:
        let rev = a{"oid"}.getStr
        if rev.len notin [40, 64] or not rev.allCharsInSet(HexDigits): return response("refused", "Expected full object id")
        args = @["show", "--no-ext-diff", "--no-textconv", "--stat", rev & "^{commit}", "--"]
      of stage:
        let bytes = projectText(root, path, policy.outputBytes, allowHidden = true)
        if computeContentSha256(bytes) != a{"revision"}.getStr: return response("concurrent_change")
        # Stage the inspected byte snapshot, even if the worktree changes again
        # while Git is hashing. The subsequent worktree change remains unstaged.
        let blob = local(root, ["hash-object", "-w", "--stdin", "--path=" & path], policy.outputBytes, bytes)
        if not blob.succeeded: return gitReport(blob, true)
        let mode = if fpUserExec in getFilePermissions(root / path): "100755" else: "100644"
        args = @["update-index", "--add", "--cacheinfo", mode, blob.stdout.strip, path]
      of unstage:
        args = if unborn: @["update-index", "--force-remove", "--", path]
               else: @["restore", "--source=" & oid, "--staged", "--", path]
      of commit:
        if branchName.len == 0: return response("refused", "Detached HEAD")
        let tree = git(["write-tree"])
        if not tree.succeeded: return gitReport(tree, true)
        let treeId = tree.stdout.strip
        let entries = git(["ls-tree", "-r", "-z", treeId])
        if not entries.succeeded or treeDigest(entries.stdout, false) != digest: return response("concurrent_change")
        let names = if unborn: git(["ls-tree", "-r", "--name-only", "-z", treeId])
                    else: git(["diff-tree", "-r", "--no-renames", "--name-only", "-z", oid, treeId])
        if not names.succeeded: return gitReport(names, false)
        var staged = names.stdout.split('\0')
        if staged.len > 0 and staged[^1] == "": staged.setLen(staged.len-1)
        var approved: seq[string]
        for p in a["paths"]: approved.add(p.getStr)
        approved.sort()
        staged.sort()
        if approved.len == 0 or staged != approved: return response("refused", "Reviewed paths differ from staged tree")
        var command = @["commit-tree", treeId]
        if not unborn: command.add(["-p", oid])
        command.add(["-m", a["message"].getStr])
        let objectId = git(command)
        if not objectId.succeeded: return gitReport(objectId, true)
        args = @["update-ref", "-m", "local SDK commit", "refs/heads/" & branchName, objectId.stdout.strip, oid]
      of branch:
        if unborn: return response("refused", "Create an initial commit first")
        args = @["branch", "--no-track", name, oid]
      of switch, worktree:
        if not git(["show-ref", "--verify", "--quiet", "refs/heads/" & name]).succeeded: return response("branch_missing")
        if op == switch:
          let clean = git(["status", "--porcelain=v1", "--untracked-files=all"])
          if not clean.succeeded or clean.stdout.len > 0: return response("dirty")
          args = @["switch", "--no-guess", "--no-overwrite-ignore", "--no-recurse-submodules", name]
        else:
          let dest = a{"destination"}.getStr
          if dest notin policy.destinations or not dest.isAbsolute or normalizedPath(dest) != dest or
              not dirExists(dest.parentDir) or expandFilename(dest.parentDir) != dest.parentDir or
              fileExists(dest) or dirExists(dest) or symlinkExists(dest): return response("refused", "Destination unavailable")
          args = @["worktree", "add", "--", dest, name]
      if writing:
        let latest = git(["ls-files", "--stage", "-z"])
        if not latest.succeeded or treeDigest(latest.stdout, true) != digest or
            git(["rev-parse", "--verify", "--quiet", "HEAD"]).stdout.strip != oid or
            git(["symbolic-ref", "--short", "-q", "HEAD"]).stdout.strip != branchName:
          return response("concurrent_change")
      let outcome = git(args)
      if op in {switch, worktree} and not outcome.succeeded and not outcome.launchFailed:
        raise newException(ToolOutcomeUnknownError, "Inspect worktree after Git returned " & $outcome.exitCode)
      return gitReport(outcome, writing)
    result = Tool(name: "git" & ($op).capitalizeAscii, owner: "git", securityLevel: secStandard,
        description: "Local Git " & $op,
      schema: %*{"type": "object", "properties": props, "required": required, "additionalProperties": false},
      permissions: (if writing: {tpWriteOnly} else: {tpReadOnly}), requiresResolvedActions: writing,
      mandatoryConfirmation: op in policy.confirm, action: action)
  for op in policy.operations: result.add(build(op))

proc gitControls*(policy: GitPolicy, channels: set[ControlMode], sessionForks = false): seq[ControlDeclaration] =
  if sessionForks:
    if status notin policy.operations: raise newException(ValueError, "Git session forks require status")
    result.add(gitForkControl(channels, policy.branches))
  for op in policy.operations:
    var control = toolControl("git-" & $op, "Local Git " & $op & (if op in {status, history, files, worktrees,
        init}: "" else: " (JSON arguments)"),
      "git" & ($op).capitalizeAscii, channels, noArguments = op in {status, history, files, worktrees, init})
    control.interactiveName = "git " & $op
    result.add(control)

proc gitModule*(root: string, policy: GitPolicy, channels = operatorChannels, sessionForks = false): ControlModule =
  operatorModule(proc(): ModuleInstance =
    result.commands = gitControls(policy, channels, sessionForks)
    result.attach = proc(a: Agent) = a.tools.registerAll(newLocalGitTools(root, policy)))
