## Nonblocking filesystem event hints. Only host-authorized directories may be
## registered by the caller. Events are never authority, evidence or content.
## No worker thread, callback into the LLM, or unbounded event queue.
import std/[os, tables, monotimes, times]
import ../utils/platform

when NimAgentPlatformLinux:
  import std/posix
  proc c_init(flags: cint): cint {.importc: "inotify_init1", header: "<sys/inotify.h>".}
  proc c_add(fd: cint, pathname: cstring, mask: uint32): cint
    {.importc: "inotify_add_watch", header: "<sys/inotify.h>".}
  # Linux inotify ABI: modify, attrib, close_write, move, create, delete,
  # delete_self, move_self; only directory and do not follow the leaf symlink.
  const mutationMask = 0x03000fceu32

type
  ChangeWatchObj = object
    fd: cint
    opened, degraded, initial: bool
    directories: Table[string, cint]
    maxDirectories, fallbackMillis: int
    lastScan: MonoTime
  ChangeWatch* = ref ChangeWatchObj

proc `=destroy`(w: var ChangeWatchObj) =
  when NimAgentPlatformLinux:
    if w.opened: discard posix.close(w.fd)
  w.opened = false
  `=destroy`(w.directories)

proc newChangeWatch*(maxDirectories = 1024, fallbackMillis = 1000): ChangeWatch =
  if maxDirectories <= 0 or fallbackMillis <= 0:
    raise newException(ValueError, "Positive watch bounds required")
  result = ChangeWatch(maxDirectories: maxDirectories, fallbackMillis: fallbackMillis,
    initial: true, directories: initTable[string, cint]())
  when NimAgentPlatformLinux:
    result.fd = c_init(O_NONBLOCK or O_CLOEXEC)
    result.opened = result.fd >= 0
  result.degraded = not result.opened

proc close*(w: ChangeWatch) =
  if w == nil: return
  when NimAgentPlatformLinux:
    if w.opened: discard posix.close(w.fd)
  w.opened = false
  w.degraded = true
  w.directories.clear()

proc nativeWatchActive*(w: ChangeWatch): bool =
  w != nil and w.opened and not w.degraded

proc watchDirectory*(w: ChangeWatch, path: string) =
  ## Caller must already have checked current directory authority. Do not
  ## recursively walk here. Failure/limit selects conservative polling.
  if w == nil or not w.nativeWatchActive: return
  if not path.isAbsolute or (path notin w.directories and w.directories.len >= w.maxDirectories):
    w.degraded = true
    return
  when NimAgentPlatformLinux:
    # Re-add existing names: a renamed/replaced directory can have a new inode.
    let wd = c_add(w.fd, path.cstring, mutationMask)
    if wd < 0: w.degraded = true
    else:
      if path in w.directories and w.directories[path] != wd:
        # A stale watch might remain on a moved directory. Fall back, close
        # all watches rather than retain an unbounded or displaced subscription.
        w.close()
      else: w.directories[path] = wd

proc refreshNeeded*(w: ChangeWatch): bool =
  ## Any event, including overflow/ignored-watch notifications, is a dirty
  ## hint. Drain at most 64 KiB, then fall back to a later bounded pass.
  if w == nil or not w.nativeWatchActive: return true
  result = w.initial or (getMonoTime() - w.lastScan).inMilliseconds >= w.fallbackMillis.int64
  when NimAgentPlatformLinux:
    var buffer: array[8192, byte]
    for i in 0..<8:
      let count = posix.read(w.fd, addr buffer[0], buffer.len)
      if count > 0:
        result = true
      elif count < 0 and errno == EINTR:
        continue
      elif count < 0 and (errno == EAGAIN or errno == EWOULDBLOCK):
        break
      else:
        w.close()
        return true

proc markScanned*(w: ChangeWatch) =
  if w != nil:
    w.lastScan = getMonoTime()
    w.initial = false
