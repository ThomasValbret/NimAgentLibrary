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
const probedWrites = {init, stage, unstage, branch}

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

proc indexAfterPath(index, path, replacement: string): string =
  ## Compute the full logical index postimage without writing Git objects.
  var raw = ""
  for entry in index.split('\0'):
    if entry.len == 0: continue
    let sep = entry.find('\t')
    if sep < 0: raise newException(ValueError, "Malformed index entry")
    let name = entry[sep+1..^1]
    if name != path and not name.startsWith(path & "/"):
      raw.add(entry & "\0")
  raw.add(replacement)
  treeDigest(raw, true)

proc treeAsIndex(raw: string): string =
  for entry in raw.split('\0'):
    if entry.len == 0: continue
    let sep = entry.find('\t')
    if sep < 0: raise newException(ValueError, "Malformed tree entry")
    let fields = entry[0..<sep].split(' ')
    if fields.len != 3: raise newException(ValueError, "Malformed tree entry")
    result.add(fields[0] & " " & fields[2] & " 0" & entry[sep..^1] & "\0")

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
    proc perform(a: JsonNode, preparing: bool, witness: var JsonNode,
                 expected: JsonNode = nil): string =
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
        witness = %*{"root":root, "rootIdentity": $identity, "operation": $op}
        if preparing: return ""
        if expected != nil and witness != expected:
          raise newException(ToolOutcomeUnknownError, "Git initialization witness changed")
        let created = git(["init", "--template=", "--initial-branch=main", "."])
        if not created.succeeded: raise newException(ToolOutcomeUnknownError, "Inspect repository initialization")
        return gitReport(created, true)
      if not top.succeeded:
        return response(if "not a git repository" in top.stderr: "no_repository" else: "inaccessible", top.stderr)
      if top.stdout.strip != root: return response("refused", "Expected the bound worktree root")
      var gitDir = ""
      var gitIdentity = ""
      if writing:
        let dir = git(["rev-parse", "--absolute-git-dir"])
        if not dir.succeeded: return response("inaccessible")
        if op in probedWrites:
          gitDir = dir.stdout.strip
          if not dirExists(gitDir): return response("inaccessible")
          gitIdentity = $getFileInfo(gitDir).id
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
      var stageBytes, stageOid, stageMode: string
      var afterIndex = digest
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
        stageBytes = projectText(root, path, policy.outputBytes, allowHidden = true)
        if computeContentSha256(stageBytes) != a{"revision"}.getStr: return response("concurrent_change")
        # Hash without -w: preflight must not write even an unreachable object.
        let blob = local(root, ["hash-object", "--stdin", "--path=" & path], policy.outputBytes, stageBytes)
        if not blob.succeeded: return gitReport(blob, false)
        stageOid = blob.stdout.strip
        if stageOid.len notin [40, 64] or not stageOid.allCharsInSet(HexDigits):
          return response("inaccessible", "Invalid blob identifier")
        stageMode = if fpUserExec in getFilePermissions(root / path): "100755" else: "100644"
        afterIndex = indexAfterPath(index.stdout, path, stageMode & " " & stageOid & " 0\t" & path & "\0")
        args = @["update-index", "--add", "--cacheinfo", stageMode, stageOid, path]
      of unstage:
        var replacement = ""
        if not unborn:
          let old = git(["ls-tree", "-r", "-z", oid, "--", path])
          if not old.succeeded: return gitReport(old, false)
          replacement = treeAsIndex(old.stdout)
        # On an unborn branch update-index removes only the literal entry.
        # Refuse directory pathspecs rather than promise a recursive removal.
        if unborn:
          let matched = git(["ls-files", "--stage", "-z", "--", path])
          if not matched.succeeded: return gitReport(matched, false)
          for entry in matched.stdout.split('\0'):
            if entry.len > 0 and not entry.endsWith("\t" & path):
              return response("refused", "Unborn index requires a literal file")
        afterIndex = indexAfterPath(index.stdout, path, replacement)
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
        let exists = git(["show-ref", "--verify", "--quiet", "refs/heads/" & name])
        if exists.succeeded: return response("refused", "Branch already exists")
        if exists.exitCode != 1 or exists.timedOut or exists.launchFailed or exists.outputLimitExceeded:
          return response("inaccessible", "Cannot establish branch absence")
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
      if op in probedWrites:
        witness = %*{"operation": $op, "root":root, "rootIdentity": $identity,
          "gitDir":gitDir, "gitIdentity":gitIdentity, "head":observedHead,
          "branch":branchName, "beforeIndex":digest, "afterIndex":afterIndex,
          "targetBranch":name, "path":path, "blob":stageOid, "mode":stageMode}
        if preparing: return ""
        if expected != nil and witness != expected:
          raise newException(ToolOutcomeUnknownError, "Git preflight witness changed")
      if op == stage:
        # Publish exactly the inspected blob, not a second worktree read.
        let blob = local(root, ["hash-object", "-w", "--stdin", "--path=" & path], policy.outputBytes, stageBytes)
        if not blob.succeeded or blob.stdout.strip != stageOid:
          raise newException(ToolOutcomeUnknownError, "Git blob publication changed")
      let outcome = git(args)
      if op in {switch, worktree} and not outcome.succeeded and not outcome.launchFailed:
        raise newException(ToolOutcomeUnknownError, "Inspect worktree after Git returned " & $outcome.exitCode)
      return gitReport(outcome, writing)
    proc action(a: JsonNode): Future[string] {.async.} =
      var witness: JsonNode
      return perform(a, false, witness)
    proc prepare(a: JsonNode, guardedPatch: bool): EffectPreparation =
      var witness: JsonNode
      let output = perform(a, true, witness)
      if witness == nil: return EffectPreparation(skip:true, output:output)
      EffectPreparation(witness:witness)
    proc mutate(a: JsonNode, ctx: ToolInvocationContext): Future[string] {.async.} =
      if ctx.preparedWitness == nil:
        raise newException(ToolOutcomeUnknownError, "Missing Git witness")
      var witness: JsonNode
      let output = perform(a, false, witness, ctx.preparedWitness)
      if witness != ctx.preparedWitness or parseJson(output){"status"}.getStr != "ok":
        raise newException(ToolOutcomeUnknownError, "Git effect requires reconciliation")
      return output
    proc probe(ctx: ToolInvocationContext, a: JsonNode): EffectProbeResult =
      let w = ctx.preparedWitness
      if w == nil or w{"operation"}.getStr != $op or w{"root"}.getStr != root or
          w{"rootIdentity"}.getStr != $identity:
        return EffectProbeResult(state:epsUnknown)
      try:
        if not dirExists(root) or expandFilename(root) != root or getFileInfo(root).id != identity:
          return EffectProbeResult(state:epsUnknown)
        template inspect(args: untyped): untyped = local(root, args, policy.outputBytes)
        let top = inspect(["rev-parse", "--show-toplevel"])
        let dir = inspect(["rev-parse", "--absolute-git-dir"])
        if not top.succeeded or top.stdout.strip != root or not dir.succeeded:
          return EffectProbeResult(state:epsUnknown)
        let gitDir = dir.stdout.strip
        if not dirExists(gitDir): return EffectProbeResult(state:epsUnknown)
        let index = inspect(["ls-files", "--stage", "-z"])
        let head = inspect(["rev-parse", "--verify", "--quiet", "HEAD"])
        let sym = inspect(["symbolic-ref", "--short", "-q", "HEAD"])
        if not index.succeeded or sym.timedOut or sym.launchFailed or sym.outputLimitExceeded or
            (not sym.succeeded and sym.exitCode != 1):
          return EffectProbeResult(state:epsUnknown)
        let branchName = sym.stdout.strip
        var observedHead = head.stdout.strip
        if not head.succeeded:
          if head.exitCode != 1 or head.timedOut or head.launchFailed or head.outputLimitExceeded or
              not sym.succeeded or branchName.len == 0:
            return EffectProbeResult(state:epsUnknown)
          let refCheck = inspect(["show-ref", "--verify", "--quiet", "refs/heads/" & branchName])
          if refCheck.exitCode != 1 or refCheck.timedOut or refCheck.launchFailed or refCheck.outputLimitExceeded:
            return EffectProbeResult(state:epsUnknown)
          observedHead = "unborn"
        let digest = treeDigest(index.stdout, true)
        if op == init:
          if gitDir != root / ".git" or symlinkExists(gitDir) or branchName != "main" or
              observedHead != "unborn" or index.stdout.len != 0:
            return EffectProbeResult(state:epsUnknown)
        else:
          if gitDir != w{"gitDir"}.getStr or $getFileInfo(gitDir).id != w{"gitIdentity"}.getStr or
              observedHead != w{"head"}.getStr or branchName != w{"branch"}.getStr or
              digest != w{"afterIndex"}.getStr:
            return EffectProbeResult(state:epsUnknown)
          if op == stage:
            let blob = w{"blob"}.getStr
            if blob.len notin [40, 64] or not blob.allCharsInSet(HexDigits) or
                not inspect(["cat-file", "-e", blob & "^{blob}"]).succeeded:
              return EffectProbeResult(state:epsUnknown)
          if op == branch:
            let name = w{"targetBranch"}.getStr
            if name != a{"branch"}.getStr or name notin policy.branches:
              return EffectProbeResult(state:epsUnknown)
            let target = inspect(["show-ref", "--verify", "refs/heads/" & name])
            if not target.succeeded or target.stdout.strip != observedHead & " refs/heads/" & name:
              return EffectProbeResult(state:epsUnknown)
        # The result describes independently read Git state, not the command receipt.
        return EffectProbeResult(state:epsPresent, evidence: $(%*{"operation": $op,
          "root":root, "gitIdentity": $getFileInfo(gitDir).id,
          "head":observedHead, "branch":branchName, "index":digest,
          "blob":w{"blob"}.getStr, "targetBranch":w{"targetBranch"}.getStr}))
      except CatchableError:
        return EffectProbeResult(state:epsUnknown)
    result = Tool(name: "git" & ($op).capitalizeAscii, owner: "git", securityLevel: secStandard,
        description: "Local Git " & $op,
      schema: %*{"type": "object", "properties": props, "required": required, "additionalProperties": false},
      permissions: (if writing: {tpWriteOnly} else: {tpReadOnly}), requiresResolvedActions: writing,
      mandatoryConfirmation: op in policy.confirm, action: action)
    if op in probedWrites:
      result.effectContractId = "local-git-" & $op & "-v1"
      result.effectPrepare = prepare
      result.preparedAction = mutate
      result.effectProbe = probe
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
  operatorModule(cmkGit, proc(): ModuleInstance =
    result.commands = gitControls(policy, channels, sessionForks)
    result.attach = proc(a: Agent) = a.tools.registerAll(newLocalGitTools(root, policy)))
