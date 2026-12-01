## Host for documentary mini-executables: spawn, bounded IO, cancel, confirmed stop.
## Reuses DelegationControl *semantics* (requestCancellation ≠ awaitStopped) for
## process children. Does not launch LLM subagents or touch echo_tool.
import std/[json, os, osproc, strtabs, options, monotimes, times]
import ./protocol
import ../utils/process_groups
import ../utils/platform
when NimAgentCapDocworkers:
  import std/posix

type
  DocWorkerChildSnapshot* = object
    id*: string
    role*: string
    control*: DocWorkerControl
    jobId*: string
    result*: Option[DocJobResult]
    diagnostics*: string
    exitCode*: int
    pid*: int
    terminateSent*: bool
    killSent*: bool
    stopped*: bool

  DocWorkerHandle* = ref object
    id*: string
    limits: DocWorkerLimits
    process: Process
    processId: int
    role: string
    control: DocWorkerControl
    jobId: string
    result: Option[DocJobResult]
    outBuffer: string
    stderrBuffer: string
    stdoutEof: bool
    inputClosed: bool
    terminateSent: bool
    killSent: bool
    exitCode: int
    ready: bool

  TwoWorkerRecipeResult* = object
    kept*: DocWorkerChildSnapshot
    interrupted*: DocWorkerChildSnapshot

proc raiseProtocol(code, message: string) {.noreturn.} =
  var err = newException(DocWorkerProtocolError, message)
  err.code = code
  raise err

proc validateLimits(limits: DocWorkerLimits) =
  if min(limits.maxMessageBytes, min(limits.maxStderrBytes,
      min(limits.maxDocBytes, min(limits.maxOutBytes,
      min(limits.requestTimeoutMs, limits.stopTimeoutMs))))) <= 0:
    raise newException(ValueError, "DocWorkerLimits require positive bounds")

proc elapsedMs(start: MonoTime): int =
  int((getMonoTime() - start).inMilliseconds)

proc appendDiag(h: DocWorkerHandle, data: string) =
  let room = h.limits.maxStderrBytes - h.stderrBuffer.len
  if room <= 0: return
  if data.len <= room: h.stderrBuffer.add(data)
  else: h.stderrBuffer.add(data[0..<room])

proc handleStdoutLine(h: DocWorkerHandle, line: string) =
  let node = parseEnvelope(line, h.limits)
  let kind = node["kind"].getStr()
  case kind
  of "ready":
    h.ready = true
    h.role = node{"role"}.getStr()
  of "result", "error":
    let res = parseResult(node)
    if h.jobId.len > 0 and res.id != h.jobId:
      raiseProtocol("uncorrelated_result", "Result id does not match outstanding job")
    h.result = some(res)
  else:
    raiseProtocol("unexpected_kind", "Unexpected kind from worker: " & kind)

proc pumpOnce(h: DocWorkerHandle) =
  if h.process == nil: return
  when NimAgentCapDocworkers:
    for which in 0 .. 1:
      let fd = cint(if which == 0: h.process.outputHandle() else: h.process.errorHandle())
      var buffer: array[1024, char]
      let size = posix.read(fd, addr buffer[0], buffer.len)
      if size > 0:
        if which == 0:
          for i in 0 ..< size:
            let ch = buffer[i]
            if ch == '\n':
              let line = h.outBuffer
              h.outBuffer = ""
              handleStdoutLine(h, line)
            else:
              if h.outBuffer.len + 1 > h.limits.maxMessageBytes:
                raiseProtocol("message_limit", "Worker stdout exceeded maxMessageBytes")
              h.outBuffer.add(ch)
        else:
          var chunk = newString(size)
          for i in 0 ..< size: chunk[i] = buffer[i]
          appendDiag(h, chunk)
      elif size == 0 and which == 0:
        h.stdoutEof = true
      elif size < 0 and errno notin [EAGAIN, EWOULDBLOCK, EINTR]:
        raise newException(IOError, "Doc worker pipe read failed")

proc writeFrame(h: DocWorkerHandle, frame: string) =
  if h.process == nil or h.inputClosed:
    raise newException(IOError, "Doc worker stdin is closed")
  if frame.len > h.limits.maxMessageBytes:
    raiseProtocol("message_limit", "Outgoing frame exceeds maxMessageBytes")
  when NimAgentCapDocworkers:
    let fd = cint(h.process.inputHandle())
    var offset = 0
    let start = getMonoTime()
    while offset < frame.len:
      if elapsedMs(start) > h.limits.requestTimeoutMs:
        raise newException(IOError, "Doc worker stdin write deadline expired")
      let n = posix.write(fd, unsafeAddr frame[offset], frame.len - offset)
      if n > 0:
        offset += int(n)
      elif n < 0 and errno notin [EAGAIN, EWOULDBLOCK, EINTR]:
        raise newException(IOError, "Doc worker stdin write failed")
      else:
        pumpOnce(h)
        sleep(5)

