import std/[json, options, os, strutils, tempfiles, unittest]
import nimagent
import nimagent/controls/[declarations, tool_controls]
import nimagent/workspace/localgit
import nimagent/workspace/[fingerprint, scopes]
import nimagent/context/store_contract

const embedded = {cmEmbedded}

template isolateFixtureGit() =
  when defined(posix):
    # runGit deliberately scrubs caller-supplied GIT_* variables. Apply the
    # fixture's config at the Git executable boundary, including every dispatch.
    let realGit = findExe("git")
    doAssert realGit.len > 0
    let binDir = createTempDir("authority-git-bin-", "")
    let previousPath = getEnv("PATH")
    defer:
      putEnv("PATH", previousPath)
      removeDir(binDir)
    let shim = binDir / "git"
    writeFile(shim, "#!/bin/sh\nexport GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null\nexec " &
      quoteShell(realGit) & " \"$@\"\n")
    setFilePermissions(shim, {fpUserRead, fpUserWrite, fpUserExec})
    putEnv("PATH", binDir & PathSep & previousPath)

suite "Local tool authority and receipts":
  test "reviewed index and HEAD control local Git effects through real dispatch":
    isolateFixtureGit()
    let root = createTempDir("git-authority-", "")
    defer: removeDir(root)
    proc git(args: openArray[string]): string =
      let r = runGit(root, args)
      doAssert r.exitCode == 0, r.output
      r.output.strip
    discard git(["init", "-q", "-b", "main"])
    discard git(["config", "user.name", "Fixture"])
    discard git(["config", "user.email", "fixture@invalid"])
    writeFile(root/"a", "before")
    writeFile(root/"b", "user")
    discard git(["add", "."])
    discard git(["commit", "-qm", "base"])
    let dest = root & "-linked"
    defer:
      if dirExists(dest): removeDir(dest)
    let gp = GitPolicy(destinations: @[dest], operations: {low(GitOperation)..high(GitOperation)}, confirm: {stage},
        branches: @["other", "missing"])
    let cfg = AgentConfig(control: some(ControlPolicy(modes: embedded, commands: gitControls(gp, embedded))),
        enableTracing: false)
    var allow = false
    var confirmations = 0
    let storageRoot = createTempDir("git-authority-journal-", "")
    defer: removeDir(storageRoot)
    let storage = newFileStorageBackend(storageRoot, "git-native-effects")
    defer: storage.close()
    let a = newAgent("maintenance", offline = true, config = cfg, storage = storage,
      tools = newToolRegistry(newLocalGitTools(root, gp)),
      confirmationHandler = proc(a: Agent, t: string, p: JsonNode, r: string): Future[bool] {.async.} =
      inc confirmations
      return allow)
    proc info(): JsonNode = parseJson(waitFor a.invokeControl("git-status"))
    let base = info()
    proc request(op: string, state, extra: JsonNode): JsonNode =
      var args = extra.copy()
      args["expectedHead"] = state["head"]
      args["expectedIndex"] = state["index"]
      parseJson(waitFor a.invokeControl("git-" & op, $args))
    writeFile(root/"a", "after")
    let file = %*{"path": "a", "revision": computeContentSha256("after")}
    expect ValueError: discard request("stage", base, file)
    check confirmations == 1 and git(["diff", "--cached", "--name-only"]) == ""
    allow = true
    a.config.requireVerifiedEffects = true
    a.config.requireDurableEffects = true
    # Preparing an effect must not publish the new blob.
    let stageTool = a.tools.getTool("gitStage")
    var stageInput = file.copy()
    stageInput["expectedHead"] = base["head"]
    stageInput["expectedIndex"] = base["index"]
    let plan = stageTool.effectPrepare(stageInput, false)
    require not plan.skip and plan.witness != nil
    let plannedBlob = plan.witness["blob"].getStr
    check runGit(root, ["cat-file", "-e", plannedBlob & "^{blob}"]).exitCode != 0
    let invocation = ToolInvocationContext(preparedWitness:plan.witness)
    check stageTool.effectProbe(invocation, stageInput).state == epsUnknown
    check request("stage", base, file)["status"].getStr == "ok"
    check stageTool.effectProbe(invocation, stageInput).state == epsPresent
    check git(["diff", "--cached", "--name-only"]) == "a"
    check request("unstage", base, %*{"path": "a"})["status"].getStr == "concurrent_change"
    check request("unstage", info(), %*{"path": "a"})["status"].getStr == "ok"
    check stageTool.effectProbe(invocation, stageInput).state == epsUnknown
    check a.journal.indeterminateActions.len == 0
    var proven = 0
    var skipped = 0
    for ev in a.journal.events:
      if ev.kind == jekToolEffectConfirmed:
        if ev.attributes{"state"}.getStr == "epsPresent": inc proven
        if ev.attributes{"state"}.getStr == "epsAbsent": inc skipped
    check proven == 2 and skipped == 1
    a.config.requireVerifiedEffects = false
    check readFile(root/"a") == "after"
    check request("stage", info(), file)["status"].getStr == "ok"
    writeFile(root/"b", "pre-existing second change")
    discard git(["add", "b"])
    let captured = info()
    check request("commit", captured, %*{"message": "narrow", "paths": ["a"]})["status"].getStr == "refused"
    check git(["rev-parse", "HEAD"]) == base["head"].getStr
    discard git(["restore", "--staged", "--", "b"])
    check request("commit", info(), %*{"message": "one file", "paths": ["a"]})["status"].getStr == "ok"
    check git(["diff-tree", "--no-commit-id", "--name-only", "-r", "HEAD"]) == "a"
    check readFile(root/"b") == "pre-existing second change"
    a.config.requireVerifiedEffects = true
    check request("branch", info(), %*{"branch": "other"})["status"].getStr == "ok"
    check request("branch", info(), %*{"branch": "other"})["status"].getStr == "refused"
    check a.journal.indeterminateActions.len == 0
    a.config.requireVerifiedEffects = false
    check request("switch", info(), %*{"branch": "other"})["status"].getStr == "dirty"
    check request("switch", info(), %*{"branch": "missing"})["status"].getStr == "branch_missing"
    check git(["branch", "--show-current"]) == "main"
    discard git(["restore", "--", "b"]) # Explicit fixture cleanup of the test-owned sentinel.
    check request("switch", info(), %*{"branch": "other"})["status"].getStr == "ok"
    check git(["branch", "--show-current"]) == "other"
    let linkCfg = GitPolicy(operations: {worktree, worktrees}, branches: @["main"], destinations: @[dest], confirm: {})
    let linked = newAgent("worktrees", offline = true, tools = newToolRegistry(newLocalGitTools(root, linkCfg)),
      config = AgentConfig(control: some(ControlPolicy(modes: embedded, commands: gitControls(linkCfg, embedded))),
          enableTracing: false))
    let st = info()
    let add = %*{"branch": "main", "destination": dest, "expectedHead": st["head"], "expectedIndex": st["index"]}
    check parseJson(waitFor linked.invokeControl("git-worktree", $add))["status"].getStr == "ok"
    check readFile(dest/"a") == "after"
    check dest in parseJson(waitFor linked.invokeControl("git-worktrees"))["stdout"].getStr
    check a.journal.events[^1].attributes{"decisionSource"}.getStr == "user:cmEmbedded"
    expect ValueError: discard waitFor a.invokeControl("git-push", "{}")
    discard git(["config", "filter.fixture.clean", "cat"])
    check info()["status"].getStr == "refused"

  test "initialization requires its own declared operation on a non-Git directory":
    isolateFixtureGit()
    let root = createTempDir("git-init-", "")
    defer: removeDir(root)
    let policy = GitPolicy(operations: {status, init, stage, commit}, confirm: {})
    let a = newAgent("setup", offline = true, tools = newToolRegistry(newLocalGitTools(root, policy)),
      config = AgentConfig(control: some(ControlPolicy(modes: embedded, commands: gitControls(policy, embedded))),
        enableTracing: false))
    check parseJson(waitFor a.invokeControl("git-status"))["status"].getStr == "no_repository"
    a.config.requireVerifiedEffects = true
    check parseJson(waitFor a.invokeControl("git-init"))["status"].getStr == "ok"
    check dirExists(root/".git")
    check parseJson(waitFor a.invokeControl("git-init"))["status"].getStr == "refused"
    discard runGit(root, ["config", "user.name", "Fixture"])
    discard runGit(root, ["config", "user.email", "fixture@invalid"])
    let empty = parseJson(waitFor a.invokeControl("git-status"))
    check empty["head"].getStr == "unborn"
    writeFile(root/"first", "initial contents")
    let stageArgs = %*{"expectedHead": "unborn", "expectedIndex": empty["index"], "path": "first",
      "revision": computeContentSha256("initial contents")}
    check parseJson(waitFor a.invokeControl("git-stage", $stageArgs))["status"].getStr == "ok"
    let staged = parseJson(waitFor a.invokeControl("git-status"))
    check a.journal.indeterminateActions.len == 0
    a.config.requireVerifiedEffects = false
    let commitArgs = %*{"expectedHead": "unborn", "expectedIndex": staged["index"], "paths": ["first"], "message": "initial"}
    check parseJson(waitFor a.invokeControl("git-commit", $commitArgs))["status"].getStr == "ok"
    check runGit(root, ["show", "HEAD:first"]).output == "initial contents"


  test "additional ordinary directory requires an independent host decision and operation grant":
    let root = createTempDir("scope-authority-", "")
    defer: removeDir(root)
    let first = root/"first"
    let other = root/"other"
    createDir(first)
    createDir(other)
    let s = newWorkspaceScopes(ScopePolicy(mode: extensibleRoots,
      roots: @[FileGrant(root: first, operations: {discover, makeDir})],
      extensionCeiling: {makeDir, FileOperation.readFile}, persistent: true,
      eligible: proc(g: FileGrant): bool = g.root == other))
    let a = newAgent("client", offline = true, config = AgentConfig(control: some(ControlPolicy(modes: embedded,
      commands: s.scopeControls(embedded))), enableTracing: false))
    s.bindSession(a.session)
    a.tools.registerAll(s.scopeTools())
    proc call(name: string, args: JsonNode): JsonNode =
      let res = waitFor a.dispatchToolCall(ToolCall(id: "fixture-call", name: name, arguments: $args),
        "Use selected workspace tool", a.journal.newRunId())
      if res.state == asDenied:
        doAssert res.denial.reason == "Operation outside approved scope", res.rawOutput
        return %*{"status": "denied"}
      doAssert res.state == asCompleted, res.rawOutput
      parseJson(res.rawOutput)
    let target = %*{"path": other/"child"}
    check call("scopeMakeDir", target)["status"].getStr == "denied"
    let ask = %*{"path": other, "operations": ["makeDir"], "persistent": true, "reason": "test dependency"}
    let id = call("requestWorkspace", ask)["request"]["id"].getStr
    check not dirExists(other/"child")
    check (waitFor a.invokeControl("workspace-deny", id)) == "denied"
    expect ValueError: discard waitFor a.invokeControl("workspace-approve", id)
    check call("scopeMakeDir", target)["status"].getStr == "denied"
    let id2 = call("requestWorkspace", ask)["request"]["id"].getStr
    check id2 != id
    check (waitFor a.invokeControl("workspace-approve", id2)) == "approved"
    check call("scopeMakeDir", target)["status"].getStr == "applied"
    check dirExists(other/"child")
    check call("scopeMakeDir", target)["status"].getStr == "destination_occupied"
    check call("scopeReadFile", %*{"path": other/"file"})["status"].getStr == "denied"
    createSymlink(other, first/"alias")
    check call("scopeMakeDir", %*{"path": first/"alias"/"bad"})["status"].getStr == "unsafe_path"
    check not dirExists(other/"bad")
    check a.journal.indeterminateActions.len == 0
    var pathRefusalRecorded = false
    for ev in a.journal.events:
      if ev.kind == jekToolStarted and ev.attributes{"toolName"}.getStr == "scopeMakeDir" and
          ev.attributes{"effectSkipped"}.getBool:
        let record = a.journal.actions[ev.actionId]
        if record.effectRecorded and record.effectConfirmed and record.effectOutcome == "epsAbsent":
          let receipt = parseJson(a.storage.getArtifactRaw(record.effectReceiptId))
          if receipt{"status"}.getStr == "unsafe_path":
            pathRefusalRecorded = true
    check pathRefusalRecorded
    let fallback = newWorkspaceScopes(ScopePolicy(mode: processAccess, extensionCeiling: {FileOperation.readFile}))
    fallback.bindSession(a.session)
    writeFile(other/"file", "independent bytes")
    let tools = fallback.scopeTools()
    check tools.len == 1
    let outp = parseJson(waitFor tools[0].action(%*{"path": other/"file"}))
    check outp["revision"].getStr == computeContentSha256("independent bytes")
