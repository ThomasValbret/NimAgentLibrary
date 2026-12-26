import std/[json, options, os, sequtils, strtabs, strutils, tempfiles, unittest]
import std/posix
import nimagent
import nimagent/tools/[shell, work_tools]
import nimagent/workspace/fingerprint
import nimagent/runtime/errors
import nimagent/context/project_guidance
import nimagent/workspace/scopes

type GuidanceProbe = ref object of LLMProvider
  sent: seq[seq[Message]]

method generate(p: GuidanceProbe, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  p.sent.add(messages)
  if p.sent.len == 1:
    return assistantMsg("", @[ToolCall(id:"propose", name:"workCreate",
      arguments: $ %*{"path":"new-file", "content":"proposal"})])
  return assistantMsg("done")

suite "opt-in project tools and authorized processes":
  setup:
    let sandbox = createTempDir("project-tools-", "")
    let root = sandbox / "repo"
    createDir(root)
    writeFile(root / "tracked", "original")
    for args in [@["init", "-q"], @["add", "."],
                 @["-c","user.name=T","-c","user.email=t@example.org","commit","-qm","base"]]:
      doAssert runGit(root,args).exitCode == 0
    let session = newSession()
    let reg = newToolRegistry(newProjectTools(root, session, {pfCreate,pfEdit,pfMove,pfDelete}))
    proc call(name: string, args: JsonNode): JsonNode =
      parseJson(waitFor reg.getTool(name).action(args))
  teardown:
    removeDir(sandbox)

  test "declarative tracked shell executes literal search but denies arbitrary commands":
    writeFile(root / "private-untracked", "original secret")
    writeFile(sandbox / "outside", "original outside")
    createSymlink(sandbox / "outside", root / "linked")
    for args in [@["add","linked"], @["-c","user.name=T","-c","user.email=t@example.org","commit","-qm","link"]]:
      doAssert runGit(root,args).exitCode == 0
    let a = newAgent(offline=true, config=AgentConfig(enableTracing:false,
      control:some(ControlPolicy(modes:{cmEmbedded}, modules: @[inspectionShellModule(root)]))))
    let t = a.tools.getTool("workShell")
    proc shell(args: JsonNode): JsonNode = parseJson(waitFor t.action(args))
    let matched = shell(%*{"mode":"argv","argv":["git","--no-pager","grep","--no-recurse-submodules",
      "--no-textconv","--threads=1","-n","-F","-e","original","--"]})
    checkpoint $matched
    check matched["status"].getStr == "ok"
    check matched["executor"].getStr == "native_process_group"
    check "tracked:1:original" in matched["stdout"].getStr
    check "private-untracked" notin matched["stdout"].getStr and "outside" notin matched["stdout"].getStr
    check shell(%*{"mode":"argv","argv":["git","--no-pager","ls-files","--"]})["status"].getStr == "ok"
    check shell(%*{"mode":"argv","argv":["git","--no-pager","grep","--no-recurse-submodules",
      "--no-textconv","--threads=1","-n","-F","-e","-x","--"]})["exitCode"].getInt == 1
    for args in [%*{"mode":"shell","script":"touch injected"}, %*{"mode":"argv","argv":["git","status"]},
        %*{"mode":"argv","argv":["git","--no-pager","ls-files","--","../outside"]},
        %*{"mode":"argv","argv":["cat","../outside"]},
        %*{"mode":"argv","argv":["git","--no-pager","grep","--no-recurse-submodules",
          "--no-textconv","--threads=1","-n","-F","-e","original","--","../outside"]}]:
      check shell(args)["status"].getStr == "denied"
    check not fileExists(root / "injected")
    check readFile(sandbox / "outside") == "original outside"
    check not newAgent(offline=true).tools.hasTool("workShell")

  test "guidance projects the installed path contracts and rejects a stale field":
    let rules = reg.guidanceTargets()
    check rules.mapIt(it.tool) == @["workCreate", "workDelete", "workEdit", "workMove", "workRead"]
    check rules.allIt(not it.absolutePaths and it.beforeEffect == (it.tool != "workRead"))
    check rules[3].fields == @["path", "destination"]
    var malformed = reg.getTool("workMove")
    malformed.pathInputs.fields = @["target"]
    reg.register(malformed)
    var refusal = ""
    try: discard reg.guidanceTargets()
    except ValueError as err: refusal = err.msg
    check refusal == "Invalid path declaration for workMove.target"

  test "absent create, exclusive destination, dirty edit, move and revision-checked removal":
    let path = "new/unit.txt"
    check call("workRead", %*{"path":path})["code"].getStr == "absent"
    let created = call("workCreate", %*{"path":path,"content":"first\n"})
    check created["expectedRevision"].getStr == "absent"
    check created["postRevision"].getStr == sha256Hex("first\n")
    check call("workCreate", %*{"path":path,"content":"overwrite"})["code"].getStr == "destination_occupied"
    check call("workSearch", %*{"query":"first"})["hits"][0]["path"].getStr == path
    # A Git clean filter would uppercase the diff if the preview ran it.
    writeFile(root / ".gitattributes", "*.txt filter=casefold\n")
    doAssert runGit(root, ["config", "filter.casefold.clean", "tr a-z A-Z"]).exitCode == 0
    let patch = call("workChanges", %*{"path":path})
    check "--- /dev/null" in patch["output"].getStr and "+first" in patch["output"].getStr
    let edited = call("workEdit", %*{"path":path,"expectedRevision":created["postRevision"],
      "oldText":"first","newText":"second"})
    check edited["applied"].getBool and readFile(root/path) == "second\n"
    let moved = %*{"path":path,"destination":"tracked","expectedRevision":edited["revision"]}
    check call("workMove", moved)["code"].getStr == "destination_occupied"
    check readFile(root/"tracked") == "original"
    moved["destination"] = %"renamed.txt"
    check call("workMove", moved)["applied"].getBool
    check not fileExists(root/path) and readFile(root/"renamed.txt") == "second\n"
    check call("workDelete", %*{"path":"renamed.txt","expectedRevision":created["postRevision"]})["code"].getStr == "stale_revision"
    check readFile(root/"renamed.txt") == "second\n"
    check call("workDelete", %*{"path":"renamed.txt","expectedRevision":edited["revision"]})["applied"].getBool
    check not fileExists(root/"renamed.txt")
    let names = newProjectTools(root,session,{pfEdit}).mapIt(it.name)
    check "workEdit" in names and "workDelete" notin names and "workMove" notin names and "workShell" notin names

  test "refuse special files, links and external destinations before mutation":
    let outside = sandbox / "canary"
    writeFile(outside,"stay")
    createSymlink(sandbox, root/"link")
    createHardlink(outside, root/"hard")
    createSymlink(root/".git", root/"internal")
    check "internal" notin $call("workspaceList", %*{})
    doAssert runSubprocessArgv("mkfifo", @["pipe"], root).exitCode == 0
    check call("workRead", %*{"path":"pipe"})["code"].getStr == "unsafe_file"
    check call("workRead", %*{"path":"hard"})["code"].getStr == "unsafe_file"
    for dest in ["link/escaped", "../escaped", ".git/escaped"]:
      check call("workMove", %*{"path":"tracked", "destination":dest,
        "expectedRevision":sha256Hex("original")})["status"].getStr == "denied"
    check readFile(outside) == "stay" and not fileExists(sandbox/"escaped")
    check readFile(root/"tracked") == "original"

  test "argv boundaries, explicit scripts, environment, capture limits and timeout":
    var policy = ShellPolicy(modes:{smArgv,smScript}, requireConfirmation:false,
      outputBytes:64, previewBytes:32, timeoutMs:200, environment: @[("CODE_TEST","known")],
      authorize:proc(req:ShellRequest):bool =
        req.executable in ["printf","sleep","yes"] or
        (req.mode == smScript and req.script == "printf '%s' \"$CODE_TEST\"; printf err >&2; exit 7"))
    reg.register(newShellTool(root,session,policy))
    let literal = call("workShell", %*{"mode":"argv","argv":["printf","%s","a b;$CODE_TEST"]})
    check literal["stdout"].getStr == "a b;$CODE_TEST"
    check literal["artifactId"].getStr in session.artifactIds
    let script = call("workShell", %*{"mode":"shell","script":"printf '%s' \"$CODE_TEST\"; printf err >&2; exit 7"})
    check script["status"].getStr == "nonzero_exit" and script["exitCode"].getInt == 7
    check script["stdout"].getStr == "known" and script["stderr"].getStr == "err"
    check call("workShell", %*{"mode":"argv","argv":["touch","blocked"]})["reason"].getStr == "host policy"
    check not fileExists(root/"blocked")
    let overflow = call("workShell", %*{"mode":"argv","argv":["yes"]})
    check overflow["status"].getStr == "output_limit" and overflow["truncated"].getBool
    check overflow["stdout"].getStr.len == 32 and overflow["exitCode"].getInt != 0
    let timeout = call("workShell", %*{"mode":"argv","argv":["sleep","3"]})
    check timeout["timedOut"].getBool and timeout["status"].getStr == "timed_out"

  test "toolchain preflight shares explicit shell PATH, never inherits host PATH":
    let bin = sandbox / "toolchain"
    createDir(bin)
    let executable = bin / "campaign-fixture"
    writeFile(executable, "#!/bin/sh\nprintf '%s' toolchain-ok\n")
    setFilePermissions(executable, {fpUserRead, fpUserWrite, fpUserExec})
    var policy = ShellPolicy(modes:{smArgv},allowSubdirectories:true,requireConfirmation:false,
      authorize:proc(req:ShellRequest):bool = req.executable=="campaign-fixture" and req.cwd==root)
    let originalPath = getEnv("PATH")
    putEnv("PATH",bin & $PathSep & originalPath)
    defer: putEnv("PATH",originalPath)
    check shellToolchainPreflight(policy,["campaign-fixture"])["allResolvable"].getBool()==false
    reg.register(newShellTool(root,session,policy))
    let missing=call("workShell",%*{"mode":"argv","argv":["campaign-fixture"],"cwd":""})
    check missing["status"].getStr()=="launch_failed"
    check missing["launchCode"].getStr()=="executable_not_in_configured_path"
    check missing["launchHint"].getStr().len>0
    policy.environment = @[("PATH",bin & $PathSep & "/usr/bin:/bin")]
    check shellToolchainPreflight(policy,["campaign-fixture"])["allResolvable"].getBool()
    reg.register(newShellTool(root,session,policy))
    for cwd in ["","."]:
      let result=call("workShell",%*{"mode":"argv","argv":["campaign-fixture"],"cwd":cwd})
      check result["status"].getStr()=="ok"
      check result["stdout"].getStr()=="toolchain-ok"
    check call("workShell",%*{"mode":"argv","argv":["campaign-fixture"],"cwd":".."})["status"].getStr()=="denied"
    policy.environment = @[("PATH","relative")]
    expect ValueError: discard shellToolchainPreflight(policy,["campaign-fixture"])
    expect ValueError: discard shellToolchainPreflight(ShellPolicy(),["../fixture"])

  test "local shell closes inherited high descriptors and rejects an unenforceable root process quota":
    let fd = posix.open((root / "tracked").cstring, O_RDONLY)
    doAssert fd >= 0
    # Create the witness even on hosts with a 1024 soft limit. Only this test
    # process changes its soft limit, and only within the existing hard limit.
    var original: RLimit
    doAssert getrlimit(RLIMIT_NOFILE, original) == 0
    if original.rlim_cur <= 2048:
      var raised = original
      raised.rlim_cur = 2049
      doAssert setrlimit(RLIMIT_NOFILE, raised) == 0, "The high-FD witness requires a hard limit above 2048"
    defer: doAssert setrlimit(RLIMIT_NOFILE, original) == 0
    let inherited = fcntl(fd, F_DUPFD, 2048)
    defer:
      discard close(fd)
      discard close(inherited)
    doAssert inherited >= 2048
    var policy = ShellPolicy(modes:{smArgv}, requireConfirmation:false,
      authorize:proc(req:ShellRequest):bool = req.executable == "test")
    reg.register(newShellTool(root,session,policy))
    let args = %*{"mode":"argv","argv":["test","!","-e","/proc/self/fd/" & $inherited]}
    check call("workShell", args)["status"].getStr == "ok"
    if getuid() == 0:
      policy.maxProcesses = 1
      reg.register(newShellTool(root,session,policy))
      check call("workShell", args)["status"].getStr == "launch_failed"

  test "dispatch refuses missing confirmation and suspends effects after executor loses its acknowledgement":
    var allowed = false
    var count = 0
    var policy = ShellPolicy(modes:{smArgv}, requireConfirmation:true,
      authorize:proc(req:ShellRequest):bool = req.executable == "unit-test")
    policy.executor = proc(req:ShellRequest, env:StringTableRef, timeout, cap, processes:int):SubprocessRunResult =
      inc count
      writeFile(root/"effect","applied")
      raise newException(IOError,"acknowledgement lost")
    reg.register(newShellTool(root,session,policy))
    let agent = newAgent(provider=newOpenAIProvider(apiKey="unused"), tools=reg, session=session,
      config=AgentConfig(enableTracing:false), confirmationHandler=
        proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} = return allowed)
    let tc = ToolCall(id:"one", name:"workShell", arguments: $(%*{"mode":"argv","argv":["unit-test"]}))
    let denied = waitFor agent.dispatchToolCall(tc,"test","r1")
    check denied.state == asDenied and "not approved" in denied.rawOutput
    check count == 0
    allowed = true
    reg.security = false
    let disabled = waitFor agent.dispatchToolCall(tc,"test","r2")
    check disabled.state == asDenied and "confirmation is disabled" in disabled.rawOutput
    reg.security = true
    expect ToolOutcomeUnknownError:
      discard waitFor agent.dispatchToolCall(tc,"test","r3")
    check count == 1 and readFile(root/"effect") == "applied"
    check agent.journal.indeterminateActions.len == 1
    let retry = waitFor agent.dispatchToolCall(tc,"test","r4")
    check retry.state == asDenied and "Reconcile" in retry.rawOutput and count == 1

  test "shell proof is host-owned, independent of exit status and durable":
    let storageRoot = sandbox / "shell-store"
    createDir(storageRoot)
    let store = newFileStorageBackend(storageRoot, "shell-proof")
    defer: store.close()
    let sess = newSession(storage=store)
    let target = root / "verified-output"
    var policy = ShellPolicy(modes:{smArgv}, requireConfirmation:false,
      authorize:proc(req:ShellRequest):bool = req.executable == "printf" or req.executable == "true")
    let opaque = newShellTool(root,sess,policy)
    check opaque.effectClass == teOpaque
    policy.effect.id = "fixture-v1"
    expect ValueError: discard newShellTool(root,sess,policy)
    policy.effect.prepare = proc(req:ShellRequest):JsonNode =
      %*{"path":target,"before":(if fileExists(target):readFile(target) else:"absent"),
        "after":"expected"}
    policy.effect.probe = proc(req:ShellRequest, witness:JsonNode):EffectProbeResult =
      if witness["path"].getStr == target and fileExists(target) and
          readFile(target) == witness["after"].getStr:
        return EffectProbeResult(state:epsPresent,evidence:sha256Hex(readFile(target)))
      EffectProbeResult(state:epsUnknown)
    var executions = 0
    policy.executor = proc(req:ShellRequest, env:StringTableRef, timeout, cap, processes:int):SubprocessRunResult =
      inc executions
      if req.executable == "printf": writeFile(target,"expected")
      return SubprocessRunResult(exitCode:0)
    let tools = newToolRegistry()
    tools.register(opaque)
    let agent = newAgent(provider=newOpenAIProvider(apiKey="unused"),session=sess,tools=tools,
      config=AgentConfig(enableTracing:false, requireVerifiedEffects:true, requireDurableEffects:true))
    proc dispatch(exe, id:string):ToolDispatchResult =
      waitFor agent.dispatchToolCall(ToolCall(id:id,name:"workShell",
        arguments: $(%*{"mode":"argv","argv":[exe]})),"fixture",agent.journal.newRunId())
    check dispatch("true","opaque").state == asDenied
    check executions == 0
    let verified = newShellTool(root,sess,policy)
    check verified.effectClass == teVerified and verified.action == nil
    tools.register(verified)
    check dispatch("printf","verified").state == asCompleted
    check executions == 1 and readFile(target) == "expected"
    check agent.journal.indeterminateActions.len == 0
    var proven = false
    for ev in agent.journal.events:
      if ev.kind == jekToolEffectConfirmed and ev.attributes{"state"}.getStr == "epsPresent":
        let rec = agent.journal.actions[ev.actionId]
        let receipt = parseJson(store.getArtifactRaw(rec.effectReceiptId))
        let meta = store.getArtifactMeta(receipt["artifactId"].getStr)
        check receipt["operationId"].getStr == rec.idempotencyKey
        check meta.isSome and meta.get.actionId == ev.actionId
        proven = true
    check proven
    removeFile(target)
    expect ToolOutcomeUnknownError: discard dispatch("true","false-success")
    check executions == 2 and agent.journal.indeterminateActions.len == 1
    check dispatch("printf","blocked").state == asDenied and executions == 2

  test "native shell verifies actual filesystem output, not exit zero":
    let target = root / "native-result"
    let command = "printf '%s' expected > native-result"
    let policy = ShellPolicy(modes:{smScript}, requireConfirmation:false,
      authorize:proc(req:ShellRequest):bool = req.script in [command,"true"],
      effect:ShellEffectContract(id:"native-file-fixture-v1",
        prepare:proc(req:ShellRequest):JsonNode =
          %*{"path":target,"before":(if fileExists(target):readFile(target) else:"absent"),
            "after":"expected"},
        probe:proc(req:ShellRequest,witness:JsonNode):EffectProbeResult =
          if witness["path"].getStr == target and fileExists(target) and
              readFile(target) == witness["after"].getStr:
            return EffectProbeResult(state:epsPresent,evidence:sha256Hex(readFile(target)))
          EffectProbeResult(state:epsUnknown)))
    reg.register(newShellTool(root,session,policy))
    let agent = newAgent(provider=newOpenAIProvider(apiKey="unused"),session=session,tools=reg,
      config=AgentConfig(enableTracing:false, requireVerifiedEffects:true))
    proc dispatch(script,id:string):ToolDispatchResult =
      waitFor agent.dispatchToolCall(ToolCall(id:id,name:"workShell",
        arguments: $(%*{"mode":"shell","script":script})),"fixture",agent.journal.newRunId())
    let ran = dispatch(command,"native-proof")
    check ran.state == asCompleted and readFile(target) == "expected"
    let output = parseJson(ran.rawOutput)
    check output["status"].getStr == "ok" and output["executor"].getStr == "native_process_group"
    check agent.journal.indeterminateActions.len == 0
    removeFile(target)
    expect ToolOutcomeUnknownError: discard dispatch("true","native-zero-without-effect")
    check not fileExists(target) and agent.journal.indeterminateActions.len == 1
    check dispatch(command,"native-replay-denied").state == asDenied
    check not fileExists(target)

  test "shell never accepts a host executor with unconfirmed termination":
    var executions = 0
    let policy = ShellPolicy(modes:{smArgv}, requireConfirmation:false,
      authorize:proc(req:ShellRequest):bool = true,
      executor:proc(req:ShellRequest, env:StringTableRef, timeout, cap, processes:int):SubprocessRunResult =
        inc executions
        SubprocessRunResult(exitCode:0,groupUnconfirmed:true))
    reg.register(newShellTool(root,session,policy))
    let agent = newAgent(provider=newOpenAIProvider(apiKey="unused"),session=session,tools=reg,
      config=AgentConfig(enableTracing:false))
    let tc = ToolCall(id:"unknown-group",name:"workShell",arguments: $(%*{"mode":"argv","argv":["true"]}))
    expect ToolOutcomeUnknownError: discard waitFor agent.dispatchToolCall(tc,"test","group1")
    check executions == 1 and agent.journal.indeterminateActions.len == 1
    check (waitFor agent.dispatchToolCall(tc,"test","group2")).state == asDenied
    check executions == 1

  test "native kernel lock refuses external writes and socket creation or fails closed":
    let outside = sandbox / "outside-lock"
    writeFile(outside,"unchanged")
    let target = root / "inside-lock"
    var sysRoots = @["/usr"]
    for path in ["/bin","/lib","/lib64"]:
      if dirExists(path): sysRoots.add(path)
    let policy = ShellPolicy(modes:{smScript,smArgv}, requireConfirmation:false,
      kernelLock:KernelLockPolicy(enabled:true,readOnlyRoots:sysRoots,writableRoots: @[root]),
      authorize:proc(req:ShellRequest):bool = true)
    reg.register(newShellTool(root,session,policy))
    let cmd = "if (printf bad > " & quoteShell(outside) & "); then exit 31; fi; " &
      "printf good > " & quoteShell(target)
    let result = call("workShell",%*{"mode":"shell","script":cmd})
    check result["kernelLockRequested"].getBool
    if kernelLockAbi() < 3:
      check result["status"].getStr == "launch_failed"
      check not fileExists(target)
    else:
      check result["status"].getStr == "ok"
      check fileExists(target)
      if fileExists(target): check readFile(target) == "good"
      let network = call("workShell",%*{"mode":"argv","argv":["python3","-I","-c",
        "import socket, errno\ntry:\n socket.socket()\nexcept OSError as e:\n assert e.errno == errno.EPERM\nelse:\n raise SystemExit(32)"]})
      check network["status"].getStr == "ok"
    check readFile(outside) == "unchanged"

  test "shell refuses replacement of its bound workspace":
    let work = sandbox / "shell-root"
    createDir(work)
    var executions = 0
    let policy = ShellPolicy(modes:{smArgv}, requireConfirmation:false,
      authorize:proc(req:ShellRequest):bool = true,
      executor:proc(req:ShellRequest, env:StringTableRef, timeout, cap, processes:int):SubprocessRunResult =
        inc executions
        SubprocessRunResult(exitCode:0))
    let tool = newShellTool(work,session,policy)
    moveDir(work,work & "-old")
    createDir(work)
    let output = parseJson(waitFor tool.action(%*{"mode":"argv","argv":["true"]}))
    check output["status"].getStr == "denied" and executions == 0

  test "one host policy governs ignored files, hidden paths, visibility and confirmations at dispatch":
    writeFile(root/".gitignore","ignored*.txt\n")
    writeFile(root/"ignored.txt","private token")
    writeFile(root/".editorconfig","config token")
    writeFile(root/".env","secret token")
    proc names(registry:ToolRegistry, tool:string, args:JsonNode):string =
      waitFor registry.getTool(tool).action(args)
    check "ignored.txt" notin names(reg,"workspaceList",%*{})
    check "ignored.txt" notin names(reg,"workSearch",%*{"query":"token"})
    check call("workRead",%*{"path":"ignored.txt"})["code"].getStr == "mandate_denied"
    var policy = defaultProjectFilePolicy()
    policy.hiddenPaths = @[".editorconfig", ".gitignore", ".git"]
    policy.reservedPaths = @["private/"]
    policy.hiddenGrants = {paList,paRead,paSearch}
    policy.grants[pcIgnored] = {paList,paRead,paSearch}
    let tools = newToolRegistry(newProjectTools(root,session,{pfCreate,pfEdit},
      policy=policy,confirmations={pfEdit}))
    var confirmations: seq[string]
    let agent = newAgent(provider=newOpenAIProvider(apiKey="unused"),session=session,tools=tools,
      config=AgentConfig(enableTracing:false), confirmationHandler=
        proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
          confirmations.add(name)
          return false)
    proc dispatch(name:string,args:JsonNode):ToolDispatchResult =
      waitFor agent.dispatchToolCall(ToolCall(id:"repeat",name:name,arguments: $args),"scenario","scope")
    check "ignored.txt" in dispatch("workspaceList",%*{}).rawOutput
    check "ignored.txt" in dispatch("workSearch",%*{"query":"token"}).rawOutput
    check parseJson(dispatch("workRead",%*{"path":"ignored.txt"}).rawOutput)["content"].getStr == "private token"
    check "ignored.txt" in parseJson(dispatch("workChanges",%*{}).rawOutput)["output"].getStr
    check ".env" notin dispatch("workspaceList",%*{}).rawOutput
    check ".env" notin parseJson(dispatch("workChanges",%*{}).rawOutput)["output"].getStr
    check parseJson(dispatch("workRead",%*{"path":".editorconfig"}).rawOutput)["content"].getStr == "config token"
    let hiddenEdit = dispatch("workEdit",%*{"path":".editorconfig","expectedRevision":sha256Hex("config token"),
      "oldText":"config","newText":"bad"})
    check hiddenEdit.state == asDenied and hiddenEdit.diagnosticCode == "tool_forbidden"
    check readFile(root/".editorconfig") == "config token"
    for dest in [".git/config", ".env", "private/file", "ignored-new.txt"]:
      let denied = dispatch("workCreate",%*{"path":dest,"content":"bad"})
      check denied.state == asDenied and denied.diagnosticCode == "tool_forbidden"
    let reject = dispatch("workEdit",%*{"path":"ignored.txt","expectedRevision":sha256Hex("private token"),
      "oldText":"private","newText":"bad"})
    check reject.state == asDenied and reject.diagnosticCode == "tool_forbidden"
    check confirmations.len == 0 and readFile(root/"ignored.txt") == "private token"
    let created = dispatch("workCreate",%*{"path":"new/file","content":"safe"})
    check created.state == asCompleted and parseJson(created.rawOutput)["applied"].getBool
    check readFile(root/"new/file") == "safe" and confirmations.len == 0
    let refused = dispatch("workEdit",%*{"path":"new/file","expectedRevision":sha256Hex("safe"),"oldText":"safe","newText":"bad"})
    check refused.state == asDenied and "not approved" in refused.rawOutput
    check confirmations == @["workEdit"] and readFile(root/"new/file") == "safe"
    for name in ["workDelete","workMove"]:
      check dispatch(name,%*{"path":"new/file"}).diagnosticCode == "wrong_tool"

  test "a commit advances ordinary workspace inspection but leaves mandate pinned":
    let mandate = newToolRegistry(newWorkTools(root,session,modifiableFiles= @["tracked"]))
    let before = runGit(root,["rev-parse","HEAD"]).output.strip
    writeFile(root/"tracked","next")
    doAssert runGit(root,["add","tracked"]).exitCode == 0
    doAssert runGit(root,["-c","user.name=T","-c","user.email=t@example.org","commit","-qm","next"]).exitCode == 0
    let head = runGit(root,["rev-parse","HEAD"]).output.strip
    check head != before and call("workChanges",%*{})["head"].getStr == head
    check call("workRead",%*{"path":"tracked"})["revision"].getStr == sha256Hex("next")
    check call("workEdit",%*{"path":"tracked","expectedRevision":sha256Hex("original"),
      "oldText":"next","newText":"replacement"})["code"].getStr == "stale_revision"
    let response = parseJson(waitFor mandate.getTool("workRead").action(%*{"path":"tracked"}))
    check response["code"].getStr == "mandate_denied" and "HEAD differs" in response["message"].getStr

  test "a clipped single instruction line cannot authorize a file mutation":
    writeFile(root/"AGENTS.md", repeat("line ", 1100) & "FINAL_INSTRUCTION")
    let provider = GuidanceProbe(options:defaultGenerationOptions())
    let tools = newToolRegistry(newProjectTools(root,session,{pfCreate},confirmations={}))
    let agent = newAgent("probe",provider,tools=tools,session=session,executionMode=emReAct,
      config=AgentConfig(maxContextTokens:16384, enableTracing:false))
    agent.attachProjectGuidance(root,defaultProjectFilePolicy(),
      ProjectGuidance(names: @["AGENTS.md"],targets: @[
        GuidanceTarget(tool:"workCreate",fields: @["path"],beforeEffect:true)]))
    check agent.runSync("Propose a file").status == rsCompleted
    require provider.sent.len == 2
    let projected = provider.sent[0].mapIt(it.content).join("\n")
    check "[line truncated]" in projected and "FINAL_INSTRUCTION" notin projected
    check provider.sent[1].anyIt(it.role == Role.Tool and "refreshed project guidance" in it.content)
    check not fileExists(root/"new-file")


  test "strict durable editor and project mutations confirm actual postconditions":
    let store = newFileStorageBackend(sandbox / "durable-effects", "native")
    defer: store.close()
    let owner = newAgent(offline=true, storage=store)
    owner.tools.registerAll(newProjectTools(root, owner.session, {pfCreate,pfEdit,pfMove,pfDelete}, confirmations={}))
    owner.config.requireVerifiedEffects = true
    owner.config.requireDurableEffects = true
    proc invokeEffect(name: string, args: JsonNode): JsonNode =
      let r = waitFor owner.dispatchToolCall(ToolCall(id:name, name:name, arguments: $args), "", owner.journal.newRunId())
      require r.state == asCompleted
      let record = owner.journal.actions[r.actionId]
      check record.effectClass == "teVerified"
      check record.effectRecorded and record.effectConfirmed
      check record.idempotencyKey.len == 64
      parseJson(store.getArtifactRaw(record.effectReceiptId))
    discard invokeEffect("workCreate", %*{"path":"created","content":"one"})
    check readFile(root/"created") == "one"
    discard invokeEffect("workEdit", %*{"path":"created","expectedRevision":sha256Hex("one"),
      "oldText":"one","newText":"two"})
    check readFile(root/"created") == "two"
    discard invokeEffect("workMove", %*{"path":"created","destination":"moved","expectedRevision":sha256Hex("two")})
    check not fileExists(root/"created") and readFile(root/"moved") == "two"
    discard invokeEffect("workDelete", %*{"path":"moved","expectedRevision":sha256Hex("two")})
    check not fileExists(root/"moved")
    check owner.journal.indeterminateActions.len == 0

  test "scoped filesystem mutations share the durable effect contract":
    let store = newFileStorageBackend(sandbox / "scope-effects", "native-scope")
    defer: store.close()
    let owner = newAgent(offline=true, storage=store)
    let scopes = newWorkspaceScopes(ScopePolicy(mode:singleRoot,
      roots: @[FileGrant(root:root, operations:{discover,readFile,makeDir,createFile,editFile,moveFile,deleteFile})],
      confirmations:{}))
    scopes.bindSession(owner.session)
    owner.tools.registerAll(scopes.scopeTools())
    owner.config.requireVerifiedEffects = true
    owner.config.requireDurableEffects = true
    proc invokeEffect(name: string, args: JsonNode) =
      let r = waitFor owner.dispatchToolCall(ToolCall(id:name, name:name, arguments: $args), "", owner.journal.newRunId())
      require r.state == asCompleted
      check owner.journal.actions[r.actionId].effectConfirmed
    let dest = root/"nested"/"a"
    invokeEffect("scopeMakeDir", %*{"path":root/"nested"})
    check dirExists(root/"nested")
    invokeEffect("scopeCreateFile", %*{"path":dest,"content":"one"})
    invokeEffect("scopeEditFile", %*{"path":dest,"content":"two","revision":sha256Hex("one")})
    invokeEffect("scopeMoveFile", %*{"path":dest,"destination":root/"moved","revision":sha256Hex("two")})
    check not fileExists(dest) and readFile(root/"moved") == "two"
    invokeEffect("scopeDeleteFile", %*{"path":root/"moved","revision":sha256Hex("two")})
    check not fileExists(root/"moved")
    check owner.journal.indeterminateActions.len == 0