proc startDocWorker*(id, executable: string, args: seq[string] = @[],
                     workingDir = "", limits = defaultDocWorkerLimits()): DocWorkerHandle =
  ## Launch one worker process with an isolated process group (POSIX).
  if not validId(id):
    raise newException(ValueError, "Worker id must be 1..64 letters, digits, _ or -")
  if executable.len == 0:
    raise newException(ValueError, "Executable path required")
  validateLimits(limits)
  when not NimAgentCapDocworkers:
    raise newException(IOError, "Doc workers require POSIX stdio")
  else:
    var env = newStringTable(modeCaseSensitive)
    env["PATH"] = getEnv("PATH")
    env["LANG"] = "C.UTF-8"
    let handle = DocWorkerHandle(id: id, limits: limits, control: dwcRunning,
      exitCode: -1)
    handle.process = startProcess(executable, workingDir = workingDir, args = args,
      env = env, options = {poUsePath, poDaemon})
    handle.processId = handle.process.processID()
    if getpgid(Pid(handle.processId)) != Pid(handle.processId):
      handle.process.kill()
      discard handle.process.waitForExit(1_000)
      handle.process.close()
      raise newException(IOError, "Doc worker lacks an isolated process group")
    for fd in [handle.process.inputHandle(), handle.process.outputHandle(),
               handle.process.errorHandle()]:
      let flags = fcntl(cint(fd), F_GETFL, 0)
      let descriptorFlags = fcntl(cint(fd), F_GETFD, 0)
      if flags < 0 or descriptorFlags < 0 or
          fcntl(cint(fd), F_SETFL, flags or O_NONBLOCK) < 0 or
          fcntl(cint(fd), F_SETFD, descriptorFlags or FD_CLOEXEC) < 0:
        handle.process.kill()
        discard handle.process.waitForExit(1_000)
        handle.process.close()
        raise newException(IOError, "Could not configure bounded docworker pipes")
    return handle

proc awaitReady*(h: DocWorkerHandle, timeoutMs = 0) =
  let limit = if timeoutMs > 0: timeoutMs else: h.limits.requestTimeoutMs
  let start = getMonoTime()
  while not h.ready:
    if elapsedMs(start) > limit:
      raise newException(IOError, "Doc worker did not become ready in time")
    pumpOnce(h)
    if h.stdoutEof and not h.ready:
      raise newException(IOError, "Doc worker closed stdout before ready")
    sleep(5)

proc submitJob*(h: DocWorkerHandle, job: DocJobRequest) =
  if h.control != dwcRunning:
    raise newException(ValueError, "Cannot submit job unless child is running")
  if h.result.isSome:
    raise newException(ValueError, "Previous job result still held; await stop first")
  if job.doc.len > h.limits.maxDocBytes:
    raiseProtocol("doc_limit", "Document exceeds maxDocBytes")
  var normalized = job
  if normalized.maxOutBytes <= 0 or normalized.maxOutBytes > h.limits.maxOutBytes:
    normalized.maxOutBytes = h.limits.maxOutBytes
  if not validId(normalized.id):
    raise newException(ValueError, "Job id invalid")
  h.jobId = normalized.id
  h.result = none(DocJobResult)
  writeFrame(h, encodeJob(normalized))

proc awaitResult*(h: DocWorkerHandle, timeoutMs = 0): DocJobResult =
  ## Wait for a correlated result while the child remains alive.
  let limit = if timeoutMs > 0: timeoutMs else: h.limits.requestTimeoutMs
  let start = getMonoTime()
  while h.result.isNone:
    if elapsedMs(start) > limit:
      raise newException(IOError, "Doc worker result deadline expired")
    pumpOnce(h)
    if h.process != nil and h.process.peekExitCode() >= 0 and h.result.isNone:
      break
    sleep(5)
  if h.result.isNone:
    raise newException(IOError, "No correlated result from doc worker")
  h.result.get()

proc requestCancellation*(h: DocWorkerHandle) =
  ## Advisory cancel frame. Not proof the child stopped (same rule as delegation).
  if h == nil or h.process == nil: return
  if h.control == dwcStoppedConfirmed: return
  h.control = dwcCancellationRequested
  if h.jobId.len > 0 and not h.inputClosed:
    try: writeFrame(h, encodeCancel(h.jobId))
    except CatchableError: discard

