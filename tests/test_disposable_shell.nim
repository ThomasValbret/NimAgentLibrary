import std/[json, os, strtabs, strutils, tempfiles, unittest]
import nimagent
import nimagent/tools/[shell, disposable_shell]
import nimagent/utils/platform
import nimagent/workspace/[fingerprint, candidate, namespace_lock, native_namespace]
import nimagent/runtime/journal
import nimagent/storage/backend

when NimAgentPlatformLinux:
  if paramCount() == 3 and paramStr(1) == "orphan-fixture":
    let root = paramStr(2)
    let parent = paramStr(3)
    let base = runGit(root/"repo",["rev-parse","HEAD"]).output.strip
    let c = reopenCandidate(root/"repo",base,root/"candidate",@["source"])
    let store = newFileStorageBackend(root/"storage","recovery")
    let j = recoverJournal("recovery",store)
    c.claimCandidateExecution(j)
    withWorktreeExclusiveLock(c.candidateExecutionLockPath):
      discard j.emitEvent(jekToolStarted,actionId="interrupted",message="interrupted shell",
        attributes= %*{"toolName":"workShell"})
      let limits = CgroupLimits(parent:parent)
      var record = c.reserveCandidateSandbox(j,limits)
      let lease = openCgroupLease(limits,record.name)
      c.bindCandidateSandbox(j,record,lease)
      let ran = runSubprocessArgv("/bin/sh",
        @["-c","setsid /bin/sleep 30 </dev/null >/dev/null 2>&1 & sleep 0.1"],
        sandbox=SubprocessSandboxOptions(cgroupProcsFd:lease.procsFd))
      doAssert ran.exitCode == 0
      doAssert "populated 1" in readFile(lease.path/"cgroup.events").splitLines
      # Real process exit without running lease cleanup or closing the journal.
      quit(83)

