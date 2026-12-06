## nimagent/workspace/fingerprint - Subprocess Execution, Locking & Source Fingerprinting
## =====================================================================================
## Provides:
## - Shell-free subprocess execution (`runSubprocessArgv`) with stdin piping, non-blocking
##   pipe draining, environment sanitization, and strict wall-clock timeouts.
## - Native POSIX/Windows file lock (`withWorktreeExclusiveLock`) ensuring worktree exclusivity
##   during patch application and validation runs.
## - Deterministic `WorktreeSnapshot` & `sourceFingerprint` over `baseCommit` + every
##   tracked source/test/config file's on-disk SHA-256, with explicit rejection of
##   untracked/ignored entries, symlinks, index drift, and out-of-mandate edits.

import std/[os, strtabs, strutils, monotimes, times, algorithm, sets]
import ../utils/platform
when NimAgentPlatformPosix:
  import std/posix
elif not NimAgentPlatformWindows:
  import std/[osproc, streams]
import ../utils/digest
import ./types
import ./[kernel_lock, subprocess_result]
export kernel_lock, subprocess_result
when NimAgentPlatformWindows:
  import ./[windows_process, windows_worktree_lock]
import ../utils/process_groups
import ../runtime/command_output
export command_output

type
  SubprocessSandboxOptions* = object
    closeInheritedFds*: bool ## Linux: require close-on-exec for the full descriptor range.
    enforceSandboxLimits*: bool
    umaskOctal*: int
    disableCoreDump*: bool
    maxProcesses*: int  ## Linux RLIMIT_NPROC, per real uid. Zero leaves the inherited limit.
    maxOpenFiles*: int
    noNewPrivs*: bool
    kernelLock*: KernelLockPolicy ## Opt-in; fails closed before exec if unavailable.
    cgroupProcsFd*: int ## Host-owned cgroup.procs fd >= 3; zero disables admission.


  WorktreeLockError* = object of CatchableError

when NimAgentPlatformPosix:
  var c_rlimit_core {.importc: "RLIMIT_CORE", header: "<sys/resource.h>".}: cint

when NimAgentPlatformLinux:
  {.emit: """
  #include <sys/syscall.h>
  #include <unistd.h>
  #include <errno.h>
  static int nimagent_cloexec_all(void) {
  #ifdef SYS_close_range
    return syscall(SYS_close_range, 3U, ~0U, 4U /* CLOSE_RANGE_CLOEXEC */);
  #else
    errno = ENOSYS;
    return -1;
  #endif
  }
  """.}
  proc closeInheritedOnExec(): cint {.importc: "nimagent_cloexec_all", nodecl.}
  var nprocLimit {.importc: "RLIMIT_NPROC", header: "<sys/resource.h>".}: cint
  proc c_prctl(option: cint, arg2, arg3, arg4, arg5: culong): cint {.importc: "prctl", header: "<sys/prctl.h>".}
  const PR_SET_NO_NEW_PRIVS_CONST = 38.cint

proc elapsedMillis(startMono: MonoTime): int64 =
  inMilliseconds(getMonoTime() - startMono)

when NimAgentPlatformPosix:
  proc resolveExecutablePathPosix*(
    executable: string,
    env: StringTableRef,
    usePath: bool
  ): tuple[ok: bool, path: string, err: string] =
    let hasDirSep = ('/' in executable) or ('\\' in executable)
    if hasDirSep:
      if not fileExists(executable) or dirExists(executable):
        return (false, "", "Executable file does not exist: " & executable)
      if posix.access(executable.cstring, X_OK) != 0:
        return (false, "", "Executable lacks execute permission: " & executable)
      return (true, executable, "")

    if usePath:
      let pathEnv =
        if env != nil and env.hasKey("PATH"): env["PATH"]
        else: getEnv("PATH")
      for dir in pathEnv.split(PathSep):
        if dir.len == 0:
          continue
        let cand = dir / executable
        if fileExists(cand) and not dirExists(cand) and posix.access(cand.cstring, X_OK) == 0:
          return (true, cand, "")
      return (false, "", "Executable not found in PATH: " & executable)

    if fileExists(executable) and not dirExists(executable) and posix.access(executable.cstring, X_OK) == 0:
      return (true, executable, "")
    return (false, "", "Executable not found: " & executable)


