## nimagent/codezero/fingerprint - Subprocess Execution, Locking & Source Fingerprinting
## =====================================================================================
## Provides:
## - Shell-free subprocess execution (`runSubprocessArgv`) with stdin piping, non-blocking
##   pipe draining, environment sanitization, and strict wall-clock timeouts.
## - Advisory POSIX file lock (`withWorktreeExclusiveLock`) ensuring worktree exclusivity
##   during patch application and validation runs.
## - Deterministic `WorktreeSnapshot` & `sourceFingerprint` over `baseCommit` + every
##   tracked source/test/config file's on-disk SHA-256, with explicit rejection of
##   untracked/ignored entries, symlinks, index drift, and out-of-mandate edits.

import std/[os, osproc, streams, strtabs, strutils, monotimes, times, algorithm, sets, json]
when defined(posix):
  import std/posix
import ../core/procedure
import ./types

type
  SubprocessRunResult* = object
    exitCode*: int
    output*: string
    timedOut*: bool
    launchFailed*: bool
    launchError*: string
    durationMs*: int64

  WorktreeLockError* = object of CatchableError

proc elapsedMillis(startMono: MonoTime): int64 =
  inMilliseconds(getMonoTime() - startMono)

proc runSubprocessArgv*(
  executable: string,
  args: openArray[string],
  workingDir: string = "",
  stdinData: string = "",
  env: StringTableRef = nil,
  usePath: bool = true,
  timeoutMs: int = 30_000
): SubprocessRunResult =
  ## Launches `executable` directly with `args` (NEVER via `/bin/sh`), optionally feeds
  ## `stdinData` and closes stdin, drains combined stdout+stderr without deadlocking,
  ## and kills the child if `timeoutMs` expires.
  let startMono = getMonoTime()
  if executable.strip().len == 0:
    return SubprocessRunResult(
      exitCode: -1,
      launchFailed: true,
      launchError: "Empty executable path.",
      durationMs: 0
    )
  if workingDir.len > 0 and not dirExists(workingDir):
    return SubprocessRunResult(
      exitCode: -1,
      launchFailed: true,
      launchError: "Working directory does not exist: " & workingDir,
      durationMs: 0
    )

  # Pre-check executable resolution and preserve host process CWD across `osproc.startProcess`
  # (Nim's POSIX `startProcess` changes parent CWD before `posix_spawn` when `workingDir != ""`).
  let hasDirSep = ('/' in executable) or ('\\' in executable)
  if hasDirSep and not fileExists(executable):
    return SubprocessRunResult(
      exitCode: -1,
      launchFailed: true,
      launchError: "Executable file does not exist: " & executable,
      durationMs: elapsedMillis(startMono)
    )
  if not hasDirSep and usePath and findExe(executable).len == 0:
    return SubprocessRunResult(
      exitCode: -1,
      launchFailed: true,
      launchError: "Executable not found in PATH: " & executable,
      durationMs: elapsedMillis(startMono)
    )

  var opts: set[ProcessOption] = {poStdErrToStdOut}
  if usePath:
    opts.incl(poUsePath)

  let savedCwd =
    try: getCurrentDir()
    except CatchableError: ""

  var procObj: Process = nil
  try:
    procObj = startProcess(
      command = executable,
      workingDir = workingDir,
      args = args,
      env = env,
      options = opts
    )
  except CatchableError as e:
    if savedCwd.len > 0 and dirExists(savedCwd):
      try: setCurrentDir(savedCwd) except CatchableError: discard
    return SubprocessRunResult(
      exitCode: -1,
      launchFailed: true,
      launchError: e.msg,
      durationMs: elapsedMillis(startMono)
    )
  if savedCwd.len > 0 and dirExists(savedCwd):
    try: setCurrentDir(savedCwd) except CatchableError: discard

  try:
    let inStream = procObj.inputStream()
    if stdinData.len > 0:
      inStream.write(stdinData)
      inStream.flush()
    inStream.close()
  except CatchableError:
    discard

  var collected = newStringOfCap(4096)
  var timedOut = false
  let effectiveTimeout = if timeoutMs > 0: int64(timeoutMs) else: 30_000'i64

  when defined(posix):
    let outFd = cint(procObj.outputHandle())
    let curFlags = fcntl(outFd, F_GETFL, 0)
    if curFlags >= 0:
      discard fcntl(outFd, F_SETFL, curFlags or O_NONBLOCK)

    var buf: array[4096, char]
    proc drainAvailable() =
      while true:
        let n = posix.read(outFd, addr buf[0], buf.len)
        if n > 0:
          let oldLen = collected.len
          collected.setLen(oldLen + n)
          copyMem(addr collected[oldLen], addr buf[0], n)
        else:
          break

    while procObj.running():
      drainAvailable()
      if elapsedMillis(startMono) >= effectiveTimeout:
        timedOut = true
        try:
          procObj.terminate()
        except CatchableError:
          discard
        sleep(25)
        if procObj.running():
          try:
            procObj.kill()
          except CatchableError:
            discard
        break
      sleep(5)

    drainAvailable()
    let code =
      try: procObj.waitForExit()
      except CatchableError: -1
    try:
      procObj.close()
    except CatchableError:
      discard
    return SubprocessRunResult(
      exitCode: (if timedOut and code == 0: -1 else: code),
      output: collected,
      timedOut: timedOut,
      launchFailed: false,
      durationMs: elapsedMillis(startMono)
    )
  else:
    let outStream = procObj.outputStream()
    while procObj.running():
      if elapsedMillis(startMono) >= effectiveTimeout:
        timedOut = true
        procObj.kill()
        break
      sleep(10)
    try:
      collected = outStream.readAll()
    except CatchableError:
      discard
    let code = procObj.waitForExit()
    procObj.close()
    return SubprocessRunResult(
      exitCode: (if timedOut and code == 0: -1 else: code),
      output: collected,
      timedOut: timedOut,
      launchFailed: false,
      durationMs: elapsedMillis(startMono)
    )

