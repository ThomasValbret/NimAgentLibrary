## Lot L2: durable POSIX file/directory permissions (Linux-only suite).

import std/[os, strutils, unittest, json]
import ../src/nimagent
import ../src/nimagent/runtime/usage_costs
import ../src/nimagent/storage/posix_perms

when defined(posix):
  import std/posix

proc modeOf(path: string): int =
  when defined(posix):
    var st: Stat
    doAssert posix.stat(cstring(path), st) == 0, "stat failed for " & path
    result = int(st.st_mode and 0o777)
  else:
    result = -1

proc expectMode(path: string, expected: int) =
  let got = modeOf(path)
  check got == expected
  if got != expected:
    echo "mode mismatch for ", path, ": got ", toOct(got, 3), " expected ", toOct(expected, 3)

suite "Durable POSIX file permissions (L2)":
  test "store, artifact, memory export and cost queue use 0600/0700":
    when not defined(linux):
      skip()
    else:
      let root = getTempDir() / ("nimagent_l2_perms_" & $getCurrentProcessId())
      if dirExists(root): removeDir(root)
      defer:
        if dirExists(root): removeDir(root)
      createDir(root)

      let storeBase = root / "store"
      let store = newFileStorageBackend(storeBase, "sess_l2", syncPolicy = sspFsync)
      expectMode(store.sessionDir, 0o700)
      expectMode(store.artifactsDir, 0o700)

      discard store.appendRecord(srkEntry, "msg_1", %*{"text": "secret args"})
      expectMode(store.recordsPath, 0o600)

      let meta = store.putArtifact(
        sessionId = "sess_l2",
        runId = "run_1",
        actionId = "act_1",
        toolName = "echo",
        rawContent = "artifact-body\n",
        status = "ok"
      )
      expectMode(meta.filePath, 0o600)
      let metaPath = store.artifactsDir / (meta.artifactId & ".meta.json")
      expectMode(metaPath, 0o600)
      store.close()

      let memPath = root / "memory_export.json"
      let mem = newMemoryHistory()
      mem.addMessage(Message(role: Role.User, content: "private conversation"))
      mem.saveToDisk(memPath)
      expectMode(memPath, 0o600)

      let qdir = root / "costs_queue"
      ensureQueueLayout(qdir)
      expectMode(qdir, 0o700)
      expectMode(qdir / "attempts", 0o700)
      expectMode(qdir / "batches", 0o700)
      expectMode(qdir / "pending", 0o700)
      expectMode(qdir / "acked", 0o700)

      let attempt = UsageCostAttemptEvent(
        attemptId: "att_1",
        scenario: "l2",
        role: "agent",
        stepId: "step_1",
        provider: "mock",
        model: "mock-model",
        mode: "none",
        status: "ok",
        usage: TokenUsage()
      )
      persistAttempt(qdir, attempt)
      expectMode(attemptPath(qdir, "att_1"), 0o600)

      let batch = UsageCostBatch(
        schemaVersion: UsageCostsSchemaVersion,
        runId: "run_costs",
        batchId: "batch_1",
        status: "complete",
        attempts: @[attempt]
      )
      persistBatch(qdir, batch)
      expectMode(batchPath(qdir, "batch_1"), 0o600)
      expectMode(pendingBatchPath(qdir, "batch_1"), 0o600)

  test "reopen tightens pre-existing 0644 managed files to 0600/0700":
    when not defined(linux):
      skip()
    else:
      let root = getTempDir() / ("nimagent_l2_tighten_" & $getCurrentProcessId())
      if dirExists(root): removeDir(root)
      defer:
        if dirExists(root): removeDir(root)
      createDir(root)

      let storeBase = root / "store"
      let store = newFileStorageBackend(storeBase, "sess_tighten", syncPolicy = sspFsync)
      discard store.appendRecord(srkEntry, "msg_1", %*{"text": "x"})
      let meta = store.putArtifact(
        sessionId = "sess_tighten",
        runId = "run_1",
        actionId = "act_1",
        toolName = "echo",
        rawContent = "blob\n",
        status = "ok"
      )
      let sessDir = store.sessionDir
      let artDir = store.artifactsDir
      let recordsPath = store.recordsPath
      let blobPath = meta.filePath
      let metaPath = artDir / (meta.artifactId & ".meta.json")
      store.close()

      # Simulate a store created under a permissive umask before L2.
      discard posix.chmod(cstring(sessDir), Mode(0o755))
      discard posix.chmod(cstring(artDir), Mode(0o755))
      discard posix.chmod(cstring(recordsPath), Mode(0o644))
      discard posix.chmod(cstring(blobPath), Mode(0o644))
      discard posix.chmod(cstring(metaPath), Mode(0o644))
      check modeOf(recordsPath) == 0o644
      check modeOf(sessDir) == 0o755

      let reopened = newFileStorageBackend(storeBase, "sess_tighten", syncPolicy = sspFsync)
      defer: reopened.close()
      expectMode(reopened.sessionDir, 0o700)
      expectMode(reopened.artifactsDir, 0o700)
      expectMode(reopened.recordsPath, 0o600)
      expectMode(blobPath, 0o600)
      expectMode(metaPath, 0o600)

  test "new sqlite journal db is 0600; pre-existing host db is left alone":
    when not defined(linux):
      skip()
    else:
      let root = getTempDir() / ("nimagent_l2_sql_" & $getCurrentProcessId())
      if dirExists(root): removeDir(root)
      defer:
        if dirExists(root): removeDir(root)
      createDir(root)

      let newDb = root / "new_journal.sqlite"
      ensureSqliteDurableFile(newDb)
      expectMode(newDb, 0o600)

      let hostDb = root / "host_journal.sqlite"
      writeFile(hostDb, "")
      discard posix.chmod(cstring(hostDb), Mode(0o644))
      check modeOf(hostDb) == 0o644
      ensureSqliteDurableFile(hostDb)
      expectMode(hostDb, 0o644)
