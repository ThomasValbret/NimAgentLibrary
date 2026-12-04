## Optional trusted second-stage launcher. Build as an executable and mount
## read-only inside a namespace; never run it as a model-selectable tool.
import std/[os, strutils]
import ../utils/platform
import ./kernel_lock

const NamespaceLockVersion* = "--nimagent-namespace-lock-v1"
const NamespaceLockPath* = "/nimagent-kernel-lock"
const NamespaceLockRefused* = 125

when NimAgentPlatformLinux:
  {.emit: """
  #include <unistd.h>
  #include <sys/syscall.h>
  #include <errno.h>
  static int nimagent_namespace_close_extra(void) {
  #ifdef SYS_close_range
    return (int)syscall(SYS_close_range, 3U, ~0U, 0U);
  #else
    errno = ENOSYS; return -1;
  #endif
  }
  """.}
  proc closeExtra(): cint {.importc:"nimagent_namespace_close_extra",nodecl.}
  proc execPayload(path: cstring, argv: cstringArray): cint {.importc:"execvp",header:"<unistd.h>".}

proc runNamespaceLock*(args: seq[string]): int =
  ## Fixed policy in namespace coordinates. No model-selected allow roots.
  ## The trusted host supplies a clean environment and wired stdio. A
  ## successful exec never returns; a refusal never invokes the payload.
  when not NimAgentPlatformLinux:
    stderr.writeLine("NimAgent namespace lock requires Linux")
    return NamespaceLockRefused
  else:
    if args.len < 3 or args[0] != NamespaceLockVersion or args[1] != "--" or
        args[2].len == 0:
      stderr.writeLine("NimAgent namespace lock: invalid invocation")
      return NamespaceLockRefused
    for arg in args:
      if '\0' in arg: return NamespaceLockRefused
    try:
      let cwd = getCurrentDir()
      if cwd != "/work" and not cwd.startsWith("/work/"):
        raise newException(ValueError,"Namespace lock requires /work as working directory")
      var readRoots: seq[string]
      for root in ["/usr","/bin","/lib","/lib64"]:
        if dirExists(root): readRoots.add(root)
      let ro = normalizedKernelRoots(readRoots)
      let rw = normalizedKernelRoots(@["/work","/tmp"])
      let cRo = allocCStringArray(ro)
      defer: deallocCStringArray(cRo)
      let cRw = allocCStringArray(rw)
      defer: deallocCStringArray(cRw)
      let argv = allocCStringArray(args[2..^1])
      defer: deallocCStringArray(argv)
      if closeExtra() != 0:
        stderr.writeLine("NimAgent namespace lock: descriptor closure failed")
        return NamespaceLockRefused
      if applyKernelLockRaw(cRo,cRw) != 0:
        stderr.writeLine("NimAgent namespace lock: kernel policy installation failed")
        return NamespaceLockRefused
      # Inherited policy survives exec and applies to subsequent descendants.
      discard execPayload(argv[0],argv)
      stderr.writeLine("NimAgent namespace lock: payload exec failed")
      return 127
    except CatchableError as err:
      stderr.writeLine("NimAgent namespace lock: " & err.msg)
      return NamespaceLockRefused

when isMainModule:
  quit(runNamespaceLock(commandLineParams()))
