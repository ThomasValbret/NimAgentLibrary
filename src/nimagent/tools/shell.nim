## Optional host-authorized process tool. The local executor is not a sandbox.
import std/[base64, json, monotimes, options, os, sequtils, strtabs, strutils, unicode]
import ../utils/async_compat
import ./[permissions, registry]
import ../workspace/[fingerprint, types, patch_guard]
import ../core/[security, runtime]
import ../memory/session
import ../storage/backend
import ../runtime/errors

export SubprocessRunResult, ProcessStream, ProcessOutputObserver
import ../utils/platform

type
  ShellMode* = enum smArgv, smScript
  ShellRequest* = object
    mode*: ShellMode
    executable*, script*, cwd*: string
    args*: seq[string]
  ShellPolicy* = object
    modes*: set[ShellMode]
    allowSubdirectories*: bool
    requireConfirmation*: bool = true
    timeoutMs*: int = 30_000
    outputBytes*: int = 65_536
    previewBytes*: int = 4096
    securityLevel*: SecurityLevel = secStandard
    onOutput*: ProcessOutputObserver   ## Native executor, bounded by outputBytes across both streams.
    maxProcesses*: int
    environment*: seq[tuple[name, value: string]]
    authorize*: proc(request: ShellRequest): bool {.closure.}
    executor*: proc(request: ShellRequest, environment: StringTableRef,
                    timeoutMs, outputBytes, maxProcesses: int): SubprocessRunResult {.closure.}

proc localProcess(req: ShellRequest, env: StringTableRef, timeout, cap, processes: int, stop:proc():bool {.closure.}, observer: ProcessOutputObserver): SubprocessRunResult =
  let program = if req.mode == smScript: "/bin/sh" else: req.executable
  let argv = if req.mode == smScript: @["-c", req.script] else: req.args
  runSubprocessArgv(program, argv, req.cwd, env=env, timeoutMs=timeout, separateOutput=true,
    maxOutputBytes=cap,onOutput=observer,stopRequested=stop, sandbox=SubprocessSandboxOptions(closeInheritedFds:true, enforceSandboxLimits:true, umaskOctal:0o077,
      disableCoreDump:true, maxOpenFiles:256, maxProcesses:processes, noNewPrivs:true))

proc outputField(raw: string): JsonNode =
  if validateUtf8(raw) < 0: return %raw
  %*{"encoding":"base64","data":base64.encode(raw)}

