## Optional Git candidate workspaces and create-only publication to an authorized ref.
import std/[algorithm, json, monotimes, os, sets, strtabs, strutils, tables, tempfiles]
import ../utils/platform
when NimAgentPlatformPosix:
  import std/posix
  proc openAt(fd: cint, path: cstring, flags: cint): cint {.importc: "openat", header: "<fcntl.h>".}
  var dirFlag {.importc: "O_DIRECTORY", header: "<fcntl.h>".}: cint
  var noFollow {.importc: "O_NOFOLLOW", header: "<fcntl.h>".}: cint
import ../core/procedure
import ../runtime/journal
import ../storage/backend
import ./[fingerprint, types, cgroup_limits, windows_bundle]
export windows_bundle
when NimAgentPlatformWindows:
  import ./[windows_snapshot, windows_process]

type
  CandidateWorkspace* = ref object
    repo, root, base, objects, target, identity, repoIdentity: string
    edits, additions, removals, requiredChecks: seq[string]
  CandidateSandboxLease* = object
    name*, parent*, parentIdentity*, leafIdentity*: string
  CandidateOracle* = proc(workspace: string): bool {.closure.}
  CandidateVerification* = object
    passed*: bool
    oracleRejected*: bool ## A negative oracle verdict on an unchanged, verified snapshot.
    revision*, reason*, eventId*: string
  PublicationReceipt* = object
    published*, reconciliationRequired*: bool
    reason*, commit*, actionId*: string
  CandidateSnapshot = object
    tree: string
    changes: JsonNode
  GitEntry = tuple[mode, blob: string]

const
  MaxEntries = 8192
  MaxFileBytes = 16 * 1024 * 1024
  MaxTotalBytes = 128 * 1024 * 1024
  PublicationPrefix = "refs/nimagent/candidates/"

proc require(ok: bool, reason: string) =
  if not ok: raise newException(ValueError, reason)

proc git(dir: string, args: openArray[string], input = "", index = "",
    outputLimit = 2 * 1024 * 1024): string =
  var env = newStringTable(modeCaseSensitive)
  env["PATH"] = getEnv("PATH")
  env["LC_ALL"] = "C"
  env["GIT_CONFIG_NOSYSTEM"] = "1"
  var hooksPath = "/dev/null"
  when NimAgentPlatformWindows:
    # Empty real config and hooks directory, not a POSIX device path.
    let configDir=createTempDir("nimagent-git-config-","")
    defer: removeDir(configDir)
    let emptyConfig=configDir/"config"
    writeFile(emptyConfig,"")
    hooksPath=configDir/"hooks"
    createDir(hooksPath)
    env["GIT_CONFIG_GLOBAL"]=emptyConfig
    for key in ["SystemRoot","WINDIR","TEMP","TMP"]:
      let value=getEnv(key)
      if value.len>0: env[key]=value
  else:
    env["GIT_CONFIG_GLOBAL"] = "/dev/null"
  env["GIT_TERMINAL_PROMPT"] = "0"
  env["GIT_NO_REPLACE_OBJECTS"] = "1"
  env["GIT_ALLOW_PROTOCOL"] = "file"
  if index.len > 0: env["GIT_INDEX_FILE"] = index
  let run = runSubprocessArgv("git", @["-c", "core.hooksPath=" & hooksPath,
    "-c","core.autocrlf=false","-c","core.safecrlf=false","-c","core.protectNTFS=true",
    "-c", "core.fsync=all", "-c", "user.name=NimAgent", "-c",
    "user.email=candidate@localhost", "-C", dir] & @args, stdinData = input,
    env = env, separateOutput = true, maxOutputBytes = outputLimit)
  if run.exitCode != 0 or run.launchFailed or run.timedOut or run.outputLimitExceeded or
      run.groupUnconfirmed or run.cancelled:
    raise newException(IOError, "Candidate Git operation failed: " & run.launchError & " " & run.stderr.strip())
  result = run.stdout

proc validOid(id: string): bool =
  id.len in [40, 64] and id.allCharsInSet({'a'..'f', '0'..'9'})

proc checkPath(path: string) =
  require(not hasUnsafeRepoRelSegments(path) and normalizeRepoRelPath(path) == path and
    path.len < 4096 and '\t' notin path and '\\' notin path, "Unsupported repository path")
  for part in path.split('/'):
    require(part.len > 0 and part != "." and part.toLowerAscii != ".git",
      "Unsupported path segment")
  when NimAgentPlatformWindows:
    validateWindowsSeeds(@[WindowsSeedFile(path:path)],0)

