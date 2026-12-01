## Opt-in Linux Docker backend for host-approved argv. The endpoint is local
## and images are immutable. This module never pulls one or consults secrets.
import std/[json, os, strutils, sets, sysrand, base64, unicode]
import ../utils/platform
when NimAgentCapConfinedRunner:
  import std/[posix, strtabs, monotimes, times]
  import ./fingerprint

type
  ConfinedMount* = object
    source*, target*: string
    writable*: bool
  ConfinedPolicy* = object
    image*, workdir*, receiptDir*: string
    mounts*: seq[ConfinedMount]
    environment*: seq[string]
    network*: bool
    timeoutMs*, memoryBytes*, cpuMillis*, pids*, maxOutputBytes*: int
  ConfinementStatus* = enum
    csRequested = "requested", csAvailable = "available", csApplied = "applied",
    csFailed = "failed", csUnsupported = "unsupported"
  ConfinedResult* = object
    status*: ConfinementStatus
    stages*: seq[ConfinementStatus]
    operationId*, reason*, output*, stderr*: string
    elapsedMs*: int64
    exitCode*: int  ## -1 when a complete candidate exit was not observed.
    timedOut*, outputLimitExceeded*, oomKilled*, cleanupConfirmed*: bool

const MaxConfinedInput* = 1024 * 1024

proc defaultConfinedPolicy*(image: string): ConfinedPolicy =
  ConfinedPolicy(image: image, workdir: "/tmp", timeoutMs: 30_000,
    memoryBytes: 512 * 1024 * 1024, cpuMillis: 1000, pids: 64, maxOutputBytes: 65_536)

proc safeAbsolute(path: string): bool =
  if path.len < 2 or path[0] != '/' or path.len > 4096: return false
  for c in path:
    if ord(c) < 32 or c in {',','"'}: return false
  for part in path[1..^1].split('/'):
    if part in ["", ".", ".."]: return false
  true

proc digestPinned(image: string): bool =
  let parts = image.split("@sha256:")
  parts.len == 2 and parts[0].len > 0 and parts[0][0] != '-' and
    parts[0].allCharsInSet({'a'..'z','0'..'9','.',':','/','_','-'}) and
    parts[1].len == 64 and parts[1].allCharsInSet({'0'..'9','a'..'f'})

proc validate(policy: ConfinedPolicy, argv: openArray[string], inputLen: int) =
  if not digestPinned(policy.image):
    raise newException(ValueError, "a local image pinned by sha256 digest is required")
  if policy.timeoutMs notin 1..600_000 or policy.memoryBytes notin 8_388_608..2_000_000_000 or
     policy.memoryBytes mod 4096 != 0 or policy.cpuMillis notin 10..8000 or
     policy.pids notin 4..512 or policy.maxOutputBytes notin 1..4_194_304:
    raise newException(ValueError, "invalid resource limit")
  if argv.len notin 1..256 or argv[0].len == 0 or inputLen > MaxConfinedInput:
    raise newException(ValueError, "invalid command or oversized stdin")
  for arg in argv:
    if '\0' in arg or arg.len > 32768: raise newException(ValueError,"invalid argument")
  if not safeAbsolute(policy.workdir) or policy.mounts.len > 32 or policy.environment.len > 64:
    raise newException(ValueError, "invalid mount, working directory or environment count")
  var keys = initHashSet[string]()
  for entry in policy.environment:
    let idx = entry.find('=')
    if idx <= 0 or entry.len > 8192 or '\0' in entry or
       entry[0] notin {'A'..'Z','a'..'z','_'} or
       not entry[0..<idx].allCharsInSet({'A'..'Z','a'..'z','0'..'9','_'}) or
       keys.containsOrIncl(entry[0..<idx]):
      raise newException(ValueError, "invalid explicit environment")
  var targets: seq[string]
  for m in policy.mounts:
    if not safeAbsolute(m.source) or not safeAbsolute(m.target):
      raise newException(ValueError,"invalid bind mount")
    if m.target.split('/')[1] in ["dev","proc","sys","etc","usr","bin","sbin","tmp","lib","lib64","run","var","opt","root","home"]:
      raise newException(ValueError,"mount overlaps runtime path")
    for target in targets:
      if m.target == target or m.target.startsWith(target & "/") or target.startsWith(m.target & "/"):
        raise newException(ValueError,"overlapping mount targets")
    targets.add m.target
    if policy.receiptDir != "" and (policy.receiptDir == m.source or
        policy.receiptDir.startsWith(m.source & "/")):
      raise newException(ValueError,"receipt directory must be outside input mounts")
  if policy.receiptDir.len > 0 and not safeAbsolute(policy.receiptDir):
    raise newException(ValueError,"invalid receipt directory")

