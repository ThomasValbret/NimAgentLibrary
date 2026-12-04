import std/[os, strtabs, strutils, tempfiles, unittest]
import nimagent/tools/[shell, windows_shell]
import nimagent/utils/platform

suite "Windows sandbox contract":
  test "argv uses CRT escaping without shell interpretation":
    check quoteWindowsArgument("") == "\"\""
    check quoteWindowsArgument("a b") == "\"a b\""
    check quoteWindowsArgument("a\"b") == "\"a\\\"b\""
    check quoteWindowsArgument("a\\") == "\"a\\\\\""
    check windowsCommandLine("C:\\Program Files\\tool.exe",@["a b","&"]) ==
      "\"C:\\Program Files\\tool.exe\" \"a b\" \"&\""
    expect ValueError: discard quoteWindowsArgument("a\0b")

  test "profile and resource policy fail closed":
    check validWindowsProfile("nimagent.fixture-123")
    check not validWindowsProfile("existing-profile")
    check not validWindowsProfile("nimagent.\\bad")
    expect ValueError: validateWindowsLimits(WindowsSandboxLimits(maxProcesses:0))
    expect ValueError: discard windowsProfileSid("other")
    when not NimAgentPlatformWindows:
      expect ValueError:
        discard newWindowsShellExecutor(getTempDir(),WindowsShellOptions())

  when NimAgentPlatformWindows:
    test "native Windows job and AppContainer fixture on provisioned host":
      let profile=getEnv("NIMAGENT_WINDOWS_PROFILE")
      let root=getEnv("NIMAGENT_WINDOWS_WORKSPACE")
      let exe=getEnv("NIMAGENT_WINDOWS_FIXTURE")
      if profile.len==0 or root.len==0 or exe.len==0:
        echo "NOT QUALIFIED: configure dedicated profile, ACL workspace and trusted fixture"
        skip()
      else:
        let execute=newWindowsShellExecutor(root,WindowsShellOptions(profile:profile,
          allowedExecutables: @[exe]))
        let env=newStringTable(modeCaseSensitive)
        let req=ShellRequest(mode:smArgv,cwd:root,executable:exe,args: @["ok"])
        let ran=execute(req,env,10_000,8192,0)
        checkpoint(ran.launchError & " " & ran.stderr)
        check ran.exitCode==0 and ran.stdout.strip=="ok"
        check ran.sandboxLimitsApplied and not ran.groupUnconfirmed
        var flood=req
        flood.args = @["flood"]
        let capped=execute(flood,env,10_000,128,0)
        check capped.outputLimitExceeded and capped.stdout.len+capped.stderr.len<=128
        check not capped.groupUnconfirmed
        var slow=req
        slow.args = @["sleep"]
        let stopped=execute(slow,env,100,8192,0)
        check stopped.timedOut and not stopped.groupUnconfirmed
        var descendant=req
        descendant.args = @["descendant"]
        let reaped=execute(descendant,env,10_000,8192,0)
        checkpoint(reaped.stderr)
        check reaped.exitCode==0 and not reaped.groupUnconfirmed
        check reaped.stdout.strip.len>0
        let outside=getEnv("NIMAGENT_WINDOWS_OUTSIDE_CANARY")
        if outside.len>0:
          let before=readFile(outside)
          var files=req
          files.args = @["files",outside]
          let verified=execute(files,env,10_000,8192,0)
          checkpoint(verified.stderr)
          check verified.exitCode==0 and verified.stdout.strip=="outside denied"
          check readFile(root/"sandbox-write-canary")=="inside"
          check readFile(outside)==before
        else: echo "NOT QUALIFIED: external file access canary absent"
        var refused=req
        refused.mode=smScript
        check execute(refused,env,1000,8192,0).launchFailed