proc runSubprocessArgv*(
  executable: string,
  args: openArray[string],
  workingDir: string = "",
  stdinData: string = "",
  env: StringTableRef = nil,
  usePath: bool = true,
  timeoutMs: int = 30_000,
  sandbox: SubprocessSandboxOptions = SubprocessSandboxOptions(),
  separateOutput: bool = false,
  maxOutputBytes: int = 0,
  stopRequested: proc():bool {.closure.} = nil,
  onOutput: ProcessOutputObserver = nil
): SubprocessRunResult =
  ## Launches `executable` directly with `args` (NEVER via `/bin/sh`) inside its own
  ## dedicated POSIX process group (`setpgid(0, 0)`), feeds `stdinData` without deadlock,
  ## drains stdout/stderr and attempts to terminate the original process group
  ## on timeout or leader exit. Escaped descendants require external containment.
  ## Unconfirmed leader status or group cleanup must not be interpreted as success.
  ## maxOutputBytes=0 preserves historical unlimited capture. A positive limit
  ## bounds total captured bytes, stops the group on excess and marks the omitted suffix.
  let startMono = getMonoTime()
  if sandbox.cgroupProcsFd != 0:
    when not NimAgentPlatformLinux:
      return SubprocessRunResult(exitCode: -1, launchFailed: true,
        launchError: "Cgroup admission requires Linux")
    else:
      if sandbox.cgroupProcsFd < 3 or sandbox.cgroupProcsFd > int(high(cint)):
        return SubprocessRunResult(exitCode: -1, launchFailed: true,
          launchError: "Invalid cgroup admission descriptor")
  if sandbox.kernelLock.enabled:
    when not NimAgentPlatformLinux:
      return SubprocessRunResult(exitCode: -1, launchFailed: true,
        launchError: "Kernel lock requires Linux")
    else:
      if not sandbox.closeInheritedFds or not sandbox.noNewPrivs or not sandbox.enforceSandboxLimits:
        return SubprocessRunResult(exitCode: -1, launchFailed: true,
          launchError: "Kernel lock requires descriptor closure and native limits")
  if executable.strip().len == 0:
    return SubprocessRunResult(
      exitCode: -1,
      launchFailed: true,
      launchError: "Empty executable path.",
      durationMs: 0
    )
  if workingDir.len > 0 and not dirExists(workingDir):
    return SubprocessRunResult(
      exitCode: -1,
      launchFailed: true,
      launchError: "Working directory does not exist: " & workingDir,
      durationMs: 0
    )

  let effectiveTimeout = if timeoutMs > 0: int64(timeoutMs) else: 30_000'i64

  when NimAgentPlatformPosix:
    let execRes = resolveExecutablePathPosix(executable, env, usePath)
    if not execRes.ok:
      return SubprocessRunResult(
        exitCode: -1,
        launchFailed: true,
        launchError: execRes.err,
        durationMs: elapsedMillis(startMono)
      )

    var inPipe: array[0 .. 1, cint]
    var outPipe: array[0 .. 1, cint]
    var errPipe: array[0 .. 1, cint]
    if posix.pipe(inPipe) != 0:
      return SubprocessRunResult(
        exitCode: -1,
        launchFailed: true,
        launchError: "pipe(stdin) failed: " & $strerror(errno),
        durationMs: elapsedMillis(startMono)
      )
    if posix.pipe(outPipe) != 0:
      discard posix.close(inPipe[0])
      discard posix.close(inPipe[1])
      return SubprocessRunResult(
        exitCode: -1,
        launchFailed: true,
        launchError: "pipe(stdout) failed: " & $strerror(errno),
        durationMs: elapsedMillis(startMono)
      )
    if posix.pipe(errPipe) != 0:
      discard posix.close(inPipe[0])
      discard posix.close(inPipe[1])
      discard posix.close(outPipe[0])
      discard posix.close(outPipe[1])
      return SubprocessRunResult(
        exitCode: -1,
        launchFailed: true,
        launchError: "pipe(execerr) failed: " & $strerror(errno),
        durationMs: elapsedMillis(startMono)
      )

    let epFlags = fcntl(errPipe[1], F_GETFD, 0)
    let epReadFlags = fcntl(errPipe[0], F_GETFL, 0)
    if epFlags < 0 or fcntl(errPipe[1], F_SETFD, epFlags or FD_CLOEXEC) < 0 or
        epReadFlags < 0 or fcntl(errPipe[0], F_SETFL, epReadFlags or O_NONBLOCK) < 0:
      for fd in [inPipe[0], inPipe[1], outPipe[0], outPipe[1], errPipe[0], errPipe[1]]:
        discard posix.close(fd)
      return SubprocessRunResult(exitCode: -1, launchFailed: true,
        launchError: "Cannot configure exec acknowledgement pipe", durationMs: elapsedMillis(startMono))

    var stderrPipe: array[0 .. 1, cint]
    if separateOutput and posix.pipe(stderrPipe) != 0:
      for fd in [inPipe[0], inPipe[1], outPipe[0], outPipe[1], errPipe[0], errPipe[1]]:
        discard posix.close(fd)
      return SubprocessRunResult(exitCode: -1, launchFailed: true,
        launchError: "pipe(stderr) failed: " & $strerror(errno), durationMs: elapsedMillis(startMono))

    # Pre-allocate all C arrays before fork() so child uses zero Nim heap allocations
    var argvSeq = newSeqOfCap[string](args.len + 1)
    argvSeq.add(execRes.path)
    for a in args:
      argvSeq.add(a)
    let cArgv = allocCStringArray(argvSeq)

    var envSeq: seq[string] = @[]
    if env != nil:
      for k, v in env.pairs:
        envSeq.add(k & "=" & v)
    else:
      for k, v in envPairs():
        envSeq.add(k & "=" & v)
    let cEnv = allocCStringArray(envSeq)

    var lockRo, lockRw: cstringArray
    when NimAgentPlatformLinux:
      if sandbox.kernelLock.enabled:
        try:
          let ro = normalizedKernelRoots(sandbox.kernelLock.readOnlyRoots)
          let rw = normalizedKernelRoots(sandbox.kernelLock.writableRoots)
          lockRo = allocCStringArray(ro)
          lockRw = allocCStringArray(rw)
        except CatchableError as err:
          deallocCStringArray(cArgv)
          deallocCStringArray(cEnv)
          if lockRo != nil: deallocCStringArray(lockRo)
          if lockRw != nil: deallocCStringArray(lockRw)
          for fd in [inPipe[0], inPipe[1], outPipe[0], outPipe[1], errPipe[0], errPipe[1]]:
            discard posix.close(fd)
          if separateOutput:
            discard posix.close(stderrPipe[0]); discard posix.close(stderrPipe[1])
          return SubprocessRunResult(exitCode: -1, launchFailed: true, launchError: err.msg)
    let cExec = execRes.path.cstring
    let hasWd = workingDir.len > 0
    let cWd = workingDir.cstring
    let sysMaxFd = sysconf(SC_OPEN_MAX)
    let maxFd: cint =
      if sysMaxFd > 3 and sysMaxFd <= 4096: cint(sysMaxFd)
      else: 1024.cint

    let childPid = posix.fork()
    if childPid < 0:
      let forkErr = errno
      deallocCStringArray(cArgv)
      deallocCStringArray(cEnv)
      if lockRo != nil: deallocCStringArray(lockRo)
      if lockRw != nil: deallocCStringArray(lockRw)
      discard posix.close(inPipe[0]); discard posix.close(inPipe[1])
      discard posix.close(outPipe[0]); discard posix.close(outPipe[1])
      discard posix.close(errPipe[0]); discard posix.close(errPipe[1])
      if separateOutput:
        discard posix.close(stderrPipe[0]); discard posix.close(stderrPipe[1])
      return SubprocessRunResult(
        exitCode: -1,
        launchFailed: true,
        launchError: "fork() failed: " & $strerror(forkErr),
        durationMs: elapsedMillis(startMono)
      )

    if childPid == 0:
      # Child: isolate in dedicated process group `pgid = childPid`, apply OS sandbox limits, wire pipes, close extra FDs, execve
      template setupFailed() =
        var ec = errno
        discard posix.write(errPipe[1], addr ec, sizeof(ec))
        posix.exitnow(127)
      if setpgid(0, 0) != 0: setupFailed()
      when NimAgentPlatformLinux:
        if sandbox.cgroupProcsFd != 0:
          # Join before any executable code or descendant can run. The
          # descriptor was opened by the trusted parent, not by the model.
          let cgfd = cint(sandbox.cgroupProcsFd)
          var selfPid = ['0','\n']
          while true:
            let n = posix.write(cgfd,addr selfPid[0],selfPid.len)
            if n < 0 and errno == EINTR: continue
            if n != selfPid.len:
              if n >= 0: errno = EIO
              setupFailed()
            break
          discard posix.close(cgfd)
      # Use importc `signal` — `posix.signal` is ambiguous when `httpclient` is linked in the same binary.
      proc c_signal(sig: cint, handler: pointer): pointer {.importc: "signal", header: "<signal.h>".}
      discard c_signal(SIGINT, cast[pointer](SIG_DFL))
      discard c_signal(SIGTERM, cast[pointer](SIG_DFL))
      discard c_signal(SIGPIPE, cast[pointer](SIG_DFL))

      if sandbox.enforceSandboxLimits:
        let um = if sandbox.umaskOctal > 0: Mode(sandbox.umaskOctal) else: Mode(0o077)
        discard posix.umask(um)
        if sandbox.disableCoreDump:
          var zeroCore = RLimit(rlim_cur: 0, rlim_max: 0)
          if setrlimit(c_rlimit_core, zeroCore) != 0: setupFailed()
        if sandbox.maxOpenFiles > 16:
          var curNoFile: RLimit
          if getrlimit(RLIMIT_NOFILE, curNoFile) == 0:
            let reqSoft = int(sandbox.maxOpenFiles)
            if curNoFile.rlim_cur > reqSoft:
              curNoFile.rlim_cur = reqSoft
            if curNoFile.rlim_max > reqSoft:
              curNoFile.rlim_max = reqSoft
            if setrlimit(RLIMIT_NOFILE, curNoFile) != 0: setupFailed()
          else: setupFailed()
        when NimAgentPlatformLinux:
          if sandbox.maxProcesses > 0:
            var current: RLimit
            if getrlimit(nprocLimit, current) != 0 or getuid() == 0:
              var ec = EPERM.cint
              discard posix.write(errPipe[1], addr ec, sizeof(ec))
              posix.exitnow(127)
            let ceiling = min(current.rlim_max, typeof(current.rlim_max)(sandbox.maxProcesses))
            var restricted = RLimit(rlim_cur: min(current.rlim_cur, ceiling), rlim_max: ceiling)
            if setrlimit(nprocLimit, restricted) != 0:
              var ec = errno
              discard posix.write(errPipe[1], addr ec, sizeof(ec))
              posix.exitnow(127)
          if sandbox.noNewPrivs:
            if c_prctl(PR_SET_NO_NEW_PRIVS_CONST, 1.culong, 0.culong, 0.culong, 0.culong) != 0:
              var ec = errno
              discard posix.write(errPipe[1], addr ec, sizeof(ec))
              posix.exitnow(127)

      template wire(source, target: cint) =
        while true:
          if dup2(source, target) >= 0: break
          if errno != EINTR: setupFailed()
      wire(inPipe[0], STDIN_FILENO)
      wire(outPipe[1], STDOUT_FILENO)
      let stderrWriteFd = if separateOutput: stderrPipe[1] else: outPipe[1]
      wire(stderrWriteFd, STDERR_FILENO)

      discard posix.close(inPipe[0])
      discard posix.close(inPipe[1])
      discard posix.close(outPipe[0])
      discard posix.close(outPipe[1])
      discard posix.close(errPipe[0])
      if separateOutput:
        discard posix.close(stderrPipe[0]); discard posix.close(stderrPipe[1])

      when NimAgentPlatformLinux:
        if sandbox.closeInheritedFds and closeInheritedOnExec() != 0:
          var ec = errno
          discard posix.write(errPipe[1], addr ec, sizeof(ec))
          posix.exitnow(127)
      for fd in 3.cint ..< maxFd:
        if fd != errPipe[1]:
          discard posix.close(fd)

      if hasWd:
        if posix.chdir(cWd) != 0:
          var ec: cint = errno
          discard posix.write(errPipe[1], addr ec, sizeof(cint))
          discard posix.close(errPipe[1])
          posix.exitnow(127)

      when NimAgentPlatformLinux:
        if sandbox.kernelLock.enabled and applyKernelLockRaw(lockRo, lockRw) != 0:
          setupFailed()
      discard posix.execve(cExec, cArgv, cEnv)
      var ec: cint = errno
      discard posix.write(errPipe[1], addr ec, sizeof(cint))
      discard posix.close(errPipe[1])
      posix.exitnow(127)

    # Parent
    deallocCStringArray(cArgv)
    deallocCStringArray(cEnv)
    if lockRo != nil: deallocCStringArray(lockRo)
    if lockRw != nil: deallocCStringArray(lockRw)
    discard setpgid(childPid, childPid)
    discard posix.close(inPipe[0])
    discard posix.close(outPipe[1])
    discard posix.close(errPipe[1])
    if separateOutput:
      discard posix.close(stderrPipe[1])

    var childExecErr: cint = 0
    var errRead = 0
    var handshakeUnknown, handshakeTimeout, handshakeCancelled = false
    while true:
      let r = posix.read(errPipe[0], addr childExecErr, sizeof(cint))
      if r == 0: break # Close-on-exec or child exit; wait status is still required.
      if r > 0:
        errRead = int(r)
        handshakeUnknown = errRead != sizeof(cint)
        break
      if errno notin [EINTR, EAGAIN, EWOULDBLOCK]:
        handshakeUnknown = true
        break
      if stopRequested != nil:
        try: handshakeCancelled = stopRequested()
        except CatchableError: handshakeCancelled = true
        if handshakeCancelled: break
      if elapsedMillis(startMono) >= effectiveTimeout:
        handshakeTimeout = true
        break
      sleep(2)
    discard posix.close(errPipe[0])

    if errRead > 0 or handshakeUnknown or handshakeTimeout or handshakeCancelled:
      # No trustworthy exec acknowledgement: do not infer a process result.
      # For an explicit setup errno the child exits without invoking the program.
      discard posix.kill(-childPid, SIGKILL)
      discard posix.kill(childPid, SIGKILL)
      var dummyStatus: cint = 0
      var reaped = false
      let reapStart = getMonoTime()
      while elapsedMillis(reapStart) < 2_000:
        let pid = waitpid(childPid, dummyStatus, WNOHANG)
        if pid == childPid:
          reaped = true
          break
        if pid < 0 and errno != EINTR: break
        sleep(2)
      discard posix.close(inPipe[1])
      discard posix.close(outPipe[0])
      if separateOutput: discard posix.close(stderrPipe[0])
      return SubprocessRunResult(
        exitCode: -1,
        launchFailed: errRead == sizeof(cint) and not handshakeUnknown,
        groupUnconfirmed: handshakeUnknown or handshakeTimeout or handshakeCancelled or
          not reaped or hasLiveProcessInGroup(childPid),
        timedOut: handshakeTimeout, cancelled: handshakeCancelled,
        launchError: (if errRead == sizeof(cint): "execve failed: " & $strerror(childExecErr)
                      else: "Exec acknowledgement unavailable"),
        durationMs: elapsedMillis(startMono)
      )

    let outFd = outPipe[0]
    let curOutFlags = fcntl(outFd, F_GETFL, 0)
    if curOutFlags >= 0:
      discard fcntl(outFd, F_SETFL, curOutFlags or O_NONBLOCK)

    if separateOutput:
      let flags = fcntl(stderrPipe[0], F_GETFL, 0)
      if flags >= 0: discard fcntl(stderrPipe[0], F_SETFL, flags or O_NONBLOCK)

    var inFd = inPipe[1]
    var inClosed = false
    var stdinOffset = 0
    if stdinData.len == 0:
      discard posix.close(inFd)
      inClosed = true
    else:
      let curInFlags = fcntl(inFd, F_GETFL, 0)
      if curInFlags >= 0:
        discard fcntl(inFd, F_SETFL, curInFlags or O_NONBLOCK)

    var collected = newStringOfCap(4096)
    var stdoutCaptured, stderrCaptured: string
    var stdoutBytes, stderrBytes: int64
    var outputLimitExceeded = false
    var observer = onOutput
    var buf: array[4096, char]
    proc drainFd(fd: cint, isStderr: bool) =
      while true:
        let n = posix.read(fd, addr buf[0], buf.len)
        if n > 0:
          if isStderr: stderrBytes += int64(n)
          else: stdoutBytes += int64(n)
          let keep = if maxOutputBytes > 0: min(int(n), max(0, maxOutputBytes - collected.len)) else: int(n)
          if keep > 0:
            var chunk = newString(keep)
            copyMem(addr chunk[0], addr buf[0], keep)
            collected.add(chunk)
            if separateOutput:
              if isStderr: stderrCaptured.add(chunk)
              else: stdoutCaptured.add(chunk)
            if observer != nil:
              try: observer(if isStderr: psStderr else: psStdout, chunk)
              except CatchableError: observer = nil # Display failure must not change the command outcome.
          if keep < int(n):
            outputLimitExceeded = true
            break
        elif n < 0 and errno == EINTR:
          continue
        else:
          break
    proc drainAvailable() =
      drainFd(outFd, false)
      if separateOutput: drainFd(stderrPipe[0], true)

    proc pumpStdin() =
      if inClosed:
        return
      while stdinOffset < stdinData.len:
        let rem = stdinData.len - stdinOffset
        let w = posix.write(inFd, unsafeAddr stdinData[stdinOffset], rem)
        if w > 0:
          stdinOffset += int(w)
        elif w < 0 and errno == EINTR:
          continue
        elif w < 0 and (errno == EAGAIN or errno == EWOULDBLOCK):
          return
        else:
          # Broken pipe or write failure: stop feeding stdin
          stdinOffset = stdinData.len
          break
      if stdinOffset >= stdinData.len and not inClosed:
        discard posix.close(inFd)
        inClosed = true

    var timedOut, cancelled = false
    var leaderReaped, waitUnknown = false
    var rawStatus: cint = 0

    proc observeLeader() =
      if leaderReaped or waitUnknown: return
      while true:
        let wpid = waitpid(childPid, rawStatus, WNOHANG)
        if wpid == childPid:
          leaderReaped = true
          return
        if wpid < 0:
          if errno == EINTR: continue
          waitUnknown = true
        return

    while true:
      pumpStdin()
      drainAvailable()
      if outputLimitExceeded: break
      if stopRequested != nil:
        try: cancelled = stopRequested()
        except CatchableError: cancelled = true
        if cancelled: break

      observeLeader()
      if leaderReaped or waitUnknown: break

      if elapsedMillis(startMono) >= effectiveTimeout:
        timedOut = true
        break

      sleep(2)

    if not inClosed:
      discard posix.close(inFd)
      inClosed = true

    if timedOut or outputLimitExceeded or cancelled:
      discard posix.kill(-childPid, SIGTERM)
      for _ in 0 ..< 5:
        drainAvailable()
        observeLeader()
        if leaderReaped and not hasLiveProcessInGroup(childPid):
          break
        sleep(5)

    # Bound cleanup even if a process cannot be reaped (e.g. uninterruptible I/O).
    if (not leaderReaped) or hasLiveProcessInGroup(childPid):
      discard posix.kill(-childPid, SIGKILL)
      if not leaderReaped and not waitUnknown:
        discard posix.kill(childPid, SIGKILL)
      let killStart = getMonoTime()
      while elapsedMillis(killStart) < 2_000:
        observeLeader()
        if (leaderReaped or waitUnknown) and not hasLiveProcessInGroup(childPid): break
        discard posix.kill(-childPid, SIGKILL)
        drainAvailable()
        sleep(2)

    drainAvailable()
    discard posix.close(outFd)
    if separateOutput: discard posix.close(stderrPipe[0])

    let finalCode =
      if timedOut or outputLimitExceeded or cancelled or not leaderReaped or waitUnknown:
        -1
      elif WIFEXITED(rawStatus):
        int(WEXITSTATUS(rawStatus))
      elif WIFSIGNALED(rawStatus):
        128 + int(WTERMSIG(rawStatus))
      else:
        -1

    return SubprocessRunResult(
      exitCode: finalCode,
      output: collected,
      stdout: (if separateOutput: stdoutCaptured else: collected),
      stderr: stderrCaptured,
      stdoutBytes: stdoutBytes,
      stderrBytes: stderrBytes,
      outputLimitExceeded: outputLimitExceeded,
      timedOut: timedOut, cancelled:cancelled,
      groupUnconfirmed:waitUnknown or not leaderReaped or hasLiveProcessInGroup(childPid),
      launchFailed: false,
      durationMs: elapsedMillis(startMono),
      sandboxLimitsApplied: sandbox.enforceSandboxLimits
    )
  elif NimAgentPlatformWindows:
    # POSIX-only policies are not silently translated into weaker Windows
    # claims. Handle allowlisting and job containment are always active.
    if sandbox.enforceSandboxLimits or sandbox.umaskOctal != 0 or
        sandbox.disableCoreDump or sandbox.maxOpenFiles != 0 or sandbox.noNewPrivs:
      return SubprocessRunResult(exitCode: -1,launchFailed:true,
        launchError:"POSIX sandbox limits unavailable on Windows",durationMs:elapsedMillis(startMono))
    return runWindowsProcess(executable,@args,workingDir,stdinData,env,usePath,
      effectiveTimeout.int,separateOutput,maxOutputBytes,sandbox.maxProcesses,
      stopRequested,onOutput)
  else:
    if separateOutput or maxOutputBytes > 0 or stopRequested != nil or onOutput != nil:
      return SubprocessRunResult(exitCode: -1, launchFailed: true,
        launchError: "Separated or bounded subprocess capture requires POSIX.", durationMs: elapsedMillis(startMono))
    var opts: set[ProcessOption] = {poStdErrToStdOut}
    if usePath:
      opts.incl(poUsePath)
    var procObj: Process = nil
    try:
      procObj = startProcess(
        command = executable,
        workingDir = workingDir,
        args = args,
        env = env,
        options = opts
      )
    except CatchableError as e:
      return SubprocessRunResult(
        exitCode: -1,
        launchFailed: true,
        launchError: e.msg,
        durationMs: elapsedMillis(startMono)
      )
    try:
      let inStream = procObj.inputStream()
      if stdinData.len > 0:
        inStream.write(stdinData)
        inStream.flush()
      inStream.close()
    except CatchableError:
      discard
    let outStream = procObj.outputStream()
    var collected = ""
    var timedOut = false
    while procObj.running():
      if elapsedMillis(startMono) >= effectiveTimeout:
        timedOut = true
        procObj.kill()
        break
      sleep(10)
    try:
      collected = outStream.readAll()
    except CatchableError:
      discard
    let code = procObj.waitForExit()
    procObj.close()
    return SubprocessRunResult(
      exitCode: (if timedOut and code == 0: -1 else: code),
      output: collected,
      timedOut: timedOut,
      launchFailed: false,
      durationMs: elapsedMillis(startMono)
    )