proc repositoryIdentity(repo: string): string =
  let common = git(repo, ["rev-parse", "--path-format=absolute", "--git-common-dir"]).strip()
  let dir = expandFilename(common)
  result = dir & "|" & $getFileInfo(dir).id

proc describe(repository, baseCommit, workspace: string, modifiableFiles, addableFiles,
    removableFiles: seq[string], publishRef: string, requiredChecks: seq[string]): CandidateWorkspace =
  require(validOid(baseCommit), "An exact Git commit ID is required")
  let repo = expandFilename(repository)
  let root = expandFilename(parentDir(absolutePath(workspace))) / lastPathPart(workspace)
  require(not isSubpathOf(root, repo) and not isSubpathOf(repo, root),
    "Candidate and destination must be independent directories")
  when NimAgentPlatformWindows:
    let physicalRepo=windowsFinalPath(repo)
    let physicalParent=windowsFinalPath(root.parentDir)
    require(not windowsPathWithin(physicalParent,physicalRepo),
      "Windows candidate parent must be independent of destination")
    # New root may not exist yet; compare the actual parent plus basename.
    let physicalRoot=physicalParent / lastPathPart(root)
    let physicalObjects=physicalParent / (lastPathPart(root) & ".candidate-objects")
    require(not windowsPathWithin(physicalRepo,physicalRoot) and
      not windowsPathWithin(physicalRepo,physicalObjects),
      "Windows destination overlaps candidate or object store")
  if publishRef.len > 0:
    require(publishRef.startsWith(PublicationPrefix), "Publication requires a candidate ref")
    discard git(repo, ["check-ref-format", publishRef])
  for path in modifiableFiles & addableFiles & removableFiles: checkPath(path)
  let repoId = repositoryIdentity(repo)
  let key = sha256Hex($(%*[repo, repoId, root, baseCommit, publishRef,
    modifiableFiles, addableFiles, removableFiles, requiredChecks]))
  result = CandidateWorkspace(repo: repo, root: root, base: baseCommit,
    objects: root & ".candidate-objects", target: publishRef, identity: key,
    edits: modifiableFiles, additions: addableFiles, removals: removableFiles,
    requiredChecks: requiredChecks, repoIdentity: repoId)

proc validateIdentity(c: CandidateWorkspace) =
  require(c.repoIdentity == repositoryIdentity(c.repo), "Destination repository identity changed")
  when NimAgentPlatformWindows:
    checkWindowsSnapshotDir(c.objects)
    checkWindowsSnapshotDir(c.root)
  require(readFile(c.objects / "nimagent-candidate-id") == c.identity,
    "Candidate identity or host policy changed")

proc checkJournalOwner(c: CandidateWorkspace, j: ExecutionJournal, claim: bool) =
  # Bind once even if a restarted host accidentally opens an unrelated session.
  # The immutable metadata ref records ownership; action state lives in the journal.
  const ownerRef = "refs/nimagent/session-owner"
  var scope = j.sessionId
  if j.storage != nil and j.storage of FileStorageBackend:
    let directory = expandFilename(FileStorageBackend(j.storage).sessionDir)
    scope.add("\0" & directory & "\0" & $getFileInfo(directory).id)
  let owner = git(c.objects, ["hash-object", "-w", "--stdin"], sha256Hex(scope)).strip()
  if claim and git(c.objects, ["for-each-ref", "--format=%(objectname)", ownerRef]).strip().len == 0:
    try:
      discard git(c.objects, ["update-ref", "--no-deref", ownerRef, owner, repeat('0', owner.len)])
    except IOError:
      discard  # A concurrent claimant may have established the same owner.
  require(git(c.objects, ["for-each-ref", "--format=%(objectname)", ownerRef]).strip() == owner,
    "The candidate is bound to another execution journal")

proc workspace*(candidate: CandidateWorkspace): string = candidate.root
proc baseCommit*(candidate: CandidateWorkspace): string = candidate.base

proc candidateExecutionLockPath*(c: CandidateWorkspace): string =
  c.objects/"nimagent-execution.lock"

proc pendingCandidateSandbox*(c: CandidateWorkspace, journal: ExecutionJournal): CandidateSandboxLease =
  ## Journal is the single source of lifecycle state; only one leaf per candidate.
  for ev in journal.events:
    let a = ev.attributes
    if ev.kind != jekPolicyDecision or a{"candidate"}.getStr != c.identity or
        a{"sandboxLeasePhase"}.getStr.len == 0: continue
    let name = a{"sandboxLeaseName"}.getStr
    case a{"sandboxLeasePhase"}.getStr
    of "reserved":
      require(result.name.len == 0 and name.len > 0,"Overlapping candidate sandbox leases")
      result = CandidateSandboxLease(name:name,parent:a{"parent"}.getStr,
        parentIdentity:a{"parentIdentity"}.getStr)
    of "bound":
      require(result.name.len > 0 and result.name == name and result.leafIdentity.len == 0 and
        a{"leafIdentity"}.getStr.len > 0,"Invalid candidate sandbox binding")
      result.leafIdentity = a{"leafIdentity"}.getStr
    of "closed":
      require(result.name.len > 0 and result.name == name,"Invalid candidate sandbox closure")
      result = CandidateSandboxLease()
    else: raise newException(ValueError,"Unknown candidate sandbox lease phase")

