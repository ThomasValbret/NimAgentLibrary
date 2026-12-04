## Read text files relative to a host-authorized corpus root. Reads normalize CRLF.
## On POSIX each directory component and the opened regular file are checked by descriptor.
import std/[algorithm, os, strutils]
import ../utils/platform
when NimAgentPlatformPosix:
  import std/posix
import ./store_contract

when NimAgentPlatformPosix:
  var c_AT_FDCWD {.importc: "AT_FDCWD", header: "<fcntl.h>".}: cint
  var c_O_DIRECTORY {.importc: "O_DIRECTORY", header: "<fcntl.h>".}: cint
  var c_O_NOFOLLOW {.importc: "O_NOFOLLOW", header: "<fcntl.h>".}: cint
  var c_O_CLOEXEC {.importc: "O_CLOEXEC", header: "<fcntl.h>".}: cint
  var c_AT_SYMLINK_NOFOLLOW {.importc: "AT_SYMLINK_NOFOLLOW", header: "<fcntl.h>".}: cint

  proc c_openat(dirfd: cint, pathname: cstring, flags: cint): cint
    {.importc: "openat", header: "<fcntl.h>".}
  proc c_fstatat(dirfd: cint, pathname: cstring, statbuf: var Stat, flags: cint): cint
    {.importc: "fstatat", header: "<sys/stat.h>".}

type
  ControlledCorpusRootResult* = object
    ok*: bool
    code*: string
    reason*: string
    canonicalRoot*: string

  ControlledCorpusReadResult* = object
    ok*: bool
    code*: string
    reason*: string
    normalizedUri*: string
    resolvedPath*: string
    content*: string

  ControlledCorpusEnumResult* = object
    ok*: bool
    code*: string
    reason*: string
    canonicalRoot*: string
    relativeFiles*: seq[string]
    complete*: bool

proc computeCorpusDocRevision*(rawContent: string): string =
  computeContentSha256(rawContent.replace("\r\n", "\n"))[0 ..< 16]

proc hasUnsafeCorpusRelPath*(rel: string): bool =
  let trimmed = rel.strip()
  if trimmed.len == 0 or rel.startsWith("/") or rel.startsWith("\\") or ":" in rel or '\0' in rel:
    return true
  for part in trimmed.replace('\\', '/').split('/'):
    if part == ".." or part == "." or part == "":
      return true
  return false

proc stripTrailingPathSeps(p: string): string =
  result = p.strip()
  while result.len > 1 and result[^1] in {'/', '\\'}:
    result.setLen(result.len - 1)

proc canonicalRootPrefix(canonRoot: string): string =
  if canonRoot.endsWith($DirSep): canonRoot
  else: canonRoot & $DirSep

proc resolveAuthorizedCorpusRoot*(corpusDir: string): ControlledCorpusRootResult =
  let trimmedRoot = stripTrailingPathSeps(corpusDir)
  if trimmedRoot.len == 0 or '\0' in trimmedRoot:
    return ControlledCorpusRootResult(
      ok: false,
      code: "corpus_root_invalid",
      reason: "Corpus directory path is empty or invalid."
    )
  if symlinkExists(trimmedRoot):
    return ControlledCorpusRootResult(
      ok: false,
      code: "corpus_symlink_denied",
      reason: "Corpus root directory must not be a symbolic link: " & corpusDir
    )
  if not dirExists(trimmedRoot):
    return ControlledCorpusRootResult(
      ok: false,
      code: "corpus_root_missing",
      reason: "Corpus directory does not exist on disk: " & corpusDir
    )
  var canonRoot = ""
  try:
    canonRoot = expandFilename(trimmedRoot)
  except CatchableError as e:
    return ControlledCorpusRootResult(
      ok: false,
      code: "corpus_root_invalid",
      reason: "Failed to canonicalize corpus directory '" & corpusDir & "': " & e.msg
    )
  if canonRoot.len == 0 or not dirExists(canonRoot):
    return ControlledCorpusRootResult(
      ok: false,
      code: "corpus_root_invalid",
      reason: "Canonical corpus directory is invalid: " & corpusDir
    )
  return ControlledCorpusRootResult(
    ok: true,
    code: "ok",
    reason: "",
    canonicalRoot: canonRoot
  )

