## Host-delegated cgroup v2 lifetime and resource limits for disposable processes.
## The host owns the delegated parent; never operate on its members or siblings.
import std/[os, strutils]
import ../utils/platform
import ../runtime/errors

type
  CgroupLimits* = object
    parent*: string ## Empty disables the optional cgroup profile.
    memoryBytes*: int64 = 512 * 1024 * 1024
    maxTasks*: int = 64 ## Threads and processes, not a per-UID RLIMIT.
    cpuQuotaMicros*: int = 100_000
    cpuPeriodMicros*: int = 100_000
  CgroupLease* = ref object
    path*: string
    procsFd*: int
    closed: bool

when NimAgentPlatformLinux:
  import std/[posix, tempfiles, monotimes, times]
  {.emit: """
  #include <sys/vfs.h>
  #include <linux/magic.h>
  static int nimagent_is_cgroup2(const char *p) {
    struct statfs s;
    return statfs(p, &s) == 0 && s.f_type == CGROUP2_SUPER_MAGIC;
  }
  """.}
  proc isCgroup2(path: cstring): cint {.importc:"nimagent_is_cgroup2",nodecl.}
  var noFollow {.importc:"O_NOFOLLOW",header:"<fcntl.h>".}: cint
  var cloexec {.importc:"O_CLOEXEC",header:"<fcntl.h>".}: cint

  proc writeControl(path, value: string) =
    let fd = posix.open(path.cstring,O_WRONLY or noFollow or cloexec)
    if fd < 0: raiseOSError(osLastError(),"open cgroup control")
    defer: discard posix.close(fd)
    while true:
      let count = posix.write(fd,unsafeAddr value[0],value.len)
      if count < 0 and errno == EINTR: continue
      if count != value.len:
        raise newException(IOError,"Incomplete cgroup control write")
      break

  proc validateCgroupLimits*(limits: CgroupLimits) =
    if limits.parent.len == 0: return
    if not limits.parent.isAbsolute or '\0' in limits.parent or
        not dirExists(limits.parent) or expandFilename(limits.parent) != limits.parent or
        isCgroup2(limits.parent.cstring) != 1:
      raise newException(ValueError,"Cgroup parent must be an existing canonical delegated cgroup v2 directory")
    if limits.memoryBytes <= 0 or limits.maxTasks <= 0 or limits.cpuQuotaMicros < 1000 or
        limits.cpuPeriodMicros < 1000 or limits.cpuPeriodMicros > 1_000_000:
      raise newException(ValueError,"Invalid cgroup resource limits")

  proc validLeaseName(name: string): bool =
    name.len == 73 and name.startsWith("nimagent-") and
      name[9..^1].allCharsInSet({'0'..'9','a'..'f'})

  proc cgroupParentIdentity*(limits: CgroupLimits): string =
    validateCgroupLimits(limits)
    if limits.parent.len == 0: raise newException(ValueError,"Missing delegated cgroup parent")
    let boot = readFile("/proc/sys/kernel/random/boot_id").strip
    if boot.len == 0: raise newException(IOError,"Cannot identify current boot")
    boot & "|" & $getFileInfo(limits.parent).id

  proc openCgroupLease*(limits: CgroupLimits, name = ""): CgroupLease =
    validateCgroupLimits(limits)
    if limits.parent.len == 0:
      raise newException(ValueError,"Missing delegated cgroup parent")
    # createTempDir creates an exclusive new directory; the parent must be
    # trusted and not concurrently renamed by an external administrator.
    var path: string
    if name.len == 0:
      path = createTempDir("nimagent-", "", limits.parent)
    else:
      if not validLeaseName(name): raise newException(ValueError,"Invalid named cgroup lease")
      path = limits.parent/name
      if posix.mkdir(path.cstring,Mode(0o700)) != 0:
        raiseOSError(osLastError(),"Cannot exclusively create named cgroup leaf")
    var fd = -1.cint
    try:
      writeControl(path/"memory.max",$limits.memoryBytes)
      writeControl(path/"memory.swap.max","0")
      writeControl(path/"pids.max",$limits.maxTasks)
      writeControl(path/"cpu.max",$limits.cpuQuotaMicros & " " & $limits.cpuPeriodMicros)
      if parseBiggestInt(readFile(path/"memory.max").strip) > limits.memoryBytes or
          readFile(path/"memory.swap.max").strip != "0" or
          readFile(path/"pids.max").strip != $limits.maxTasks or
          readFile(path/"cpu.max").splitWhitespace != @[$limits.cpuQuotaMicros,$limits.cpuPeriodMicros]:
        raise newException(IOError,"Cgroup resource limit readback differs")
      # Prove kill support before launching anything. Only this empty leaf.
      writeControl(path/"cgroup.kill","1")
      fd = posix.open((path/"cgroup.procs").cstring,O_WRONLY or noFollow or cloexec)
      if fd < 3: raise newException(IOError,"Cgroup admission descriptor unavailable")
      result = CgroupLease(path:path,procsFd:int(fd))
    except CatchableError:
      if fd >= 0: discard posix.close(fd)
      if posix.rmdir(path.cstring) != 0:
        raise newException(ToolOutcomeUnknownError,"Cgroup setup failed and empty leaf cleanup was not confirmed: " & path)
      raise

  proc closeCgroupLease*(lease: CgroupLease): bool =
    ## Only a kernel-observed empty leaf and successful removal count as teardown.
    if lease == nil: return false
    if lease.closed: return true
    if lease.procsFd >= 3:
      discard posix.close(cint(lease.procsFd))
      lease.procsFd = -1
    try:
      writeControl(lease.path/"cgroup.kill","1")
      let started = getMonoTime()
      while inMilliseconds(getMonoTime()-started) < 2000:
        if "populated 0" in readFile(lease.path/"cgroup.events").splitLines:
          if posix.rmdir(lease.path.cstring) == 0:
            lease.closed = true
            return true
        sleep(5)
    except CatchableError: discard
    false
  proc recoverCgroupLeaf*(limits: CgroupLimits, name, parentIdentity, leafIdentity: string): bool =
    ## Only the recorded leaf on the recorded boot and parent is eligible.
    try:
      if not validLeaseName(name) or cgroupParentIdentity(limits) != parentIdentity:
        return false
      let path = limits.parent/name
      var st: Stat
      if lstat(path.cstring,st) != 0:
        return errno == ENOENT
      if not S_ISDIR(st.st_mode) or leafIdentity.len == 0 or
          isCgroup2(path.cstring) != 1 or $getFileInfo(path,followSymlink=false).id != leafIdentity:
        return false
      closeCgroupLease(CgroupLease(path:path,procsFd: -1))
    except CatchableError: false
else:
  proc validateCgroupLimits*(limits: CgroupLimits) =
    if limits.parent.len > 0: raise newException(ValueError,"Cgroup v2 requires Linux")
  proc cgroupParentIdentity*(limits: CgroupLimits): string =
    raise newException(ValueError,"Cgroup v2 requires Linux")
  proc openCgroupLease*(limits: CgroupLimits, name = ""): CgroupLease =
    raise newException(ValueError,"Cgroup v2 requires Linux")
  proc closeCgroupLease*(lease: CgroupLease): bool = false
  proc recoverCgroupLeaf*(limits: CgroupLimits, name, parentIdentity, leafIdentity: string): bool = false
