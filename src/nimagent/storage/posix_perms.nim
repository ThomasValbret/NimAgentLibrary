## nimagent - POSIX durable file/directory permission helpers
## ==========================================================
## Single helper module for durable SDK-managed paths.
## On POSIX, new files are created 0600 and directories 0700; existing
## managed paths are tightened on reopen. Non-POSIX builds pass through
## to the standard `open` / `createDir` APIs (documented pass-through).

import std/os
import ../runtime/errors
import ../utils/platform

when NimAgentCapFilePerms:
  import std/posix

type
  StorageSyncPolicy* = enum
    sspNone   ## Rely on OS page cache
    sspFlush  ## Flush C stdio buffers (`flushFile`)
    sspFsync  ## Flush stdio buffers + OS storage sync (`fsync` / `_commit`)

proc syncDurableFile(f: File, policy: StorageSyncPolicy, pathCtx: string) =
  if policy == sspNone:
    return
  try:
    flushFile(f)
  except CatchableError as e:
    raiseStorageError("Failed to flush durable file '" & pathCtx & "': " & e.msg)
  if policy == sspFsync:
    when NimAgentCapFilePerms:
      let rc = posix.fsync(getFileHandle(f))
      if rc != 0:
        raiseStorageError("fsync failed on durable file '" & pathCtx & "' (errno=" & $errno & ")")

proc syncDurableDirectory(dirPath: string, policy: StorageSyncPolicy) =
  if policy != sspFsync or dirPath.len == 0:
    return
  when NimAgentCapFilePerms:
    let fd = posix.open(cstring(dirPath), O_RDONLY)
    if fd >= 0:
      let rc = posix.fsync(fd)
      discard posix.close(fd)
      if rc != 0:
        raiseStorageError("Directory fsync failed on '" & dirPath & "' (errno=" & $errno & ")")

proc createDurableDir*(path: string) =
  ## Create `path` as a durable directory (0700 on POSIX). Parents use the
  ## standard recursive `createDir` (host umask); the leaf is mkdir'd 0700
  ## or chmod'd to 0700 when it already exists.
  if path.len == 0:
    return
  let parent = parentDir(path)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  when NimAgentCapFilePerms:
    if not dirExists(path):
      let rc = posix.mkdir(cstring(path), Mode(0o700))
      if rc != 0 and not dirExists(path):
        raiseStorageError("Cannot create durable directory '" & path & "' (errno=" & $errno & ")")
    discard posix.chmod(cstring(path), Mode(0o700))
  else:
    if not dirExists(path):
      createDir(path)

proc tightenDurableFile*(path: string) =
  ## Restring an existing SDK-managed file to 0600 on POSIX. No-op elsewhere
  ## or when the path is missing.
  when NimAgentCapFilePerms:
    if fileExists(path):
      discard posix.chmod(cstring(path), Mode(0o600))

proc tightenDurableDir*(path: string) =
  ## Restring an existing SDK-managed directory to 0700 on POSIX. No-op elsewhere
  ## or when the path is missing.
  when NimAgentCapFilePerms:
    if dirExists(path):
      discard posix.chmod(cstring(path), Mode(0o700))

proc openDurable*(path: string, append: bool, policy: StorageSyncPolicy): File =
  ## Open/create a durable file. On POSIX: `open(2)` with mode 0600 (and
  ## `fchmod` so umask cannot leave group/other bits). Non-POSIX: standard
  ## `open`. Applies `policy` flush/fsync to the file handle and, when the
  ## file was newly created under `sspFsync`, to the parent directory.
  let parent = parentDir(path)
  if parent.len > 0 and not dirExists(parent):
    createDurableDir(parent)
  let existed = fileExists(path)
  when NimAgentCapFilePerms:
    var flags = O_WRONLY or O_CREAT
    if append:
      flags = flags or O_APPEND
    else:
      flags = flags or O_TRUNC
    let fd = posix.open(cstring(path), flags, Mode(0o600))
    if fd < 0:
      raiseStorageError("Cannot open durable file '" & path & "' (errno=" & $errno & ")")
    discard posix.fchmod(fd, Mode(0o600))
    let mode = if append: fmAppend else: fmWrite
    if not open(result, FileHandle(fd), mode):
      discard posix.close(fd)
      raiseStorageError("Cannot attach stdio handle for durable file '" & path & "'")
  else:
    let mode = if append: fmAppend else: fmWrite
    if not open(result, path, mode):
      raiseStorageError("Cannot open durable file '" & path & "'")
  syncDurableFile(result, policy, path)
  if not existed and parent.len > 0:
    syncDurableDirectory(parent, policy)

proc writeDurableFile*(path: string, content: string, policy: StorageSyncPolicy = sspNone) =
  ## Convenience write of a full durable file via `openDurable`.
  var f = openDurable(path, append = false, policy = policy)
  try:
    f.write(content)
    syncDurableFile(f, policy, path)
  finally:
    f.close()

proc ensureSqliteDurableFile*(dbPath: string) =
  ## If the SQLite path does not exist yet, create an empty 0600 file so the
  ## subsequent `sqlite3_open` inherits owner-only permissions. Existing host
  ## DB files are left untouched (no chmod).
  if dbPath.len == 0 or dbPath == ":memory:":
    return
  if fileExists(dbPath):
    return
  let parent = parentDir(dbPath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  var f = openDurable(dbPath, append = false, policy = sspNone)
  f.close()