proc readAuthorizedCorpusFile*(corpusDir: string, relUri: string,
    preserveBytes = false, maxBytes = 0): ControlledCorpusReadResult =
  ## Controlled path resolution and file reader for corpus indexing,
  ## document inspection, and independent
  ## report verification. Validates the authorized root, every intermediate directory
  ## component, and the actual opened regular file descriptor before reading a single byte.
  if maxBytes < 0: raise newException(ValueError, "maxBytes must be nonnegative")
  let cleanUri = relUri.strip()
  if hasUnsafeCorpusRelPath(cleanUri):
    return ControlledCorpusReadResult(
      ok: false,
      code: "unsafe_corpus_uri",
      reason: "Unsafe or empty document path: " & relUri,
      normalizedUri: cleanUri
    )

  let parts = cleanUri.replace('\\', '/').split('/')
  let normUri = parts.join("/")

  let rootRes = resolveAuthorizedCorpusRoot(corpusDir)
  if not rootRes.ok:
    return ControlledCorpusReadResult(
      ok: false,
      code: rootRes.code,
      reason: rootRes.reason,
      normalizedUri: normUri
    )

  let canonRoot = rootRes.canonicalRoot
  let rootPrefix = canonicalRootPrefix(canonRoot)

  when NimAgentPlatformPosix:
    var stRootLstat: Stat
    if lstat(canonRoot.cstring, stRootLstat) != 0:
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_root_invalid",
        reason: "Unable to lstat canonical corpus root: " & canonRoot,
        normalizedUri: normUri
      )
    if S_ISLNK(stRootLstat.st_mode) or not S_ISDIR(stRootLstat.st_mode):
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_symlink_denied",
        reason: "Corpus root is not a real directory: " & canonRoot,
        normalizedUri: normUri
      )

    var dirFd = c_openat(
      c_AT_FDCWD,
      canonRoot.cstring,
      O_RDONLY or c_O_DIRECTORY or c_O_NOFOLLOW or c_O_CLOEXEC
    )
    if dirFd < 0:
      let code = if errno == ELOOP: "corpus_symlink_denied" else: "corpus_root_invalid"
      return ControlledCorpusReadResult(
        ok: false,
        code: code,
        reason: "Unable to open canonical corpus root safely: " & canonRoot,
        normalizedUri: normUri
      )
    defer:
      if dirFd >= 0:
        discard close(dirFd)

    var stRootOpen: Stat
    if fstat(dirFd, stRootOpen) != 0 or
       not S_ISDIR(stRootOpen.st_mode) or
       stRootOpen.st_dev != stRootLstat.st_dev or
       stRootOpen.st_ino != stRootLstat.st_ino:
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_root_invalid",
        reason: "Opened corpus root descriptor did not match canonical directory.",
        normalizedUri: normUri
      )

    # Walk every intermediate directory component with AT_SYMLINK_NOFOLLOW + O_NOFOLLOW
    for idx in 0 ..< parts.high:
      let seg = parts[idx]
      let partialRel = parts[0 .. idx].join("/")
      var stDir: Stat
      if c_fstatat(dirFd, seg.cstring, stDir, c_AT_SYMLINK_NOFOLLOW) != 0:
        return ControlledCorpusReadResult(
          ok: false,
          code: "corpus_file_not_found",
          reason: "Intermediate corpus directory does not exist: " & partialRel,
          normalizedUri: normUri
        )
      if S_ISLNK(stDir.st_mode):
        return ControlledCorpusReadResult(
          ok: false,
          code: "corpus_symlink_denied",
          reason: "Symbolic link component '" & partialRel & "' is forbidden under corpusDir.",
          normalizedUri: normUri
        )
      if not S_ISDIR(stDir.st_mode):
        return ControlledCorpusReadResult(
          ok: false,
          code: "corpus_not_regular_file",
          reason: "Intermediate path component '" & partialRel & "' is not a directory.",
          normalizedUri: normUri
        )

      let nextDirFd = c_openat(
        dirFd,
        seg.cstring,
        O_RDONLY or c_O_DIRECTORY or c_O_NOFOLLOW or c_O_CLOEXEC
      )
      if nextDirFd < 0:
        let code = if errno == ELOOP: "corpus_symlink_denied" else: "corpus_path_outside_root"
        return ControlledCorpusReadResult(
          ok: false,
          code: code,
          reason: "Rejected intermediate directory component '" & partialRel & "'.",
          normalizedUri: normUri
        )

      var stOpenedDir: Stat
      if fstat(nextDirFd, stOpenedDir) != 0 or
         not S_ISDIR(stOpenedDir.st_mode) or
         stOpenedDir.st_dev != stDir.st_dev or
         stOpenedDir.st_ino != stDir.st_ino:
        discard close(nextDirFd)
        return ControlledCorpusReadResult(
          ok: false,
          code: "corpus_path_outside_root",
          reason: "Directory descriptor identity mismatch at '" & partialRel & "'.",
          normalizedUri: normUri
        )

      discard close(dirFd)
      dirFd = nextDirFd

    # Validate leaf component BEFORE opening
    let leaf = parts[^1]
    var stLeaf: Stat
    if c_fstatat(dirFd, leaf.cstring, stLeaf, c_AT_SYMLINK_NOFOLLOW) != 0:
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_file_not_found",
        reason: "Corpus document does not exist as regular file: " & normUri,
        normalizedUri: normUri
      )
    if S_ISLNK(stLeaf.st_mode):
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_symlink_denied",
        reason: "Symbolic link target '" & normUri & "' is forbidden under corpusDir.",
        normalizedUri: normUri
      )
    if not S_ISREG(stLeaf.st_mode):
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_not_regular_file",
        reason: "Corpus target '" & normUri & "' is not a regular file.",
        normalizedUri: normUri
      )

    let fileFd = c_openat(
      dirFd,
      leaf.cstring,
      O_RDONLY or c_O_NOFOLLOW or c_O_CLOEXEC or O_NONBLOCK
    )
    if fileFd < 0:
      let code = if errno == ELOOP: "corpus_symlink_denied" else: "corpus_file_not_found"
      return ControlledCorpusReadResult(
        ok: false,
        code: code,
        reason: "Unable to open corpus document '" & normUri & "' safely.",
        normalizedUri: normUri
      )
    defer:
      discard close(fileFd)

    var stOpen: Stat
    if fstat(fileFd, stOpen) != 0 or
       not S_ISREG(stOpen.st_mode) or
       stOpen.st_dev != stLeaf.st_dev or
       stOpen.st_ino != stLeaf.st_ino:
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_path_outside_root",
        reason: "Opened target file descriptor did not match verified regular corpus file: " & normUri,
        normalizedUri: normUri
      )

    let joinedPath = canonRoot / normUri.replace('/', DirSep)
    var canonTarget = ""
    try:
      canonTarget = expandFilename(joinedPath)
    except CatchableError:
      canonTarget = ""
    if canonTarget.len <= rootPrefix.len or not canonTarget.startsWith(rootPrefix):
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_path_outside_root",
        reason: "Resolved target path escapes authorized corpus root: " & normUri,
        normalizedUri: normUri
      )

    # Read bytes exclusively from the verified `fileFd`
    if maxBytes > 0 and stOpen.st_size.int64 > maxBytes.int64:
      return ControlledCorpusReadResult(code: "corpus_byte_limit", normalizedUri: normUri,
        reason: "Source exceeds configured byte limit")
    var rawBytes = newStringOfCap(max(0, int(stOpen.st_size)))
    var chunk: array[8192, char]
    while true:
      let nRead = posix.read(fileFd, addr chunk[0], chunk.len)
      if nRead > 0:
        if maxBytes > 0 and nRead > maxBytes - rawBytes.len:
          return ControlledCorpusReadResult(code: "corpus_byte_limit", normalizedUri: normUri,
            reason: "Source exceeds configured byte limit")
        let oldLen = rawBytes.len
        rawBytes.setLen(oldLen + nRead)
        copyMem(addr rawBytes[oldLen], addr chunk[0], nRead)
      elif nRead == 0:
        break
      else:
        if errno == EINTR:
          continue
        return ControlledCorpusReadResult(
          ok: false,
          code: "corpus_read_io_error",
          reason: "I/O error while reading authorized corpus document: " & normUri,
          normalizedUri: normUri
        )

    return ControlledCorpusReadResult(
      ok: true,
      code: "ok",
      reason: "",
      normalizedUri: normUri,
      resolvedPath: canonTarget,
      content: (if preserveBytes: rawBytes else: rawBytes.replace("\r\n", "\n"))
    )
  else:
    var cur = canonRoot
    for idx in 0 ..< parts.high:
      cur = cur / parts[idx]
      if symlinkExists(cur):
        return ControlledCorpusReadResult(
          ok: false,
          code: "corpus_symlink_denied",
          reason: "Symbolic link component is forbidden under corpusDir: " & parts[0 .. idx].join("/"),
          normalizedUri: normUri
        )
      if not dirExists(cur):
        return ControlledCorpusReadResult(
          ok: false,
          code: "corpus_file_not_found",
          reason: "Intermediate corpus directory does not exist: " & parts[0 .. idx].join("/"),
          normalizedUri: normUri
        )
      let canonDir = expandFilename(cur)
      if canonDir.len <= rootPrefix.len or not canonDir.startsWith(rootPrefix):
        return ControlledCorpusReadResult(
          ok: false,
          code: "corpus_path_outside_root",
          reason: "Intermediate directory escapes corpusDir: " & parts[0 .. idx].join("/"),
          normalizedUri: normUri
        )

    let targetPath = cur / parts[^1]
    if symlinkExists(targetPath):
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_symlink_denied",
        reason: "Symbolic link target is forbidden under corpusDir: " & normUri,
        normalizedUri: normUri
      )
    if not fileExists(targetPath):
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_file_not_found",
        reason: "Corpus document does not exist as regular file: " & normUri,
        normalizedUri: normUri
      )
    let canonTarget = expandFilename(targetPath)
    if canonTarget.len <= rootPrefix.len or not canonTarget.startsWith(rootPrefix):
      return ControlledCorpusReadResult(
        ok: false,
        code: "corpus_path_outside_root",
        reason: "Resolved target escapes authorized corpus root: " & normUri,
        normalizedUri: normUri
      )
    var raw: string
    if maxBytes == 0:
      raw = readFile(canonTarget)
    else:
      var f: File
      if not open(f, canonTarget, fmRead):
        return ControlledCorpusReadResult(code: "corpus_read_io_error", normalizedUri: normUri,
          reason: "Unable to open authorized corpus file")
      defer: close(f)
      var chunk: array[8192, char]
      while true:
        let nRead = f.readBuffer(addr chunk[0], chunk.len)
        if nRead <= 0: break
        if nRead > maxBytes - raw.len:
          return ControlledCorpusReadResult(code: "corpus_byte_limit", normalizedUri: normUri,
            reason: "Source exceeds configured byte limit")
        let oldLen = raw.len
        raw.setLen(oldLen + nRead)
        copyMem(addr raw[oldLen], addr chunk[0], nRead)
    return ControlledCorpusReadResult(
      ok: true, code: "ok", reason: "", normalizedUri: normUri,
      resolvedPath: canonTarget,
      content: (if preserveBytes: raw else: raw.replace("\r\n", "\n"))
    )

