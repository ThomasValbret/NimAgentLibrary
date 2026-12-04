## No provider calls; selection, refusal and actual SDK attachment.
import std/[os, tempfiles, unittest, strtabs, strutils]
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
