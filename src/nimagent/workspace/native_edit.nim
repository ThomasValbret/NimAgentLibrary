## Linux publication primitive for workEdit. The caller owns the workspace
## mandate, exclusive lock, patch inspection, intent and final tree verification.
## Inputs are the exact preimage and the already validated postimage.
import ../utils/platform
type
  NativeEditState* = enum nesRefused, nesIndeterminate, nesApplied
  NativeEditResult* = object
    state*: NativeEditState
    reason*: string
    bytesRead*, bytesWritten*, writeCalls*: int64

when NimAgentPlatformLinux:
  import std/[posix, os, strutils, sysrand]

  var
    noFollow {.importc: "O_NOFOLLOW", header: "<fcntl.h>".}: cint
    directory {.importc: "O_DIRECTORY", header: "<fcntl.h>".}: cint
    closeOnExec {.importc: "O_CLOEXEC", header: "<fcntl.h>".}: cint
    statNoFollow {.importc: "AT_SYMLINK_NOFOLLOW", header: "<fcntl.h>".}: cint
  proc openAt(dirfd: cint, path: cstring, flags: cint, mode: Mode): cint {.
    importc: "openat", header: "<fcntl.h>".}
  proc statAt(dirfd: cint, path: cstring, st: var Stat, flags: cint): cint {.
    importc: "fstatat", header: "<sys/stat.h>".}
  proc renameAt(oldFd: cint, oldName: cstring, newFd: cint, newName: cstring): cint {.
    importc: "renameat", header: "<stdio.h>".}
  proc unlinkAt(dirfd: cint, path: cstring, flags: cint): cint {.
    importc: "unlinkat", header: "<unistd.h>".}
  proc xattrBytes(fd: cint, list: pointer, size: csize_t): int {.
    importc: "flistxattr", header: "<sys/xattr.h>".}

  type WriteProbe = object
    ## A zero-initialized probe leaves writev and fsync unchanged.
    maxChunk: int
    interruptFirst, failAfterWrite, failAfterRename: bool

  proc checked(ok: bool, message: string) =
    if not ok: raise newException(IOError, message)

  proc checkSys(rc: int, operation: string) =
    if rc == -1: raiseOSError(osLastError(), operation)

  proc syncFd(fd: cint) =
    while fsync(fd) < 0:
      if errno != EINTR: raiseOSError(osLastError(), "fsync")

  proc sameSnapshot(a, b: Stat): bool =
    a.st_dev == b.st_dev and a.st_ino == b.st_ino and a.st_size == b.st_size and
      a.st_mode == b.st_mode and a.st_uid == b.st_uid and a.st_gid == b.st_gid and
      a.st_nlink == b.st_nlink and a.st_ctim == b.st_ctim and a.st_mtim == b.st_mtim

  proc matches(fd: cint, expected: string, metrics: var NativeEditResult) =
    var st: Stat
    checkSys(fstat(fd, st), "fstat")
    checked(st.st_size == expected.len, "File length differs from expected revision")
    var chunk: array[16384, byte]
    var offset = 0
    while offset < expected.len:
      let count = pread(fd, addr chunk[0], min(chunk.len, expected.len - offset), Off(offset))
      if count < 0 and errno == EINTR: continue
      checkSys(count, "pread")
      metrics.bytesRead += count
      checked(count > 0 and equalMem(addr chunk[0], unsafeAddr expected[offset], count),
              "File differs from expected revision")
      offset += count

  proc stageBytes(fd: cint, original, proposed: string, probe: WriteProbe,
                  metrics: var NativeEditResult) =
    # Coalesce disjoint changes into one changed interval. Borrow prefix and
    # suffix from the original and the changed interval from the postimage.
    var first = 0
    let common = min(original.len, proposed.len)
    while first < common and original[first] == proposed[first]: inc first
    var suffix = 0
    while suffix < common - first and original[original.high - suffix] == proposed[proposed.high - suffix]:
      inc suffix
    var spans: array[3, IOVec]
    var n = 0
    template addSpan(source: string, at, size: int) =
      if size > 0:
        spans[n] = IOVec(iov_base: unsafeAddr source[at], iov_len: csize_t(size))
        inc n
    addSpan(original, 0, first)
    addSpan(proposed, first, proposed.len - first - suffix)
    addSpan(original, original.len - suffix, suffix)
    var index = 0
    while index < n:
      var count: int
      inc metrics.writeCalls
      when defined(nimagentNativeEditTest):
        if probe.interruptFirst and metrics.writeCalls == 1:
          errno = EINTR
          count = -1
        elif probe.failAfterWrite and metrics.bytesWritten > 0:
          errno = ENOSPC
          count = -1
        elif probe.maxChunk > 0:
          var limited = spans[index]
          limited.iov_len = min(limited.iov_len, csize_t(probe.maxChunk))
          count = writev(fd, addr limited, 1)
        else:
          count = writev(fd, addr spans[index], cint(n - index))
      else:
        count = writev(fd, addr spans[index], cint(n - index))
      if count < 0 and errno == EINTR: continue
      checkSys(count, "writev")
      checked(count > 0, "writev made no progress")
      metrics.bytesWritten += count
      var consumed = count
      while consumed > 0:
        let taken = min(consumed, int(spans[index].iov_len))
        spans[index].iov_len -= csize_t(taken)
        consumed -= taken
        if spans[index].iov_len == 0: inc index
        else: spans[index].iov_base = cast[pointer](cast[uint](spans[index].iov_base) + uint(taken))
    checked(metrics.bytesWritten == proposed.len, "Incomplete staging write")

  proc replaceFile(root, rel, original, proposed: string, maxBytes: int, probe: WriteProbe): NativeEditResult =
    var published = false
    try:
      checked(original.len <= maxBytes and proposed.len <= maxBytes, "File exceeds native edit limit")
      checked(root.len > 0 and '\0' notin root and '\0' notin rel and rel.len > 0, "Invalid path")
      let parts = rel.split('/')
      for part in parts:
        checked(part notin ["", ".", "..", ".git"], "Invalid repository-relative path")
      let dirFlags = O_RDONLY or directory or noFollow or closeOnExec
      var dirfd = posix.open(root.cstring, dirFlags)
      checkSys(dirfd, "open workspace directory")
      defer: discard close(dirfd)
      for i in 0 ..< parts.high:
        let child = openAt(dirfd, parts[i].cstring, dirFlags, 0)
        checkSys(child, "open target directory")
        discard close(dirfd)
        dirfd = child
      let leaf = parts[^1]
      var expected: Stat
      checkSys(statAt(dirfd, leaf.cstring, expected, statNoFollow), "inspect target path")
      checked(S_ISREG(expected.st_mode), "Target is not a regular file")
      let source = openAt(dirfd, leaf.cstring, O_RDWR or O_NONBLOCK or noFollow or closeOnExec, 0)
      checkSys(source, "open target")
      defer: discard close(source)
      var start: Stat
      checkSys(fstat(source, start), "inspect target")
      checked(sameSnapshot(expected, start) and start.st_nlink == 1 and (start.st_mode and 0o7000) == 0,
              "Native edit requires a singly linked regular file with ordinary permissions")
      checked(xattrBytes(source, nil, 0) == 0, "Cannot preserve extended target attributes")
      matches(source, original, result)

      var random: array[16, byte]
      checked(urandom(random), "Temporary name entropy unavailable")
      var temp = ".nimagent-edit-"
      for b in random: temp.add(toHex(b, 2))
      let staged = openAt(dirfd, temp.cstring, O_RDWR or O_CREAT or O_EXCL or noFollow or closeOnExec, Mode(0o600))
      checkSys(staged, "create staging file")
      var openStaged = true
      defer:
        if openStaged: discard close(staged)
        if not published and unlinkAt(dirfd, temp.cstring, 0) < 0:
          result.state = nesIndeterminate
          result.reason = "Could not confirm removal of staging file"
      var meta: Stat
      checkSys(fstat(staged, meta), "inspect staging file")
      checked(meta.st_uid == start.st_uid and meta.st_gid == start.st_gid and
        xattrBytes(staged, nil, 0) == 0, "Staging file cannot preserve ownership or attributes")
      stageBytes(staged, original, proposed, probe, result)
      checkSys(fstat(staged, meta), "inspect staged length")
      checked(meta.st_size == proposed.len, "Staged length differs from proposal")
      if proposed.len > 0:
        let mapping = mmap(nil, proposed.len, PROT_READ, MAP_PRIVATE, staged, 0)
        if mapping == MAP_FAILED: raiseOSError(osLastError(), "mmap staging file")
        let valid = equalMem(mapping, unsafeAddr proposed[0], proposed.len)
        result.bytesRead += proposed.len
        checkSys(munmap(mapping, proposed.len), "munmap staging file")
        checked(valid, "Staged bytes differ from proposal")
      checkSys(fchmod(staged, start.st_mode and 0o777), "preserve file permissions")
      syncFd(staged)
      openStaged = false # Linux releases the fd even if close reports EIO/EINTR.
      checkSys(close(staged), "close staged file")
      var now: Stat
      checkSys(statAt(dirfd, temp.cstring, now, statNoFollow), "recheck staging path")
      checked(now.st_dev == meta.st_dev and now.st_ino == meta.st_ino and
        now.st_mode == start.st_mode and now.st_size == proposed.len and now.st_nlink == 1,
        "Staging file changed before publication")
      checkSys(statAt(dirfd, leaf.cstring, now, statNoFollow), "recheck source path")
      checked(sameSnapshot(start, now), "Source changed while staging")
      if renameAt(dirfd, temp.cstring, dirfd, leaf.cstring) < 0:
        # Some filesystems can report an error after processing rename. The
        # journal owns reconciliation, even when the old bytes still appear.
        result.state = nesIndeterminate
        raiseOSError(osLastError(), "rename staging file")
      published = true
      when defined(nimagentNativeEditTest):
        checked(not probe.failAfterRename, "Injected directory sync failure")
      syncFd(dirfd)
      let finalFd = openAt(dirfd, leaf.cstring, O_RDONLY or O_NONBLOCK or noFollow or closeOnExec, 0)
      checkSys(finalFd, "open published file")
      defer: discard close(finalFd)
      checkSys(fstat(finalFd, now), "inspect published file")
      checked(now.st_dev == meta.st_dev and now.st_ino == meta.st_ino and now.st_mode == start.st_mode,
              "Published file identity or mode differs")
      matches(finalFd, proposed, result)
      result.state = nesApplied
    except CatchableError as err:
      if published or result.state == nesIndeterminate: result.state = nesIndeterminate
      else: result.state = nesRefused
      result.reason = err.msg

  when defined(nimagentNativeEditTest):
    proc testNativeEdit*(root, rel, original, proposed: string, maxChunk: int,
                         interruptFirst, failAfterWrite, failAfterRename: bool): NativeEditResult =
      replaceFile(root, rel, original, proposed, max(original.len, proposed.len),
        WriteProbe(maxChunk: maxChunk, interruptFirst: interruptFirst,
                   failAfterWrite: failAfterWrite, failAfterRename: failAfterRename))

proc applyNativeEdit*(root, rel, original, proposed: string, maxBytes: int): NativeEditResult =
  when NimAgentPlatformLinux:
    replaceFile(root, rel, original, proposed, maxBytes, WriteProbe())
  else:
    NativeEditResult(state: nesRefused, reason: "Native edit requires Linux")
