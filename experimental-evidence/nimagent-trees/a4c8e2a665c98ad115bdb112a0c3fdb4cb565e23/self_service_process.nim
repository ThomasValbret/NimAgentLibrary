## Harness children remain in the launcher's process group. The SDK's generic
## runSubprocessArgv deliberately creates a separate group and is unsuitable
## for this particular parent/phase lifetime relationship.
import std/osproc

type
  OwnedProcessInterruptedError* = object of CatchableError
  OwnedProcessResult* = object
    exitCode*: int
    launchFailed*: bool

proc runOwnedProcess*(command: string, args: openArray[string],
    workingDir = "", timeoutMs = 60_000): OwnedProcessResult =
  if timeoutMs notin 1..3_600_000:
    raise newException(ValueError, "invalid harness subprocess deadline")
  var child: Process
  try:
    child = startProcess(command, workingDir = workingDir, args = args,
      options = {poUsePath, poParentStreams})
  except OSError:
    return OwnedProcessResult(exitCode: -1, launchFailed: true)
  try:
    # Nim's finite waitForExit kills/reaps the leader on expiry. A signal
    # exit or propagated child timeout is not proof of descendant shutdown;
    # propagate 124 to the host, which kills the inherited group and keeps
    # indeterminate attempts and confinement receipts for reconciliation.
    result.exitCode = child.waitForExit(timeoutMs)
    if result.exitCode == 124 or result.exitCode >= 128:
      raise newException(OwnedProcessInterruptedError, "harness child interrupted or timed out")
  finally: child.close()