proc runGit*(
  repoOrWorktree: string,
  gitArgs: openArray[string],
  stdinData: string = "",
  timeoutMs: int = 20_000
): SubprocessRunResult =
  var fullArgs = @["-C", repoOrWorktree]
  for a in gitArgs:
    fullArgs.add(a)
  var env = newStringTable(modeCaseSensitive)
  for k in ["PATH", "HOME", "USER", "LANG", "LC_ALL"]:
    let v = getEnv(k)
    if v.len > 0:
      env[k] = v
  env["GIT_TERMINAL_PROMPT"] = "0"
  env["LC_ALL"] = "C"
  runSubprocessArgv(
    executable = "git",
    args = fullArgs,
    workingDir = "",
    stdinData = stdinData,
    env = env,
    usePath = true,
    timeoutMs = timeoutMs
  )

template withWorktreeExclusiveLock*(lockFilePath: string, body: untyped) =
  ## Acquires a non-blocking exclusive advisory POSIX file lock around critical
  ## worktree operations (patch application and validation test execution).
  createDir(parentDir(lockFilePath))
  when defined(posix):
    let lockFd = posix.open(lockFilePath.cstring, O_CREAT or O_RDWR, 0o600)
    if lockFd < 0:
      raise newException(WorktreeLockError, "Failed to open worktree lock file: " & lockFilePath)
    var fl: Tflock
    fl.l_type = cshort(F_WRLCK)
    fl.l_whence = cshort(SEEK_SET)
    fl.l_start = 0
    fl.l_len = 0
    if fcntl(lockFd, F_SETLK, addr fl) < 0:
      discard posix.close(lockFd)
      raise newException(WorktreeLockError, "Worktree is currently locked by another active process: " & lockFilePath)
    try:
      body
    finally:
      fl.l_type = cshort(F_UNLCK)
      discard fcntl(lockFd, F_SETLK, addr fl)
      discard posix.close(lockFd)
  else:
    body