suite "disposable shell namespace profile":
  test "native launcher is optional and rejects malformed protocol":
    check runNativeNamespace(@[]) == NamespaceLockRefused
    check runNativeNamespace(@[NativeNamespaceVersion,"--","true"]) == NamespaceLockRefused
    let parent = createTempDir("nimagent-native-args-", "")
    defer: removeDir(parent)
    let root = parent/"workspace"
    let stage = parent/"stage"
    createDir(root)
    createDir(stage)
    let req = ShellRequest(mode:smArgv,cwd:root,executable:"echo",args: @["--","payload"])
    let opts = DisposableShellOptions(nativeLauncher:parent/"helper",
      cgroup:CgroupLimits(parent:"/delegated"))
    let args = nativeNamespaceArguments(root,stage,req,opts)
    check args == @[NativeNamespaceVersion,stage,root,"overlay","/work",
      $opts.temporaryBytes,"--","echo","--","payload"]
    check nativeNamespaceArguments(root,stage,req,opts,true)[3] == "candidate"
    var bad = opts
    bad.cgroup.parent = ""
    expect ValueError: discard nativeNamespaceArguments(root,stage,req,bad)
    bad = opts
    bad.forwardEnvironment = @["LD_PRELOAD"]
    expect ValueError: discard nativeNamespaceArguments(root,stage,req,bad)
    expect ValueError: discard newDisposableShellExecutor(root,opts)

  test "namespace lock helper rejects malformed command before execution":
    check runNamespaceLock(@[]) == NamespaceLockRefused
    check runNamespaceLock(@[NamespaceLockVersion,"--"]) == NamespaceLockRefused
    check runNamespaceLock(@["wrong","--","true"]) == NamespaceLockRefused

  test "host constructs private overlay and rejects out of scope targets":
    let root = createTempDir("nimagent-disposable-", "")
    defer: removeDir(root)
    let env = newStringTable(modeCaseSensitive)
    env["SECRET"] = "not forwarded"
    env["TEST_VALUE"] = "allowed"
    let req = ShellRequest(mode:smArgv, cwd:root, executable:root/"program",
      args: @["--ro-bind", "/", "/host"])
    let args = disposableArguments(root, req, env,
      DisposableShellOptions(forwardEnvironment: @["TEST_VALUE"]))
    check "--unshare-net" in args and "--unshare-pid" in args
    check "--disable-userns" in args and "--die-with-parent" in args
    check "--tmp-overlay" in args and "--overlay-src" in args
    check "not forwarded" notin args and "allowed" in args
    check args[args.find("--")+1..^1] == @["/work/program","--ro-bind","/","/host"]
    var bad = req
    bad.cwd = root.parentDir
    expect ValueError: discard disposableArguments(root,bad,env,DisposableShellOptions())
    bad = req
    bad.executable = "/etc/passwd"
    expect ValueError: discard disposableArguments(root,bad,env,DisposableShellOptions())
    expect ValueError:
      discard newDisposableShellExecutor(root,DisposableShellOptions(bubblewrap:root/"missing"))

  when NimAgentPlatformLinux:
    test "native namespace overlay and descendant teardown on provisioned host":
      let binary = getEnv("NIMAGENT_NATIVE_NAMESPACE")
      let parent = getEnv("NIMAGENT_TEST_CGROUP_PARENT")
      if binary.len == 0 or parent.len == 0:
        echo "NOT QUALIFIED: native namespace requires launcher and delegated cgroup"
        skip()
      else:
        let root = createTempDir("nimagent-native-live-", "")
        defer: removeDir(root)
        writeFile(root/"input","original")
        let opts = DisposableShellOptions(nativeLauncher:binary,
          bubblewrap:"/deliberately/unavailable/bwrap",cgroup:CgroupLimits(parent:parent))
        let execute = newDisposableShellExecutor(root,opts)
        let env = newStringTable(modeCaseSensitive)
        let script = "import os,socket,errno\n" &
          "assert os.getpid() == 2\n" &
          "assert not os.path.exists('/proc/self/status')\n" &
          "open('/work/input','w').write('changed')\n" &
          "open('/tmp/fixture','w').write('ok')\n" &
          "try:\n socket.socket()\nexcept OSError as e:\n assert e.errno == errno.EPERM\nelse:\n raise SystemExit(41)\n" &
          "pid=os.fork()\nif pid == 0:\n os.setsid(); os.close(1); os.close(2); __import__('time').sleep(30); os._exit(0)\n" &
          "print('locked')"
        let ran = execute(ShellRequest(mode:smArgv,cwd:root,executable:"python3",
          args: @["-I","-c",script]),env,10_000,8192,0)
        checkpoint(ran.stderr)
        check ran.exitCode == 0 and ran.stdout.strip == "locked"
        check not ran.groupUnconfirmed
        check readFile(root/"input") == "original"
        let second = execute(ShellRequest(mode:smScript,cwd:root,
          script:"cat input; test ! -e /tmp/fixture"),env,10_000,8192,0)
        check second.exitCode == 0 and second.stdout == "original"

    test "native candidate retains files and publishes only through the host on provisioned Linux":
      let binary = getEnv("NIMAGENT_NATIVE_NAMESPACE")
      let parent = getEnv("NIMAGENT_TEST_CGROUP_PARENT")
      if binary.len == 0 or parent.len == 0:
        echo "NOT QUALIFIED: native candidate requires launcher and delegated cgroup"
        skip()
      else:
        let root = createTempDir("nimagent-native-candidate-", "")
        defer: removeDir(root)
        let repo = root/"repo"
        createDir(repo)
        check runGit(repo,["init","-q"]).exitCode == 0
        writeFile(repo/"source","original")
        check runGit(repo,["add","."]).exitCode == 0
        check runGit(repo,["-c","user.name=T","-c","user.email=t@example.invalid",
          "commit","-qm","base"]).exitCode == 0
        let base = runGit(repo,["rev-parse","HEAD"]).output.strip
        let target = "refs/nimagent/candidates/native-test"
        let c = prepareCandidate(repo,base,root/"candidate",@["source"],publishRef=target)
        let storage = newFileStorageBackend(root/"storage","native")
        defer: storage.close()
        let agent = newAgent(offline=true,session=newSession(storage=storage),
          config=AgentConfig(enableTracing:false,requireDurableEffects:true))
        let edit = "test ! -e .git/config && printf after > source"
        agent.attachCandidateShell(c,ShellPolicy(modes:{smScript},requireConfirmation:false,
          authorize:proc(req:ShellRequest):bool = req.script in [edit,"cat source"]),
          DisposableShellOptions(nativeLauncher:binary,bubblewrap:"/missing/bwrap",
            cgroup:CgroupLimits(parent:parent)))
        for script in [edit,"cat source"]:
          let dispatched = waitFor agent.dispatchToolCall(ToolCall(id:script,name:"workShell",
            arguments: $(%*{"mode":"shell","script":script})),"fixture",agent.journal.newRunId())
          check dispatched.state == asCompleted
          let receipt = parseJson(dispatched.rawOutput)
          checkpoint($receipt)
          check receipt["status"].getStr == "ok"
          if script == "cat source": check receipt["stdout"].getStr == "after"
          check c.pendingCandidateSandbox(agent.journal).name.len == 0
        check readFile(repo/"source") == "original"
        check runGit(repo,["show-ref","--verify",target]).exitCode != 0
        let proof = c.verifyCandidate(agent.journal,"bytes",proc(dir:string):bool =
          readFile(dir/"source") == "after")
        check proof.passed
        check c.publishCandidate(agent.journal,proof).published
        check runGit(repo,["show",target & ":source"]).output.strip == "after"
        check readFile(repo/"source") == "original"

    test "composed profile explicitly wraps argv and rejects loader environment forwarding":
      let parent = createTempDir("nimagent-lock-args-", "")
      defer: removeDir(parent)
      let root = parent/"workspace"
      createDir(root)
      let helper = parent/"helper"
      writeFile(helper,"trusted fixture")
      let env = newStringTable(modeCaseSensitive)
      let req = ShellRequest(mode:smArgv,cwd:root,executable:"echo",
        args: @["--","payload"])
      let opts = DisposableShellOptions(kernelLockLauncher:helper)
      let args = disposableArguments(root,req,env,opts)
      check args[args.find("--")+1..^1] ==
        @[NamespaceLockPath,NamespaceLockVersion,"--","echo","--","payload"]
      let idx = args.find(NamespaceLockPath)
      check idx >= 2 and args[idx-2] == "--ro-bind" and args[idx-1] == expandFilename(helper)
      var bad = opts
      bad.forwardEnvironment = @["LD_PRELOAD"]
      expect ValueError: discard disposableArguments(root,req,env,bad)
      bad = opts
      bad.kernelLockLauncher = root/"missing"
      expect ValueError: discard disposableArguments(root,req,env,bad)
      writeFile(root/"local-helper","bad")
      bad.kernelLockLauncher = root/"local-helper"
      expect ValueError: discard disposableArguments(root,req,env,bad)

    test "all confinement layers on explicitly provisioned host":
      let binary = getEnv("NIMAGENT_DISPOSABLE_BWRAP")
      let helper = getEnv("NIMAGENT_NAMESPACE_LOCK")
      let parent = getEnv("NIMAGENT_TEST_CGROUP_PARENT")
      if binary.len == 0 or helper.len == 0 or parent.len == 0:
        echo "NOT QUALIFIED: composed profile needs bwrap, namespace lock executable and delegated cgroup"
        skip()
      else:
        let root = createTempDir("nimagent-composed-lock-", "")
        defer: removeDir(root)
        writeFile(root/"input","original")
        let opts = DisposableShellOptions(bubblewrap:binary,kernelLockLauncher:helper,
          cgroup:CgroupLimits(parent:parent))
        let execute = newDisposableShellExecutor(root,opts)
        let env = newStringTable(modeCaseSensitive)
        let script = "import socket,errno,os\n" &
          "open('/work/input','w').write('changed')\n" &
          "open('/tmp/fixture','w').write('ok')\n" &
          "try:\n socket.socket()\nexcept OSError as e:\n assert e.errno == errno.EPERM\nelse:\n raise SystemExit(41)\n" &
          "try:\n open('/proc/self/status').read()\nexcept OSError as e:\n assert e.errno in (errno.EACCES,errno.EPERM)\nelse:\n raise SystemExit(42)\n" &
          "print('locked')"
        let result = execute(ShellRequest(mode:smArgv,cwd:root,executable:"python3",
          args: @["-I","-c",script]),env,10_000,8192,0)
        checkpoint(result.stderr)
        check result.exitCode == 0 and result.stdout.strip == "locked"
        check not result.groupUnconfirmed
        check readFile(root/"input") == "original"

    test "real namespace and overlay canaries on explicitly provisioned host":
      let binary = getEnv("NIMAGENT_DISPOSABLE_BWRAP")
      if binary.len == 0:
        echo "NOT QUALIFIED: set NIMAGENT_DISPOSABLE_BWRAP to a trusted recent bwrap"
        skip()
      else:
        let root = createTempDir("nimagent-disposable-live-", "")
        defer: removeDir(root)
        writeFile(root/"input","original")
        let executor = newDisposableShellExecutor(root,DisposableShellOptions(bubblewrap:binary))
        let env = newStringTable(modeCaseSensitive)
        let req = ShellRequest(mode:smScript,cwd:root,
          script:"printf changed > input; printf temporary > newfile; cat input; test ! -e /host")
        let ran = executor(req,env,10_000,8192,0)
        check ran.exitCode == 0
        check not ran.launchFailed and not ran.groupUnconfirmed
        check ran.stdout == "changed"
        check readFile(root/"input") == "original"
        check not fileExists(root/"newfile")
        let again = executor(ShellRequest(mode:smScript,cwd:root,
          script:"test ! -e newfile; cat input"),env,10_000,8192,0)
        check again.exitCode == 0 and again.stdout == "original"
        # A failed TCP connection alone proves nothing on an offline host.
        # Compare actual namespace identities exposed by the kernel.
        for ns in ["net","pid","mnt","user","ipc","uts","cgroup"]:
          let path = "/proc/self/ns/" & ns
          let inside = executor(ShellRequest(mode:smArgv,cwd:root,executable:"readlink",
            args: @[path]),env,10_000,8192,0)
          check inside.exitCode == 0
          check inside.stdout.strip.len > 0
          check inside.stdout.strip != expandSymlink(path)
        # A fresh network namespace must have no IPv4 default route.
        let network = executor(ShellRequest(mode:smArgv,cwd:root,executable:"python3",
          args: @["-I","-c","lines=open('/proc/net/route').read().splitlines()[1:]\nassert all(line.split()[1] != '00000000' for line in lines)"]),env,10_000,8192,0)
        check network.exitCode == 0

    test "requested cgroup profile rejects a regular directory":
      let root = createTempDir("nimagent-not-cgroup-", "")
      defer: removeDir(root)
      expect ValueError: validateCgroupLimits(CgroupLimits(parent:root))

    test "real delegated cgroup admission and cleanup on provisioned host":
      let parent = getEnv("NIMAGENT_TEST_CGROUP_PARENT")
      if parent.len == 0:
        echo "NOT QUALIFIED: configure a delegated cgroup v2 parent"
        skip()
      else:
        let lease = openCgroupLease(CgroupLimits(parent:parent,maxTasks:16))
        let path = lease.path
        defer: discard closeCgroupLease(lease)
        check dirExists(path)
        # Only trusted local fixtures here; the production adapter adds namespaces.
        let ran = runSubprocessArgv("/bin/cat",@["/proc/self/cgroup"],
          sandbox=SubprocessSandboxOptions(cgroupProcsFd:lease.procsFd))
        check ran.exitCode == 0
        check path.lastPathPart in ran.output
        # A detached process can leave the leader's original process group.
        # It must still be a member of this leaf and be killed during teardown.
        let escaped = runSubprocessArgv("/bin/sh",
          @["-c","setsid /bin/sleep 30 </dev/null >/dev/null 2>&1 & sleep 0.1"],
          sandbox=SubprocessSandboxOptions(cgroupProcsFd:lease.procsFd))
        check escaped.exitCode == 0
        check "populated 1" in readFile(path/"cgroup.events").splitLines
        check closeCgroupLease(lease)
        check not dirExists(path)

    test "candidate shell requires a delegated group, never falls back to native":
      expect ValueError:
        discard newCandidateShellExecutor(nil,nil,DisposableShellOptions())

    test "persistent candidate commands and explicit publication on provisioned host":
      let binary = getEnv("NIMAGENT_DISPOSABLE_BWRAP")
      let parent = getEnv("NIMAGENT_TEST_CGROUP_PARENT")
      if binary.len == 0 or parent.len == 0:
        echo "NOT QUALIFIED: candidate namespace requires bwrap and delegated cgroup"
        skip()
      else:
        let root = createTempDir("nimagent-mission-sandbox-", "")
        defer: removeDir(root)
        let repo = root/"repo"
        createDir(repo)
        check runGit(repo,["init","-q"]).exitCode == 0
        writeFile(repo/"source","original")
        check runGit(repo,["add","."]).exitCode == 0
        check runGit(repo,["-c","user.name=T","-c","user.email=t@example.invalid",
          "commit","-qm","base"]).exitCode == 0
        let base = runGit(repo,["rev-parse","HEAD"]).output.strip
        let target = "refs/nimagent/candidates/sandbox-test"
        let c = prepareCandidate(repo,base,root/"candidate",@["source"],publishRef=target)
        let storage = newFileStorageBackend(root/"storage","mission")
        defer: storage.close()
        let agent = newAgent(offline=true,session=newSession(storage=storage),
          config=AgentConfig(enableTracing:false,requireDurableEffects:true))
        let journal = agent.journal
        let opts = DisposableShellOptions(bubblewrap:binary,cgroup:CgroupLimits(parent:parent))
        let firstScript = "test ! -e .git/config && printf after > source"
        agent.attachCandidateShell(c,ShellPolicy(modes:{smScript},requireConfirmation:false,
          authorize:proc(req:ShellRequest):bool = req.script in [firstScript,"cat source"]),opts)
        proc command(script,id:string):JsonNode =
          let dispatched = waitFor agent.dispatchToolCall(ToolCall(id:id,name:"workShell",
            arguments: $(%*{"mode":"shell","script":script})),"fixture",journal.newRunId())
          check dispatched.state == asCompleted
          parseJson(dispatched.rawOutput)
        let first = command(firstScript,"candidate-edit")
        check first["status"].getStr == "ok" and not first["groupTerminationUnconfirmed"].getBool
        let second = command("cat source","candidate-read")
        check second["status"].getStr == "ok" and second["stdout"].getStr == "after"
        check journal.indeterminateActions.len == 0
        check readFile(repo/"source") == "original"
        check runGit(repo,["show-ref","--verify",target]).exitCode != 0
        let proof = c.verifyCandidate(journal,"bytes",proc(dir:string):bool =
          readFile(dir/"source") == "after")
        check proof.passed
        let receipt = c.publishCandidate(journal,proof)
        check receipt.published
        check runGit(repo,["show",target & ":source"]).output.strip == "after"
        check readFile(repo/"source") == "original"

    test "orphan cgroup recovery is journal-bound on provisioned host":
      let parent = getEnv("NIMAGENT_TEST_CGROUP_PARENT")
      if parent.len == 0:
        echo "NOT QUALIFIED: configure delegated cgroup parent for recovery"
        skip()
      else:
        let root = createTempDir("nimagent-cgroup-recovery-", "")
        defer: removeDir(root)
        let repo = root/"repo"
        createDir(repo)
        check runGit(repo,["init","-q"]).exitCode == 0
        writeFile(repo/"source","base")
        check runGit(repo,["add","."]).exitCode == 0
        check runGit(repo,["-c","user.name=T","-c","user.email=t@example.invalid",
          "commit","-qm","base"]).exitCode == 0
        let base = runGit(repo,["rev-parse","HEAD"]).output.strip
        discard prepareCandidate(repo,base,root/"candidate",@["source"])
        let crashed = runSubprocessArgv(getAppFilename(),@["orphan-fixture",root,parent],
          timeoutMs=60_000)
        checkpoint(crashed.output)
        check crashed.exitCode == 83
        let reopened = newFileStorageBackend(root/"storage","recovery")
        defer: reopened.close()
        let recovered = recoverJournal("recovery",reopened)
        let resumed = reopenCandidate(repo,base,root/"candidate",@["source"])
        let record = resumed.pendingCandidateSandbox(recovered)
        require record.name.len > 0 and record.leafIdentity.len > 0
        let limits = CgroupLimits(parent:parent)
        let path = parent/record.name
        defer: discard recoverCgroupLeaf(limits,record.name,record.parentIdentity,record.leafIdentity)
        check not recoverCgroupLeaf(limits,record.name,record.parentIdentity,"wrong")
        check dirExists(path)
        check resumed.recoverCandidateSandbox(recovered)
        check not dirExists(path)
        check resumed.pendingCandidateSandbox(recovered).name.len == 0
        check recovered.indeterminateActions.len == 1
        check resumed.recoverCandidateSandbox(recovered)
