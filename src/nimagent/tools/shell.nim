## Optional host-authorized process tool. The local executor is not a sandbox.
import std/[base64, json, monotimes, options, os, sequtils, strtabs, strutils, unicode]
import ../utils/async_compat
import ./[permissions, registry]
import ../workspace/[fingerprint, types, patch_guard]
import ../core/[security, runtime]
import ../memory/session
import ../storage/backend
import ../runtime/errors

export SubprocessRunResult, ProcessStream, ProcessOutputObserver, KernelLockPolicy, kernelLockAbi
import ../utils/platform

type
  ShellMode* = enum smArgv, smScript
  ShellRequest* = object
    mode*: ShellMode
    executable*, script*, cwd*: string
    args*: seq[string]
  ShellEffectContract* = object
    ## Host-owned, read-only preparation and independent destination observation.
    ## The identifier must change whenever the contract semantics change.
    id*: string
    prepare*: proc(request: ShellRequest): JsonNode {.closure.}
    probe*: proc(request: ShellRequest, witness: JsonNode): EffectProbeResult {.closure.}
  ShellPolicy* = object
    modes*: set[ShellMode]
    description*: string ## Optional host-owned instructions for the allowed argv contract.
    allowSubdirectories*: bool
    requireConfirmation*: bool = true
    timeoutMs*: int = 30_000
    outputBytes*: int = 65_536
    previewBytes*: int = 4096
    securityLevel*: SecurityLevel = secStandard
    onOutput*: ProcessOutputObserver   ## Native executor, bounded by outputBytes across both streams.
    maxProcesses*: int
    kernelLock*: KernelLockPolicy ## Native opt-in; no fallback to unrestricted execution.
    environment*: seq[tuple[name, value: string]]
    authorize*: proc(request: ShellRequest): bool {.closure.}
    effect*: ShellEffectContract ## Empty means arbitrary/opaque shell, never verified.
    executor*: proc(request: ShellRequest, environment: StringTableRef,
                    timeoutMs, outputBytes, maxProcesses: int): SubprocessRunResult {.closure.}

proc localProcess(req: ShellRequest, env: StringTableRef, timeout, cap, processes: int, stop:proc():bool {.closure.}, observer: ProcessOutputObserver, lock: KernelLockPolicy): SubprocessRunResult =
  let program = if req.mode == smScript: "/bin/sh" else: req.executable
  let argv = if req.mode == smScript: @["-c", req.script] else: req.args
  runSubprocessArgv(program, argv, req.cwd, env=env, timeoutMs=timeout, separateOutput=true,
    maxOutputBytes=cap,onOutput=observer,stopRequested=stop, sandbox=SubprocessSandboxOptions(closeInheritedFds:true, enforceSandboxLimits:true, umaskOctal:0o077,
      disableCoreDump:true, maxOpenFiles:256, maxProcesses:processes, noNewPrivs:true, kernelLock:lock))

proc outputField(raw: string): JsonNode =
  if validateUtf8(raw) < 0: return %raw
  %*{"encoding":"base64","data":base64.encode(raw)}

proc shellEnvironment(policy: ShellPolicy): StringTableRef =
  result = newStringTable(modeCaseSensitive)
  result["PATH"] = "/usr/bin:/bin"
  for item in policy.environment:
    if item.name.len == 0 or '=' in item.name or '\0' in item.name or '\0' in item.value:
      raise newException(ValueError,"Invalid shell environment")
    result[item.name] = item.value
  for entry in result["PATH"].split(PathSep):
    if not entry.isAbsolute: raise newException(ValueError,"PATH must contain absolute directories")

proc shellToolchainPreflight*(policy: ShellPolicy, executables: openArray[string]): JsonNode =
  ## Host-only, no process launches and no inherited environment. Native Linux
  ## PATH discovery only; custom/isolated executor availability is unknown.
  ## Existence and executable permission are not proof a command can run.
  if executables.len notin 1..64:
    raise newException(ValueError,"Declare 1..64 executable names")
  let env = shellEnvironment(policy)
  result = %*{"scope":"configured_shell_path","commands":[],"allResolvable":true}
  for name in executables:
    if name.len notin 1..128 or name in [".",".."] or
        name.anyIt(it notin {'a'..'z','A'..'Z','0'..'9','-','_','+','.'}):
      raise newException(ValueError,"Preflight accepts executable names only")
    var status = "executor_unassessed"
    when NimAgentPlatformLinux:
      if policy.executor == nil:
        let found = resolveExecutablePathPosix(name,env,true)
        status = if found.ok: "path_resolved" else: "not_found_in_configured_path"
    if status != "path_resolved": result["allResolvable"] = %false
    result["commands"].add(%*{"name":name,"status":status})

