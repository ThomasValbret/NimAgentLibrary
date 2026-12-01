## The foreground TTY has one reader. Only complete ordinary lines become future turns.
import std/[deques, strutils, json]
import ../utils/async_compat
import ../core/runtime
import ../utils/platform
when NimAgentPlatformPosix:
  import std/posix
  import posix/termios

type TerminalInbox* = ref object
  lines: Deque[string]
  active, paused: bool

proc hasMessage*(q: TerminalInbox): bool = q.lines.len > 0
proc takeMessage*(q: TerminalInbox): string = q.lines.popFirst()

proc drain(q: TerminalInbox) =
  when NimAgentPlatformPosix:
    if not q.active or q.paused: return
    var fd = TPollfd(fd: STDIN_FILENO, events: POLLIN)
    var buf: array[4096, char]
    # A canonical POSIX TTY returns at most one line per read.
    for _ in 0..<32:
      if poll(addr fd, 1, 0) <= 0 or (fd.revents and POLLIN) == 0: break
      let n = posix.read(fd.fd, addr buf[0], buf.len)
      if n <= 0: break
      var line = newString(n)
      copyMem(addr line[0], addr buf[0], n)
      if line[^1] != '\n' or n == buf.len:
        stderr.writeLine("[input too long or incomplete; resend at the prompt]")
        continue
      line = line.strip()
      if line == "/queue":
        stderr.writeLine("[queued: ", q.lines.len, "]")
        continue
      if line.startsWith("/queue "): line = line[7..^1].strip()
      if line.len == 0: continue
      if line.startsWith("/") or line in ["quit","exit"]:
        stderr.writeLine("[enter operator commands at the idle prompt]")
      elif q.lines.len >= 16:
        stderr.writeLine("[queue full; line refused]")
      else:
        q.lines.addLast(line)
        stderr.writeLine("[queued ", q.lines.len, "; next user turn]")
      stderr.flushFile()

proc capture(q: TerminalInbox): Future[void] {.async.} =
  while q.active:
    q.drain()
    await sleepAsync(30)

proc handOff(q: TerminalInbox) =
  q.drain()
  q.paused = true
  # A partial pre-approval line must never answer the approval prompt.
  when NimAgentPlatformPosix: discard tcFlush(STDIN_FILENO, TCIFLUSH)

proc withInbox*[T](q: TerminalInbox, a: Agent, start: proc(): Future[T] {.closure.}): Future[T] {.async.} =
  when NimAgentPlatformPosix:
    let confirm = a.confirmationHandler
    let approve = a.approvalHandler
    if confirm != nil:
      a.confirmationHandler = proc(agent: Agent, name: string, args: JsonNode, reason: string): Future[bool] {.async.} =
        q.handOff()
        defer: q.paused = false
        return await confirm(agent, name, args, reason)
    if approve != nil:
      a.approvalHandler = proc(req: ApprovalRequest): Future[ApprovalDecision] {.async.} =
        q.handOff()
        defer: q.paused = false
        return await approve(req)
    q.active = true
    let watcher = q.capture()
    defer:
      q.drain()
      q.active = false
      a.confirmationHandler = confirm
      a.approvalHandler = approve
      await watcher
  return await start()
