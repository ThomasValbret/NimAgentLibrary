import std/[json, os, strtabs, strutils, tempfiles, unittest]
import nimagent/tools/[shell, windows_shell]
import nimagent/utils/platform
import nimagent/workspace/fingerprint
import nimagent/workspace/windows_job_guardian
import nimagent/runtime/journal
import nimagent/storage/backend
when NimAgentPlatformWindows:
  import ./fixtures/windows_links

when NimAgentPlatformWindows:
  if paramCount()>0 and paramStr(1)==WindowsJobGuardianProtocol:
    quit(windowsJobGuardianMain())
  if paramCount()==4 and paramStr(1)=="--workspace-crash":
    let store=newFileStorageBackend(paramStr(2),"workspace-crash")
    let journal=recoverJournal("workspace-crash",store)
    let lease=createWindowsWorkspace(paramStr(3),
      @[WindowsSeedFile(path:"input",content:"seed")],journal=journal)
    if paramStr(4)=="running": lease.beginWindowsWorkspaceRun()
    stdout.write(lease.sandboxProfile)
    stdout.flushFile()
    quit(83)

suite "Windows sandbox contract":
  test "durable lease phases fail closed and remain in the existing journal":
    let root=createTempDir("nimagent-win-lease-ledger-","")
    defer: removeDir(root)
    let store=newFileStorageBackend(root,"lease")
    defer: store.close()
    let j=recoverJournal("lease",store)
    var entry=WindowsLeaseRecord(profile:"nimagent." & repeat('a',32),
      parent:"fixture-parent",parentIdentity:"parent-id",physicalParent:"physical-parent")
    check validWindowsLeaseName(entry.profile)
    check not validWindowsLeaseName("nimagent../bad")
    recordWindowsLease(j,entry,wlpReserved)
    check not windowsLeaseCanClean(windowsLeaseRecord(j,entry.profile))
    entry.sid="fixture-sid"
    recordWindowsLease(j,entry,wlpProfileCreated)
    entry.rootIdentity="root-id"
    entry.physicalRoot="physical-root"
    recordWindowsLease(j,entry,wlpRootBound)
    recordWindowsLease(j,entry,wlpReady)
    check windowsLeaseCanClean(windowsLeaseRecord(j,entry.profile))
    entry.runNonce=repeat('c',32)
    recordWindowsLease(j,entry,wlpRunStarted)
    let active=windowsLeaseRecord(j,entry.profile)
    check not windowsLeaseCanClean(active)
    check windowsJobReceiptName(entry.profile,entry.runNonce).len<=80
    validateWindowsSeeds(@[WindowsSeedFile(path:windowsJobReceiptName(entry.profile,entry.runNonce))],0)
    check matchesWindowsJobReceipt(active,"nimagent-job-empty-v1:" & entry.runNonce)
    check not matchesWindowsJobReceipt(active,"nimagent-job-empty-v1:" & repeat('d',32))
    check not matchesWindowsJobReceipt(active,"nimagent-job-empty-v1:")
    check not matchesWindowsJobReceipt(active,"nimagent-job-empty-v1:" & entry.runNonce & "\n")
    expect ValueError: recordWindowsLease(j,entry,wlpCleanupStarted)
    recordWindowsLease(j,entry,wlpRunConfirmed)
    expect ValueError: recordWindowsLease(j,entry,wlpRunStarted)
    entry.runNonce=repeat('d',32)
    recordWindowsLease(j,entry,wlpRunStarted)
    recordWindowsLease(j,entry,wlpUncertain)
    check not windowsLeaseCanClean(windowsLeaseRecord(j,entry.profile))
    recordWindowsLease(j,entry,wlpRunConfirmed)
    entry.runNonce=repeat('c',32)
    expect ValueError: recordWindowsLease(j,entry,wlpRunStarted)
    entry.runNonce=repeat('d',32)
    check windowsLeaseCanClean(windowsLeaseRecord(j,entry.profile))
    check outstandingWindowsLeases(j).len==1
    recordWindowsLease(j,entry,wlpCleanupStarted)
    recordWindowsLease(j,entry,wlpRootRemoved)
    recordWindowsLease(j,entry,wlpClosed)
    check outstandingWindowsLeases(j).len==0
    check windowsLeaseRecord(j,entry.profile).phase==wlpClosed
    expect ValueError: recordWindowsLease(j,entry,wlpRunStarted)

  test "durable lease rejects a changed resource identity":
    let root=createTempDir("nimagent-win-lease-identity-","")
    defer: removeDir(root)
    let store=newFileStorageBackend(root,"lease")
    defer: store.close()
    let j=recoverJournal("lease",store)
    var entry=WindowsLeaseRecord(profile:"nimagent." & repeat('b',32),
      parent:"fixture-parent",parentIdentity:"parent-id",physicalParent:"physical-parent")
    recordWindowsLease(j,entry,wlpReserved)
    entry.sid="fixture-sid"
    recordWindowsLease(j,entry,wlpProfileCreated)
    entry.rootIdentity="root-id"
    entry.physicalRoot="physical-root"
    recordWindowsLease(j,entry,wlpRootBound)
    entry.parentIdentity="different-id"
    let before=j.events.len
    expect ValueError: recordWindowsLease(j,entry,wlpReady)
    check j.events.len==before
    # Malformed durable event must never be treated as a cleanup authority.
    discard j.emitEvent(jekPolicyDecision,attributes= %*{"windowsLease":entry.profile,
      "phase":"wlpReady","parent":entry.parent,"parentIdentity":entry.parentIdentity,
      "physicalParent":entry.physicalParent,"sid":entry.sid,
      "rootIdentity":entry.rootIdentity,"physicalRoot":entry.physicalRoot})
    expect ValueError: discard windowsLeaseRecord(j,entry.profile)

  test "argv uses CRT escaping without shell interpretation":
    check quoteWindowsArgument("") == "\"\""
    check quoteWindowsArgument("a b") == "\"a b\""
    check quoteWindowsArgument("a\"b") == "\"a\\\"b\""
    check quoteWindowsArgument("a\\") == "\"a\\\\\""
    check windowsCommandLine("C:\\Program Files\\tool.exe",@["a b","&"]) ==
      "\"C:\\Program Files\\tool.exe\" \"a b\" \"&\""
    expect ValueError: discard quoteWindowsArgument("a\0b")

  test "LPAC policy is explicit and never selected by default":
    check WindowsShellOptions().containerMode==wcmAppContainer
    check not SubprocessRunResult().windowsLpacVerified
    let opts=WindowsShellOptions(containerMode:wcmLessPrivileged)
    check opts.containerMode==wcmLessPrivileged
    when not NimAgentPlatformWindows:
      let refused=runWindowsSandbox("nimagent.fixture","missing",@[],getTempDir(),
        WindowsSandboxLimits(),1000,1024,mode=wcmLessPrivileged)
      check refused.launchFailed and not refused.windowsLpacVerified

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
    test "provisioned crash recovery cleans confirmed idle workspace only":
      let parent=getEnv("NIMAGENT_WINDOWS_WORKSPACE_PARENT")
      if parent.len==0:
        echo "NOT QUALIFIED: configure trusted workspace parent"
        skip()
      else:
        let state=createTempDir("nimagent-win-crash-state-","")
        defer: removeDir(state)
        let ran=runSubprocessArgv(getAppFilename(),
          @["--workspace-crash",state,parent,"idle"],timeoutMs=30000,
          separateOutput=true,maxOutputBytes=8192)
        checkpoint(ran.launchError & " " & ran.stderr)
        require ran.exitCode==83 and not ran.groupUnconfirmed
        let profile=ran.stdout.strip
        require validWindowsLeaseName(profile)
        let store=newFileStorageBackend(state,"workspace-crash")
        defer: store.close()
        let journal=recoverJournal("workspace-crash",store)
        let entry=windowsLeaseRecord(journal,profile)
        check entry.phase==wlpReady
        check dirExists(parent/profile)
        check recoverWindowsWorkspace(journal,profile)
        check not dirExists(parent/profile)
        check recoverWindowsWorkspace(journal,profile)
        check outstandingWindowsLeases(journal).len==0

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
        let store=newFileStorageBackend(outsideDir/"storage","transfer")
        defer: store.close()
        let journal=recoverJournal("transfer",store)
        let lease=createWindowsWorkspace(parent,@[WindowsSeedFile(path:"input",content:"seed")],
          journal=journal)
        defer: discard lease.closeWindowsWorkspace()
        let root=lease.workspace
        check readFile(root/"input")=="seed"
        check lease.workspaceState==wwsReady
        expect IOError: discard recoverWindowsWorkspace(journal,lease.sandboxProfile)
        lease.bindWindowsWorkspaceJournal(journal)
        lease.beginWindowsWorkspaceRun()
        check not lease.closeWindowsWorkspace()
        lease.finishWindowsWorkspaceRun(true)
        let execute=newDisposableWindowsShellExecutor(lease,
          WindowsShellOptions(allowedExecutables: @[exe],guardianExecutable:getAppFilename()))
        let env=newStringTable(modeCaseSensitive)
        let req=ShellRequest(mode:smArgv,cwd:root,executable:exe,args: @["workspace"])
        let ran=execute(req,env,10_000,8192,0)
        checkpoint(ran.launchError & " " & ran.stderr)
        check ran.exitCode==0 and ran.stdout.strip=="seed"
        check lease.workspaceState==wwsReady
        let witnessed=windowsLeaseRecord(journal,lease.sandboxProfile)
        check witnessed.runNonce.len==32
        check readFile(store.sessionDir/windowsJobReceiptName(witnessed.profile,witnessed.runNonce))==
          "nimagent-job-empty-v1:" & witnessed.runNonce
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
        let junction=fixtureWindowsLink("junction",root/"junction",outsideDir)
        checkpoint(junction.output)
        require junction.exitCode==0
        check readFile(root/"junction"/"sentinel")=="original"
        expect ValueError: discard lease.exportWindowsCandidate(journal,repeat('a',40))
        check lease.closeWindowsWorkspace()
        check lease.closeWindowsWorkspace()
        check lease.workspaceState==wwsClosed
        check windowsLeaseRecord(journal,lease.sandboxProfile).phase==wlpClosed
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

    test "provisioned LPAC requires verified opt-out before resume":
      # Fixture executable and dependencies must be explicitly readable by
      # the package SID or ALL RESTRICTED APPLICATION PACKAGES; no ACL changes
      # are performed by the SDK. Same profile/root as provisioned standard test.
      let profile=getEnv("NIMAGENT_WINDOWS_PROFILE")
      let root=getEnv("NIMAGENT_WINDOWS_WORKSPACE")
      let exe=getEnv("NIMAGENT_WINDOWS_LPAC_FIXTURE")
      if profile.len==0 or root.len==0 or exe.len==0:
        echo "NOT QUALIFIED: configure explicitly LPAC-readable executable and dedicated profile/root"
        skip()
      else:
        let env=newStringTable(modeCaseSensitive)
        let req=ShellRequest(mode:smArgv,cwd:root,executable:exe,args: @["ok"])
        let normal=newWindowsShellExecutor(root,WindowsShellOptions(profile:profile,
          allowedExecutables: @[exe]))
        let normalRun=normal(req,env,10000,8192,0)
        checkpoint(normalRun.launchError & " " & normalRun.stderr)
        require normalRun.exitCode==0 and not normalRun.groupUnconfirmed
        check not normalRun.windowsLpacVerified
        let strict=newWindowsShellExecutor(root,WindowsShellOptions(profile:profile,
          allowedExecutables: @[exe],containerMode:wcmLessPrivileged))
        let ran=strict(req,env,10000,8192,0)
        checkpoint(ran.launchError & " " & ran.stderr)
        require ran.exitCode==0 and not ran.groupUnconfirmed
        check ran.windowsLpacVerified and ran.sandboxLimitsApplied
        check ran.stdout.strip=="ok"