proc newShellTool*(root: string, session: Session, policy: ShellPolicy, stop:proc():bool {.closure.} = nil): Tool =
  if session == nil or session.storage == nil or policy.authorize == nil or policy.modes == {}:
    raise newException(ValueError,"Shell requires a session, explicit modes and authorization callback")
  if policy.timeoutMs <= 0 or policy.outputBytes <= 0 or policy.previewBytes <= 0 or policy.maxProcesses < 0:
    raise newException(ValueError,"Invalid shell limits")
  if policy.onOutput != nil and policy.executor != nil:
    raise newException(ValueError,"Live output requires the native executor")
  when not NimAgentPlatformLinux:
    if policy.executor == nil: raise newException(ValueError,"Local shell executor requires Linux")
  let boundRoot = expandFilename(root)
  if not dirExists(boundRoot): raise newException(ValueError,"Missing shell workspace")
  let env = newStringTable(modeCaseSensitive)
  env["PATH"] = "/usr/bin:/bin"
  for item in policy.environment:
    if item.name.len == 0 or '=' in item.name or '\0' in item.name or '\0' in item.value:
      raise newException(ValueError,"Invalid shell environment")
    env[item.name] = item.value
  for entry in env["PATH"].split(PathSep):
    if not entry.isAbsolute: raise newException(ValueError,"PATH must contain absolute directories")
  var choices = newJArray()
  let stringProp = %*{"type":"string"}
  var props = %*{"mode":{"type":"string"}}
  if smArgv in policy.modes:
    choices.add(%"argv")
    props["argv"] = %*{"type":"array","items":stringProp}
  if smScript in policy.modes:
    choices.add(%"shell")
    props["script"] = stringProp
  if policy.allowSubdirectories: props["cwd"] = stringProp
  props["mode"]["enum"] = choices
  let schema = %*{"type":"object","additionalProperties":false,"properties":props,"required":["mode"]}
  var permissions: ToolPermissions = {tpShell}
  if policy.requireConfirmation: permissions.incl(tpRequiresConfirmation)
  proc denied(reason: string): string = $(%*{"status":"denied","reason":reason})
  proc action(a: JsonNode): Future[string] {.async.} =
    let rel = a{"cwd"}.getStr(".")
    if rel != "." and (not policy.allowSubdirectories or hasUnsafeRepoRelSegments(rel) or
        hasSymlinkAlongRelPath(boundRoot,rel) or rel.split('/').anyIt(it.startsWith("."))):
      return denied("invalid working directory")
    let cwd = normalizedPath(boundRoot / rel)
    if not dirExists(cwd) or expandFilename(cwd) != cwd or not isSubpathOf(cwd,boundRoot):
      return denied("workspace changed")
    var req = ShellRequest(cwd:cwd)
    case a{"mode"}.getStr
    of "argv":
      if smArgv notin policy.modes or a.hasKey("script") or a{"argv"}.len == 0:
        return denied("expected nonempty argv")
      let argv = a["argv"]
      req.executable = argv[0].getStr
      if req.executable.len == 0 or '\0' in req.executable: return denied("invalid executable")
      if '/' in req.executable and not req.executable.isAbsolute:
        req.executable = normalizedPath(cwd / req.executable)
      for i in 1..<argv.len:
        let value = argv[i].getStr
        if '\0' in value: return denied("NUL in argument")
        req.args.add(value)
    of "shell":
      if smScript notin policy.modes or a.hasKey("argv"): return denied("shell mode unavailable")
      req.mode = smScript
      req.script = a{"script"}.getStr
      if req.script.len == 0 or '\0' in req.script: return denied("invalid script")
    else: return denied("unknown execution mode")
    if not policy.authorize(req): return denied("host policy")
    if stop != nil and stop(): return denied("cancelled before launch")
    if expandFilename(req.cwd) != req.cwd: return denied("working directory changed")
    let operation = "shell_" & $getCurrentProcessId() & "_" & $getMonoTime().ticks
    var completed: SubprocessRunResult
    try:
      if policy.executor == nil:
        completed = localProcess(req, env, policy.timeoutMs, policy.outputBytes, policy.maxProcesses,stop,policy.onOutput)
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
        "exitCode":completed.exitCode,"stdout":outputField(completed.stdout),"stderr":outputField(completed.stderr),
        "stdoutBytes":completed.stdoutBytes,"stderrBytes":completed.stderrBytes,
        "cancelled":completed.cancelled,"timedOut":completed.timedOut,"outputLimitExceeded":completed.outputLimitExceeded,
        "launchError":completed.launchError,"durationMs":completed.durationMs}
      let meta = session.storage.putArtifact(session.sessionId, operation, operation, "workShell",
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
  Tool(name:"workShell", owner:"shell", description:"Execute a host-authorized argv or explicit shell script. Inspect exitCode and bounded output.",
    schema:schema, securityLevel:policy.securityLevel, permissions:permissions, mandatoryConfirmation:policy.requireConfirmation, requiresResolvedActions:true, action:action)


proc attachShell*(agent:Agent,root:string,policy:ShellPolicy) =
  agent.requireModuleIdle()
  if agent.tools.hasTool("workShell"): raise newException(ValueError,"Shell already registered")
  var bound = policy
  if bound.executor == nil and bound.onOutput == nil:
    bound.onOutput = proc(stream: ProcessStream, chunk: string) =
      if agent.hooks.onCommandOutput != nil: agent.hooks.onCommandOutput(stream, chunk)
  agent.tools.register(newShellTool(root,agent.session,bound,
    proc():bool = agent.runCancellation.cancellationRequested()))
