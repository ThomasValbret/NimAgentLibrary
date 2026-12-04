import std/[os, strtabs, strutils, tempfiles, unittest]
import nimagent/tools/[shell, disposable_shell]
import nimagent/utils/platform
import nimagent/workspace/fingerprint

suite "disposable shell namespace profile":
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