proc recordSandboxLease(c: CandidateWorkspace,journal: ExecutionJournal,
    lease: CandidateSandboxLease,phase: string) =
  discard journal.emitEvent(jekPolicyDecision,message="candidate sandbox " & phase,
    attributes= %*{"candidate":c.identity,"sandboxLeasePhase":phase,
      "sandboxLeaseName":lease.name,"parent":lease.parent,
      "parentIdentity":lease.parentIdentity,"leafIdentity":lease.leafIdentity})

proc reserveCandidateSandbox*(c: CandidateWorkspace,journal: ExecutionJournal,
    limits: CgroupLimits): CandidateSandboxLease =
  ## Host-only; caller holds candidateExecutionLockPath for the entire invocation.
  require(c.pendingCandidateSandbox(journal).name.len == 0,
    "Recover outstanding sandbox lease before executing")
  result = CandidateSandboxLease(
    name:"nimagent-" & sha256Hex(c.identity & "|" & journal.sessionId & "|" &
      $getCurrentProcessId() & "|" & $getMonoTime().ticks & "|" & $journal.events.len),
    parent:limits.parent,parentIdentity:cgroupParentIdentity(limits))
  c.recordSandboxLease(journal,result,"reserved")

proc bindCandidateSandbox*(c: CandidateWorkspace,journal: ExecutionJournal,
    lease: var CandidateSandboxLease,group: CgroupLease) =
  require(group != nil and group.path == lease.parent/lease.name,
    "Unexpected candidate sandbox leaf")
  require(cgroupParentIdentity(CgroupLimits(parent:lease.parent)) == lease.parentIdentity,
    "Candidate sandbox parent identity changed")
  lease.leafIdentity = $getFileInfo(group.path,followSymlink=false).id
  c.recordSandboxLease(journal,lease,"bound")

proc finishCandidateSandbox*(c: CandidateWorkspace,journal: ExecutionJournal,
    lease: CandidateSandboxLease) =
  ## Only after kernel-observed teardown or an independently absent leaf.
  c.recordSandboxLease(journal,lease,"closed")

proc claimCandidateExecution*(c: CandidateWorkspace, journal: ExecutionJournal) =
  ## Host-only admission before exposing a writable candidate to a sandbox.
  ## Use the existing ownership ref; no parallel mission journal.
  require(c != nil and journal != nil and journal.storage != nil and
    journal.storage.isDurable and not journal.storage.closed and
    journal.storage.syncPolicy == sspFsync,
    "Candidate execution requires an open fsync-backed journal")
  require(journal.indeterminateActions().len == 0,
    "Reconcile pending effects before binding a candidate executor")
  c.validateIdentity()
  require(c.pendingCandidateSandbox(journal).name.len == 0,
    "Recover outstanding sandbox lease before binding a candidate executor")
  require(dirExists(c.root) and expandFilename(c.root) == c.root and
    not symlinkExists(c.root) and dirExists(c.root/".git") and
    not symlinkExists(c.root/".git"), "Candidate checkout identity unavailable")
  # Reject a symlinked root or Git directory; .git is never mounted writable.
  c.checkJournalOwner(journal, claim = true)

proc checkCandidateExecution*(c: CandidateWorkspace, journal: ExecutionJournal) =
  ## Called within a journalled invocation: its own intent is already pending.
  require(c != nil and journal != nil and journal.storage != nil and
    not journal.storage.closed and journal.storage.syncPolicy == sspFsync,
    "Candidate execution journal unavailable")
  c.validateIdentity()
  c.checkJournalOwner(journal, claim = false)

proc recoverCandidateSandbox*(c: CandidateWorkspace,journal: ExecutionJournal): bool =
  ## Host-only. No action reconciliation, publication or command replay.
  c.checkCandidateExecution(journal)
  withWorktreeExclusiveLock(c.candidateExecutionLockPath):
    let lease = c.pendingCandidateSandbox(journal)
    if lease.name.len == 0: return true
    if not recoverCgroupLeaf(CgroupLimits(parent:lease.parent),lease.name,
        lease.parentIdentity,lease.leafIdentity):
      return false
    c.finishCandidateSandbox(journal,lease)
    return true

