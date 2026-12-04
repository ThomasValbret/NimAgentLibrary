## Optional Windows shell adapter. AppContainer is not a filesystem namespace.
import std/[os, strtabs, strutils]
import ./[shell, registry]
import ../workspace/[windows_sandbox, windows_workspace, fingerprint]
import ../core/[runtime, security]
import ../utils/platform
import ../runtime/errors
import ../storage/backend
export windows_sandbox, windows_workspace

type
  WindowsShellOptions* = object
    profile*: string ## Dedicated host-created AppContainer, no network grants.
    allowedExecutables*: seq[string] ## Exact absolute trusted executable paths.
    limits*: WindowsSandboxLimits
    containerMode*: WindowsContainerMode ## Default standard AppContainer; LPAC is opt-in.
    guardianExecutable*: string ## Optional trusted helper for durable disposable leases only.
  WindowsShellExecutor* = proc(request:ShellRequest,environment:StringTableRef,
    timeoutMs,outputBytes,maxProcesses:int):SubprocessRunResult {.closure.}

proc newWindowsShellExecutor*(workspace:string,options:WindowsShellOptions,
    stop:proc():bool {.closure.}=nil,
    witnessForRun:proc():WindowsJobWitness {.closure.}=nil):WindowsShellExecutor =
  when not NimAgentPlatformWindows:
    raise newException(ValueError,"Windows shell sandbox requires Windows")
  else:
    if options.guardianExecutable.len>0 and witnessForRun==nil:
      raise newException(ValueError,"Windows guardian requires durable disposable workspace")
    validateWindowsLimits(options.limits)
    discard windowsProfileSid(options.profile)
    let root=expandFilename(workspace)
    if not dirExists(root) or root==root.parentDir or options.allowedExecutables.len==0:
      raise newException(ValueError,"Private workspace and explicit executables required")
    let rootId=getFileInfo(root).id
    let physicalRoot=windowsFinalPath(root)
    var allowed:seq[tuple[path,identity,physical:string]]
    for path in options.allowedExecutables:
      if not path.isAbsolute or not fileExists(path) or '\0' in path:
        raise newException(ValueError,"Executable allowlist requires absolute files")
      let p=expandFilename(path)
      let physical=windowsFinalPath(p)
      if not p.toLowerAscii.endsWith(".exe") or windowsPathWithin(physical,physicalRoot):
        raise newException(ValueError,"Trusted .exe must be independent of workspace")
      allowed.add((p,$getFileInfo(p).id,physical))
    return proc(req:ShellRequest,environment:StringTableRef,
        timeoutMs,outputBytes,maxProcesses:int):SubprocessRunResult =
      template refuse(msg:string):untyped =
        return SubprocessRunResult(exitCode: -1,launchFailed:true,launchError:msg)
      if req.mode!=smArgv or not req.executable.isAbsolute:
        refuse("Windows sandbox requires explicit absolute argv, no scripts")
      var exe=""
      try:
        # First profile is root-only. Do not follow model-controlled junctions
        # in working-directory paths. Use the bound host path for CreateProcess.
        if not dirExists(root) or getFileInfo(root).id!=rootId or
            not windowsSamePath(windowsFinalPath(root),physicalRoot) or
            not windowsSamePath(expandFilename(req.cwd),root):
          refuse("Windows workspace identity or working directory changed")
        if not fileExists(req.executable): refuse("Executable unavailable")
        let requested=windowsFinalPath(req.executable)
        for item in allowed:
          if windowsSamePath(requested,item.physical) and
              windowsSamePath(windowsFinalPath(item.path),item.physical) and
              $getFileInfo(item.path).id==item.identity and
              $getFileInfo(req.executable).id==item.identity:
            exe=item.path
            break
      except CatchableError as err:
        refuse("Windows path verification failed: " & err.msg)
      if exe.len==0: refuse("Executable not in bound host allowlist")
      var limits=options.limits
      if maxProcesses>0: limits.maxProcesses=min(limits.maxProcesses,maxProcesses)
      let witness=if witnessForRun!=nil: witnessForRun() else: WindowsJobWitness()
      runWindowsSandbox(options.profile,exe,req.args,root,limits,timeoutMs,outputBytes,stop,witness,
        options.containerMode)

proc validateWindowsShellAttachment(agent:Agent,policy:ShellPolicy) =
  agent.requireModuleIdle()
  if agent.tools.hasTool("workShell") or policy.modes!={smArgv} or
      policy.executor!=nil or policy.kernelLock.enabled or policy.onOutput!=nil or
      policy.environment.len>0 or policy.allowSubdirectories:
    raise newException(ValueError,"Windows sandbox requires argv-only policy and owns its executor/environment")
proc attachWindowsExecutor(agent:Agent,workspace:string,policy:ShellPolicy,
    executor:WindowsShellExecutor) =
  var bound=policy
  # The Win32 runner supplies its own fixed Unicode environment.
  let systemRoot=getEnv("SystemRoot")
  if not systemRoot.isAbsolute: raise newException(ValueError,"Windows system root unavailable")
  bound.environment = @[("PATH",systemRoot/"System32")]
  bound.executor=executor
  agent.attachShell(workspace,bound)

proc attachWindowsShell*(agent:Agent,workspace:string,policy:ShellPolicy,
    options:WindowsShellOptions) =
  validateWindowsShellAttachment(agent,policy)
  let executor=newWindowsShellExecutor(workspace,options,
    proc():bool=agent.runCancellation.cancellationRequested())
  attachWindowsExecutor(agent,workspace,policy,executor)

proc newDisposableWindowsShellExecutor*(lease:WindowsWorkspace,
    options:WindowsShellOptions,stop:proc():bool {.closure.}=nil):WindowsShellExecutor =
  if lease==nil or lease.workspaceState!=wwsReady:
    raise newException(ValueError,"Ready Windows workspace required")
  if options.profile.len>0 and options.profile!=lease.sandboxProfile:
    raise newException(ValueError,"Cannot substitute workspace profile")
  var bound=options
  bound.profile=lease.sandboxProfile
  let executor=newWindowsShellExecutor(lease.workspace,bound,stop,
    proc():WindowsJobWitness=lease.windowsWorkspaceRunWitness())
  return proc(req:ShellRequest,environment:StringTableRef,
      timeoutMs,outputBytes,maxProcesses:int):SubprocessRunResult =
    lease.beginWindowsWorkspaceRun(bound.guardianExecutable)
    var confirmed=false
    try:
      result=executor(req,environment,timeoutMs,outputBytes,maxProcesses)
      confirmed=not result.groupUnconfirmed
    finally:
      lease.finishWindowsWorkspaceRun(confirmed)

proc attachDisposableWindowsShell*(agent:Agent,lease:WindowsWorkspace,
    policy:ShellPolicy,options:WindowsShellOptions) =
  validateWindowsShellAttachment(agent,policy)
  # Durable authority is optional for execution, but mandatory for export.
  if agent.journal!=nil and agent.journal.storage!=nil and
      agent.journal.storage.isDurable and agent.journal.storage.syncPolicy==sspFsync:
    lease.bindWindowsWorkspaceJournal(agent.journal)
  let executor=newDisposableWindowsShellExecutor(lease,options,
    proc():bool=agent.runCancellation.cancellationRequested())
  attachWindowsExecutor(agent,lease.workspace,policy,executor)