proc setStage(r: var ConfinedResult, stage: ConfinementStatus, reason = "") =
  r.status = stage
  r.stages.add(stage)
  r.reason = reason

proc resultJson*(r: ConfinedResult): JsonNode =
  proc text(s: string): JsonNode =
    if s.validateUtf8 == -1: %s else: newJNull()
  result = %*{"status": $r.status, "stages": r.stages, "operationId": r.operationId,
    "reason": r.reason, "elapsedMs": r.elapsedMs, "timedOut": r.timedOut, "outputLimitExceeded": r.outputLimitExceeded,
    "oomKilled": r.oomKilled, "cleanupConfirmed": r.cleanupConfirmed, "output": text(r.output), "stderr": text(r.stderr),
    "outputB64": encode(r.output), "stderrB64": encode(r.stderr)}
  result["exitCode"] = if r.exitCode < 0: newJNull() else: %r.exitCode

when NimAgentCapConfinedRunner:
  const
    Label = "org.nimagent.confined.operation"
    # Trusted image shell checks kernel state BEFORE any candidate executable.
    # Only fresh containers running with a private cgroup v2 hierarchy qualify.
    Check = """
set -eu
mem=$1; cpu=$2; pids=$3; network=$4; marker=$5; deadline=$6; shift 6
read -r actual < /sys/fs/cgroup/memory.max; test "$actual" = "$mem"
read -r actual < /sys/fs/cgroup/memory.swap.max; test "$actual" = 0
read -r quota period < /sys/fs/cgroup/cpu.max
test "$quota" != max && test "$((quota * 1000))" -eq "$((period * cpu))" || exit 1
read -r actual < /sys/fs/cgroup/pids.max; test "$actual" = "$pids"
grep -Eq '^NoNewPrivs:[[:space:]]*1$' /proc/self/status
grep -Eq '^Seccomp:[[:space:]]*2$' /proc/self/status
grep -Eq '^CapEff:[[:space:]]*0+$' /proc/self/status
test "$(id -u)" = 65534
if test "$network" = none; then
  for nic in /sys/class/net/*; do test "$nic" = /sys/class/net/lo; done
fi
test -x /usr/bin/timeout; test -x /usr/bin/env
printf '%s\n' "$marker"
exec /usr/bin/timeout --signal=KILL "$deadline" /usr/bin/env -i PATH="$PATH" "$@"
"""
  proc invoke(args: seq[string], input = "", timeout = 5000, limit = 65536): SubprocessRunResult =
    let env = newStringTable(modeCaseSensitive)
    env["PATH"] = "/usr/bin:/bin"
    env["HOME"] = "/nonexistent"
    runSubprocessArgv("/usr/bin/docker",
      @["--host", "unix:///var/run/docker.sock", "--config", "/var/empty/nimagent-no-docker-config"] & args,
      stdinData=input, env=env, usePath=false, separateOutput=true,
      timeoutMs=timeout, maxOutputBytes=limit)

  proc validId(id: string): bool =
    id.len == 32 and id.allCharsInSet({'0'..'9','a'..'f'})

  proc reconcileConfined*(operationId: string): bool =
    ## Terminate this operation's container. Idempotent and never replays argv.
    if not validId(operationId): return false
    let found = invoke(@["ps","--all","--no-trunc","--filter","label=" & Label & "=" & operationId,
      "--format","{{.ID}}"])
    if found.exitCode != 0: return false
    let id = strutils.strip(found.stdout)
    if id.len == 0: return true
    if id.len != 64 or not id.allCharsInSet({'0'..'9','a'..'f'}): return false
    invoke(@["rm","-fv",id]).exitCode == 0

  proc saveReceipt(policy: ConfinedPolicy, phase: string, r: ConfinedResult) =
    let dir = policy.receiptDir
    if dir.len == 0: return
    if not dirExists(dir) or expandFilename(dir) != dir:
      raise newException(ValueError,"receipt directory must be existing and canonical")
    let path = dir / (r.operationId & "." & phase & ".json")
    let fd = posix.open(path.cstring, O_CREAT or O_EXCL or O_WRONLY, Mode(0o600))
    if fd < 0: raiseOSError(osLastError())
    try:
      let data = $(%*{"operationId": r.operationId, "phase": phase, "status": $r.status,
        "image":policy.image,"network":policy.network,"timeoutMs":policy.timeoutMs,
        "memoryBytes":policy.memoryBytes,"cpuMillis":policy.cpuMillis,"pids":policy.pids,
        "maxOutputBytes":policy.maxOutputBytes,"elapsedMs":r.elapsedMs,
        "reason": r.reason, "exitCode": (if r.exitCode < 0: newJNull() else: %r.exitCode), "timedOut": r.timedOut,
        "outputLimitExceeded": r.outputLimitExceeded, "oomKilled": r.oomKilled, "cleanupConfirmed": r.cleanupConfirmed})
      var offset = 0
      while offset < data.len:
        let n = posix.write(fd, unsafeAddr data[offset], data.len-offset)
        if n < 0 and errno == EINTR: continue
        if n <= 0: raiseOSError(osLastError())
        offset += n
      if fsync(fd) != 0: raiseOSError(osLastError())
    finally: discard posix.close(fd)
    let parent = posix.open(dir.cstring, O_RDONLY)
    if parent < 0: raiseOSError(osLastError())
    try:
      if fsync(parent) != 0: raiseOSError(osLastError())
    finally: discard posix.close(parent)

  proc checkSource(m: ConfinedMount) =
    if expandFilename(m.source) != m.source: raise newException(ValueError,"noncanonical mount source")
    var remaining = 50_000
    proc visit(path: string) =
      dec remaining
      if remaining < 0: raise newException(ValueError,"mount inventory limit")
      var st: Stat
      if lstat(path.cstring,st) != 0: raiseOSError(osLastError())
      if S_ISDIR(st.st_mode):
        for _, child in walkDir(path, checkDir=true): visit(child)
      elif not S_ISREG(st.st_mode):
        raise newException(ValueError,"mount includes symlink or special file")
    visit(m.source)

  proc execute(policy: ConfinedPolicy, argv: openArray[string], input: string,
               r: var ConfinedResult) =
    let started = getMonoTime()
    for mount in policy.mounts: checkSource(mount)
    let image = invoke(@["image","inspect","--format","{{json .Config.Volumes}}", policy.image])
    if image.exitCode != 0 or strutils.strip(image.stdout) notin ["null", "{}"]:
      r.setStage(csUnsupported, "local Docker image unavailable or declares extra writable volumes")
      return
    r.setStage(csAvailable)
    var nonce: array[16,byte]
    if not urandom(nonce): raise newException(IOError,"random operation ID unavailable")
    for b in nonce: r.operationId.add(b.toHex(2).toLowerAscii)
    let name = "nimagent-confined-" & r.operationId
    let marker = "nimagent-ready-" & r.operationId & "\n"
    let network = if policy.network: "bridge" else: "none"
    var args = @["create","--pull=never","--name",name,"--label",Label & "=" & r.operationId,
      "--interactive","--network",network,"--read-only","--cap-drop=ALL",
      "--security-opt=no-new-privileges","--cgroupns=private","--ipc=private",
      "--user=65534:65534","--restart=no","--no-healthcheck","--log-driver=none",
      "--ulimit","core=0:0","--ulimit","nofile=256:256","--pids-limit",$policy.pids,
      "--memory",$policy.memoryBytes,"--memory-swap",$policy.memoryBytes,
      "--cpu-period","100000","--cpu-quota",$(policy.cpuMillis * 100),
      "--tmpfs","/tmp:rw,exec,nosuid,nodev,size=" & $(policy.memoryBytes div 2) & ",mode=1777",
      "--workdir",policy.workdir,"--entrypoint","/bin/sh"]
    for m in policy.mounts:
      args.add @["--mount","type=bind,source=" & m.source & ",target=" & m.target &
        ",bind-recursive=disabled" & (if m.writable: "" else: ",readonly")]
    # A second, in-container deadline remains effective if this process is killed.
    args.add @[policy.image,"-ec",Check,"preflight",$policy.memoryBytes,$policy.cpuMillis,
      $policy.pids,network,strutils.strip(marker),$(2 + (policy.timeoutMs+999) div 1000)]
    args.add policy.environment
    args.add argv
    saveReceipt(policy,"intent",r)
    try:
      let created = invoke(args)
      if created.exitCode != 0 or strutils.strip(created.stderr).len > 0:
        r.setStage(csFailed, "Docker rejected or warned about requested container controls")
        return
      let id = strutils.strip(created.stdout)
      if id.len != 64 or not id.allCharsInSet({'0'..'9','a'..'f'}):
        r.setStage(csFailed,"missing container identity")
        return
      let run = invoke(@["start","-ai",id], input, policy.timeoutMs, policy.maxOutputBytes+marker.len)
      r.timedOut = run.timedOut
      r.outputLimitExceeded = run.outputLimitExceeded
      if not run.stdout.startsWith(marker):
        r.setStage(csFailed,"candidate startup or kernel policy attestation unavailable")
        return
      r.output = run.stdout[marker.len..^1]
      r.stderr = run.stderr
      if run.timedOut or run.outputLimitExceeded:
        r.setStage(csApplied, if run.timedOut: "deadline exceeded" else: "output limit exceeded")
        return
      let state = invoke(@["inspect","--format","{{json .State}}",id])
      if state.exitCode != 0:
        r.setStage(csFailed,"container exit inspection unavailable")
        return
      let fields = parseJson(state.stdout)
      if fields["Status"].getStr != "exited" or fields["Error"].getStr != "" or
         fields["ExitCode"].getInt != run.exitCode:
        r.setStage(csFailed,"transport and container exit disagree")
        return
      if fields["OOMKilled"].getBool:
        r.oomKilled = true
        r.setStage(csApplied,"memory limit exceeded")
        return
      r.exitCode = run.exitCode
      r.setStage(csApplied)
    finally:
      r.cleanupConfirmed = reconcileConfined(r.operationId)
      if not r.cleanupConfirmed:
        r.exitCode = -1
        r.setStage(csFailed,"container cleanup requires reconciliation")
      r.elapsedMs = (getMonoTime()-started).inMilliseconds
      saveReceipt(policy,"result",r)

proc runConfined*(policy: ConfinedPolicy, argv: openArray[string], stdinData = ""): ConfinedResult =
  result.exitCode = -1
  result.setStage(csRequested)
  try:
    validate(policy, argv, stdinData.len)
    when NimAgentCapConfinedRunner: execute(policy, argv, stdinData, result)
    else: result.setStage(csUnsupported,"Linux Docker with cgroups v2 is required")
  except CatchableError as e:
    result.exitCode = -1
    result.setStage(csFailed,e.msg)
