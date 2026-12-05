## Optional disposable Linux namespace executor for the existing ShellPolicy.
## Select a trusted Bubblewrap or native Nim launcher explicitly.
## No automatic publishing or unrestricted fallback. Optional delegated cgroup limits.
import std/[os, strtabs, strutils, tempfiles]
import ./[shell, registry]
import ../workspace/[fingerprint, types, cgroup_limits, candidate, namespace_lock, native_namespace]
import ../runtime/journal
import ../core/[runtime, security]
export cgroup_limits
import ../utils/platform
import ../runtime/errors

type
  DisposableShellOptions* = object
    bubblewrap*: string = "/usr/bin/bwrap"
    forwardEnvironment*: seq[string] ## Explicit names from ShellPolicy.environment only.
    temporaryBytes*: int = 64 * 1024 * 1024 ## /tmp only; not a total memory quota.
    cgroup*: CgroupLimits ## Optional delegated resource/descendant boundary.
    kernelLockLauncher*: string ## Optional trusted namespace_lock executable, no fallback.
    nativeLauncher*: string ## Nonempty selects the native backend instead of Bubblewrap.
  DisposableShellExecutor* = proc(request: ShellRequest, environment: StringTableRef,
    timeoutMs, outputBytes, maxProcesses: int): SubprocessRunResult {.closure.}

proc relativeInside(root, path: string): string =
  if not path.isAbsolute:
    raise newException(ValueError, "Disposable shell requires an absolute host path")
  if path == root: return "."
  let rel = relativePath(path, root)
  if hasUnsafeRepoRelSegments(rel) or rel.isAbsolute:
    raise newException(ValueError, "Path outside disposable workspace")
  rel

proc sandboxPath(root, path: string): string =
  let rel = relativeInside(root, path)
  if rel == ".": "/work" else: "/work/" & rel

proc payloadArguments(root: string,req: ShellRequest): seq[string] =
  case req.mode
  of smScript:
    result.add(@["/bin/sh", "-c", req.script])
  of smArgv:
    let exe = req.executable
    if exe.len == 0 or '\0' in exe:
      raise newException(ValueError, "Invalid disposable executable")
    if exe.isAbsolute:
      # Workspace programs are addressed through the disposable overlay.
      let prefix = root & DirSep
      if exe.startsWith(prefix):
        result.add(sandboxPath(root, exe))
      elif exe.startsWith("/usr/bin/") or exe.startsWith("/bin/"):
        result.add(exe)
      else:
        raise newException(ValueError, "Executable outside exposed toolchain")
    elif '/' in exe:
      raise newException(ValueError, "Relative executable path must be resolved by shell")
    else:
      result.add(exe)
    result.add(req.args)


proc nativeNamespaceArguments*(root,stage: string,req: ShellRequest,
    options: DisposableShellOptions,persistent = false): seq[string] =
  if options.nativeLauncher.len == 0 or options.cgroup.parent.len == 0 or
      options.kernelLockLauncher.len > 0 or options.forwardEnvironment.len > 0 or
      options.temporaryBytes <= 0:
    raise newException(ValueError,"Native namespace requires its own launcher, delegated cgroup and fixed environment")
  if root == "/" or not root.isAbsolute or not dirExists(root) or
      not stage.isAbsolute or not dirExists(stage) or isSubpathOf(stage,root) or isSubpathOf(root,stage):
    raise newException(ValueError,"Invalid native namespace workspace or staging directory")
  @[NativeNamespaceVersion,stage,root,(if persistent: "candidate" else: "overlay"),
    sandboxPath(root,req.cwd),$options.temporaryBytes,"--"] & payloadArguments(root,req)

