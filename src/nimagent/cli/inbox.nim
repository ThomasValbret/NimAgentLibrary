## The foreground TTY has one reader. Only complete ordinary lines become future turns.
import std/[deques, strutils, json]
import ../utils/async_compat
import ../core/runtime
import ../runtime/errors
import ../utils/platform
import ./windows_console_input
import "../interface/tui_port"
when NimAgentPlatformPosix:
  import std/posix
  import posix/termios

const InterruptCommand* = "/interrupt"

type TerminalInbox* = ref object
  port*: TuiPort
  lines: Deque[string]
  active, paused: bool
  intervention: string
  interruptToken, priorToken: RunCancellation
  allowIntervention: bool
  windowsInput: WindowsConsoleInput

proc terminalInboxAvailable*():bool =
  when NimAgentPlatformPosix: true
  elif NimAgentPlatformWindows: windowsConsoleAvailable()
  else: false

proc pendingIntervention*(q:TerminalInbox):string = q.intervention

proc hasIntervention*(q:TerminalInbox):bool = q.intervention.len>0
proc takeIntervention*(q:TerminalInbox):string =
  result=q.intervention
  q.intervention=""
proc submitIntervention*(q:TerminalInbox,text:string):bool =
  if not q.active or q.paused or not q.allowIntervention or
      q.interruptToken==nil or q.interruptToken==q.priorToken or
      q.interruptToken.cancellationRequested() or q.hasIntervention() or
      text.strip.len==0 or text.len>4095 or '\0' in text: return false
  q.intervention=text
  q.interruptToken.requestCancellation()
  true

proc hasMessage*(q: TerminalInbox): bool = q.lines.len > 0
proc takeMessage*(q: TerminalInbox): string = q.lines.popFirst()

proc note(q: TerminalInbox, text: string) =
  if q.port != nil: q.port.write(text & "\n")
  else: stderr.writeLine(text)

proc acceptLine(q:TerminalInbox,input:string) =
  var line = input.strip()
  if line==InterruptCommand or line.startsWith(InterruptCommand & " "):
    let update=line[InterruptCommand.len..<line.len].strip
    if q.submitIntervention(update):
      q.note("[intervention accepted; cancellation requested; awaiting actual stop]")
    else:
      q.note("[intervention refused; use /interrupt TEXT during an interruptible run]")
    if q.port == nil: stderr.flushFile()
    return
  if line == "/queue":
    q.note("[queued: " & $q.lines.len & "]")
    return
  if line.startsWith("/queue "): line = line[7..^1].strip()
  if line.len == 0: return
  if line.startsWith("/") or line in ["quit","exit"]:
    q.note("[enter operator commands at the idle prompt]")
  elif q.lines.len >= 16:
    q.note("[queue full; line refused]")
  else:
    q.lines.addLast(line)
    q.note("[queued " & $q.lines.len & "; next user turn]")
  if q.port == nil: stderr.flushFile()

proc drain(q: TerminalInbox) =
  if q.port != nil:
    if q.active and not q.paused:
      let line = q.port.poll()
      if line.len > 0: q.acceptLine(line)
    return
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
      q.acceptLine(line)
  elif NimAgentPlatformWindows:
    if not q.active or q.paused or not q.windowsInput.available(): return
    for _ in 0..<32:
      var line:string
      case q.windowsInput.readConsoleLine(line)
      of clsLine: q.acceptLine(line)
      of clsRejected: stderr.writeLine("[input too long or invalid; resend at the prompt]")
      of clsNone: break
      of clsUnavailable:
        q.allowIntervention=false
        break

proc capture(q: TerminalInbox,a:Agent): Future[void] {.async.} =
  while q.active:
    q.interruptToken=a.runCancellation
    q.drain()
    await sleepAsync(30)

proc handOff(q: TerminalInbox) =
  let allowed=q.allowIntervention
  q.allowIntervention=false
  q.drain()
  q.allowIntervention=allowed
  q.paused = true
  if q.port != nil: return
  # A partial pre-approval line must never answer the approval prompt.
  when NimAgentPlatformPosix: discard tcFlush(STDIN_FILENO, TCIFLUSH)
  elif NimAgentPlatformWindows:
    if not q.windowsInput.discardConsoleInput():
      q.paused=false
      raise newException(IOError,"Cannot safely hand off Windows console input")

proc withInbox*[T](q: TerminalInbox, a: Agent, start: proc(): Future[T] {.closure.},
    allowIntervention=false): Future[T] {.async.} =
  when NimAgentPlatformPosix or NimAgentPlatformWindows:
    when NimAgentPlatformWindows:
      if q.port == nil:
        q.windowsInput=openWindowsConsoleInput()
        if not q.windowsInput.available(): return await start()
      defer:
        if q.port == nil: q.windowsInput.closeConsoleInput()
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
    q.allowIntervention=allowIntervention
    q.priorToken=a.runCancellation
    q.interruptToken=nil
    let watcher = q.capture(a)
    defer:
      q.allowIntervention=false
      q.drain()
      when NimAgentPlatformWindows:
        if q.port == nil and q.windowsInput.hasPartialConsoleLine():
          stderr.writeLine("[unfinished input discarded; resend at the prompt]")
          discard q.windowsInput.discardConsoleInput()
      q.active = false
      q.interruptToken=nil
      q.priorToken=nil
      a.confirmationHandler = confirm
      a.approvalHandler = approve
      await watcher
  return await start()