proc enumerateAuthorizedCorpusFiles*(corpusDir: string, maxEntries = 0,
    onDirectory: proc(path: string) {.closure.} = nil): ControlledCorpusEnumResult =
  ## Recursively enumerates regular non-symlink files inside real subdirectories of `corpusDir`,
  ## strictly skipping symbolic links (`pcLinkToFile`, `pcLinkToDir`, or `symlinkExists`) without
  ## opening or following them.
  let rootRes = resolveAuthorizedCorpusRoot(corpusDir)
  if not rootRes.ok:
    return ControlledCorpusEnumResult(
      ok: false,
      code: rootRes.code,
      reason: rootRes.reason,
      canonicalRoot: "",
      relativeFiles: @[]
    )

  let canonRoot = rootRes.canonicalRoot
  let rootPrefix = canonicalRootPrefix(canonRoot)
  if maxEntries < 0: raise newException(ValueError, "Negative corpus entry budget")
  var collected: seq[string] = @[]
  var visited = 0
  var complete = true

  proc walkSubdir(absDir: string, relPrefix: string) =
    if onDirectory != nil: onDirectory(absDir)
    var entries: seq[tuple[kind: PathComponent, name: string]] = @[]
    for kind, name in walkDir(absDir, relative = true, checkDir = true):
      if maxEntries > 0 and visited >= maxEntries:
        complete = false
        break
      inc visited
      entries.add((kind, name))
    entries.sort(proc(a, b: tuple[kind: PathComponent, name: string]): int = cmp(a.name, b.name))

    for item in entries:
      let relPath = if relPrefix.len == 0: item.name else: relPrefix & "/" & item.name
      if hasUnsafeCorpusRelPath(relPath):
        continue
      let entryAbs = absDir / item.name
      if symlinkExists(entryAbs):
        continue
      case item.kind
      of pcDir:
        var canonSub = ""
        try:
          canonSub = expandFilename(entryAbs)
        except CatchableError:
          canonSub = ""
        if canonSub.len > rootPrefix.len and canonSub.startsWith(rootPrefix):
          walkSubdir(canonSub, relPath)
      of pcFile:
        var canonFile = ""
        try:
          canonFile = expandFilename(entryAbs)
        except CatchableError:
          canonFile = ""
        if canonFile.len > rootPrefix.len and canonFile.startsWith(rootPrefix):
          collected.add(relPath)
      of pcLinkToFile, pcLinkToDir:
        discard

  try:
    walkSubdir(canonRoot, "")
  except OSError:
    return ControlledCorpusEnumResult(code: "corpus_enumeration_failed", canonicalRoot: canonRoot,
      reason: "Cannot enumerate the authorized corpus.")
  collected.sort()
  return ControlledCorpusEnumResult(
    ok: true,
    code: "ok",
    reason: "",
    canonicalRoot: canonRoot,
    relativeFiles: collected,
    complete: complete
  )
