## Optional host-side composition of existing shell confinement primitives.
## Not imported by the default facade. No automatic platform choice, fallback,
## publication, storage migration or extra agent loop.
import std/[os, strutils]
import ../agent
import ../utils/platform
import ../runtime/errors
import ../workspace/candidate
import ./[shell, disposable_shell, windows_shell]
export shell, disposable_shell, windows_shell

type
  ConfinementKind* = enum
    cfNone, cfLinuxKernel, cfLinuxDisposable, cfLinuxCandidate,
    cfWindowsProfile, cfWindowsDisposable
  ConfinementPlan* = object
    ## A tagged plan cannot contain options for unrelated backends.
    case kind*: ConfinementKind
    of cfNone: discard
    of cfLinuxKernel:
      kernelWorkspace*: string
      kernel*: KernelLockPolicy
    of cfLinuxDisposable:
      overlayWorkspace*: string
      overlay*: DisposableShellOptions
    of cfLinuxCandidate:
      candidate*: CandidateWorkspace
      candidateOptions*: DisposableShellOptions
    of cfWindowsProfile:
      profileWorkspace*: string
      profileOptions*: WindowsShellOptions
    of cfWindowsDisposable:
      windowsLease*: WindowsWorkspace
      windowsOptions*: WindowsShellOptions

proc confinementBackend*(plan:ConfinementPlan):string =
  ## Description of selected policy, not evidence that the kernel supports it.
  case plan.kind
  of cfNone: "none"
  of cfLinuxKernel: "linux-landlock-seccomp"
  of cfLinuxDisposable:
    if plan.overlay.nativeLauncher.len>0: "linux-native-overlay"
    else: "linux-bubblewrap-overlay"
  of cfLinuxCandidate:
    if plan.candidateOptions.nativeLauncher.len>0: "linux-native-candidate"
    else: "linux-bubblewrap-candidate"
  of cfWindowsProfile:
    if plan.profileOptions.containerMode==wcmLessPrivileged: "windows-lpac"
    else: "windows-appcontainer"
  of cfWindowsDisposable:
    if plan.windowsOptions.containerMode==wcmLessPrivileged: "windows-lpac-disposable"
    else: "windows-appcontainer-disposable"

proc confinementPlatformSupported*(kind:ConfinementKind):bool =
  ## Platform family only, not a live check of kernel features or provisioning.
  case kind
  of cfNone: true
  of cfLinuxKernel,cfLinuxDisposable,cfLinuxCandidate: NimAgentPlatformLinux
  of cfWindowsProfile,cfWindowsDisposable: NimAgentPlatformWindows

proc requireWorkspace(path:string) =
  if path.len==0 or '\0' in path or not path.isAbsolute or not dirExists(path):
    raise newException(ValueError,"Confinement requires an existing absolute workspace")
  let resolved=expandFilename(path)
  if resolved==resolved.parentDir:
    raise newException(ValueError,"Confinement refuses a volume root")

proc requireLinuxOptions(options:DisposableShellOptions,persistent:bool) =
  if options.temporaryBytes<=0:
    raise newException(ValueError,"Confinement requires a positive temporary filesystem limit")
  let native=options.nativeLauncher.len>0
  if (native or persistent) and options.cgroup.parent.len==0:
    raise newException(ValueError,"Native or persistent Linux confinement requires delegated cgroup limits")
  if native and (options.kernelLockLauncher.len>0 or options.forwardEnvironment.len>0):
    raise newException(ValueError,"Native namespace owns its fixed environment and kernel policy")
  let launcher=if native: options.nativeLauncher else: options.bubblewrap
  if not launcher.isAbsolute or not fileExists(launcher):
    raise newException(ValueError,"Selected Linux confinement launcher unavailable")
  if options.kernelLockLauncher.len>0 and
      (not options.kernelLockLauncher.isAbsolute or not fileExists(options.kernelLockLauncher) or
        options.forwardEnvironment.len>0):
    raise newException(ValueError,"Selected namespace lock requires a trusted helper and fixed environment")
  validateCgroupLimits(options.cgroup)

