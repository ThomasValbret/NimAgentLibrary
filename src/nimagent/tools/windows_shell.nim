## Optional Windows shell adapter. AppContainer is not a filesystem namespace.
import std/[os, strtabs, strutils]
import ./[shell, registry]
import ../workspace/[windows_sandbox, fingerprint]
import ../core/[runtime, security]
import ../utils/platform
export windows_sandbox

type
  WindowsShellOptions* = object
    profile*: string ## Dedicated host-created AppContainer, no network grants.
    allowedExecutables*: seq[string] ## Exact absolute trusted executable paths.
    limits*: WindowsSandboxLimits
  WindowsShellExecutor* = proc(request:ShellRequest,environment:StringTableRef,
    timeoutMs,outputBytes,maxProcesses:int):SubprocessRunResult {.closure.}

proc newWindowsShellExecutor*(workspace:string,options:WindowsShellOptions,
    stop:proc():bool {.closure.}=nil):WindowsShellExecutor =
  when not NimAgentPlatformWindows:
    raise newException(ValueError,"Windows shell sandbox requires Windows")
  else:
    validateWindowsLimits(options.limits)
    discard windowsProfileSid(options.profile)
    let root=expandFilename(workspace)
    if not dirExists(root) or root==root.parentDir or options.allowedExecutables.len==0:
      raise newException(ValueError,"Private workspace and explicit executables required")
    let rootId=getFileInfo(root).id
    var allowed:seq[tuple[path,identity:string]]
    for path in options.allowedExecutables:
      if not path.isAbsolute or not fileExists(path) or '\0' in path:
        raise newException(ValueError,"Executable allowlist requires absolute files")
      let p=expandFilename(path)
      if not p.toLowerAscii.endsWith(".exe") or isSubpathOf(p,root):
        raise newException(ValueError,"Trusted .exe must be independent of workspace")
      allowed.add((p,$getFileInfo(p).id))
    return proc(req:ShellRequest,environment:StringTableRef,
        timeoutMs,outputBytes,maxProcesses:int):SubprocessRunResult =
      template refuse(msg:string):untyped =
        return SubprocessRunResult(exitCode: -1,launchFailed:true,launchError:msg)
      if req.mode!=smArgv or not req.executable.isAbsolute:
        refuse("Windows sandbox requires explicit absolute argv, no scripts")
      if not dirExists(root) or expandFilename(root)!=root or getFileInfo(root).id!=rootId or
          not dirExists(req.cwd) or expandFilename(req.cwd)!=req.cwd or
          not isSubpathOf(req.cwd,root):
        refuse("Windows workspace identity or working directory changed")
      if not fileExists(req.executable): refuse("Executable unavailable")
      let exe=expandFilename(req.executable)
      var accepted=false
      for item in allowed:
        if exe==item.path and $getFileInfo(exe).id==item.identity: accepted=true
      if not accepted: refuse("Executable not in bound host allowlist")
      var limits=options.limits
      if maxProcesses>0: limits.maxProcesses=min(limits.maxProcesses,maxProcesses)
      runWindowsSandbox(options.profile,exe,req.args,req.cwd,limits,timeoutMs,outputBytes,stop)

proc attachWindowsShell*(agent:Agent,workspace:string,policy:ShellPolicy,
    options:WindowsShellOptions) =
  agent.requireModuleIdle()
  if agent.tools.hasTool("workShell") or policy.modes!={smArgv} or
      policy.executor!=nil or policy.kernelLock.enabled or policy.onOutput!=nil or
      policy.environment.len>0:
    raise newException(ValueError,"Windows sandbox requires argv-only policy and owns its executor/environment")
  when not NimAgentPlatformWindows:
    raise newException(ValueError,"Windows shell sandbox requires Windows")
  else:
    var bound=policy
    # Shell schema validates PATH; actual Win32 runner supplies its own fixed
    # Unicode environment. No host variables are forwarded to the process.
    let systemRoot=getEnv("SystemRoot")
    if not systemRoot.isAbsolute: raise newException(ValueError,"Windows system root unavailable")
    bound.environment = @[("PATH",systemRoot/"System32")]
    bound.executor=newWindowsShellExecutor(workspace,options,
      proc():bool=agent.runCancellation.cancellationRequested())
    agent.attachShell(workspace,bound)