proc runGit*(
  repoOrWorktree: string,
  gitArgs: openArray[string],
  stdinData: string = "",
  timeoutMs: int = 20_000,
  separateOutput = false, maxOutputBytes = 0, localOnly = false
): SubprocessRunResult =
  var fullArgs = @["-C", repoOrWorktree]
  for a in gitArgs:
    fullArgs.add(a)
  var env = newStringTable(modeCaseSensitive)
  var inherited = @["PATH", "HOME", "USER", "LANG", "LC_ALL"]
  when NimAgentPlatformWindows:
    inherited.add(@["SystemRoot","WINDIR","TEMP","TMP"])
  for k in inherited:
    let v = getEnv(k)
    if v.len > 0:
      env[k] = v
  if localOnly:
    env["GIT_ALLOW_PROTOCOL"] = ""
    env["GIT_NO_LAZY_FETCH"] = "1"
    env["GIT_NO_REPLACE_OBJECTS"] = "1"
  env["GIT_TERMINAL_PROMPT"] = "0"
  env["LC_ALL"] = "C"
  runSubprocessArgv(
    executable = "git",
    args = fullArgs,
    workingDir = "",
    stdinData = stdinData,
    env = env,
    usePath = true,
    timeoutMs = timeoutMs, separateOutput = separateOutput, maxOutputBytes = maxOutputBytes
  )

