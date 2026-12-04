import std/[json, os, strutils, tempfiles, unittest]
import nimagent/workspace/candidate
import nimagent/runtime/journal
import nimagent/storage/backend
import nimagent/workspace/fingerprint
import nimagent/utils/platform
when NimAgentPlatformWindows:
  import nimagent/workspace/windows_snapshot

const target = "refs/nimagent/candidates/approved"

proc checked(dir: string, args: openArray[string]): string =
  let r = runGit(dir, args)
  doAssert r.exitCode == 0 and not r.timedOut and not r.launchFailed, r.output
  r.output.strip()

proc init(dir: string): string =
  createDir(dir)
  discard checked(dir, ["init", "--quiet"])
  discard checked(dir, ["config","core.autocrlf","false"])
  writeFile(dir/"source", "before")
  writeFile(dir/"remove", "discard")
  writeFile(dir/".gitignore", "*.build\n")
  discard checked(dir, ["add", "."])
  discard checked(dir, ["-c", "user.name=test", "-c", "user.email=test@example.invalid",
    "commit", "--quiet", "-m", "fixture"])
  checked(dir, ["rev-parse", "HEAD"])

proc create(root, base: string): CandidateWorkspace =
  prepareCandidate(root/"repo", base, root/"work", @["source"], @["added"], @["remove"], target)

proc reopen(root, base: string): CandidateWorkspace =
  reopenCandidate(root/"repo", base, root/"work", @["source"], @["added"], @["remove"], target)

proc oracle(dir: string): bool = readFile(dir/"source") == "after"

proc crashChild(root, phase: string) =
  let base = checked(root/"repo", ["rev-parse", "HEAD"])
  let candidate = reopen(root, base)
  let storage = newFileStorageBackend(root/"storage", "trial")
  let j = recoverJournal("trial", storage)
  let proof = candidate.verifyCandidate(j, "source", oracle)
  doAssert proof.passed, proof.reason
  j.addListener(proc(ev: JournalEvent) =
    if ev.kind == jekToolStarted:
      if phase == "before": quit(81)  # durable intent, no ref transaction yet
      storage.recordsPath = root  # final receipt append will fail on a directory
  )
  let receipt = candidate.publishCandidate(j, proof)
  doAssert receipt.reconciliationRequired and not receipt.published
  quit(82)

if paramCount() == 3 and paramStr(1) == "crash":
  crashChild(paramStr(2), paramStr(3))

