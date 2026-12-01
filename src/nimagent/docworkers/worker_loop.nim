## Shared documentary worker loop: one job at a time, cancel during delay slices.
import std/[json, os, monotimes, times]
import ./protocol
import ../utils/platform
when NimAgentCapDocworkers:
  import std/posix

type
  DocTransform* = proc(doc: string, maxOutBytes: int): DocJobResult {.nimcall.}

proc setNonBlocking(fd: cint, enabled: bool) =
  when NimAgentCapDocworkers:
    let flags = fcntl(fd, F_GETFL, 0)
    if flags < 0: return
    if enabled:
      discard fcntl(fd, F_SETFL, flags or O_NONBLOCK)
    else:
      discard fcntl(fd, F_SETFL, flags and not O_NONBLOCK)

proc readCancelDuringDelay(delayMs: int, activeId: string, limits: DocWorkerLimits): bool =
  ## Returns true when a matching cancel/shutdown arrives before the delay ends.
  if delayMs <= 0: return false
  when NimAgentCapDocworkers:
    let fd = cint(stdin.getFileHandle())
    setNonBlocking(fd, true)
    defer: setNonBlocking(fd, false)
    var buf = ""
    let deadline = getMonoTime() + initDuration(milliseconds = delayMs)
    while getMonoTime() < deadline:
      var chunk: array[256, char]
      let n = posix.read(fd, addr chunk[0], chunk.len)
      if n > 0:
        for i in 0 ..< n:
          let ch = chunk[i]
          if ch == '\n':
            let line = buf
            buf = ""
            try:
              let node = parseEnvelope(line, limits)
              let kind = node["kind"].getStr()
              if kind == "shutdown": return true
              if kind == "cancel":
                let id = node{"id"}.getStr()
                if id.len == 0 or id == activeId: return true
            except DocWorkerProtocolError:
              discard
            if buf.len > limits.maxMessageBytes: buf = ""
          else:
            if buf.len < limits.maxMessageBytes: buf.add(ch)
      elif n < 0 and errno notin [EAGAIN, EWOULDBLOCK, EINTR]:
        return true
      elif n == 0:
        return true
      sleep(15)
    return false
  else:
    sleep(delayMs)
    return false

proc runDocumentaryWorker*(role: string, transform: DocTransform, delayMs = 0) =
  ## Protocol on stdin/stdout; diagnostics only on stderr. Never writes results to stderr.
  let limits = defaultDocWorkerLimits()
  stdout.write(encodeReady(role))
  stdout.flushFile()
  stderr.write("docworker role=" & role & " ready\n")
  stderr.flushFile()

  while true:
    var line: string
    try:
      line = stdin.readLine()
    except EOFError:
      break
    except IOError:
      break
    var node: JsonNode
    try:
      node = parseEnvelope(line, limits)
    except DocWorkerProtocolError as err:
      stdout.write(encodeError("", err.code, err.msg))
      stdout.flushFile()
      continue
    let kind = node["kind"].getStr()
    case kind
    of "shutdown":
      break
    of "cancel":
      stderr.write("docworker cancel_without_job\n")
      stderr.flushFile()
    of "job":
      var job: DocJobRequest
      try:
        job = parseJob(node, limits)
      except DocWorkerProtocolError as err:
        stdout.write(encodeError(node{"id"}.getStr(), err.code, err.msg))
        stdout.flushFile()
        continue
      stderr.write("docworker job_start id=" & job.id & "\n")
      stderr.flushFile()
      if readCancelDuringDelay(delayMs, job.id, limits):
        stdout.write(encodeResult(DocJobResult(id: job.id, status: "cancelled",
          code: "cancelled", message: "Job cancelled before transform")))
        stdout.flushFile()
        stderr.write("docworker job_cancelled id=" & job.id & "\n")
        stderr.flushFile()
        continue
      var res = transform(job.doc, job.maxOutBytes)
      res.id = job.id
      stdout.write(encodeResult(res))
      stdout.flushFile()
      stderr.write("docworker job_done id=" & job.id & " status=" & res.status & "\n")
      stderr.flushFile()
    else:
      stdout.write(encodeError("", "unknown_kind", "Unsupported kind: " & kind))
      stdout.flushFile()