template withWorktreeExclusiveLock*(lockFilePath: string, body: untyped) =
  ## Non-blocking exclusive native file lock for cooperating host processes.
  ## The lock path and its parent must be independent of untrusted workspaces.
  ## Evaluate the caller's path once; keep the persistent lock file on release.
  let boundLockPath = lockFilePath
  if boundLockPath.len == 0 or '\0' in boundLockPath:
    raise newException(WorktreeLockError, "Invalid worktree lock path")
  createDir(parentDir(boundLockPath))
  when NimAgentPlatformPosix:
    let lockFd = posix.open(boundLockPath.cstring, O_CREAT or O_RDWR or O_CLOEXEC, 0o600)
    if lockFd < 0:
      raise newException(WorktreeLockError, "Failed to open worktree lock file: " & boundLockPath)
    let lockFlags = fcntl(lockFd, F_GETFD, 0)
    if lockFlags >= 0:
      discard fcntl(lockFd, F_SETFD, lockFlags or FD_CLOEXEC)
    var fl: Tflock
    fl.l_type = cshort(F_WRLCK)
    fl.l_whence = cshort(SEEK_SET)
    fl.l_start = 0
    fl.l_len = 0
    if fcntl(lockFd, F_SETLK, addr fl) < 0:
      discard posix.close(lockFd)
      raise newException(WorktreeLockError, "Worktree is currently locked by another active process: " & boundLockPath)
    try:
      body
    finally:
      fl.l_type = cshort(F_UNLCK)
      discard fcntl(lockFd, F_SETLK, addr fl)
      discard posix.close(lockFd)
  elif NimAgentPlatformWindows:
    var winError: uint32
    let winLock = tryWindowsWorktreeLock(boundLockPath,winError)
    if winLock == nil:
      raise newException(WorktreeLockError, "Windows worktree lock refused (Win32 " &
        $winError & "): " & boundLockPath)
    try:
      body
    finally:
      releaseWindowsWorktreeLock(winLock)
  else:
    raise newException(WorktreeLockError, "Native worktree locking unavailable on this platform")