proc namespaceArguments(root: string, req: ShellRequest, env: StringTableRef,
                        options: DisposableShellOptions, persistent: bool): seq[string] =
  ## Build only host-controlled mounts and namespace switches. Model input
  ## becomes target argv after --, never bubblewrap options.
  if options.temporaryBytes <= 0:
    raise newException(ValueError, "Invalid temporary filesystem bound")
  if root == "/" or not root.isAbsolute or not dirExists(root):
    raise newException(ValueError, "Invalid disposable workspace")
  if options.kernelLockLauncher.len > 0:
    if not options.kernelLockLauncher.isAbsolute or not fileExists(options.kernelLockLauncher):
      raise newException(ValueError,"Trusted namespace lock launcher unavailable")
    if options.forwardEnvironment.len > 0:
      raise newException(ValueError,"Composed kernel lock requires fixed launcher environment")
    let helper = expandFilename(options.kernelLockLauncher)
    if isSubpathOf(helper,root) or getFileInfo(helper).linkCount != 1:
      raise newException(ValueError,"Namespace lock launcher must be independent of workspace")
  result = @["--unshare-user", "--unshare-pid", "--unshare-net",
    "--unshare-ipc", "--unshare-uts", "--unshare-cgroup",
    "--disable-userns", "--cap-drop", "ALL", "--die-with-parent",
    "--new-session", "--clearenv", "--setenv", "PATH", "/usr/bin:/bin",
    "--setenv", "HOME", "/tmp", "--setenv", "TMPDIR", "/tmp"]
  # Only the host's trusted toolchain, never the entire host root or home.
  for path in ["/usr", "/bin", "/lib", "/lib64"]:
    if dirExists(path): result.add(@["--ro-bind", path, path])
  for name in options.forwardEnvironment:
    if name.len == 0 or '=' in name or '\0' in name or name in ["PATH","HOME","TMPDIR"]:
      raise newException(ValueError, "Invalid forwarded environment name")
    if env != nil and env.hasKey(name):
      if '\0' in env[name]: raise newException(ValueError, "NUL in environment")
      result.add(@["--setenv", name, env[name]])
  result.add(@["--proc", "/proc", "--dev", "/dev",
    "--size", $options.temporaryBytes, "--tmpfs", "/tmp"])
  if persistent:
    # Only the private candidate checkout is writable. Mask its Git metadata;
    # neither the destination nor the independent object store is mounted.
    result.add(@["--bind",root,"/work","--tmpfs","/work/.git",
      "--remount-ro","/work/.git"])
  else:
    result.add(@["--overlay-src",root,"--tmp-overlay","/work"])
  if options.kernelLockLauncher.len > 0:
    result.add(@["--ro-bind",expandFilename(options.kernelLockLauncher),NamespaceLockPath])
  result.add(@["--chdir",sandboxPath(root,req.cwd),"--"])
  if options.kernelLockLauncher.len > 0:
    result.add(@[NamespaceLockPath,NamespaceLockVersion,"--"])
  result.add(payloadArguments(root,req))

proc disposableArguments*(root: string, req: ShellRequest, env: StringTableRef,
                         options: DisposableShellOptions): seq[string] =
  if options.nativeLauncher.len > 0:
    raise newException(ValueError,"Use nativeNamespaceArguments for native launcher")
  namespaceArguments(root,req,env,options,false)