proc baseTree(c: CandidateWorkspace): Table[string, GitEntry] =
  let listing = git(c.objects, ["ls-tree", "-rz", c.base])
  for item in listing.split('\0'):
    if item.len == 0: continue
    let fields = item.split('\t', maxsplit = 1)
    require(fields.len == 2, "Invalid Git tree")
    let header = fields[0].split(' ')
    checkPath(fields[1])
    require(header.len == 3 and header[0] in ["100644", "100755"] and
      header[1] == "blob" and validOid(header[2]), "Unsupported Git entry: " & fields[1])
    result[fields[1]] = (header[0], header[2])
    require(result.len <= MaxEntries, "Candidate file count exceeded")
  when NimAgentPlatformWindows:
    var names:seq[WindowsSeedFile]
    for path in result.keys: names.add(WindowsSeedFile(path:path))
    validateWindowsSeeds(names,0)

proc readBounded(root, rel: string, maxBytes: int): tuple[data, mode: string] =
  when NimAgentPlatformWindows:
    return (readWindowsSnapshotFile(root,rel,maxBytes),"100644")
  var file: File
  when NimAgentPlatformPosix:
    # Resolve each component relative to a directory descriptor and refuse links.
    let flags = O_RDONLY or O_CLOEXEC or noFollow
    var dir = posix.open(root.cstring, flags or dirFlag)
    require(dir >= 0, "Cannot open candidate directory")
    var fd: cint
    try:
      let parts = rel.split('/')
      for i in 0 ..< parts.high:
        let next = openAt(dir, parts[i].cstring, flags or dirFlag)
        require(next >= 0, "Unsafe ancestor of " & rel)
        discard posix.close(dir)
        dir = next
      fd = openAt(dir, parts[^1].cstring, flags or O_NONBLOCK)
    finally:
      discard posix.close(dir)
    require(fd >= 0, "Cannot open candidate file: " & rel)
    if not open(file, FileHandle(fd), fmRead):
      discard posix.close(fd)
      raise newException(IOError, "Cannot read candidate file")
    var stat: Stat
    if fstat(fd, stat) != 0 or not S_ISREG(stat.st_mode) or (stat.st_mode and 0o7000) != 0:
      close(file)
      raise newException(ValueError, "Special file or mode: " & rel)
  else:
    let path = root / rel
    if symlinkExists(path) or not open(file, path): raise newException(IOError, "Unsafe file: " & rel)
  defer: close(file)
  let info = getFileInfo(file)
  require(info.kind == pcFile and not info.isSpecial and info.linkCount == 1,
    "Only independent regular files may be published: " & rel)
  require(info.size in 0'i64 .. int64(maxBytes), "Candidate byte limit exceeded")
  result.mode = if (info.permissions * {fpUserExec, fpGroupExec, fpOthersExec}).len > 0:
      "100755" else: "100644"
  result.data = newString(info.size.int)
  if result.data.len > 0:
    require(file.readBuffer(addr result.data[0], result.data.len) == result.data.len,
      "File shrank during snapshot: " & rel)
  var extra: char
  require(file.readBuffer(addr extra, 1) == 0, "File grew during snapshot: " & rel)

proc readWorkspaceBinary*(root, relativePath: string, maxBytes: int): string =
  ## Host-only bounded read, using the existing native snapshot-file reader.
  ## The caller fixes the root and supplies any narrower file authorization.
  ## Not an OS sandbox; root and its parent directories are host-owned.
  when NimAgentPlatformPosix or NimAgentPlatformWindows:
    require(root.isAbsolute and dirExists(root) and not symlinkExists(root),
      "An existing host-owned absolute workspace is required")
    require(maxBytes in 1..MaxFileBytes, "Invalid workspace binary byte bound")
    checkPath(relativePath)
    for part in relativePath.split('/'):
      require(not part.startsWith("."), "Hidden source paths are not permitted")
    return readBounded(root, relativePath, maxBytes).data
  else:
    raise newException(ValueError, "Native workspace binary reader unavailable")

proc snapshot(c: CandidateWorkspace, root: string, projectInto = ""): CandidateSnapshot =
  ## Assemble Git objects from actual disk bytes, without using the candidate index,
  ## clean/smudge filters, .gitignore or executable configuration from the checkout.
  let original = c.baseTree()
  var actual = initOrderedTable[string, GitEntry]()
  var visited, total = 0
  var pending = @[""]
  require(dirExists(root) and not symlinkExists(root), "Candidate directory unavailable")
  while pending.len > 0:
    let parent = pending.pop()
    when NimAgentPlatformWindows:
      checkWindowsSnapshotDir(root/parent)
    var entriesInDirectory = 0
    for kind, path in walkDir(root / parent, relative = true, checkDir = true):
      if parent == "" and path == ".git": continue
      inc entriesInDirectory
      let rel = if parent == "": path else: parent & "/" & path
      checkPath(rel)
      inc visited
      require(visited <= MaxEntries, "Candidate entry count exceeded")
      case kind
      of pcDir:
        when NimAgentPlatformWindows:
          checkWindowsSnapshotDir(root/rel)
        if projectInto.len > 0:
          let projected = projectInto / rel
          createDir(projected)
          setFilePermissions(projected, {fpUserRead, fpUserWrite, fpUserExec, fpGroupRead,
            fpGroupExec, fpOthersRead, fpOthersExec})
        pending.add(rel)
      of pcFile:
        let (bytes, diskMode) = readBounded(root, rel, min(MaxFileBytes, MaxTotalBytes - total))
        let mode = when NimAgentPlatformWindows:
            (if rel in original: original[rel].mode else: "100644")
          else: diskMode
        if rel in original:
          require(mode == original[rel].mode, "Git mode changed: " & rel)
        else:
          require(rel in c.additions and mode == "100644", "Addition outside mandate: " & rel)
        total += bytes.len
        if projectInto.len > 0:
          let destination = projectInto / rel
          createDir(destination.parentDir)
          writeFile(destination, bytes)
          var permissions = {fpUserRead, fpUserWrite, fpGroupRead, fpOthersRead}
          if mode == "100755": permissions = permissions + {fpUserExec, fpGroupExec, fpOthersExec}
          setFilePermissions(destination, permissions)
        let blob = git(c.objects, ["hash-object", "--no-filters", "-w", "--stdin"], bytes).strip()
        require(validOid(blob), "Git returned an invalid blob ID")
        if rel in original and blob != original[rel].blob:
          require(rel in c.edits, "Modification outside mandate: " & rel)
        actual[rel] = (mode, blob)
      else:
        require(false, "Symbolic links are outside the candidate profile: " & rel)
    require(parent == "" or entriesInDirectory > 0, "Empty directory outside Git tree: " & parent)
  when NimAgentPlatformWindows:
    var names:seq[WindowsSeedFile]
    for path in actual.keys: names.add(WindowsSeedFile(path:path))
    validateWindowsSeeds(names,0)
  var paths = initHashSet[string]()
  for path in original.keys: paths.incl(path)
  for path in actual.keys: paths.incl(path)
  var sorted: seq[string]
  for path in paths: sorted.add(path)
  sorted.sort()
  result.changes = newJArray()
  var records = ""
  for path in sorted:
    let oldEntry = original.getOrDefault(path)
    let newEntry = actual.getOrDefault(path)
    if newEntry.mode.len == 0:
      require(path in c.removals, "Removal outside mandate: " & path)
    else:
      records.add(newEntry.mode & " " & newEntry.blob & "\t" & path & '\0')
    if oldEntry != newEntry:
      result.changes.add(%*{"path":path, "oldMode":oldEntry.mode, "newMode":newEntry.mode,
        "oldBlob":oldEntry.blob, "newBlob":newEntry.blob})
  let scratch = createTempDir("index-", "", c.objects)
  try:
    let index = scratch / "index"
    discard git(c.objects, ["read-tree", "--empty"], index = index)
    if records.len > 0:
      discard git(c.objects, ["update-index", "-z", "--index-info"], records, index)
    result.tree = git(c.objects, ["write-tree"], index = index).strip()
    require(validOid(result.tree), "Git returned an invalid tree")
  finally:
    removeDir(scratch)

proc prepareCandidate*(repository, baseCommit, workspace: string, modifiableFiles: seq[string],
    addableFiles: seq[string] = @[], removableFiles: seq[string] = @[],
    publishRef = "", requiredChecks: seq[string] = @[]): CandidateWorkspace =
  result = describe(repository, baseCommit, workspace, modifiableFiles, addableFiles,
    removableFiles, publishRef, requiredChecks)
  let c = result
  require(not (fileExists(c.root) or dirExists(c.root) or symlinkExists(c.root) or
    fileExists(c.objects) or dirExists(c.objects) or symlinkExists(c.objects)),
    "Candidate paths must be new")
  require(git(c.repo, ["rev-parse", "--verify", baseCommit & "^{commit}"]).strip() == baseCommit,
    "Candidate base is unavailable")
  discard git(c.root.parentDir, ["clone", "--quiet", "--bare", "--no-local",
    "--", c.repo, c.objects])
  writeFile(c.objects / "nimagent-candidate-id", c.identity)
  discard c.baseTree()
  discard git(c.root.parentDir, ["clone", "--quiet", "--local", "--no-hardlinks",
    "--no-checkout", "--", c.objects, c.root])
  when NimAgentPlatformWindows:
    # Materialize exact Git blob bytes instead of checkout filters/eol
    # transformations. Index/HEAD remain compatible with trusted oracles.
    discard git(c.root,["update-ref","--no-deref","HEAD",c.base])
    discard git(c.root,["read-tree",c.base])
    var total=0
    for path,entry in c.baseTree():
      let bytes=git(c.objects,["cat-file","blob",entry.blob], outputLimit=MaxFileBytes+1)
      require(bytes.len<=MaxFileBytes and bytes.len<=MaxTotalBytes-total,
        "Candidate base exceeds byte limit")
      total+=bytes.len
      let dest=c.root/path
      createDir(dest.parentDir)
      writeFile(dest,bytes)
  else:
    discard git(c.root, ["checkout", "--quiet", "--detach", c.base])
  require(c.snapshot(c.root).tree == git(c.objects, ["rev-parse", c.base & "^{tree}"]).strip(),
    "Initial candidate differs from its base")

proc reopenCandidate*(repository, baseCommit, workspace: string, modifiableFiles: seq[string],
    addableFiles: seq[string] = @[], removableFiles: seq[string] = @[],
    publishRef = "", requiredChecks: seq[string] = @[]): CandidateWorkspace =
  result = describe(repository, baseCommit, workspace, modifiableFiles, addableFiles,
    removableFiles, publishRef, requiredChecks)
  require(dirExists(result.objects) and dirExists(result.root), "Candidate state unavailable")
  result.validateIdentity()

proc verifyCandidateUnlocked(c: CandidateWorkspace, journal: ExecutionJournal, name: string,
    verify: CandidateOracle): CandidateVerification =
  require(journal != nil and name.strip().len > 0 and verify != nil, "Named verifier required")
  var manifest = newJArray()
  try:
    c.validateIdentity()
    require(journal.indeterminateActions().len == 0,
      "Reconcile pending effects before verifying a candidate")
    require(c.pendingCandidateSandbox(journal).name.len == 0,
      "Recover outstanding sandbox lease before verifying a candidate")
    c.checkJournalOwner(journal, claim = true)
    # Materialize the exact inputs once. A verifier cannot observe a transient
    # concurrent mutation followed by restoration in the writable candidate.
    let verificationDir = createTempDir("verification-", "", c.objects.parentDir)
    defer: removeDir(verificationDir)
    let projection = verificationDir / "workspace"
    discard git(verificationDir, ["clone", "--quiet", "--local", "--no-hardlinks",
      "--no-checkout", "--", c.objects, projection])
    discard git(projection, ["update-ref", "--no-deref", "HEAD", c.base])
    discard git(projection, ["read-tree", c.base])
    setFilePermissions(projection, {fpUserRead, fpUserWrite, fpUserExec, fpGroupRead,
      fpGroupExec, fpOthersRead, fpOthersExec})
    let before = c.snapshot(c.root, projection)
    result.revision = before.tree
    manifest = before.changes
    let accepted = verify(projection)
    if c.snapshot(projection).tree != before.tree or c.snapshot(c.root).tree != before.tree:
      result.reason = "Candidate changed during verification"
    elif not accepted:
      result.oracleRejected = true
      result.reason = "Verifier rejected the candidate"
    else:
      result.passed = true
  except CatchableError as error:
    result.reason = error.msg
  let event = journal.emitEvent(jekStepVerified, message = "candidate verification",
    attributes = %*{"candidate":c.identity, "base":c.base, "name":name,
      "tree":result.revision, "passed":result.passed, "oracleRejected":result.oracleRejected,
      "reason":result.reason, "changes":manifest})
  result.eventId = event.eventId

proc verifyCandidate*(c: CandidateWorkspace, journal: ExecutionJournal, name: string,
    verify: CandidateOracle): CandidateVerification =
  withWorktreeExclusiveLock(c.candidateExecutionLockPath):
    return verifyCandidateUnlocked(c,journal,name,verify)

proc publicationAction(c: CandidateWorkspace): string =
  "publish_" & c.identity

proc observedCommit(c: CandidateWorkspace): string =
  for row in git(c.repo, ["for-each-ref", "--format=%(refname) %(objectname)", c.target]).splitLines():
    let fields = row.split(' ')
    if fields.len == 2 and fields[0] == c.target: return fields[1]

proc previousPublication(c: CandidateWorkspace, journal: ExecutionJournal): PublicationReceipt =
  c.validateIdentity()
  c.checkJournalOwner(journal, claim = false)
  result.actionId = c.publicationAction()
  for ev in journal.events:
    if ev.sessionId != journal.sessionId or ev.actionId != result.actionId: continue
    case ev.kind
    of jekToolStarted:
      result.commit = ev.attributes{"commit"}.getStr()
      result.reconciliationRequired = true
      result.reason = "Unresolved publication intent"
    of jekToolCompleted, jekActionReconciled:
      result.published = true
      result.reconciliationRequired = false
      result.reason = "Previously published"
    else: discard
  if result.reconciliationRequired and validOid(result.commit) and c.observedCommit() == result.commit:
    journal.markActionReconciled(result.actionId, "Destination ref matches journalled commit")
    result.reconciliationRequired = false
    result.published = true
    result.reason = "Publication confirmed by destination ref"

proc recoverPublication*(c: CandidateWorkspace, journal: ExecutionJournal): PublicationReceipt =
  ## Read the destination to settle a durable intent. Never mutates a Git ref.
  require(journal != nil and c.target.len > 0, "Candidate destination and journal required")
  result = previousPublication(c, journal)

proc publishCandidateUnlocked(c: CandidateWorkspace, journal: ExecutionJournal,
    proof: CandidateVerification): PublicationReceipt =
  ## The sole external effect is a create-only Git ref transaction. Objects may
  ## be transferred before the transaction and remain unreachable on failure.
  if journal == nil or journal.storage == nil or not journal.storage.isDurable or
      journal.storage.syncPolicy != sspFsync or journal.storage.closed:
    return PublicationReceipt(reason: "Publication requires an open fsync-backed execution journal")
  if c.target.len == 0:
    return PublicationReceipt(reason: "No publication destination authorized")
  var intent = false
  try:
    result = previousPublication(c, journal)
    if result.published or result.reconciliationRequired: return
    require(journal.indeterminateActions().len == 0,
      "Reconcile pending effects before publishing a candidate")
    require(c.pendingCandidateSandbox(journal).name.len == 0,
      "Recover outstanding sandbox lease before publishing a candidate")
    var checks = initTable[string, JournalEvent]()
    var latest: JournalEvent
    for ev in journal.events:
      if ev.sessionId == journal.sessionId and ev.kind == jekStepVerified and
          ev.attributes{"candidate"}.getStr == c.identity:
        latest = ev
        checks[ev.attributes{"name"}.getStr] = ev
    for name in c.requiredChecks:
      require(name in checks and checks[name].attributes{"passed"}.getBool() and
        checks[name].attributes{"tree"}.getStr() == proof.revision, "Missing successful check: " & name)
    require(proof.passed and proof.eventId.len > 0 and latest.eventId == proof.eventId and
      latest.attributes{"passed"}.getBool() and latest.attributes{"tree"}.getStr() == proof.revision,
      "Current successful verification from this candidate and session required")
    let snapshot = c.snapshot(c.root)
    require(snapshot.tree == proof.revision, "Candidate changed since verification")
    require(snapshot.changes.len > 0, "Empty publication")
    require(c.observedCommit().len == 0, "Destination ref already exists")
    require(git(c.repo, ["rev-parse", "--verify", "HEAD^{commit}"]).strip() == c.base,
      "Destination base changed")
    let message = "NimAgent candidate " & c.identity & "\nverification " & proof.eventId &
      "\nsession " & journal.sessionId & "\n"
    result.commit = git(c.objects, ["commit-tree", snapshot.tree, "-p", c.base], message).strip()
    require(validOid(result.commit), "Invalid candidate commit")
    discard git(c.repo, ["fetch", "--no-tags", "--no-write-fetch-head", "--no-auto-maintenance",
      "--", c.objects, result.commit])
    require(git(c.repo, ["rev-parse", result.commit & "^{tree}"]).strip() == snapshot.tree,
      "Transferred tree differs")
    result.actionId = c.publicationAction()
    let attrs = %*{"toolName":"candidatePublication", "candidate":c.identity,
      "base":c.base, "target":c.target, "commit":result.commit, "tree":snapshot.tree,
      "verification":proof.eventId}
    intent = true
    journal.emitEvent(jekToolStarted, actionId = result.actionId,
      message = "Publish verified candidate", attributes = attrs)
    discard git(c.repo, ["update-ref", "--stdin"],
      "start\nverify HEAD " & c.base & "\noption no-deref\ncreate " & c.target & " " & result.commit &
      "\nprepare\ncommit\n")
    require(c.observedCommit() == result.commit, "Destination ref differs after transaction")
    journal.emitEvent(jekToolCompleted, actionId = result.actionId,
      message = "Candidate ref created", attributes = attrs)
    result.published = true
    result.reason = "Published"
  except CatchableError as error:
    result.reconciliationRequired = intent
    result.reason = error.msg
    if not intent:
      journal.emitEvent(jekPolicyDecision, message = "Candidate publication refused",
        attributes = %*{"candidate":c.identity, "target":c.target, "verification":proof.eventId,
          "reason":result.reason})

proc publishCandidate*(c: CandidateWorkspace, journal: ExecutionJournal,
    proof: CandidateVerification): PublicationReceipt =
  withWorktreeExclusiveLock(c.candidateExecutionLockPath):
    return publishCandidateUnlocked(c,journal,proof)

proc candidateWindowsSeeds*(c:CandidateWorkspace):WindowsCandidateBundle =
  ## Base bytes only, not the mutable candidate checkout. Host explicitly
  ## chooses which full repository tree may be sent to a Windows workspace.
  c.validateIdentity()
  result.baseCommit=c.base
  var total=0
  for path,entry in c.baseTree():
    validateWindowsSeeds(@[WindowsSeedFile(path:path)],0)
    let bytes=git(c.objects,["cat-file","blob",entry.blob], outputLimit=MaxFileBytes+1)
    require(bytes.len<=WindowsBundleMaxBytes-total,"Windows seed tree exceeds byte bound")
    total+=bytes.len
    result.files.add(WindowsSeedFile(path:path,content:bytes))
  validateWindowsBundle(result)

proc prepareCandidateFromWindowsBundle*(repository,baseCommit,workspace:string,
    modifiableFiles:seq[string],encoded,expectedDigest:string,
    addableFiles:seq[string]= @[],removableFiles:seq[string]= @[],
    publishRef="",requiredChecks:seq[string]= @[]):CandidateWorkspace =
  ## Host-side import into a NEW independent candidate on POSIX or Windows.
  ## The bundle has no authority over the target or mandate.
  when not (NimAgentPlatformPosix or NimAgentPlatformWindows):
    raise newException(ValueError,"Windows bundle publication requires a supported native host")
  else:
    let bundle=decodeWindowsBundle(encoded,expectedDigest)
    require(bundle.baseCommit==baseCommit,"Windows bundle base differs from host mandate")
    result=prepareCandidate(repository,baseCommit,workspace,modifiableFiles,
      addableFiles,removableFiles,publishRef,requiredChecks)
    let c=result
    let original=c.baseTree()
    var baseline:seq[WindowsSeedFile]
    for path in original.keys: baseline.add(WindowsSeedFile(path:path))
    validateWindowsSeeds(baseline,0)
    var actual=initTable[string,string]()
    for file in bundle.files:
      actual[file.path]=file.content
      if file.path in original:
        let blob=git(c.objects,["hash-object","--no-filters","--stdin"],file.content).strip()
        require(blob==original[file.path].blob or file.path in c.edits,
          "Windows bundle modification outside mandate: " & file.path)
      else:
        require(file.path in c.additions,"Windows bundle addition outside mandate: " & file.path)
    for path in original.keys:
      require(path in actual or path in c.removals,"Windows bundle removal outside mandate: " & path)
    # All mandate checks complete before changing the fresh candidate.
    var dirs=initHashSet[string]()
    for path in original.keys:
      if path notin actual:
        removeFile(c.root/path)
        var parent=parentDir(path)
        while parent.len>0 and parent!=".":
          dirs.incl(parent)
          parent=parentDir(parent)
    var ordered:seq[string]
    for dir in dirs: ordered.add(dir)
    ordered.sort(proc(a,b:string):int = cmp(b.len,a.len))
    for dir in ordered:
      if dirExists(c.root/dir):
        var empty=true
        for kind,path in walkDir(c.root/dir,checkDir=true):
          empty=false
          break
        if empty: removeDir(c.root/dir)
    for file in bundle.files:
      let dest=c.root/file.path
      createDir(dest.parentDir)
      writeFile(dest,file.content)
      # Windows has no POSIX executable mode. Preserve trusted base mode,
      # never accept a mode from the bundle; new files are non-executable.
      var perms={fpUserRead,fpUserWrite,fpGroupRead,fpOthersRead}
      if file.path in original and original[file.path].mode=="100755":
        perms=perms+{fpUserExec,fpGroupExec,fpOthersExec}
      setFilePermissions(dest,perms)
    discard c.snapshot(c.root)
