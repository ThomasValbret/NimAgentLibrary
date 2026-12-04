## No provider calls; selection, refusal and actual SDK attachment.
import std/[os, tempfiles, unittest, strtabs, strutils, json]
import nimagent
import nimagent/tools/confinement
import nimagent/utils/platform

proc policy():ShellPolicy =
  ShellPolicy(modes:{smArgv},requireConfirmation:false,
    authorize:proc(req:ShellRequest):bool=false)

suite "Optional common confinement composition":
  test "none leaves the standard agent unchanged, does not install a shell":
    let a=buildAgent("plain",AgentOptions(offline:true),
      ConfinementPlan(),ShellPolicy())
    check not a.tools.hasTool("workShell")
    check confinementBackend(ConfinementPlan())=="none"
    expect ValueError: a.attachConfinedShell(ConfinementPlan(),policy())
    check not a.tools.hasTool("workShell")

  test "backends are explicit, not selected from the current host":
    check confinementBackend(ConfinementPlan(kind:cfLinuxKernel))=="linux-landlock-seccomp"
    check confinementBackend(ConfinementPlan(kind:cfLinuxDisposable))=="linux-bubblewrap-overlay"
    check confinementBackend(ConfinementPlan(kind:cfLinuxDisposable,
      overlay:DisposableShellOptions(nativeLauncher:"/trusted/native")))=="linux-native-overlay"
    check confinementBackend(ConfinementPlan(kind:cfLinuxCandidate))=="linux-bubblewrap-candidate"
    check confinementBackend(ConfinementPlan(kind:cfWindowsProfile))=="windows-appcontainer"
    check confinementBackend(ConfinementPlan(kind:cfWindowsDisposable,
      windowsOptions:WindowsShellOptions(containerMode:wcmLessPrivileged)))=="windows-lpac-disposable"
    check confinementPlatformSupported(cfLinuxKernel)==NimAgentPlatformLinux
    check confinementPlatformSupported(cfWindowsProfile)==NimAgentPlatformWindows

  test "incompatible platform and invalid configurations do not register a shell":
    let a=buildAgent("refusals",AgentOptions(offline:true))
    let root=createTempDir("nimagent-confinement-","")
    defer: removeDir(root)
    let unavailable=ConfinementPlan(kind:cfLinuxDisposable,overlayWorkspace:root,
      overlay:DisposableShellOptions(bubblewrap:root/"missing"))
    expect ValueError: a.attachConfinedShell(unavailable,policy())
    expect ValueError: discard buildAgent("invalid",AgentOptions(offline:true),unavailable,policy())
    check not a.tools.hasTool("workShell")
    expect ValueError: a.attachConfinedShell(ConfinementPlan(kind:cfLinuxCandidate),policy())
    expect ValueError: a.attachConfinedShell(ConfinementPlan(kind:cfWindowsDisposable),policy())
    check not a.tools.hasTool("workShell")
    when not NimAgentPlatformWindows:
      expect ValueError: a.attachConfinedShell(ConfinementPlan(kind:cfWindowsProfile,
        profileWorkspace:root),policy())
    when not NimAgentPlatformLinux:
      expect ValueError: a.attachConfinedShell(ConfinementPlan(kind:cfLinuxKernel,
        kernelWorkspace:root,kernel:KernelLockPolicy(enabled:true)),policy())

  when NimAgentPlatformLinux:
    test "native selection never falls back to a present bubblewrap executable":
      let root=createTempDir("nimagent-confinement-native-","")
      defer: removeDir(root)
      let a=buildAgent("native-refusal",AgentOptions(offline:true))
      let plan=ConfinementPlan(kind:cfLinuxDisposable,overlayWorkspace:root,
        overlay:DisposableShellOptions(nativeLauncher:root/"missing",bubblewrap:"/bin/true"))
      expect ValueError: a.attachConfinedShell(plan,policy())
      check not a.tools.hasTool("workShell")

    test "composition registers the existing shell and preserves host authorization":
      let root=createTempDir("nimagent-confinement-overlay-","")
      defer: removeDir(root)
      # /bin/true is only a construction fixture, never a sandbox claim.
      # Authorization is deliberately false: no process may be launched.
      let plan=ConfinementPlan(kind:cfLinuxDisposable,overlayWorkspace:root,
        overlay:DisposableShellOptions(bubblewrap:"/bin/true"))
      var conflicting=policy()
      conflicting.executor=proc(req:ShellRequest,env:StringTableRef,
          timeoutMs,outputBytes,maxProcesses:int):SubprocessRunResult =
        raise newException(ValueError,"must never run")
      expect ValueError: discard buildAgent("conflict",AgentOptions(offline:true),plan,conflicting)
      let a=buildAgent("overlay",AgentOptions(offline:true),plan,policy())
      check a.tools.hasTool("workShell")
      expect ValueError: a.attachConfinedShell(plan,policy())
      let outcome=waitFor a.dispatchToolCall(ToolCall(id:"denied",name:"workShell",
        arguments:"{\"mode\":\"argv\",\"argv\":[\"echo\",\"not authorized\"]}"),
        "fixture",a.journal.newRunId())
      check "denied" in outcome.rawOutput


    test "common composition refuses a workspace-owned launcher and never launches a substituted host helper":
      let parent=createTempDir("nimagent-confinement-trust-","")
      defer: removeDir(parent)
      let root=parent/"workspace"
      createDir(root)
      let marker=parent/"executed"
      # Harmless host-only canary; it must never execute. No sandbox
      # success is inferred from this deliberately untrusted executable.
      proc makeHelper(path:string) =
        writeFile(path,"#!/bin/sh\nprintf executed > '" & marker & "'\n")
        setFilePermissions(path,{fpUserRead,fpUserWrite,fpUserExec})
      let internal=root/"helper"
      makeHelper(internal)
      let allowed=ShellPolicy(modes:{smArgv},requireConfirmation:false,
        authorize:proc(req:ShellRequest):bool=true)
      expect ValueError:
        discard buildAgent("untrusted",AgentOptions(offline:true),
          ConfinementPlan(kind:cfLinuxDisposable,overlayWorkspace:root,
            overlay:DisposableShellOptions(bubblewrap:internal)),allowed)
      check not fileExists(marker)
      let helper=parent/"helper"
      makeHelper(helper)
      let plan=ConfinementPlan(kind:cfLinuxDisposable,overlayWorkspace:root,
        overlay:DisposableShellOptions(bubblewrap:helper))
      let a=buildAgent("identity",AgentOptions(offline:true),plan,allowed)
      # Retain the old inode so it cannot be reused on this replacement.
      moveFile(helper,parent/"old-helper")
      makeHelper(helper)
      let dispatched=waitFor a.dispatchToolCall(ToolCall(id:"replacement",name:"workShell",
        arguments: $(%*{"mode":"argv","argv":["echo","probe"]})),
        "fixture",a.journal.newRunId())
      let observed=parseJson(dispatched.rawOutput)
      check observed["status"].getStr=="launch_failed"
      check not fileExists(marker)

    test "common composition keeps workspace identity pinned across calls":
      let parent=createTempDir("nimagent-confinement-root-","")
      defer: removeDir(parent)
      let root=parent/"workspace"
      createDir(root)
      let plan=ConfinementPlan(kind:cfLinuxDisposable,overlayWorkspace:root,
        overlay:DisposableShellOptions(bubblewrap:"/bin/true"))
      var authorizations=0
      let a=buildAgent("root",AgentOptions(offline:true),plan,
        ShellPolicy(modes:{smArgv},requireConfirmation:false,
          authorize:proc(req:ShellRequest):bool =
            inc authorizations
            true))
      moveDir(root,parent/"old-root")
      createDir(root)
      let dispatched=waitFor a.dispatchToolCall(ToolCall(id:"root-replacement",name:"workShell",
        arguments: $(%*{"mode":"argv","argv":["echo","probe"]})),
        "fixture",a.journal.newRunId())
      check parseJson(dispatched.rawOutput)["status"].getStr=="denied"
      check authorizations==0

    test "common kernel profile verifies local writes and external denial on a supported host":
      let parent=createTempDir("nimagent-confinement-kernel-","")
      defer: removeDir(parent)
      let root=parent/"workspace"
      createDir(root)
      let outside=parent/"outside"
      writeFile(outside,"unchanged")
      var systemRoots = @["/usr"]
      for path in ["/bin","/lib","/lib64"]:
        if dirExists(path): systemRoots.add(path)
      let plan=ConfinementPlan(kind:cfLinuxKernel,kernelWorkspace:root,
        kernel:KernelLockPolicy(enabled:true,readOnlyRoots:systemRoots,writableRoots: @[root]))
      let allowed=ShellPolicy(modes:{smScript},requireConfirmation:false,
        authorize:proc(req:ShellRequest):bool=true)
      if kernelLockAbi()<3:
        expect ValueError: discard buildAgent("kernel-unavailable",AgentOptions(offline:true),plan,allowed)
        echo "NOT QUALIFIED: common kernel profile requires Landlock ABI >= 3"
        skip()
      else:
        let a=buildAgent("kernel",AgentOptions(offline:true),plan,allowed)
        let outsideAttempt=waitFor a.dispatchToolCall(ToolCall(id:"kernel-outside",name:"workShell",
          arguments: $(%*{"mode":"shell","script":"printf bad > '" & outside & "'"})),
          "fixture",a.journal.newRunId())
        let outsideObserved=parseJson(outsideAttempt.rawOutput)
        check outsideObserved["status"].getStr=="nonzero_exit"
        check outsideObserved["kernelLockRequested"].getBool
        let localWrite=waitFor a.dispatchToolCall(ToolCall(id:"kernel-inside",name:"workShell",
          arguments: $(%*{"mode":"shell","script":"printf good > inside"})),
          "fixture",a.journal.newRunId())
        let observed=parseJson(localWrite.rawOutput)
        checkpoint($observed)
        check observed["status"].getStr=="ok"
        check observed["kernelLockRequested"].getBool
        check readFile(outside)=="unchanged"
        require fileExists(root/"inside")
        check readFile(root/"inside")=="good"