proc newNamespaceExecutor(workspace: string, options: DisposableShellOptions,
    stop: proc(): bool {.closure.}, persistent: bool,
    owner: CandidateWorkspace = nil, journal: ExecutionJournal = nil): DisposableShellExecutor =
  ## Host selects the workspace and trusted binary, never the model.
  when not NimAgentPlatformLinux:
    raise newException(ValueError, "Disposable shell requires Linux")
  else:
    validateCgroupLimits(options.cgroup)
    let root = expandFilename(workspace)
    if root == "/" or not dirExists(root):
      raise newException(ValueError, "Invalid disposable workspace")
    let identity = getFileInfo(root).id
    let gitIdentity = if persistent: $getFileInfo(root/".git").id else: ""
    if persistent and options.cgroup.parent.len == 0:
      raise newException(ValueError,"Persistent candidate execution requires delegated cgroup limits")
    let native = options.nativeLauncher.len > 0
    if native and (options.cgroup.parent.len == 0 or options.kernelLockLauncher.len > 0 or
        options.forwardEnvironment.len > 0):
      raise newException(ValueError,"Native namespace requires delegated cgroup and fixed launcher policy")
    let requestedLauncher = if native: options.nativeLauncher else: options.bubblewrap
    if not requestedLauncher.isAbsolute or not fileExists(requestedLauncher):
      raise newException(ValueError, "Trusted namespace launcher executable unavailable")
    let launcher = expandFilename(requestedLauncher)
    let launcherInfo = getFileInfo(launcher)
    # The launcher is part of the trusted host boundary in BOTH profiles.
    # In particular a candidate must never be able to replace its own bwrap.
    if isSubpathOf(launcher,root) or launcherInfo.linkCount != 1 or
        launcherInfo.kind != pcFile or launcherInfo.isSpecial or fpUserExec notin launcherInfo.permissions:
      raise newException(ValueError,"Namespace launcher must be an independent regular executable")
    let launcherIdentity = launcherInfo.id
    var boundOptions = options
    var helperIdentity = ""
    if options.kernelLockLauncher.len > 0:
      if not options.kernelLockLauncher.isAbsolute or not fileExists(options.kernelLockLauncher):
        raise newException(ValueError,"Trusted namespace lock launcher unavailable")
      if options.forwardEnvironment.len > 0:
        raise newException(ValueError,"Composed kernel lock requires fixed launcher environment")
      boundOptions.kernelLockLauncher = expandFilename(options.kernelLockLauncher)
      let info = getFileInfo(boundOptions.kernelLockLauncher)
      if isSubpathOf(boundOptions.kernelLockLauncher,root) or info.linkCount != 1 or
          info.kind != pcFile or info.isSpecial or fpUserExec notin info.permissions:
        raise newException(ValueError,"Invalid independent namespace lock executable")
      helperIdentity = $info.id
    let cleanEnv = newStringTable(modeCaseSensitive)
    cleanEnv["PATH"] = "/usr/bin:/bin"
    return proc(req: ShellRequest, environment: StringTableRef,
                timeoutMs, outputBytes, maxProcesses: int): SubprocessRunResult =
      if not dirExists(root) or expandFilename(root) != root or
          getFileInfo(root).id != identity or not fileExists(launcher) or
          expandFilename(launcher) != launcher or getFileInfo(launcher).id != launcherIdentity or
          getFileInfo(launcher).linkCount != 1 or getFileInfo(launcher).kind != pcFile or
          getFileInfo(launcher).isSpecial or fpUserExec notin getFileInfo(launcher).permissions:
        return SubprocessRunResult(exitCode: -1, launchFailed: true,
          launchError: "Disposable workspace or launcher identity changed")
      if helperIdentity.len > 0 and
          (not fileExists(boundOptions.kernelLockLauncher) or
           expandFilename(boundOptions.kernelLockLauncher) != boundOptions.kernelLockLauncher or
           $getFileInfo(boundOptions.kernelLockLauncher).id != helperIdentity or
           getFileInfo(boundOptions.kernelLockLauncher).linkCount != 1 or
           getFileInfo(boundOptions.kernelLockLauncher).kind != pcFile or
           getFileInfo(boundOptions.kernelLockLauncher).isSpecial or
           fpUserExec notin getFileInfo(boundOptions.kernelLockLauncher).permissions):
        return SubprocessRunResult(exitCode: -1, launchFailed:true,
          launchError:"Namespace lock launcher identity changed")
      if timeoutMs <= 0 or outputBytes <= 0:
        return SubprocessRunResult(exitCode: -1, launchFailed: true,
          launchError: "Invalid disposable execution limits")
      var argv: seq[string]
      try:
        if not dirExists(req.cwd) or expandFilename(req.cwd) != req.cwd:
          raise newException(ValueError, "Disposable working directory changed")
        if persistent:
          if not dirExists(root/".git") or symlinkExists(root/".git") or
              $getFileInfo(root/".git").id != gitIdentity:
            raise newException(ValueError,"Candidate Git directory identity changed")
          if owner != nil: owner.checkCandidateExecution(journal)
        if not native:
          argv = namespaceArguments(root,req,environment,boundOptions,persistent)
      except CatchableError as err:
        return SubprocessRunResult(exitCode: -1, launchFailed: true, launchError: err.msg)
      var lease: CgroupLease
      var reservation: CandidateSandboxLease
      var processLimit = maxProcesses
      if options.cgroup.parent.len > 0:
        var limits = options.cgroup
        if maxProcesses > 0: limits.maxTasks = min(limits.maxTasks,maxProcesses)
        # A failed durable reservation must propagate, not become a launch
        # refusal: the append itself may have reached disk before failing.
        if owner != nil:
          reservation = owner.reserveCandidateSandbox(journal,limits)
        try:
          lease = openCgroupLease(limits,reservation.name)
        except ToolOutcomeUnknownError: raise
        except CatchableError as err:
          if reservation.name.len > 0:
            if not recoverCgroupLeaf(limits,reservation.name,reservation.parentIdentity,""):
              raise newException(ToolOutcomeUnknownError,"Candidate sandbox reservation requires recovery")
            owner.finishCandidateSandbox(journal,reservation)
          return SubprocessRunResult(exitCode: -1, launchFailed:true,launchError:err.msg)
        # pids.max counts this entire group, unlike per-UID RLIMIT_NPROC.
        processLimit = 0
      var stage = ""
      try:
        if owner != nil: owner.bindCandidateSandbox(journal,reservation,lease)
        if native:
          stage = createTempDir("nimagent-native-", "", "/tmp")
          setFilePermissions(stage,{fpUserRead,fpUserWrite,fpUserExec})
          argv = nativeNamespaceArguments(root,stage,req,boundOptions,persistent)
        result = runSubprocessArgv(launcher, argv, root, env=cleanEnv,
          timeoutMs=timeoutMs, separateOutput=true, maxOutputBytes=outputBytes,
          stopRequested=stop, sandbox=SubprocessSandboxOptions(closeInheritedFds:true,
            enforceSandboxLimits:true, umaskOctal:0o077, disableCoreDump:true,
            maxOpenFiles:256, maxProcesses:processLimit, noNewPrivs:true,
            cgroupProcsFd:(if lease == nil: 0 else: lease.procsFd)))
      finally:
        if lease != nil:
          if not closeCgroupLease(lease):
            result.groupUnconfirmed = true
          elif owner != nil:
            owner.finishCandidateSandbox(journal,reservation)
        if stage.len > 0:
          # Only an empty host staging directory exists outside the mount ns.
          removeDir(stage)
      # Forced interruption is not an independent observation of namespace
      # teardown, even if the original process group is gone.
      if result.timedOut or result.cancelled or result.outputLimitExceeded:
        result.groupUnconfirmed = true