proc validateConfinement*(plan:ConfinementPlan,policy:ShellPolicy) =
  ## Validate the composition, then native adapters still enforce their own
  ## identities, resource limits and process admission at execution.
  if plan.kind==cfNone:
    raise newException(ValueError,"No confinement selected; omit attachment instead")
  if not confinementPlatformSupported(plan.kind):
    raise newException(ValueError,"Selected confinement unavailable on this platform: " & plan.confinementBackend())
  if policy.authorize==nil or policy.modes=={} or policy.timeoutMs<=0 or
      policy.outputBytes<=0 or policy.previewBytes<=0 or policy.maxProcesses<0:
    raise newException(ValueError,"Confinement requires explicit shell authorization and valid limits")
  if policy.executor!=nil or policy.kernelLock.enabled:
    raise newException(ValueError,"Confinement plan owns its executor and kernel policy")
  if plan.kind!=cfLinuxKernel and policy.onOutput!=nil:
    raise newException(ValueError,"Selected confinement executor does not expose live output")
  let verified=policy.effect.id.strip.len>0
  if verified!=(policy.effect.prepare!=nil) or verified!=(policy.effect.probe!=nil):
    raise newException(ValueError,"Shell effect needs an identifier, preparation and independent probe")
  for item in policy.environment:
    if item.name.len==0 or '=' in item.name or '\0' in item.name or '\0' in item.value:
      raise newException(ValueError,"Invalid shell environment")
    if item.name=="PATH":
      for entry in item.value.split(PathSep):
        if not entry.isAbsolute: raise newException(ValueError,"PATH must contain absolute directories")
  case plan.kind
  of cfNone: discard
  of cfLinuxKernel:
    requireWorkspace(plan.kernelWorkspace)
    if not plan.kernel.enabled or kernelLockAbi()<3:
      raise newException(ValueError,"Selected Linux kernel lock requires enabled Landlock ABI >= 3")
  of cfLinuxDisposable:
    requireWorkspace(plan.overlayWorkspace)
    requireLinuxOptions(plan.overlay,false)
  of cfLinuxCandidate:
    if plan.candidate==nil: raise newException(ValueError,"Missing Linux candidate")
    requireWorkspace(plan.candidate.workspace)
    requireLinuxOptions(plan.candidateOptions,true)
  of cfWindowsProfile,cfWindowsDisposable:
    if policy.modes!={smArgv} or policy.environment.len>0 or policy.allowSubdirectories:
      raise newException(ValueError,"Windows confinement requires argv-only root policy and fixed environment")
    let opts=if plan.kind==cfWindowsProfile: plan.profileOptions else: plan.windowsOptions
    validateWindowsLimits(opts.limits)
    if opts.allowedExecutables.len==0:
      raise newException(ValueError,"Windows confinement requires explicit allowed executables")
    if plan.kind==cfWindowsProfile:
      requireWorkspace(plan.profileWorkspace)
      if opts.guardianExecutable.len>0:
        raise newException(ValueError,"Windows witness requires a durable disposable lease")
    else:
      if plan.windowsLease==nil or plan.windowsLease.workspaceState!=wwsReady:
        raise newException(ValueError,"Ready Windows lease required")

proc attachConfinedShell*(agent:Agent,plan:ConfinementPlan,policy:ShellPolicy) =
  ## Attach exactly one existing workShell implementation. No fallback or
  ## implicit workspace creation. The host owns the lifetime of passed leases.
  if agent==nil: raise newException(ValueError,"Missing agent")
  agent.requireModuleIdle()
  if agent.tools.hasTool("workShell"):
    raise newException(ValueError,"Shell already registered")
  validateConfinement(plan,policy)
  if agent.provider!=nil and not agent.provider.supportsTools():
    raise newException(ValueError,"Provider lacks tool calling")
  case plan.kind
  of cfNone: discard # refused above
  of cfLinuxKernel:
    var bound=policy
    bound.kernelLock=plan.kernel
    agent.attachShell(plan.kernelWorkspace,bound)
  of cfLinuxDisposable:
    var bound=policy
    bound.executor=newDisposableShellExecutor(plan.overlayWorkspace,plan.overlay,
      proc():bool=agent.runCancellation.cancellationRequested())
    agent.attachShell(plan.overlayWorkspace,bound)
  of cfLinuxCandidate:
    agent.attachCandidateShell(plan.candidate,policy,plan.candidateOptions)
  of cfWindowsProfile:
    agent.attachWindowsShell(plan.profileWorkspace,policy,plan.profileOptions)
  of cfWindowsDisposable:
    agent.attachDisposableWindowsShell(plan.windowsLease,policy,plan.windowsOptions)

proc buildAgent*(name:string,options:AgentOptions,confinement:ConfinementPlan,
    shellPolicy:ShellPolicy):Agent =
  ## Optional overload of the standard constructor, available only by
  ## explicitly importing this module. No role-specific agent constructor.
  ## cfNone is absence of attachment, never a request for an unrestricted shell.
  if confinement.kind!=cfNone:
    validateConfinement(confinement,shellPolicy)
    for tool in options.tools:
      if tool.name=="workShell":
        raise newException(ValueError,"Confinement conflicts with supplied workShell")
  result=buildAgent(name,options)
  if confinement.kind!=cfNone:
    result.attachConfinedShell(confinement,shellPolicy)