suite "candidate workspace":
  setup:
    let root = createTempDir("nimagent-candidate-", "")
    let repo = root/"repo"
    let base = init(repo)
    let c = create(root, base)
    let storage = newFileStorageBackend(root/"storage", "trial")
    let j = recoverJournal("trial", storage)
  teardown:
    if not storage.closed: storage.close()
    removeDir(root)

  test "one verified Git tree published atomically with add and remove, checkout preserved":
    writeFile(c.workspace/"source", "after")
    writeFile(c.workspace/"added", "new")
    removeFile(c.workspace/"remove")
    let proof = c.verifyCandidate(j, "application", oracle)
    check proof.passed
    check j.events[^1].attributes["changes"].len == 3
    let receipt = c.publishCandidate(j, proof)
    check receipt.published
    check not receipt.reconciliationRequired
    check checked(repo, ["rev-parse", target & "^{tree}"]) == proof.revision
    check checked(repo, ["show", target & ":added"]) == "new"
    check checked(repo, ["show", target & ":source"]) == "after"
    check runGit(repo, ["cat-file", "-e", target & ":remove"]).exitCode != 0
    check checked(repo, ["rev-parse", "HEAD"]) == base
    check checked(repo, ["status", "--porcelain"]).len == 0
    check readFile(repo/"source") == "before"
    let events = j.events.len
    check c.publishCandidate(j, proof).commit == receipt.commit
    check j.events.len == events

  test "stale and rejected proofs cannot authorize a newer state":
    writeFile(c.workspace/"source", "after")
    let green = c.verifyCandidate(j, "application", oracle)
    writeFile(c.workspace/"source", "regression")
    check not c.publishCandidate(j, green).published
    let red = c.verifyCandidate(j, "application", oracle)
    check not red.passed
    writeFile(c.workspace/"source", "after")
    check not c.publishCandidate(j, green).published
    check not c.publishCandidate(j, red).published
    check runGit(repo, ["show-ref", "--verify", target]).exitCode != 0

  test "required verifiers bind to the same revision and session":
    let strict = prepareCandidate(repo, base, root/"strict", @["source"], publishRef=target,
      requiredChecks = @["structure", "oracle"])
    writeFile(strict.workspace/"source", "after")
    let first = strict.verifyCandidate(j, "oracle", oracle)
    check first.passed
    check not strict.publishCandidate(j, first).published
    let second = strict.verifyCandidate(j, "structure", oracle)
    let other = newFileStorageBackend(root/"storage", "other")
    defer: other.close()
    let foreign = recoverJournal("other", other)
    check not strict.publishCandidate(foreign, second).published
    check not strict.verifyCandidate(foreign, "oracle", oracle).passed
    check strict.publishCandidate(j, second).published

  test "an existing destination is preserved and policy cannot change on reopen":
    writeFile(c.workspace/"source", "after")
    let proof = c.verifyCandidate(j, "verified", oracle)
    discard checked(repo, ["update-ref", target, base])
    check not c.publishCandidate(j, proof).published
    check checked(repo, ["rev-parse", target]) == base
    expect ValueError:
      discard reopenCandidate(repo, base, root/"work", @["source", ".gitignore"], publishRef=target)

  test "mutation during verification invalidates proof":
    let proof = c.verifyCandidate(j, "mutating", proc(dir: string): bool =
      writeFile(dir/"source", "mutated")
      true)
    check not proof.passed

  test "ignored files, unrelated changes, Git mode and file types are refused":
    let work = c.workspace
    writeFile(work/"unexpected.build", "x")
    check not c.verifyCandidate(j, "ignored", proc(dir:string):bool = true).passed
    removeFile(work/"unexpected.build")
    createDir(work/"empty")
    check not c.verifyCandidate(j, "empty directory", proc(dir:string):bool = true).passed
    removeDir(work/"empty")
    writeFile(work/".gitignore", "")
    check not c.verifyCandidate(j, "outside", proc(dir:string):bool = true).passed
    writeFile(work/".gitignore", "*.build\n")
    when NimAgentPlatformPosix:
      inclFilePermissions(work/"source", {fpUserExec})
      check not c.verifyCandidate(j, "mode", proc(dir:string):bool = true).passed
      exclFilePermissions(work/"source", {fpUserExec})
      createSymlink(repo/"source", work/"added")
      check not c.verifyCandidate(j, "symlink", proc(dir:string):bool = true).passed
      removeFile(work/"added")
    removeFile(work/"source")
    check not c.verifyCandidate(j, "forbidden removal", proc(dir:string):bool = true).passed
    check readFile(repo/"source") == "before"

  test "changed destination commit blocks publication; arbitrary refs forbidden":
    writeFile(c.workspace/"source", "after")
    let green = c.verifyCandidate(j, "application", oracle)
    discard checked(repo, ["-c", "user.name=test", "-c", "user.email=test@example.invalid",
      "commit", "--quiet", "--allow-empty", "-m", "drift"])
    check not c.publishCandidate(j, green).published
    check checked(repo, ["status", "--porcelain"]).len == 0
    expect ValueError:
      discard prepareCandidate(repo, base, root/"other", @["source"], publishRef="refs/heads/main")

  test "recovery after process death before or after create never replays an effect":
    storage.close()
    writeFile(c.workspace/"source", "after")
    for phase in ["before", "after"]:
      let dir = if phase == "before": root else: root/"another"
      if phase == "after":
        let newBase = init(dir/"repo")
        let other = create(dir, newBase)
        writeFile(other.workspace/"source", "after")
      let wait = runSubprocessArgv(getAppFilename(), ["crash", dir, phase], timeoutMs=60_000)
      checkpoint(wait.output)
      check wait.exitCode == (if phase == "before": 81 else: 82)
      let resumedStorage = newFileStorageBackend(dir/"storage", "trial")
      let recovered = recoverJournal("trial", resumedStorage)
      let dirBase = checked(dir/"repo", ["rev-parse", "HEAD"])
      let resumed = reopen(dir, dirBase)
      let receipt = resumed.recoverPublication(recovered)
      check receipt.published == (phase == "after")
      check receipt.reconciliationRequired == (phase == "before")
      let retry = resumed.publishCandidate(recovered, CandidateVerification())
      check retry.published == receipt.published
      check retry.reconciliationRequired == receipt.reconciliationRequired
      var started = 0
      for ev in recovered.events:
        if ev.kind == jekToolStarted: inc started
      check started == 1
      check (runGit(dir/"repo", ["show-ref", "--verify", target]).exitCode == 0) == receipt.published
      resumedStorage.close()

  test "candidate execution ownership and unresolved effects block verification and publication":
    c.claimCandidateExecution(j)
    c.checkCandidateExecution(j)
    let other = newFileStorageBackend(root/"storage","another-session")
    defer: other.close()
    let foreign = recoverJournal("another-session",other)
    expect ValueError: c.claimCandidateExecution(foreign)
    writeFile(c.workspace/"source","after")
    let proof = c.verifyCandidate(j,"application",oracle)
    check proof.passed
    discard j.emitEvent(jekToolStarted,actionId="pending-execution",message="unresolved effect",
      attributes= %*{"toolName":"workShell"})
    check not c.verifyCandidate(j,"application",oracle).passed
    check not c.publishCandidate(j,proof).published
    check runGit(repo,["show-ref","--verify",target]).exitCode != 0
    expect ValueError: c.claimCandidateExecution(j)

  test "sandbox lifecycle blocks publication independently of action reconciliation":
    c.claimCandidateExecution(j)
    writeFile(c.workspace/"source","after")
    let proof = c.verifyCandidate(j,"application",oracle)
    check proof.passed
    let id = readFile((c.workspace & ".candidate-objects")/"nimagent-candidate-id")
    discard j.emitEvent(jekPolicyDecision,attributes= %*{"candidate":id,
      "sandboxLeasePhase":"reserved","sandboxLeaseName":"fixture",
      "parent":root,"parentIdentity":"unknown"})
    check c.pendingCandidateSandbox(j).name == "fixture"
    check not c.verifyCandidate(j,"application",oracle).passed
    check not c.publishCandidate(j,proof).published
    expect ValueError: c.claimCandidateExecution(j)
    check not c.recoverCandidateSandbox(j)
    check c.pendingCandidateSandbox(j).name == "fixture"

  test "Windows bundle imports exact bytes into fresh candidate and publishes only after oracle":
    var bundle=c.candidateWindowsSeeds()
    check bundle.baseCommit==base
    for i in countdown(bundle.files.high,0):
      if bundle.files[i].path=="remove": bundle.files.delete(i)
      elif bundle.files[i].path=="source": bundle.files[i].content="after"
    bundle.files.add(WindowsSeedFile(path:"added",content:"binary\0fixture\xff"))
    let encoded=encodeWindowsBundle(bundle)
    let digest=windowsBundleDigest(bundle)
    let imported=prepareCandidateFromWindowsBundle(repo,base,root/"imported",
      @["source"],encoded,digest,@["added"],@["remove"],target)
    check readFile(imported.workspace/"added")=="binary\0fixture\xff"
    check readFile(repo/"source")=="before"
    check not imported.publishCandidate(j,CandidateVerification()).published
    let proof=imported.verifyCandidate(j,"application",oracle)
    check proof.passed
    check imported.publishCandidate(j,proof).published
    check checked(repo,["show",target & ":source"])=="after"
    check readFile(repo/"source")=="before"

  test "Windows bundle cannot grant a new mandate or transfer a forged digest":
    var bundle=c.candidateWindowsSeeds()
    for i in 0..<bundle.files.len:
      if bundle.files[i].path==".gitignore": bundle.files[i].content="changed"
    let encoded=encodeWindowsBundle(bundle)
    let digest=windowsBundleDigest(bundle)
    expect ValueError:
      discard prepareCandidateFromWindowsBundle(repo,base,root/"bad-digest",
        @["source"],encoded,repeat('0',64),publishRef=target)
    check not dirExists(root/"bad-digest")
    expect ValueError:
      discard prepareCandidateFromWindowsBundle(repo,base,root/"bad-mandate",
        @["source"],encoded,digest,publishRef=target)
    check readFile(root/"bad-mandate"/".gitignore")=="*.build\n"
    check runGit(repo,["show-ref","--verify",target]).exitCode!=0

  when NimAgentPlatformWindows:
    test "Windows base executable modes are preserved and additions stay non-executable":
      discard checked(repo,["update-index","--chmod=+x","source"])
      discard checked(repo,["-c","user.name=test","-c","user.email=test@example.invalid",
        "commit","-qm","mode"])
      let modeBase=checked(repo,["rev-parse","HEAD"])
      let candidate=prepareCandidate(repo,modeBase,root/"mode",@["source"],@["added"],
        publishRef=target)
      writeFile(candidate.workspace/"source","after")
      writeFile(candidate.workspace/"added","new")
      let proof=candidate.verifyCandidate(j,"application",oracle)
      checkpoint(proof.reason)
      require proof.passed
      let receipt=candidate.publishCandidate(j,proof)
      checkpoint(receipt.reason)
      require receipt.published
      check checked(repo,["ls-tree",target,"source"]).startsWith("100755 ")
      check checked(repo,["ls-tree",target,"added"]).startsWith("100644 ")

    test "native Windows snapshot refuses junction and hardlink":
      let outside=root/"outside"
      createDir(outside)
      writeFile(outside/"sentinel","outside")
      let systemRoot=getEnv("SystemRoot")
      let junction=runSubprocessArgv(systemRoot/"System32"/"cmd.exe",
        @["/d","/c","mklink","/J",c.workspace/"junction",outside])
      checkpoint(junction.output)
      require junction.exitCode==0
      expect ValueError: checkWindowsSnapshotDir(c.workspace/"junction")
      expect ValueError:
        discard readWindowsSnapshotFile(c.workspace,"junction/sentinel",1024)
      check not c.verifyCandidate(j,"junction",proc(dir:string):bool=true).passed
      let removed=runSubprocessArgv(systemRoot/"System32"/"cmd.exe",
        @["/d","/c","rmdir",c.workspace/"junction"])
      require removed.exitCode==0
      check readFile(outside/"sentinel")=="outside"
      let hard=runSubprocessArgv(systemRoot/"System32"/"cmd.exe",
        @["/d","/c","mklink","/H",c.workspace/"added",outside/"sentinel"])
      checkpoint(hard.output)
      require hard.exitCode==0
      expect ValueError: discard readWindowsSnapshotFile(c.workspace,"added",1024)
      check not c.verifyCandidate(j,"hardlink",proc(dir:string):bool=true).passed
      removeFile(c.workspace/"added")
      check readFile(outside/"sentinel")=="outside"

    test "Windows base blob larger than old Git capture cap is exact":
      let binary=repeat("a\0\xff\r\n",450000)
      writeFile(repo/"large",binary)
      discard checked(repo,["add","large"])
      discard checked(repo,["-c","user.name=test","-c","user.email=test@example.invalid",
        "commit","-qm","large"])
      let largeBase=checked(repo,["rev-parse","HEAD"])
      let large=prepareCandidate(repo,largeBase,root/"large-candidate",@["source"])
      check readFile(large.workspace/"large")==binary
      check readWindowsSnapshotFile(large.workspace,"large",binary.len)==binary
      expect ValueError: discard readWindowsSnapshotFile(large.workspace,"large",binary.len-1)
