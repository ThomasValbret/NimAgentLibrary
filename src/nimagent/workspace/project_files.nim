## POSIX descriptor-relative paths for an open working tree, including new files.
## The caller serializes cooperative writers. Names are rechecked at publication.
import std/[os, strutils, unicode]
import ../runtime/errors
import ./types

type
  ProjectFileError* = object of CatchableError
    code*: string

proc refuse(code, message: string) {.noreturn.} =
  var err = newException(ProjectFileError, message)
  err.code = code
  raise err

proc checkProjectPath*(rel: string, allowHidden = false) =
  if hasUnsafeRepoRelSegments(rel) or rel.strip != rel or '\\' in rel:
    refuse("unsafe_path", "Expected a relative project path")
  for c in rel:
    if ord(c) < 32 or ord(c) == 127: refuse("unsafe_path", "Control character in path")
  for part in rel.split('/'):
    if part in ["", ".", ".."] or part.toLowerAscii == ".git" or (not allowHidden and part.startsWith(".")):
      refuse("unsafe_path", "Empty, hidden or traversing path component")

when defined(linux):
  import std/posix
  var dirFlag {.importc: "O_DIRECTORY", header: "<fcntl.h>".}: cint
  var noFollow {.importc: "O_NOFOLLOW", header: "<fcntl.h>".}: cint
  var cloexec {.importc: "O_CLOEXEC", header: "<fcntl.h>".}: cint
  var noFollowStat {.importc: "AT_SYMLINK_NOFOLLOW", header: "<fcntl.h>".}: cint
  proc openat(fd: cint, path: cstring, flags: cint, mode: Mode): cint {.importc, header: "<fcntl.h>".}
  proc mkdirat(fd: cint, path: cstring, mode: Mode): cint {.importc, header: "<sys/stat.h>".}
  proc unlinkat(fd: cint, path: cstring, flags: cint): cint {.importc, header: "<unistd.h>".}
  proc fstatat(fd: cint, path: cstring, st: var Stat, flags: cint): cint {.importc, header: "<sys/stat.h>".}
  proc renameat2(fd: cint, name: cstring, dest: cint, leaf: cstring, flags: cuint): cint {.importc, header: "<stdio.h>".}
  var noReplace {.importc: "RENAME_NOREPLACE", header: "<stdio.h>".}: cuint

  proc directory(root, rel: string, parents: bool, changed: var bool, allowHidden: bool): cint =
    checkProjectPath(rel, allowHidden)
    let flags = O_RDONLY or dirFlag or noFollow or cloexec
    var fd = posix.open(root.cstring, flags)
    if fd < 0: refuse("invalid_root", "Cannot open project root")
    try:
      let parts = rel.split('/')
      for i in 0..<parts.high:
        let name = parts[i]
        var sub = openat(fd, name.cstring, flags, 0)
        if sub < 0 and errno == ENOENT and parents:
          if mkdirat(fd, name.cstring, 0o755) == 0: changed = true
          elif errno != EEXIST: raiseOSError(osLastError())
          sub = openat(fd, name.cstring, flags, 0)
        if sub < 0:
          if errno == ENOENT: refuse("absent", "Missing parent directory")
          refuse("unsafe_path", "Parent is inaccessible or not an ordinary directory")
        discard close(fd)
        fd = sub
      return fd
    except:
      discard close(fd)
      raise

  proc makeProjectDirectory*(root, rel:string, allowHidden=false) =
    var changed = false
    let parent = directory(root,rel,false,changed,allowHidden)
    defer: discard close(parent)
    if mkdirat(parent,rel.extractFilename.cstring,0o755) != 0:
      if errno == EEXIST: refuse("destination_occupied","Directory entry already exists")
      raiseOSError(osLastError())
    if fsync(parent) != 0: raise newException(ToolOutcomeUnknownError,"Reconcile created directory")

  proc listProjectDirectory*(root, rel:string, limit:int, allowHidden=false):seq[string] =
    var changed = false
    let fd = directory(root, if rel.len == 0: "leaf" else: rel / "leaf",false,changed,allowHidden)
    defer: discard close(fd)
    for kind, name in walkDir("/proc/self/fd/" & $fd, relative=true, checkDir=true):
      if kind notin {pcFile,pcDir}: continue
      try: checkProjectPath(name,allowHidden)
      except ProjectFileError: continue
      if result.len >= limit: refuse("entry_limit","Directory exceeds listing limit")
      result.add(name)

  proc projectText*(root, rel: string, limit: int, allowHidden = false): string =
    var changed = false
    let parent = directory(root, rel, false, changed, allowHidden)
    defer: discard close(parent)
    let leaf = rel.extractFilename
    var st: Stat
    if fstatat(parent, leaf.cstring, st, noFollowStat) < 0:
      if errno == ENOENT: refuse("absent", "File does not exist")
      raiseOSError(osLastError())
    if not S_ISREG(st.st_mode): refuse("unsafe_file", "Expected a regular file")
    let fd = openat(parent, leaf.cstring, O_RDONLY or O_NONBLOCK or noFollow or cloexec, 0)
    if fd < 0: refuse("unsafe_file", "Cannot open regular file")
    defer: discard close(fd)
    if fstat(fd, st) != 0 or not S_ISREG(st.st_mode) or st.st_nlink != 1:
      refuse("unsafe_file", "Expected a singly linked regular file")
    var buf: array[8192, char]
    while true:
      let n = read(fd, addr buf[0], buf.len)
      if n < 0 and errno == EINTR: continue
      if n < 0: raiseOSError(osLastError())
      if n == 0: break
      if n > limit - result.len: refuse("file_limit", "File exceeds byte limit")
      let offset = result.len
      result.setLen(offset+n)
      copyMem(addr result[offset], addr buf[0], n)
    if '\0' in result or validateUtf8(result) >= 0: refuse("not_text", "Expected UTF-8 text")

  proc changeProjectFile*(root, rel, target, content, original: string,
                          create, move: bool, limit: int, allowHidden = false, createParents = true) =
    var changed = false
    try:
      let source = directory(root, rel, create and createParents, changed, allowHidden)
      defer: discard close(source)
      let leaf = rel.extractFilename
      if create:
        let fd = openat(source, leaf.cstring, O_WRONLY or O_CREAT or O_EXCL or noFollow or cloexec, 0o644)
        if fd < 0:
          if errno == EEXIST: refuse("destination_occupied", "Destination exists")
          raiseOSError(osLastError())
        changed = true
        try:
          var offset = 0
          while offset < content.len:
            let n = write(fd, unsafeAddr content[offset], content.len-offset)
            if n < 0 and errno == EINTR: continue
            if n <= 0: raiseOSError(osLastError())
            inc offset, n
          if fsync(fd) != 0: raiseOSError(osLastError())
        finally: discard close(fd)
        if projectText(root, rel, limit, allowHidden) != content: raise newException(IOError, "Create readback differs")
      else:
        # Missing move parents are refused. Directory creation is a create-file permission.
        let dest = if move: directory(root, target, false, changed, allowHidden) else: -1.cint
        defer:
          if dest >= 0: discard close(dest)
        if projectText(root, rel, limit, allowHidden) != original: refuse("stale_revision", "File changed before effect")
        if move:
          let destName = target.extractFilename
          if renameat2(source, leaf.cstring, dest, destName.cstring, noReplace) != 0:
            if errno == EEXIST: refuse("destination_occupied", "Destination exists")
            raiseOSError(osLastError())
          changed = true
          if fsync(dest) != 0 or projectText(root, target, limit, allowHidden) != original:
            raise newException(IOError, "Move could not be confirmed")
        else:
          if unlinkat(source, leaf.cstring, 0) != 0: raiseOSError(osLastError())
          changed = true
        var st: Stat
        if fstatat(source, leaf.cstring, st, noFollowStat) == 0 or errno != ENOENT:
          raise newException(IOError, "Source absence could not be confirmed")
      if fsync(source) != 0: raiseOSError(osLastError())
    except CatchableError as err:
      if changed: raise newException(ToolOutcomeUnknownError, "Reconcile file operation: " & err.msg)
      raise
else:
  proc makeProjectDirectory*(root, rel:string, allowHidden=false) =
    refuse("unsupported","Directory creation requires Linux")
  proc listProjectDirectory*(root, rel:string, limit:int, allowHidden=false):seq[string] =
    refuse("unsupported","Directory listing requires Linux")
  proc projectText*(root, rel: string, limit: int, allowHidden = false): string = refuse("unsupported", "Project files require Linux")
  proc changeProjectFile*(root, rel, target, content, original: string, create, move: bool, limit: int, allowHidden = false, createParents = true) =
    refuse("unsupported", "Project files require Linux")
