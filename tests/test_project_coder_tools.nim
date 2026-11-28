import std/[json, os, sequtils, strtabs, strutils, tempfiles, unittest]
import std/posix
import nimagent
import nimagent/[shell, worktools]
import nimagent/workspace/fingerprint
import nimagent/runtime/errors

suite "opt-in project tools and authorized processes":
  setup:
    let sandbox = createTempDir("nimcoder-test-", "")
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

  test "local shell closes inherited high descriptors and rejects an unenforceable root process quota":
    let fd = posix.open((root / "tracked").cstring, O_RDONLY)
    doAssert fd >= 0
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