proc newShellTool*(root: string, session: Session, policy: ShellPolicy, stop:proc():bool {.closure.} = nil): Tool =
  if session == nil or session.storage == nil or policy.authorize == nil or policy.modes == {}:
    raise newException(ValueError,"Shell requires a session, explicit modes and authorization callback")
  if policy.timeoutMs <= 0 or policy.outputBytes <= 0 or policy.previewBytes <= 0 or policy.maxProcesses < 0:
    raise newException(ValueError,"Invalid shell limits")
  let verified = policy.effect.id.strip.len > 0
  if verified != (policy.effect.prepare != nil) or verified != (policy.effect.probe != nil):
    raise newException(ValueError,"Shell effect needs an identifier, preparation and independent probe")
  if policy.kernelLock.enabled and policy.executor != nil:
    raise newException(ValueError,"Native kernel lock cannot be delegated to an arbitrary executor")
  if policy.onOutput != nil and policy.executor != nil:
    raise newException(ValueError,"Live output requires the native executor")
  when not NimAgentPlatformLinux:
    if policy.executor == nil: raise newException(ValueError,"Local shell executor requires Linux")
  let boundRoot = expandFilename(root)
  if not dirExists(boundRoot): raise newException(ValueError,"Missing shell workspace")
  let rootIdentity = getFileInfo(boundRoot).id
  var lock = policy.kernelLock
  if lock.enabled:
    lock.readOnlyRoots = normalizedKernelRoots(lock.readOnlyRoots)
    lock.writableRoots = normalizedKernelRoots(lock.writableRoots)
    for path in lock.writableRoots:
      if not isSubpathOf(path,boundRoot) and path != boundRoot:
        raise newException(ValueError,"Shell kernel lock writable roots must stay inside workspace")
  let env = shellEnvironment(policy)
  var choices = newJArray()
  let stringProp = %*{"type":"string"}
  var props = %*{"mode":{"type":"string"}}
  if smArgv in policy.modes:
    choices.add(%"argv")
    props["argv"] = %*{"type":"array","items":stringProp}
  if smScript in policy.modes:
    choices.add(%"shell")
    props["script"] = stringProp
  if policy.allowSubdirectories:
    props["cwd"] = %*{"type":"string","description":"Workspace-relative directory; omit, empty or dot for workspace root."}
  props["mode"]["enum"] = choices
  let schema = %*{"type":"object","additionalProperties":false,"properties":props,"required":["mode"]}
  var permissions: ToolPermissions = {tpShell}
  if policy.requireConfirmation: permissions.incl(tpRequiresConfirmation)
  proc denied(reason: string): string = $(%*{"status":"denied","reason":reason})
  proc resolve(a: JsonNode, req: var ShellRequest): string =
    if not dirExists(boundRoot) or expandFilename(boundRoot) != boundRoot or
        getFileInfo(boundRoot).id != rootIdentity:
      return "workspace identity changed"
    let requested = a{"cwd"}.getStr(".")
    let rel = if requested.len == 0: "." else: requested
    if rel != "." and (not policy.allowSubdirectories or hasUnsafeRepoRelSegments(rel) or
        hasSymlinkAlongRelPath(boundRoot,rel) or rel.split('/').anyIt(it.startsWith("."))):
      return "invalid working directory"
    let cwd = normalizedPath(boundRoot / rel)
    if not dirExists(cwd) or expandFilename(cwd) != cwd or not isSubpathOf(cwd,boundRoot):
      return "workspace changed"
    req = ShellRequest(cwd:cwd)
    case a{"mode"}.getStr
    of "argv":
      if smArgv notin policy.modes or a.hasKey("script") or a{"argv"}.len == 0:
        return "expected nonempty argv"
      let argv = a["argv"]
      req.executable = argv[0].getStr
      if req.executable.len == 0 or '\0' in req.executable: return "invalid executable"
      if '/' in req.executable and not req.executable.isAbsolute:
        req.executable = normalizedPath(cwd / req.executable)
      for i in 1..<argv.len:
        let value = argv[i].getStr
        if '\0' in value: return "NUL in argument"
        req.args.add(value)
    of "shell":
      if smScript notin policy.modes or a.hasKey("argv"): return "shell mode unavailable"
      req.mode = smScript
      req.script = a{"script"}.getStr
      if req.script.len == 0 or '\0' in req.script: return "invalid script"
    else: return "unknown execution mode"
    return ""
  proc makeWitness(req: ShellRequest): JsonNode =
    let cwdIdentity = $getFileInfo(req.cwd).id
    let expected = policy.effect.prepare(req)
    if expected == nil or expected.kind != JObject:
      raise newException(ValueError,"Shell effect preparation must provide an object")
    if ($expected).len > policy.outputBytes:
      raise newException(ValueError,"Shell effect witness exceeds host bound")
    %*{"root":boundRoot,"rootIdentity": $rootIdentity,"cwd":req.cwd,
      "cwdIdentity":cwdIdentity,"destination":expected.copy()}
  proc execute(a: JsonNode, req: ShellRequest, operation, actionId: string): string =
    var completed: SubprocessRunResult
    try:
      if policy.executor == nil:
        completed = localProcess(req, env, policy.timeoutMs, policy.outputBytes, policy.maxProcesses,stop,policy.onOutput,lock)
      else:
        completed = policy.executor(req, env, policy.timeoutMs, policy.outputBytes, policy.maxProcesses)
      if completed.groupUnconfirmed: raise newException(ToolOutcomeUnknownError,"Process group termination unconfirmed")
      let status = if completed.cancelled: "cancelled"
                   elif completed.launchFailed: "launch_failed"
                   elif completed.timedOut: "timed_out"
                   elif completed.outputLimitExceeded: "output_limit"
                   elif completed.exitCode != 0: "nonzero_exit" else: "ok"
      if completed.stdout.len > policy.outputBytes or completed.stderr.len > policy.outputBytes-completed.stdout.len:
        raise newException(ValueError,"Executor exceeded its output contract")
      var record = %*{"operationId":operation,"command":a,"cwd":req.cwd,"status":status,
        "effectVerification":"not_inferred_from_process_result",
        "executor":(if policy.executor == nil: "native_process_group" else: "host"),
        "kernelLockRequested":lock.enabled,
        "sandboxLimitsApplied":completed.sandboxLimitsApplied,
        "windowsLpacVerified":completed.windowsLpacVerified,
        "groupTerminationUnconfirmed":completed.groupUnconfirmed,
        "exitCode":completed.exitCode,"stdout":outputField(completed.stdout),"stderr":outputField(completed.stderr),
        "stdoutBytes":completed.stdoutBytes,"stderrBytes":completed.stderrBytes,
        "cancelled":completed.cancelled,"timedOut":completed.timedOut,"outputLimitExceeded":completed.outputLimitExceeded,
        "launchError":completed.launchError,"durationMs":completed.durationMs}
      if completed.launchFailed and completed.launchError.startsWith("Executable not found in PATH:"):
        record["launchCode"] = %"executable_not_in_configured_path"
        record["launchHint"] = %"The shell uses a host-configured minimal PATH. Ask the host to provision the toolchain or explicitly configure ShellPolicy.environment; do not assume the parent process PATH is inherited."
      let meta = session.storage.putArtifact(session.sessionId, operation, actionId, "workShell",
        $record, status, some(completed.exitCode))
      session.registerArtifact(meta.artifactId)
      record["artifactId"] = %meta.artifactId
      let outLen = min(policy.previewBytes, completed.stdout.len)
      let errLen = min(policy.previewBytes-outLen, completed.stderr.len)
      record["stdout"] = outputField(completed.stdout[0..<outLen])
      record["stderr"] = outputField(completed.stderr[0..<errLen])
      record["truncated"] = %(completed.outputLimitExceeded or outLen < completed.stdout.len or errLen < completed.stderr.len)
      return $record
    except CatchableError as err:
      raise newException(ToolOutcomeUnknownError,"Reconcile " & operation & ": " & err.msg)
  proc action(a: JsonNode): Future[string] {.async.} =
    var req: ShellRequest
    let refusal = resolve(a, req)
    if refusal.len > 0: return denied(refusal)
    let cwdIdentity = getFileInfo(req.cwd).id
    if not policy.authorize(req): return denied("host policy")
    if stop != nil and stop(): return denied("cancelled before launch")
    if expandFilename(req.cwd) != req.cwd or getFileInfo(req.cwd).id != cwdIdentity or
        getFileInfo(boundRoot).id != rootIdentity:
      return denied("working directory changed")
    let operation = "shell_" & $getCurrentProcessId() & "_" & $getMonoTime().ticks
    return execute(a, req, operation, operation)
  proc prepare(a: JsonNode, guardedPatch: bool): EffectPreparation =
    var req: ShellRequest
    let refusal = resolve(a, req)
    if refusal.len > 0: return EffectPreparation(skip:true, output:denied(refusal))
    if not policy.authorize(req): return EffectPreparation(skip:true, output:denied("host policy"))
    if stop != nil and stop(): return EffectPreparation(skip:true, output:denied("cancelled before launch"))
    EffectPreparation(witness:makeWitness(req))
  proc mutate(a: JsonNode, ctx: ToolInvocationContext): Future[string] {.async.} =
    var req: ShellRequest
    if resolve(a, req).len > 0 or not policy.authorize(req) or
        (stop != nil and stop()) or ctx.preparedWitness == nil or
        makeWitness(req) != ctx.preparedWitness or expandFilename(req.cwd) != req.cwd or
        $getFileInfo(req.cwd).id != ctx.preparedWitness{"cwdIdentity"}.getStr or
        getFileInfo(boundRoot).id != rootIdentity:
      raise newException(ToolOutcomeUnknownError,"Prepared shell invocation changed; reconcile")
    let output = execute(a, req, ctx.idempotencyKey, ctx.actionId)
    return output
  proc probe(ctx: ToolInvocationContext, a: JsonNode): EffectProbeResult =
    try:
      let w = ctx.preparedWitness
      if w == nil or w{"root"}.getStr != boundRoot or w{"rootIdentity"}.getStr != $rootIdentity:
        return EffectProbeResult(state:epsUnknown)
      var req: ShellRequest
      if resolve(a, req).len > 0 or req.cwd != w{"cwd"}.getStr or
          $getFileInfo(req.cwd).id != w{"cwdIdentity"}.getStr or not policy.authorize(req):
        return EffectProbeResult(state:epsUnknown)
      let destination = w{"destination"}
      if destination == nil or destination.kind != JObject:
        return EffectProbeResult(state:epsUnknown)
      let observed = policy.effect.probe(req, destination.copy())
      if observed.state == epsPresent and observed.evidence.strip.len > 0 and
          observed.evidence.len <= policy.outputBytes:
        return observed
    except CatchableError: discard
    EffectProbeResult(state:epsUnknown)
  result = Tool(name:"workShell", owner:"shell",
    description:(if policy.description.len > 0: policy.description else: "Execute a host-authorized argv or explicit shell script. Process status does not prove command effects."),
    schema:schema, securityLevel:policy.securityLevel, permissions:permissions,
    mandatoryConfirmation:policy.requireConfirmation, requiresResolvedActions:true, action:action)
  if verified:
    # Verified mode is available only through the governed prepared invocation.
    result.action = nil
    result.effectContractId = "shell-host-v1:" & policy.effect.id
    result.effectPrepare = prepare
    result.preparedAction = mutate
    result.effectProbe = probe


proc attachShell*(agent:Agent,root:string,policy:ShellPolicy) =
  agent.requireModuleIdle()
  if agent.tools.hasTool("workShell"): raise newException(ValueError,"Shell already registered")
  var bound = policy
  if bound.executor == nil and bound.onOutput == nil:
    bound.onOutput = proc(stream: ProcessStream, chunk: string) =
      if agent.hooks.onCommandOutput != nil: agent.hooks.onCommandOutput(stream, chunk)
  agent.tools.register(newShellTool(root,agent.session,bound,
    proc():bool = agent.runCancellation.cancellationRequested()))