proc worktreeLockPath*(mandate: WorkspaceMandate): string =
  mandate.buildRootPath / "locks" / "worktree_exec.lock"

proc isSubpathOf*(candidatePath: string, rootPath: string): bool =
  let cAbs = normalizedPath(absolutePath(candidatePath))
  let rAbs = normalizedPath(absolutePath(rootPath))
  if cAbs == rAbs:
    return true
  let prefix = if rAbs.endsWith($DirSep): rAbs else: rAbs & $DirSep
  cAbs.startsWith(prefix)

proc rotl32(x: uint32, n: uint32): uint32 {.inline.} =
  (x shl n) or (x shr (32'u32 - n))

proc sha1HexPure(data: string): string =
  ## Pure-Nim FIPS 180-4 SHA-1 hex digest used solely to compare on-disk file bytes
  ## against Git tree/index object IDs without relying on filesystem `mtime`.
  var h0 = 0x67452301'u32
  var h1 = 0xEFCDAB89'u32
  var h2 = 0x98BADCFE'u32
  var h3 = 0x10325476'u32
  var h4 = 0xC3D2E1F0'u32

  let bitLen = uint64(data.len) * 8'u64
  var msg = newSeq[byte](data.len + 1)
  for i in 0 ..< data.len:
    msg[i] = byte(ord(data[i]))
  msg[data.len] = 0x80'u8
  while (msg.len mod 64) != 56:
    msg.add(0'u8)
  for shift in countdown(56, 0, 8):
    msg.add(byte((bitLen shr uint64(shift)) and 0xff'u64))

  var w: array[80, uint32]
  var chunkIdx = 0
  while chunkIdx < msg.len:
    for i in 0 ..< 16:
      let base = chunkIdx + i * 4
      w[i] = (uint32(msg[base]) shl 24) or
             (uint32(msg[base + 1]) shl 16) or
             (uint32(msg[base + 2]) shl 8) or
             uint32(msg[base + 3])
    for i in 16 ..< 80:
      w[i] = rotl32(w[i - 3] xor w[i - 8] xor w[i - 14] xor w[i - 16], 1)

    var a = h0
    var b = h1
    var c = h2
    var d = h3
    var e = h4

    for i in 0 ..< 80:
      var f: uint32
      var k: uint32
      if i < 20:
        f = (b and c) or ((not b) and d)
        k = 0x5A827999'u32
      elif i < 40:
        f = b xor c xor d
        k = 0x6ED9EBA1'u32
      elif i < 60:
        f = (b and c) or (b and d) or (c and d)
        k = 0x8F1BBCDC'u32
      else:
        f = b xor c xor d
        k = 0xCA62C1D6'u32
      let temp = rotl32(a, 5) + f + e + k + w[i]
      e = d
      d = c
      c = rotl32(b, 30)
      b = a
      a = temp

    h0 += a
    h1 += b
    h2 += c
    h3 += d
    h4 += e
    chunkIdx += 64

  result =
    toHex(BiggestInt(h0), 8) &
    toHex(BiggestInt(h1), 8) &
    toHex(BiggestInt(h2), 8) &
    toHex(BiggestInt(h3), 8) &
    toHex(BiggestInt(h4), 8)
  result = result.toLowerAscii()

proc gitBlobSha1Hex(content: string): string =
  let header = "blob " & $content.len & "\0"
  sha1HexPure(header & content)

proc scanWorktreeSymlinks(rootDir: string): seq[string] =
  ## Scans `rootDir` recursively without following symlinks and returns every
  ## symlinked entry (file or directory) relative to `rootDir`.
  var stack = @[""]
  while stack.len > 0:
    let relDir = stack.pop()
    let curDir = if relDir.len == 0: rootDir else: rootDir / relDir
    for kind, fullPath in walkDir(curDir, relative = false, checkDir = false):
      let baseName = extractFilename(fullPath)
      if relDir.len == 0 and baseName == ".git":
        continue
      let relEntry = if relDir.len == 0: baseName else: relDir & "/" & baseName
      if kind in {pcLinkToFile, pcLinkToDir} or symlinkExists(fullPath):
        result.add(relEntry)
      elif kind == pcDir:
        stack.add(relEntry)
  result.sort()

type
  BaseTreeEntry = object
    mode: string
    blobSha1: string
    relPath: string

proc parseLsTreeZ(raw: string): seq[BaseTreeEntry] =
  ## Parses `git ls-tree -r -z <commit>` lines: `<mode> <type> <sha1>\t<path>\0`
  for chunk in raw.split('\0'):
    if chunk.len == 0:
      continue
    let tabIdx = chunk.find('\t')
    if tabIdx <= 0:
      continue
    let meta = chunk[0 ..< tabIdx].splitWhitespace()
    if meta.len < 3:
      continue
    let relPath = normalizeRepoRelPath(chunk[tabIdx + 1 .. ^1])
    result.add(BaseTreeEntry(
      mode: meta[0],
      blobSha1: meta[2].toLowerAscii(),
      relPath: relPath
    ))
  result.sort(proc(a, b: BaseTreeEntry): int = cmp(a.relPath, b.relPath))

proc parseLsFilesStageZ(raw: string): seq[BaseTreeEntry] =
  ## Parses `git ls-files -z --stage` lines: `<mode> <sha1> <stage>\t<path>\0`
  for chunk in raw.split('\0'):
    if chunk.len == 0:
      continue
    let tabIdx = chunk.find('\t')
    if tabIdx <= 0:
      continue
    let meta = chunk[0 ..< tabIdx].splitWhitespace()
    if meta.len < 3:
      continue
    let relPath = normalizeRepoRelPath(chunk[tabIdx + 1 .. ^1])
    result.add(BaseTreeEntry(
      mode: meta[0],
      blobSha1: meta[1].toLowerAscii(),
      relPath: relPath
    ))
  result.sort(proc(a, b: BaseTreeEntry): int = cmp(a.relPath, b.relPath))

proc parseUntrackedFromStatusZ(raw: string): seq[string] =
  ## Extracts untracked (`??`) and ignored (`!!`) entries from
  ## `git status --porcelain=v1 -z --untracked-files=all --ignored`.
  let parts = raw.split('\0')
  var i = 0
  while i < parts.len:
    let rec = parts[i]
    if rec.len < 3:
      inc i
      continue
    let xy = rec[0 .. 1]
    let pathPart = normalizeRepoRelPath(rec[3 .. ^1])
    if xy in ["??", "!!"]:
      if pathPart.len > 0:
        result.add(pathPart)
      inc i
    elif xy[0] in {'R', 'C'} or xy[1] in {'R', 'C'}:
      # Porcelain v1 -z emits a second NUL-terminated path for renames/copies
      inc i, 2
    else:
      inc i
  result.sort()

proc requireWorktreeRoot*(path: string): string =
  ## Resolve a top-level Git worktree, including a linked worktree.
  result = expandFilename(path)
  let top = runGit(result, ["rev-parse", "--show-toplevel"])
  if top.launchFailed or top.timedOut or top.exitCode != 0 or top.output.strip != result:
    raise newException(ValueError, "Project root must be the top of a Git working tree")

proc resolveCanonicalGitCommonDir*(path: string): string =
  if not dirExists(path):
    return ""
  let res = runGit(path, ["rev-parse", "--path-format=absolute", "--git-common-dir"])
  if res.launchFailed or res.timedOut or res.exitCode != 0:
    return ""
  let raw = res.output.strip()
  if raw.len == 0 or not dirExists(raw):
    return ""
  try:
    return expandFilename(raw)
  except CatchableError:
    return normalizedPath(raw)

proc computeWorktreeSnapshot*(mandate: WorkspaceMandate): WorktreeSnapshot =
  ## Computes a deterministic cryptographic snapshot of `mandate.worktreePath`:
  ## - Verifies canonical Git repository linkage (`mandate.repoPath`)
  ## - Verifies `HEAD == mandate.baseCommit`
  ## - Verifies zero symlinks, zero untracked/ignored entries, zero git-index drift
  ## - Computes `sourceFingerprint` over `baseCommit` + every tracked file's `(relPath, mode, diskSha256)`
  ## - Classifies modified files strictly against `mandate.modifiableFiles`
  result.baseCommit = mandate.baseCommit.strip().toLowerAscii()
  if not dirExists(mandate.repoPath) or not dirExists(mandate.worktreePath):
    result.status = wasRepoMismatch
    result.reason = "Repository or worktree directory does not exist."
    return

  if symlinkExists(mandate.worktreePath):
    result.status = wasSymlinkDetected
    result.symlinkPaths = @["."]
    result.reason = "Worktree root itself is a symbolic link."
    return

  let expectedCommon = resolveCanonicalGitCommonDir(mandate.repoPath)
  let actualCommon = resolveCanonicalGitCommonDir(mandate.worktreePath)
  if expectedCommon.len == 0 or actualCommon.len == 0 or expectedCommon != actualCommon:
    result.status = wasRepoMismatch
    result.reason = "Worktree git-common-dir ('" & actualCommon & "') does not match repository ('" & expectedCommon & "')."
    return
  result.repoCanonicalPath = expectedCommon

  let headRes = runGit(mandate.worktreePath, ["rev-parse", "--verify", "HEAD^{commit}"])
  if headRes.launchFailed or headRes.timedOut or headRes.exitCode != 0:
    result.status = wasHeadMismatch
    result.reason = "Unable to resolve worktree HEAD commit: " & headRes.output.strip()
    return
  result.headCommit = headRes.output.strip().toLowerAscii()
  if result.headCommit != result.baseCommit:
    result.status = wasHeadMismatch
    result.reason = "Worktree HEAD (" & result.headCommit & ") diverges from baseCommit (" & result.baseCommit & ")."
    return

  let symlinks = scanWorktreeSymlinks(mandate.worktreePath)
  if symlinks.len > 0:
    result.status = wasSymlinkDetected
    result.symlinkPaths = symlinks
    result.reason = "Symbolic link(s) detected inside worktree: " & symlinks.join(", ")
    return

  let baseTreeRes = runGit(mandate.worktreePath, ["ls-tree", "-r", "-z", result.baseCommit])
  let indexRes = runGit(mandate.worktreePath, ["ls-files", "-z", "--stage"])
  let statusRes = runGit(mandate.worktreePath, ["status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignored"])
  if baseTreeRes.exitCode != 0 or indexRes.exitCode != 0 or statusRes.exitCode != 0:
    result.status = wasRepoMismatch
    result.reason = "Failed to inspect Git tree/index/status in worktree."
    return

  let baseEntries = parseLsTreeZ(baseTreeRes.output)
  let indexEntries = parseLsFilesStageZ(indexRes.output)
  let untracked = parseUntrackedFromStatusZ(statusRes.output)
  result.untrackedFiles = untracked

  var modifiableSet = initHashSet[string]()
  for mf in mandate.modifiableFiles:
    modifiableSet.incl(normalizeRepoRelPath(mf))

  var unauthorizedSet = initHashSet[string]()
  var modifiedSet = initHashSet[string]()

  # Detect any staged index drift relative to `baseCommit`
  if baseEntries.len != indexEntries.len:
    for ie in indexEntries:
      unauthorizedSet.incl(ie.relPath)
    for be in baseEntries:
      unauthorizedSet.incl(be.relPath)
  else:
    for idx in 0 ..< baseEntries.len:
      if baseEntries[idx].relPath != indexEntries[idx].relPath or
         baseEntries[idx].mode != indexEntries[idx].mode or
         baseEntries[idx].blobSha1 != indexEntries[idx].blobSha1:
        unauthorizedSet.incl(baseEntries[idx].relPath)
        unauthorizedSet.incl(indexEntries[idx].relPath)

  var fpBuilder = newStringOfCap(baseEntries.len * 128 + 128)
  fpBuilder.add("codezero-source-v1\n")
  fpBuilder.add("baseCommit:" & result.baseCommit & "\n")

  for entry in baseEntries:
    if entry.mode == "120000":
      result.symlinkPaths.add(entry.relPath)
      result.status = wasSymlinkDetected
      result.reason = "Tracked symlink entry in Git tree: " & entry.relPath
      return
    if entry.mode == "160000":
      unauthorizedSet.incl(entry.relPath)

    let fullPath = mandate.worktreePath / entry.relPath
    if symlinkExists(fullPath):
      result.symlinkPaths.add(entry.relPath)
      result.status = wasSymlinkDetected
      result.reason = "Tracked path replaced by symlink: " & entry.relPath
      return

    if not fileExists(fullPath):
      # Tracked file deleted on disk — disallowed in Lot 1 profile even on modifiableFiles!
      modifiedSet.incl(entry.relPath)
      unauthorizedSet.incl(entry.relPath)
      result.trackedFiles.add(TrackedFileDigest(
        relPath: entry.relPath,
        gitMode: entry.mode,
        blobSha256: "MISSING",
        byteLen: -1
      ))
      fpBuilder.add("file:" & entry.relPath & ":" & entry.mode & ":MISSING\n")
      continue

    when NimAgentPlatformPosix:
      var st: Stat
      if lstat(fullPath.cstring, st) == 0:
        if not S_ISREG(st.st_mode):
          unauthorizedSet.incl(entry.relPath)
        elif (st.st_mode and 0o111) != 0 and entry.mode == "100644":
          # Executable mode change on disk (`100644 -> 100755`) is out of profile!
          modifiedSet.incl(entry.relPath)
          unauthorizedSet.incl(entry.relPath)

    let diskBytes = readFile(fullPath)
    let diskSha256 = sha256Hex(diskBytes)
    let diskGitSha1 = gitBlobSha1Hex(diskBytes)
    if diskGitSha1 != entry.blobSha1:
      modifiedSet.incl(entry.relPath)
      if entry.relPath notin modifiableSet or entry.mode != "100644" or '\0' in diskBytes:
        unauthorizedSet.incl(entry.relPath)

    result.trackedFiles.add(TrackedFileDigest(
      relPath: entry.relPath,
      gitMode: entry.mode,
      blobSha256: diskSha256,
      byteLen: diskBytes.len
    ))
    fpBuilder.add("file:" & entry.relPath & ":" & entry.mode & ":" & diskSha256 & "\n")

  if untracked.len > 0:
    for u in untracked:
      fpBuilder.add("untracked:" & u & "\n")

  result.sourceFingerprint = sha256Hex(fpBuilder)

  for m in modifiedSet:
    result.modifiedFiles.add(m)
  result.modifiedFiles.sort()

  for u in unauthorizedSet:
    result.unauthorizedFiles.add(u)
  result.unauthorizedFiles.sort()

  if result.unauthorizedFiles.len > 0:
    result.status = wasUnauthorizedModified
    result.reason = "Out-of-scope or unsupported modification(s) detected: " & result.unauthorizedFiles.join(", ")
  elif result.untrackedFiles.len > 0:
    result.status = wasUntrackedPresent
    result.reason = "Untracked or build entry present inside worktree: " & result.untrackedFiles.join(", ")
  elif result.modifiedFiles.len > 0:
    result.status = wasAuthorizedModified
    result.reason = "Authorized modification(s) on: " & result.modifiedFiles.join(", ")
  else:
    result.status = wasCleanAtBase
    result.reason = "Worktree is clean at baseCommit " & result.baseCommit

proc exactGitDiffAgainstBase*(mandate: WorkspaceMandate): string =
  ## Produces the exact canonical unified diff between `mandate.baseCommit` and
  ## `mandate.worktreePath`, bypassing repo/user `textconv`, `ext-diff`, custom
  ## prefixes, rename heuristics, and path quoting so the returned diff always
  ## reconstructs the exact tested source state from `baseCommit`.
  let res = runGit(
    mandate.worktreePath,
    [
      "-c", "core.quotepath=false",
      "-c", "diff.noprefix=false",
      "-c", "diff.mnemonicPrefix=false",
      "diff",
      "--no-ext-diff",
      "--no-textconv",
      "--no-color",
      "--no-renames",
      "--src-prefix=a/",
      "--dst-prefix=b/",
      "--full-index",
      mandate.baseCommit,
      "--"
    ]
  )
  if res.launchFailed or res.timedOut or res.exitCode != 0:
    raise newException(IOError, "Failed to compute exact git diff against baseCommit: " & res.output)
  return res.output

proc prepareDedicatedWorktree*(mandate: WorkspaceMandate): WorktreeSnapshot =
  ## Validates operator repository & `baseCommit`, creates a clean detached Git worktree
  ## at `mandate.worktreePath` (outside `repoPath`, with `buildRootPath` outside `worktreePath`),
  ## and returns its verified initial `WorktreeSnapshot`.
  if not dirExists(mandate.repoPath):
    raise newException(IOError, "Configured repository does not exist: " & mandate.repoPath)

  if isSubpathOf(mandate.worktreePath, mandate.repoPath):
    raise newException(ValueError, "worktreePath must be outside repoPath: " & mandate.worktreePath)
  if isSubpathOf(mandate.buildRootPath, mandate.worktreePath):
    raise newException(ValueError, "buildRootPath must be outside worktreePath so build artifacts never pollute source state.")
  if mandate.runDir.len > 0 and isSubpathOf(mandate.runDir, mandate.worktreePath):
    raise newException(ValueError, "runDir must be outside worktreePath.")

  let revRes = runGit(mandate.repoPath, ["rev-parse", "--verify", mandate.baseCommit.strip() & "^{commit}"])
  if revRes.launchFailed or revRes.timedOut or revRes.exitCode != 0:
    raise newException(ValueError, "Invalid baseCommit '" & mandate.baseCommit & "': " & revRes.output.strip())
  let resolvedBase = revRes.output.strip().toLowerAscii()
  if resolvedBase != mandate.baseCommit.strip().toLowerAscii():
    raise newException(ValueError, "Configured baseCommit ('" & mandate.baseCommit & "') does not match full SHA '" & resolvedBase & "'.")

  createDir(mandate.buildRootPath)
  if mandate.runDir.len > 0:
    createDir(mandate.runDir)

  if not dirExists(mandate.worktreePath):
    createDir(parentDir(mandate.worktreePath))
    let addRes = runGit(
      mandate.repoPath,
      ["worktree", "add", "--detach", "--", mandate.worktreePath, resolvedBase]
    )
    if addRes.launchFailed or addRes.timedOut or addRes.exitCode != 0:
      raise newException(IOError, "git worktree add failed: " & addRes.output.strip())

  result = computeWorktreeSnapshot(mandate)

var scratchDirSeq {.global.} = 0

proc nextScratchSuffix(): string =
  inc scratchDirSeq
  $getMonoTime().ticks & "_" & $getCurrentProcessId() & "_" & $scratchDirSeq

proc computeExpectedPostPatchFingerprint*(
  mandate: WorkspaceMandate,
  patchBytes: string
): tuple[ok: bool, fingerprint: string, error: string] =
  ## Computes the exact deterministic `sourceFingerprint` that results from applying
  ## `patchBytes` to the current `mandate.worktreePath` state inside an ephemeral
  ## scratch worktree under `mandate.buildRootPath` (never mutating `mandate.worktreePath`!).
  let scratchRoot = mandate.buildRootPath / ("scratch_preview_" & nextScratchSuffix())
  let scratchWt = scratchRoot / "wt"
  createDir(scratchRoot)
  defer:
    discard runGit(mandate.repoPath, ["worktree", "remove", "--force", "--", scratchWt])
    try: removeDir(scratchRoot) except CatchableError: discard

  let addRes = runGit(
    mandate.repoPath,
    ["worktree", "add", "--detach", "--", scratchWt, mandate.baseCommit]
  )
  if addRes.exitCode != 0:
    return (false, "", "Failed to create scratch preview worktree: " & addRes.output.strip())

  # Copy current authorized modified files from real worktree if any exist prior to patch
  for mf in mandate.modifiableFiles:
    let normRel = normalizeRepoRelPath(mf)
    let srcFile = mandate.worktreePath / normRel
    let dstFile = scratchWt / normRel
    if fileExists(srcFile) and fileExists(dstFile):
      writeFile(dstFile, readFile(srcFile))

  let applyRes = runGit(
    scratchWt,
    ["apply", "--whitespace=nowarn", "-"],
    stdinData = patchBytes
  )
  if applyRes.exitCode != 0:
    return (false, "", "Scratch git apply failed: " & applyRes.output.strip())

  var scratchMandate = mandate
  scratchMandate.worktreePath = scratchWt
  let snap = computeWorktreeSnapshot(scratchMandate)
  if snap.status notin {wasCleanAtBase, wasAuthorizedModified}:
    return (false, "", "Post-patch state violates Lot 1 profile: " & snap.reason)
  return (true, snap.sourceFingerprint, "")

proc reconstructSnapshotFromBaseAndDiff*(
  mandate: WorkspaceMandate,
  diffBytes: string
): tuple[ok: bool, snapshot: WorktreeSnapshot, error: string] =
  ## Applies `diffBytes` onto a clean detached worktree at `mandate.baseCommit` and
  ## computes the resulting `WorktreeSnapshot`. Proves at delivery time that the
  ## delivered diff actually reconstructs the exact tested source fingerprint from `baseCommit`.
  let scratchRoot = mandate.buildRootPath / ("scratch_reconstruct_" & nextScratchSuffix())
  let scratchWt = scratchRoot / "wt"
  createDir(scratchRoot)
  defer:
    discard runGit(mandate.repoPath, ["worktree", "remove", "--force", "--", scratchWt])
    try: removeDir(scratchRoot) except CatchableError: discard

  let addRes = runGit(
    mandate.repoPath,
    ["worktree", "add", "--detach", "--", scratchWt, mandate.baseCommit]
  )
  if addRes.exitCode != 0:
    return (false, WorktreeSnapshot(), "Failed to create base reconstruction worktree: " & addRes.output.strip())

  if diffBytes.len > 0:
    let applyRes = runGit(
      scratchWt,
      ["apply", "--whitespace=nowarn", "-"],
      stdinData = diffBytes
    )
    if applyRes.exitCode != 0:
      return (false, WorktreeSnapshot(), "Delivered diff failed git apply onto baseCommit: " & applyRes.output.strip())

  var scratchMandate = mandate
  scratchMandate.worktreePath = scratchWt
  let snap = computeWorktreeSnapshot(scratchMandate)
  if snap.status notin {wasCleanAtBase, wasAuthorizedModified}:
    return (false, snap, "Reconstructed state violates Lot 1 profile: " & snap.reason)
  return (true, snap, "")
