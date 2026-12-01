## A local authentication gate. Neither the password nor sudo's terminal dialogue
## goes through a model tool, a pipe owned by the agent, or a diagnostic sink.
import ../utils/platform
when NimAgentCapSudoAuth:
  import std/[os, osproc, posix, streams, strtabs]

  proc tcgetpgrp(fd: cint): Pid {.importc, header: "<unistd.h>".}

proc authenticateWith(sudo: string): bool =
  when NimAgentCapSudoAuth:
    const check = "/usr/bin/true"
    if geteuid() == 0 or not fileExists(sudo) or isatty(STDIN_FILENO) != 1 or
        tcgetpgrp(STDIN_FILENO) != getpgrp(): return false
    let env = newStringTable({"PATH": "/usr/bin:/bin", "LC_ALL": "C"}, modeCaseSensitive)
    # A password-free rule must not satisfy this level. -k with a command
    # ignores existing tickets and does not renew them. No -S or askpass.
    try:
      # Only this non-interactive probe is captured. Its environment and argv are fixed.
      let probe = startProcess(sudo, workingDir="/", args=["-k", "-n", "--", check], env=env,
        options={poStdErrToStdOut})
      defer: probe.close()
      let diagnostic = probe.outputStream.readStr(256)
      if probe.waitForExit() != 1 or diagnostic != "sudo: a password is required\n": return false
      let child = startProcess(sudo, workingDir="/", args=["-k", "--", check], env=env,
        options={poParentStreams})
      defer: child.close()
      return child.waitForExit() == 0
    except CatchableError: return false
  else:
    return false

proc authenticateTerminalUser*(): bool =
  authenticateWith("/usr/bin/sudo")