proc worktreeLockPath*(mandate: CodeZeroMandate): string =
  mandate.buildRootPath / "locks" / "worktree_exec.lock"

proc isSubpathOf*(candidatePath: string, rootPath: string): bool =
  let cAbs = normalizedPath(absolutePath(candidatePath))
  let rAbs = normalizedPath(absolutePath(rootPath))
  if cAbs == rAbs:
    return true
  let prefix = if rAbs.endsWith($DirSep): rAbs else: rAbs & $DirSep
  cAbs.startsWith(prefix)

proc rotl32(x: uint32, n: uint32): uint32 {.inline.} =
  (x shl n) or (x shr (32'u32 - n))

proc sha1HexPure(data: string): string =
  ## Pure-Nim FIPS 180-4 SHA-1 hex digest used solely to compare on-disk file bytes
  ## against Git tree/index object IDs without relying on filesystem `mtime`.
  var h0 = 0x67452301'u32
  var h1 = 0xEFCDAB89'u32
  var h2 = 0x98BADCFE'u32
  var h3 = 0x10325476'u32
  var h4 = 0xC3D2E1F0'u32

  let bitLen = uint64(data.len) * 8'u64
  var msg = newSeq[byte](data.len + 1)
  for i in 0 ..< data.len:
    msg[i] = byte(ord(data[i]))
  msg[data.len] = 0x80'u8
  while (msg.len mod 64) != 56:
    msg.add(0'u8)
  for shift in countdown(56, 0, 8):
    msg.add(byte((bitLen shr uint64(shift)) and 0xff'u64))

  var w: array[80, uint32]
  var chunkIdx = 0
  while chunkIdx < msg.len:
    for i in 0 ..< 16:
      let base = chunkIdx + i * 4
      w[i] = (uint32(msg[base]) shl 24) or
             (uint32(msg[base + 1]) shl 16) or
             (uint32(msg[base + 2]) shl 8) or
             uint32(msg[base + 3])
    for i in 16 ..< 80:
      w[i] = rotl32(w[i - 3] xor w[i - 8] xor w[i - 14] xor w[i - 16], 1)

    var a = h0
    var b = h1
    var c = h2
    var d = h3
    var e = h4

    for i in 0 ..< 80:
      var f: uint32
      var k: uint32
      if i < 20:
        f = (b and c) or ((not b) and d)
        k = 0x5A827999'u32
      elif i < 40:
        f = b xor c xor d
        k = 0x6ED9EBA1'u32
      elif i < 60:
        f = (b and c) or (b and d) or (c and d)
        k = 0x8F1BBCDC'u32
      else:
        f = b xor c xor d
        k = 0xCA62C1D6'u32
      let temp = rotl32(a, 5) + f + e + k + w[i]
      e = d
      d = c
      c = rotl32(b, 30)
      b = a
      a = temp

    h0 += a
    h1 += b
    h2 += c
    h3 += d
    h4 += e
    chunkIdx += 64

  result =
    toHex(BiggestInt(h0), 8) &
    toHex(BiggestInt(h1), 8) &
    toHex(BiggestInt(h2), 8) &
    toHex(BiggestInt(h3), 8) &
    toHex(BiggestInt(h4), 8)
  result = result.toLowerAscii()

proc gitBlobSha1Hex(content: string): string =
  let header = "blob " & $content.len & "\0"
  sha1HexPure(header & content)

proc scanWorktreeSymlinks(rootDir: string): seq[string] =
  ## Scans `rootDir` recursively without following symlinks and returns every
  ## symlinked entry (file or directory) relative to `rootDir`.
  var stack = @[""]
  while stack.len > 0:
    let relDir = stack.pop()
    let curDir = if relDir.len == 0: rootDir else: rootDir / relDir
    for kind, fullPath in walkDir(curDir, relative = false, checkDir = false):
      let baseName = extractFilename(fullPath)
      if relDir.len == 0 and baseName == ".git":
        continue
      let relEntry = if relDir.len == 0: baseName else: relDir & "/" & baseName
      if kind in {pcLinkToFile, pcLinkToDir} or symlinkExists(fullPath):
        result.add(relEntry)
      elif kind == pcDir:
        stack.add(relEntry)
  result.sort()

type
  BaseTreeEntry = object
    mode: string
    blobSha1: string
    relPath: string

proc parseLsTreeZ(raw: string): seq[BaseTreeEntry] =
  ## Parses `git ls-tree -r -z <commit>` lines: `<mode> <type> <sha1>\t<path>\0`
  for chunk in raw.split('\0'):
    if chunk.len == 0:
      continue
    let tabIdx = chunk.find('\t')
    if tabIdx <= 0:
      continue
    let meta = chunk[0 ..< tabIdx].splitWhitespace()
    if meta.len < 3:
      continue
    let relPath = normalizeRepoRelPath(chunk[tabIdx + 1 .. ^1])
    result.add(BaseTreeEntry(
      mode: meta[0],
      blobSha1: meta[2].toLowerAscii(),
      relPath: relPath
    ))
  result.sort(proc(a, b: BaseTreeEntry): int = cmp(a.relPath, b.relPath))

proc parseLsFilesStageZ(raw: string): seq[BaseTreeEntry] =
  ## Parses `git ls-files -z --stage` lines: `<mode> <sha1> <stage>\t<path>\0`
  for chunk in raw.split('\0'):
    if chunk.len == 0:
      continue
    let tabIdx = chunk.find('\t')
    if tabIdx <= 0:
      continue
    let meta = chunk[0 ..< tabIdx].splitWhitespace()
    if meta.len < 3:
      continue
    let relPath = normalizeRepoRelPath(chunk[tabIdx + 1 .. ^1])
    result.add(BaseTreeEntry(
      mode: meta[0],
      blobSha1: meta[1].toLowerAscii(),
      relPath: relPath
    ))
  result.sort(proc(a, b: BaseTreeEntry): int = cmp(a.relPath, b.relPath))

proc parseUntrackedFromStatusZ(raw: string): seq[string] =
  ## Extracts untracked (`??`) and ignored (`!!`) entries from
  ## `git status --porcelain=v1 -z --untracked-files=all --ignored`.
  let parts = raw.split('\0')
  var i = 0
  while i < parts.len:
    let rec = parts[i]
    if rec.len < 3:
      inc i
      continue
    let xy = rec[0 .. 1]
    let pathPart = normalizeRepoRelPath(rec[3 .. ^1])
    if xy in ["??", "!!"]:
      if pathPart.len > 0:
        result.add(pathPart)
      inc i
    elif xy[0] in {'R', 'C'} or xy[1] in {'R', 'C'}:
      # Porcelain v1 -z emits a second NUL-terminated path for renames/copies
      inc i, 2
    else:
      inc i
  result.sort()

proc resolveCanonicalGitCommonDir*(path: string): string =
  if not dirExists(path):
    return ""
  let res = runGit(path, ["rev-parse", "--path-format=absolute", "--git-common-dir"])
  if res.launchFailed or res.timedOut or res.exitCode != 0:
    return ""
  let raw = res.output.strip()
  if raw.len == 0 or not dirExists(raw):
    return ""
  try:
    return expandFilename(raw)
  except CatchableError:
    return normalizedPath(raw)

proc computeWorktreeSnapshot*(mandate: CodeZeroMandate): WorktreeSnapshot =
  ## Computes a deterministic cryptographic snapshot of `mandate.worktreePath`:
  ## - Verifies canonical Git repository linkage (`mandate.repoPath`)
  ## - Verifies `HEAD == mandate.baseCommit`
  ## - Verifies zero symlinks, zero untracked/ignored entries, zero git-index drift
  ## - Computes `sourceFingerprint` over `baseCommit` + every tracked file's `(relPath, mode, diskSha256)`
  ## - Classifies modified files strictly against `mandate.modifiableFiles`
  result.baseCommit = mandate.baseCommit.strip().toLowerAscii()
  if not dirExists(mandate.repoPath) or not dirExists(mandate.worktreePath):
    result.status = wasRepoMismatch
    result.reason = "Repository or worktree directory does not exist."
    return

  if symlinkExists(mandate.worktreePath):
    result.status = wasSymlinkDetected
    result.symlinkPaths = @["."]
    result.reason = "Worktree root itself is a symbolic link."
    return

  let expectedCommon = resolveCanonicalGitCommonDir(mandate.repoPath)
  let actualCommon = resolveCanonicalGitCommonDir(mandate.worktreePath)
  if expectedCommon.len == 0 or actualCommon.len == 0 or expectedCommon != actualCommon:
    result.status = wasRepoMismatch
    result.reason = "Worktree git-common-dir ('" & actualCommon & "') does not match repository ('" & expectedCommon & "')."
    return
  result.repoCanonicalPath = expectedCommon

  let headRes = runGit(mandate.worktreePath, ["rev-parse", "--verify", "HEAD^{commit}"])
  if headRes.launchFailed or headRes.timedOut or headRes.exitCode != 0:
    result.status = wasHeadMismatch
    result.reason = "Unable to resolve worktree HEAD commit: " & headRes.output.strip()
    return
  result.headCommit = headRes.output.strip().toLowerAscii()
  if result.headCommit != result.baseCommit:
    result.status = wasHeadMismatch
    result.reason = "Worktree HEAD (" & result.headCommit & ") diverges from baseCommit (" & result.baseCommit & ")."
    return

  let symlinks = scanWorktreeSymlinks(mandate.worktreePath)
  if symlinks.len > 0:
    result.status = wasSymlinkDetected
    result.symlinkPaths = symlinks
    result.reason = "Symbolic link(s) detected inside worktree: " & symlinks.join(", ")
    return

  let baseTreeRes = runGit(mandate.worktreePath, ["ls-tree", "-r", "-z", result.baseCommit])
  let indexRes = runGit(mandate.worktreePath, ["ls-files", "-z", "--stage"])
  let statusRes = runGit(mandate.worktreePath, ["status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignored"])
  if baseTreeRes.exitCode != 0 or indexRes.exitCode != 0 or statusRes.exitCode != 0:
    result.status = wasRepoMismatch
    result.reason = "Failed to inspect Git tree/index/status in worktree."
    return

  let baseEntries = parseLsTreeZ(baseTreeRes.output)
  let indexEntries = parseLsFilesStageZ(indexRes.output)
  let untracked = parseUntrackedFromStatusZ(statusRes.output)
  result.untrackedFiles = untracked

  var modifiableSet = initHashSet[string]()
  for mf in mandate.modifiableFiles:
    modifiableSet.incl(normalizeRepoRelPath(mf))

  var unauthorizedSet = initHashSet[string]()
  var modifiedSet = initHashSet[string]()

  # Detect any staged index drift relative to `baseCommit`
  if baseEntries.len != indexEntries.len:
    for ie in indexEntries:
      unauthorizedSet.incl(ie.relPath)
    for be in baseEntries:
      unauthorizedSet.incl(be.relPath)
  else:
    for idx in 0 ..< baseEntries.len:
      if baseEntries[idx].relPath != indexEntries[idx].relPath or
         baseEntries[idx].mode != indexEntries[idx].mode or
         baseEntries[idx].blobSha1 != indexEntries[idx].blobSha1:
        unauthorizedSet.incl(baseEntries[idx].relPath)
        unauthorizedSet.incl(indexEntries[idx].relPath)

  var fpBuilder = newStringOfCap(baseEntries.len * 128 + 128)
  fpBuilder.add("codezero-source-v1\n")
  fpBuilder.add("baseCommit:" & result.baseCommit & "\n")

  for entry in baseEntries:
    if entry.mode == "120000":
      result.symlinkPaths.add(entry.relPath)
      result.status = wasSymlinkDetected
      result.reason = "Tracked symlink entry in Git tree: " & entry.relPath
      return
    if entry.mode == "160000":
      unauthorizedSet.incl(entry.relPath)

    let fullPath = mandate.worktreePath / entry.relPath
    if symlinkExists(fullPath):
      result.symlinkPaths.add(entry.relPath)
      result.status = wasSymlinkDetected
      result.reason = "Tracked path replaced by symlink: " & entry.relPath
      return

    if not fileExists(fullPath):
      # Tracked file deleted on disk — disallowed in Lot 1 profile even on modifiableFiles!
      modifiedSet.incl(entry.relPath)
      unauthorizedSet.incl(entry.relPath)
      result.trackedFiles.add(TrackedFileDigest(
        relPath: entry.relPath,
        gitMode: entry.mode,
        blobSha256: "MISSING",
        byteLen: -1
      ))
      fpBuilder.add("file:" & entry.relPath & ":" & entry.mode & ":MISSING\n")
      continue

    when defined(posix):
      var st: Stat
      if lstat(fullPath.cstring, st) == 0:
        if not S_ISREG(st.st_mode):
          unauthorizedSet.incl(entry.relPath)
        elif (st.st_mode and 0o111) != 0 and entry.mode == "100644":
          # Executable mode change on disk (`100644 -> 100755`) is out of profile!
          modifiedSet.incl(entry.relPath)
          unauthorizedSet.incl(entry.relPath)

    let diskBytes = readFile(fullPath)
    let diskSha256 = sha256Hex(diskBytes)
    let diskGitSha1 = gitBlobSha1Hex(diskBytes)
    if diskGitSha1 != entry.blobSha1:
      modifiedSet.incl(entry.relPath)
      if entry.relPath notin modifiableSet or entry.mode != "100644" or '\0' in diskBytes:
        unauthorizedSet.incl(entry.relPath)

    result.trackedFiles.add(TrackedFileDigest(
      relPath: entry.relPath,
      gitMode: entry.mode,
      blobSha256: diskSha256,
      byteLen: diskBytes.len
    ))
    fpBuilder.add("file:" & entry.relPath & ":" & entry.mode & ":" & diskSha256 & "\n")

  if untracked.len > 0:
    for u in untracked:
      fpBuilder.add("untracked:" & u & "\n")

  result.sourceFingerprint = sha256Hex(fpBuilder)

  for m in modifiedSet:
    result.modifiedFiles.add(m)
  result.modifiedFiles.sort()

  for u in unauthorizedSet:
    result.unauthorizedFiles.add(u)
  result.unauthorizedFiles.sort()

  if result.unauthorizedFiles.len > 0:
    result.status = wasUnauthorizedModified
    result.reason = "Out-of-scope or unsupported modification(s) detected: " & result.unauthorizedFiles.join(", ")
  elif result.untrackedFiles.len > 0:
    result.status = wasUntrackedPresent
    result.reason = "Untracked or build entry present inside worktree: " & result.untrackedFiles.join(", ")
  elif result.modifiedFiles.len > 0:
    result.status = wasAuthorizedModified
    result.reason = "Authorized modification(s) on: " & result.modifiedFiles.join(", ")
  else:
    result.status = wasCleanAtBase
    result.reason = "Worktree is clean at baseCommit " & result.baseCommit

proc exactGitDiffAgainstBase*(mandate: CodeZeroMandate): string =
  ## Produces the exact unified diff between `mandate.baseCommit` and `mandate.worktreePath`.
  let res = runGit(
    mandate.worktreePath,
    ["-c", "core.quotepath=false", "diff", "--no-ext-diff", "--no-color", mandate.baseCommit, "--"]
  )
  if res.launchFailed or res.timedOut or res.exitCode != 0:
    raise newException(IOError, "Failed to compute exact git diff against baseCommit: " & res.output)
  return res.output

proc prepareDedicatedWorktree*(mandate: CodeZeroMandate): WorktreeSnapshot =
  ## Validates operator repository & `baseCommit`, creates a clean detached Git worktree
  ## at `mandate.worktreePath` (outside `repoPath`, with `buildRootPath` outside `worktreePath`),
  ## and returns its verified initial `WorktreeSnapshot`.
  if not dirExists(mandate.repoPath):
    raise newException(IOError, "Configured repository does not exist: " & mandate.repoPath)

  if isSubpathOf(mandate.worktreePath, mandate.repoPath):
    raise newException(ValueError, "worktreePath must be outside repoPath: " & mandate.worktreePath)
  if isSubpathOf(mandate.buildRootPath, mandate.worktreePath):
    raise newException(ValueError, "buildRootPath must be outside worktreePath so build artifacts never pollute source state.")
  if mandate.runDir.len > 0 and isSubpathOf(mandate.runDir, mandate.worktreePath):
    raise newException(ValueError, "runDir must be outside worktreePath.")

  let revRes = runGit(mandate.repoPath, ["rev-parse", "--verify", mandate.baseCommit.strip() & "^{commit}"])
  if revRes.launchFailed or revRes.timedOut or revRes.exitCode != 0:
    raise newException(ValueError, "Invalid baseCommit '" & mandate.baseCommit & "': " & revRes.output.strip())
  let resolvedBase = revRes.output.strip().toLowerAscii()
  if resolvedBase != mandate.baseCommit.strip().toLowerAscii():
    raise newException(ValueError, "Configured baseCommit ('" & mandate.baseCommit & "') does not match full SHA '" & resolvedBase & "'.")

  createDir(mandate.buildRootPath)
  if mandate.runDir.len > 0:
    createDir(mandate.runDir)

  if not dirExists(mandate.worktreePath):
    createDir(parentDir(mandate.worktreePath))
    let addRes = runGit(
      mandate.repoPath,
      ["worktree", "add", "--detach", "--", mandate.worktreePath, resolvedBase]
    )
    if addRes.launchFailed or addRes.timedOut or addRes.exitCode != 0:
      raise newException(IOError, "git worktree add failed: " & addRes.output.strip())

  result = computeWorktreeSnapshot(mandate)

proc computeExpectedPostPatchFingerprint*(
  mandate: CodeZeroMandate,
  patchBytes: string
): tuple[ok: bool, fingerprint: string, error: string] =
  ## Computes the exact deterministic `sourceFingerprint` that results from applying
  ## `patchBytes` to the current `mandate.worktreePath` state inside an ephemeral
  ## scratch worktree under `mandate.buildRootPath` (never mutating `mandate.worktreePath`!).
  let scratchRoot = mandate.buildRootPath / "scratch_preview_" & $getTime().toUnix() & "_" & $getCurrentProcessId()
  let scratchWt = scratchRoot / "wt"
  createDir(scratchRoot)
  defer:
    discard runGit(mandate.repoPath, ["worktree", "remove", "--force", "--", scratchWt])
    try: removeDir(scratchRoot) except CatchableError: discard

  let addRes = runGit(
    mandate.repoPath,
    ["worktree", "add", "--detach", "--", scratchWt, mandate.baseCommit]
  )
  if addRes.exitCode != 0:
    return (false, "", "Failed to create scratch preview worktree: " & addRes.output.strip())

  # Copy current authorized modified files from real worktree if any exist prior to patch
  for mf in mandate.modifiableFiles:
    let normRel = normalizeRepoRelPath(mf)
    let srcFile = mandate.worktreePath / normRel
    let dstFile = scratchWt / normRel
    if fileExists(srcFile) and fileExists(dstFile):
      writeFile(dstFile, readFile(srcFile))

  let applyRes = runGit(
    scratchWt,
    ["apply", "--whitespace=nowarn", "-"],
    stdinData = patchBytes
  )
  if applyRes.exitCode != 0:
    return (false, "", "Scratch git apply failed: " & applyRes.output.strip())

  var scratchMandate = mandate
  scratchMandate.worktreePath = scratchWt
  let snap = computeWorktreeSnapshot(scratchMandate)
  if snap.status notin {wasCleanAtBase, wasAuthorizedModified}:
    return (false, "", "Post-patch state violates Lot 1 profile: " & snap.reason)
  return (true, snap.sourceFingerprint, "")