proc newDisposableShellExecutor*(workspace: string,
    options = DisposableShellOptions(),
    stop: proc(): bool {.closure.} = nil): DisposableShellExecutor =
  newNamespaceExecutor(workspace,options,stop,false)

proc newCandidateShellExecutor*(candidate: CandidateWorkspace, journal: ExecutionJournal,
    options: DisposableShellOptions,
    stop: proc(): bool {.closure.} = nil): DisposableShellExecutor =
  ## Retain only the private candidate bytes across commands. Each call gets
  ## fresh namespaces and an exclusive cgroup. The host retains the candidate
  ## for verification, explicit publication or inspection; no automatic deletion.
  if candidate == nil or options.cgroup.parent.len == 0:
    raise newException(ValueError,"Persistent execution requires a candidate and delegated cgroup")
  when not NimAgentPlatformLinux:
    raise newException(ValueError,"Candidate namespace execution requires Linux")
  else:
    let executor = newNamespaceExecutor(candidate.workspace,options,stop,true,candidate,journal)
    candidate.claimCandidateExecution(journal)
    return proc(req: ShellRequest,environment: StringTableRef,
        timeoutMs,outputBytes,maxProcesses:int): SubprocessRunResult =
      withWorktreeExclusiveLock(candidate.candidateExecutionLockPath):
        candidate.checkCandidateExecution(journal)
        if candidate.pendingCandidateSandbox(journal).name.len > 0:
          raise newException(ToolOutcomeUnknownError,"Recover outstanding sandbox lease before executing")
        return executor(req,environment,timeoutMs,outputBytes,maxProcesses)

proc attachCandidateShell*(agent: Agent, candidate: CandidateWorkspace,
    policy: ShellPolicy, options: DisposableShellOptions) =
  ## Bind the owner journal, root and cancellation source together. Host policy
  ## still authorizes each command; the model cannot choose another candidate.
  agent.requireModuleIdle()
  if agent.tools.hasTool("workShell"):
    raise newException(ValueError,"Shell already registered")
  if policy.executor != nil or policy.kernelLock.enabled or policy.onOutput != nil:
    raise newException(ValueError,"Candidate shell owns its executor; incompatible overrides")
  var bound = policy
  bound.executor = newCandidateShellExecutor(candidate,agent.journal,options,
    proc():bool = agent.runCancellation.cancellationRequested())
  agent.attachShell(candidate.workspace,bound)
