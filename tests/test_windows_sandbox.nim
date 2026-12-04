import std/[json, os, strtabs, strutils, tempfiles, unittest]
import nimagent/tools/[shell, windows_shell]
import nimagent/utils/platform
import nimagent/workspace/fingerprint
import nimagent/runtime/journal
import nimagent/storage/backend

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

  test "workspace seed admission rejects aliases and metadata":
    validateWindowsSeeds(@[WindowsSeedFile(path:"src/main.nim",content:"hello")],5)
    for path in ["../outside","C:/file","x:stream","a\\b","CON.txt","nul","COM1",
                 "dir/.git/config","trailing.","trailing ","a//b"]:
      expect ValueError: validateWindowsSeeds(@[WindowsSeedFile(path:path)],100)
    expect ValueError:
      validateWindowsSeeds(@[WindowsSeedFile(path:"A"),WindowsSeedFile(path:"a")],100)
    expect ValueError:
      validateWindowsSeeds(@[WindowsSeedFile(path:"a/b"),WindowsSeedFile(path:"A")],100)
    expect ValueError:
      validateWindowsSeeds(@[WindowsSeedFile(path:"x",content:"123")],2)
    when not NimAgentPlatformWindows:
      expect ValueError: discard createWindowsWorkspace(getTempDir(),@[])

  test "Windows bundle canonical transfer preserves binary bytes and rejects digest or alias":
    let bundle=WindowsCandidateBundle(baseCommit:repeat('a',40),
      files: @[WindowsSeedFile(path:"z",content:"\0\xff"),WindowsSeedFile(path:"a",content:"x")])
    let encoded=encodeWindowsBundle(bundle)
    let digest=windowsBundleDigest(bundle)
    let decoded=decodeWindowsBundle(encoded,digest)
    check decoded.files[1].path=="z" and decoded.files[1].content=="\0\xff"
    check encodeWindowsBundle(decoded)==encoded
    expect ValueError: discard decodeWindowsBundle(encoded & " ",digest)
    expect ValueError:
      validateWindowsSeeds(@[WindowsSeedFile(path:"a/x"),WindowsSeedFile(path:"A/y")],100)

  when NimAgentPlatformWindows:
    test "provisioned disposable workspace isolates profile and deletes only own tree":
      let parent=getEnv("NIMAGENT_WINDOWS_WORKSPACE_PARENT")
      let exe=getEnv("NIMAGENT_WINDOWS_FIXTURE")
      if parent.len==0 or exe.len==0:
        echo "NOT QUALIFIED: configure trusted workspace parent and fixture executable"
        skip()
      else:
        let outsideDir=createTempDir("nimagent-outside-", "", parent)
        defer: removeDir(outsideDir)
        let outside=outsideDir/"sentinel"
        writeFile(outside,"original")
        let lease=createWindowsWorkspace(parent,@[WindowsSeedFile(path:"input",content:"seed")])
        defer: discard lease.closeWindowsWorkspace()
        let root=lease.workspace
        check readFile(root/"input")=="seed"
        check lease.workspaceState==wwsReady
        let store=newFileStorageBackend(outsideDir/"storage","transfer")
        defer: store.close()
        let journal=recoverJournal("transfer",store)
        lease.bindWindowsWorkspaceJournal(journal)
        lease.beginWindowsWorkspaceRun()
        check not lease.closeWindowsWorkspace()
        lease.finishWindowsWorkspaceRun(true)
        let execute=newDisposableWindowsShellExecutor(lease,
          WindowsShellOptions(allowedExecutables: @[exe]))
        let env=newStringTable(modeCaseSensitive)
        let req=ShellRequest(mode:smArgv,cwd:root,executable:exe,args: @["workspace"])
        let ran=execute(req,env,10_000,8192,0)
        checkpoint(ran.launchError & " " & ran.stderr)
        check ran.exitCode==0 and ran.stdout.strip=="seed"
        check lease.workspaceState==wwsReady
        check readFile(root/"input")=="changed"
        check readFile(outside)=="original"
        let foreignStore=newFileStorageBackend(outsideDir/"storage","foreign")
        defer: foreignStore.close()
        let foreign=recoverJournal("foreign",foreignStore)
        expect ValueError: lease.bindWindowsWorkspaceJournal(foreign)
        expect ValueError: discard lease.exportWindowsCandidate(foreign,repeat('a',40))
        let bundle=lease.exportWindowsCandidate(journal,repeat('a',40))
        let encoded=encodeWindowsBundle(bundle)
        check decodeWindowsBundle(encoded,windowsBundleDigest(bundle)).files.len==2
        discard journal.emitEvent(jekToolStarted,actionId="unresolved",attributes= %*{"toolName":"workShell"})
        expect ValueError: discard lease.exportWindowsCandidate(journal,repeat('a',40))
        journal.markActionReconciled("unresolved","fixture verified")
        # Create a junction in the owned tree as a trusted host fixture.
        # The cleanup must remove the junction entry, not traverse its target.
        let systemRoot=getEnv("SystemRoot")
        let junction=runSubprocessArgv(systemRoot/"System32"/"cmd.exe",
          @["/d","/c","mklink","/J",root/"junction",outsideDir])
        checkpoint(junction.output)
        require junction.exitCode==0
        check readFile(root/"junction"/"sentinel")=="original"
        expect ValueError: discard lease.exportWindowsCandidate(journal,repeat('a',40))
        check lease.closeWindowsWorkspace()
        check lease.closeWindowsWorkspace()
        check lease.workspaceState==wwsClosed
        check not dirExists(root)
        check readFile(outside)=="original"
        expect ValueError: discard execute(req,env,10_000,8192,0)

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