proc childStopped(h: DocWorkerHandle, pgid: Pid): bool =
  h.process != nil and h.process.peekExitCode() >= 0 and not hasLiveProcessInGroup(pgid)

proc awaitStopped*(h: DocWorkerHandle): DocWorkerChildSnapshot =
  ## Drain pipes, escalate SIGTERM/SIGKILL, confirm stop. Never invent success text.
  if h == nil:
    raise newException(ValueError, "DocWorkerHandle required")
  if h.process == nil:
    return DocWorkerChildSnapshot(id: h.id, role: h.role, control: dwcStoppedConfirmed,
      jobId: h.jobId, result: h.result, diagnostics: h.stderrBuffer,
      exitCode: h.exitCode, pid: h.processId, stopped: true)
  when NimAgentCapDocworkers:
    let pgid = Pid(h.processId)
    if not h.inputClosed:
      try: writeFrame(h, encodeShutdown())
      except CatchableError: discard
      try: h.process.inputStream.close()
      except CatchableError: discard
      h.inputClosed = true
    let start = getMonoTime()
    while elapsedMs(start) < h.limits.stopTimeoutMs:
      try: pumpOnce(h)
      except CatchableError: discard
      if childStopped(h, pgid): break
      sleep(10)
    if not childStopped(h, pgid):
      h.terminateSent = posix.kill(-pgid, SIGTERM) == 0
      let termStart = getMonoTime()
      while elapsedMs(termStart) < h.limits.stopTimeoutMs:
        try: pumpOnce(h)
        except CatchableError: discard
        if childStopped(h, pgid): break
        sleep(10)
    if not childStopped(h, pgid):
      h.killSent = posix.kill(-pgid, SIGKILL) == 0
      let killStart = getMonoTime()
      while elapsedMs(killStart) < max(1_000, h.limits.stopTimeoutMs):
        try: pumpOnce(h)
        except CatchableError: discard
        if childStopped(h, pgid): break
        sleep(10)
    let stopped = childStopped(h, pgid)
    if stopped:
      h.exitCode = h.process.peekExitCode()
      h.process.close()
      h.process = nil
      if h.control == dwcCancellationRequested and h.result.isNone:
        h.result = some(DocJobResult(id: h.jobId, status: "cancelled",
          code: "cancelled", message: "Child stopped after cancellation without result"))
      h.control = dwcStoppedConfirmed
    else:
      h.control = dwcIndeterminate
    return DocWorkerChildSnapshot(
      id: h.id, role: h.role, control: h.control, jobId: h.jobId,
      result: h.result, diagnostics: h.stderrBuffer, exitCode: h.exitCode,
      pid: h.processId, terminateSent: h.terminateSent, killSent: h.killSent,
      stopped: stopped)
  else:
    h.control = dwcIndeterminate
    DocWorkerChildSnapshot(id: h.id, control: h.control, stopped: false)

proc runInterruptiblePair*(
    keptId, keptExe: string, keptArgs: seq[string], keptJob: DocJobRequest,
    interruptedId, interruptedExe: string, interruptedArgs: seq[string],
    interruptedJob: DocJobRequest,
    limits = defaultDocWorkerLimits(),
    cancelAfterMs = 80): TwoWorkerRecipeResult =
  ## Mandate recipe: two workers, one interrupted, the other result remains readable.
  var kept = startDocWorker(keptId, keptExe, keptArgs, limits = limits)
  var interrupted = startDocWorker(interruptedId, interruptedExe, interruptedArgs,
    limits = limits)
  try:
    kept.awaitReady()
    interrupted.awaitReady()
    kept.submitJob(keptJob)
    interrupted.submitJob(interruptedJob)
    sleep(cancelAfterMs)
    interrupted.requestCancellation()
    result.interrupted = interrupted.awaitStopped()
    discard kept.awaitResult(timeoutMs = limits.requestTimeoutMs)
    result.kept = kept.awaitStopped()
    if result.kept.result.isNone or result.kept.result.get().status != "ok" or
        result.kept.result.get().text.len == 0:
      raise newException(IOError, "Kept worker result is missing after sibling interrupt")
    if result.kept.control != dwcStoppedConfirmed or not result.kept.stopped:
      raise newException(IOError, "Kept worker stop was not confirmed")
    if result.interrupted.control != dwcStoppedConfirmed or not result.interrupted.stopped:
      raise newException(IOError, "Interrupted worker stop was not confirmed")
  except CatchableError:
    discard kept.awaitStopped()
    discard interrupted.awaitStopped()
    raise
