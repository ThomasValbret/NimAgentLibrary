import std/[os, strtabs, strutils, tempfiles, unittest]
import nimagent/tools/[shell, disposable_shell]
import nimagent/utils/platform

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
        let network = executor(ShellRequest(mode:smArgv,cwd:root,executable:"python3",
          args: @["-I","-c","import socket\ns=socket.socket()\ns.settimeout(1)\ntry:\n s.connect(('192.0.2.1',80))\nexcept OSError:\n pass\nelse:\n raise SystemExit(42)"]),env,10_000,8192,0)
        check network.exitCode == 0
