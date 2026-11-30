## Lot 1 Tests: Storage Backends, Durability Contract, Dual Tool Representation & Auto `artifactRead`

import std/[unittest, asyncdispatch, json, os, strutils, options]
import ../src/nimagent

type
  ArtifactMockProvider = ref object of LLMProvider
    seenSchemas*: seq[JsonNode]
    seenContexts*: seq[seq[Message]]
    replies*: seq[Message]
    idx*: int

method generate*(
  p: ArtifactMockProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  p.seenSchemas.add(toolsSchema)
  p.seenContexts.add(messages)
  if p.idx < p.replies.len:
    result = p.replies[p.idx]
    inc p.idx
  else:
    result = assistantMsg("Done.")

proc hasToolInSchema(schema: JsonNode, name: string): bool =
  if schema == nil or schema.kind != JArray:
    return false
  for item in schema:
    if item.hasKey("function") and item["function"]{"name"}.getStr("") == name:
      return true
  return false

suite "Storage Backends, Crash Recovery & Dual-Representation Artifacts":

  test "FileStorageBackend single-writer lock, monotonic seqNo, and fsync persistence":
    let tmpBase = getTempDir() / ("nimagent_store_" & $getCurrentProcessId())
    if dirExists(tmpBase): removeDir(tmpBase)
    defer:
      if dirExists(tmpBase): removeDir(tmpBase)

    let store = newFileStorageBackend(tmpBase, "sess_alpha", syncPolicy = sspFsync)
    check store.strictDurable == true

    # Second writer on the same active session MUST raise StorageError
    expect(StorageError):
      discard newFileStorageBackend(tmpBase, "sess_alpha", syncPolicy = sspFsync)

    let r1 = store.appendRecord(srkEntry, "msg_1", %*{"text": "first"})
    let r2 = store.appendRecord(srkEntry, "msg_2", %*{"text": "second"})
    check r1.schemaVersion == CurrentStorageSchemaVersion
    check r1.seqNo == 1
    check r2.seqNo == 2

    store.close()

    # Appending after close MUST raise StorageError (never silently fall back to RAM)
    expect(StorageError):
      discard store.appendRecord(srkEntry, "msg_3", %*{"text": "after_close"})

    # Reopening after close succeeds and recovers exact ordered records
    let reopened = newFileStorageBackend(tmpBase, "sess_alpha", syncPolicy = sspFsync)
    defer: reopened.close()
    check reopened.lastRecovery.recordsLoaded == 2
    check reopened.lastRecovery.truncatedIncompleteTail == false
    let recs = reopened.listRecords()
    check recs.len == 2
    check recs[0].recordId == "msg_1"
    check recs[1].recordId == "msg_2"

  test "Publish-before-reference invariant rejects dangling artifactId in both RAM and File backends":
    let memStore = newMemoryStorageBackend()
    expect(StorageError):
      discard memStore.appendRecord(srkEntry, "msg_bad", %*{"artifactId": "art_9999"})

    let tmpBase = getTempDir() / ("nimagent_pubref_" & $getCurrentProcessId())
    if dirExists(tmpBase): removeDir(tmpBase)
    defer:
      if dirExists(tmpBase): removeDir(tmpBase)

    let fileStore = newFileStorageBackend(tmpBase, "sess_pubref", syncPolicy = sspFsync)
    defer: fileStore.close()

    expect(StorageError):
      discard fileStore.appendRecord(srkEntry, "msg_bad", %*{"artifactId": "art_missing"})

    let meta = fileStore.putArtifact(
      sessionId = "sess_pubref",
      runId = "run_1",
      actionId = "act_1",
      toolName = "compiler",
      rawContent = "hello world\nline two\n",
      status = "ok"
    )
    check fileExists(meta.filePath)
    let okRec = fileStore.appendRecord(srkEntry, "msg_ok", %*{"artifactId": meta.artifactId})
    check okRec.seqNo == 1

  test "JSONL recovery truncates torn incomplete final line while raising StorageError on mid-file corruption":
    let tmpBase = getTempDir() / ("nimagent_recovery_" & $getCurrentProcessId())
    if dirExists(tmpBase): removeDir(tmpBase)
    defer:
      if dirExists(tmpBase): removeDir(tmpBase)

    block:
      let s = newFileStorageBackend(tmpBase, "sess_torn", syncPolicy = sspFlush)
      discard s.appendRecord(srkEntry, "m1", %*{"v": 1})
      discard s.appendRecord(srkEntry, "m2", %*{"v": 2})
      let recPath = s.recordsPath
      s.close()

      # Simulate power loss mid-write on final line (no trailing newline, incomplete JSON)
      let f = open(recPath, fmAppend)
      f.write("""{"schemaVersion":1,"seqNo":3,"recordId":"m3","kind":"srkEnt""")
      f.close()

    block:
      let recovered = newFileStorageBackend(tmpBase, "sess_torn", syncPolicy = sspFsync)
      check recovered.lastRecovery.truncatedIncompleteTail == true
      check recovered.lastRecovery.recordsLoaded == 2
      check recovered.lastRecovery.lastValidSeqNo == 2
      let r3 = recovered.appendRecord(srkEntry, "m3_clean", %*{"v": 3})
      check r3.seqNo == 3
      recovered.close()

    # Corrupt a middle line (terminated by newline) -> MUST raise StorageError!
    let corruptDir = tmpBase / "sess_corrupt"
    createDir(corruptDir / "artifacts")
    writeFile(
      corruptDir / "records.jsonl",
      """{"schemaVersion":1,"seqNo":1,"recordId":"m1","kind":"srkEntry","timestampMs":1,"payload":{}}""" & "\n" &
      """{CORRUPTED_MIDDLE_LINE}""" & "\n" &
      """{"schemaVersion":1,"seqNo":3,"recordId":"m3","kind":"srkEntry","timestampMs":2,"payload":{}}""" & "\n"
    )
    expect(StorageError):
      discard newFileStorageBackend(tmpBase, "sess_corrupt", syncPolicy = sspFlush)

    # Unsupported schemaVersion -> MUST raise StorageError!
    let badSchemaDir = tmpBase / "sess_badver"
    createDir(badSchemaDir / "artifacts")
    writeFile(
      badSchemaDir / "records.jsonl",
      """{"schemaVersion":99,"seqNo":1,"recordId":"m1","kind":"srkEntry","timestampMs":1,"payload":{}}""" & "\n"
    )
    expect(StorageError):
      discard newFileStorageBackend(tmpBase, "sess_badver", syncPolicy = sspFlush)

  test "4 KiB threshold vs 80-line preview ceiling and deterministic 10,000-line compiler log excerpt":
    let store = newMemoryStorageBackend()
    let cfg = defaultToolProjectionConfig() # threshold = 4096 bytes, previewMaxLines = 80

    # 120 short lines (< 4096 bytes) MUST NOT be externalized (80 lines is preview cap, not trigger!)
    var shortManyLines: seq[string] = @[]
    for i in 1 .. 120:
      shortManyLines.add("ok " & $i)
    let under4k = shortManyLines.join("\n")
    check under4k.len < 4096

    let notExt = storeAndProjectToolOutput(store, "sess_1", "run_1", "act_1", "nim_check", under4k, cfg)
    check notExt.wasExternalized == false
    check notExt.artifactId == ""
    check notExt.projectedContent == under4k

    # 10,000-line compiler output (> 4 KiB) with diagnostic error buried at line 4128
    var compilerLines = newSeqOfCap[string](10_000)
    compilerLines.add("Command: nim c src/project.nim (exitCode=2)")
    for i in 2 .. 9999:
      if i == 4128:
        compilerLines.add("src/parser.nim(4128, 12) Error: type mismatch: got <string> but expected <int>")
      else:
        compilerLines.add("Hint: compiling module line " & $i & " without issues [Processing]")
    compilerLines.add("Build failed with exit code: 2")
    let hugeLog = compilerLines.join("\n")
    check hugeLog.len > 400_000

    let ext = storeAndProjectToolOutput(store, "sess_1", "run_1", "act_2", "nim_compile", hugeLog, cfg, canReadArtifact = true)
    check ext.wasExternalized == true
    check ext.artifactId == "art_0001"
    check store.getArtifactRaw("art_0001") == hugeLog

    # Verify deterministic excerpt content: status, exitCode, artifactId, totalLines, diagnostic window, omission notice
    check "status=error" in ext.projectedContent
    check "exitCode=2" in ext.projectedContent
    check "artifactId=art_0001" in ext.projectedContent
    check "totalLines=10000" in ext.projectedContent
    check "4128: src/parser.nim(4128, 12) Error: type mismatch" in ext.projectedContent
    check "4127:" in ext.projectedContent
    check "4129:" in ext.projectedContent
    check "lines omitted" in ext.projectedContent
    check "Call artifactRead(artifactId=\"art_0001\"" in ext.projectedContent
    check ext.projectedContent.len <= cfg.artifactThresholdBytes + 256

    # When autoArtifactRead is disabled and no custom tool exists, excerpt explicitly states content cannot be re-read
    let disabledExcerpt = projectToolOutput(
      raw = hugeLog,
      toolName = "nim_compile",
      artifactId = "art_0001",
      status = "error",
      exitCode = some(2),
      cfg = cfg,
      canReadArtifact = false
    )
    check "cannot be re-read by the model" in disabledExcerpt

  test "Auto session-scoped artifactRead does not mutate shared ToolRegistry, enforces ownership & pagination, and never re-externalizes":
    let sharedReg = newToolRegistry()
    let bigTool = Tool(
      name: "dumpBuildLog",
      description: "Returns a large build log",
      schema: %*{"type": "object", "properties": {}, "required": []},
      securityLevel: secNone,
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        var lines: seq[string] = @[]
        for i in 1 .. 300:
          lines.add("Line " & $i & ": compiling component alpha_beta_gamma_delta_" & $i)
        return lines.join("\n")
    )
    sharedReg.register(bigTool)

    # Agent A: calls dumpBuildLog -> receives excerpt -> calls auto-activated artifactRead -> answers!
    let provA = ArtifactMockProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[ToolCall(id: "tc_1", name: "dumpBuildLog", arguments: "{}")]
      ),
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[ToolCall(id: "tc_2", name: "artifactRead", arguments: """{"artifactId":"art_0001","startLine":150,"maxLines":10,"maxBytes":600}""")]
      ),
      assistantMsg("Inspected lines 150..159 successfully.")
    ])

    let provB = ArtifactMockProvider(replies: @[assistantMsg("Agent B unaffected.")])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    let agentA = newAgent("AgentA", provA, tools = sharedReg, config = cfg, security = false)
    let agentB = newAgent("AgentB", provB, tools = sharedReg, config = cfg, security = false)

    let ansA = waitFor agentA.run("Run build and inspect line 150")
    check ansA == "Inspected lines 150..159 successfully."

    # 1. Before first artifact (step 1), `artifactRead` was NOT in schema; on step 2 (after first artifact), it WAS auto-exposed!
    check hasToolInSchema(provA.seenSchemas[0], "artifactRead") == false
    check hasToolInSchema(provA.seenSchemas[1], "artifactRead") == true

    let first = provA.seenContexts[0][0]
    let second = provA.seenContexts[1][0]
    check first.role == Role.System and second.role == Role.System
    check first.content == second.content
    check $provA.seenSchemas[0] != $provA.seenSchemas[1]
    echo "Observed system bytes ", first.content.len, " and schema bytes ",
      ($provA.seenSchemas[0]).len, " -> ", ($provA.seenSchemas[1]).len

    # 2. Shared ToolRegistry was NEVER mutated, and Agent B does NOT have `artifactRead`!
    check sharedReg.hasTool("artifactRead") == false
    discard waitFor agentB.run("Hello B")
    check hasToolInSchema(provB.seenSchemas[0], "artifactRead") == false

    # 3. Session isolation: Agent B cannot read Agent A's artifact even if sharing the same backend!
    let crossRead = executeSessionArtifactRead(
      backend = agentA.storage,
      sessionId = agentB.session.sessionId,
      allowedArtifactIds = agentB.session.artifactIds,
      args = %*{"artifactId": "art_0001", "startLine": 1}
    )
    check "not accessible in session" in crossRead

    # 4. `artifactRead` response was paginated (lines + bytes), reported continuation, and was NOT recursively externalized!
    check agentA.session.artifactIds.len == 1 # still only art_0001, no art_0002!
    var foundReadToolMsg = false
    for e in agentA.session.entries:
      if e.message.role == Role.Tool and e.message.toolName == "artifactRead":
        foundReadToolMsg = true
        check e.artifactId == ""
        check "readLines=150.." in e.message.content
        check "More content available" in e.message.content
    check foundReadToolMsg == true

    # 5. Single huge line > maxBytes respects byte ceiling (`truncatedMidLine`)
    let singleLineMeta = agentA.storage.putArtifact(
      sessionId = agentA.session.sessionId,
      runId = "r_huge",
      actionId = "a_huge",
      toolName = "minifiedJs",
      rawContent = "X".repeat(12_000),
      status = "ok"
    )
    agentA.session.registerArtifact(singleLineMeta.artifactId)
    let slice = agentA.storage.readArtifactSlice(singleLineMeta.artifactId, startLine = 1, maxLines = 10, maxBytes = 500)
    check slice.truncatedMidLine == true
    check slice.returnedBytes <= 500
    check slice.hasMore == true

  test "Existing custom artifactRead tool in ToolRegistry is never overwritten":
    let reg = newToolRegistry()
    reg.register(Tool(
      name: "artifactRead",
      description: "Custom user-defined artifactRead",
      schema: %*{"type": "object", "properties": {"artifactId": {"type": "string"}}, "required": ["artifactId"]},
      securityLevel: secNone,
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        return "CUSTOM_READER:" & args["artifactId"].getStr()
    ))

    var cfg = defaultConfig()
    cfg.enableTracing = false
    let prov = ArtifactMockProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[ToolCall(id: "c1", name: "artifactRead", arguments: """{"artifactId":"custom_1"}""")]
      ),
      assistantMsg("Used custom tool.")
    ])
    let ag = newAgent("CustomToolAgent", prov, tools = reg, config = cfg, security = false)
    let meta = ag.storage.putArtifact(ag.session.sessionId, "r1", "a1", "t", "A".repeat(6000), "ok")
    ag.session.registerArtifact(meta.artifactId)

    check ag.isAutoArtifactReadActive() == false
    let res = waitFor ag.run("Read custom_1")
    check res == "Used custom tool."
    check "CUSTOM_READER:custom_1" in prov.seenContexts[1][^1].content

  test "Independent RetentionPolicy rules prune history, artifacts, and diagnostics separately":
    var ret = defaultRetentionPolicy()
    ret.history.maxItems = 2
    ret.diagnostics.maxItems = 1
    ret.artifacts.maxArtifacts = 1

    let store = newMemoryStorageBackend(ret)
    discard store.appendRecord(srkEntry, "e1", %*{})
    discard store.appendRecord(srkEntry, "e2", %*{})
    discard store.appendRecord(srkEntry, "e3", %*{})
    discard store.appendRecord(srkJournalEvent, "j1", %*{})
    discard store.appendRecord(srkJournalEvent, "j2", %*{})
    let a1 = store.putArtifact("s1", "r1", "act1", "t", "first blob", "ok")
    let a2 = store.putArtifact("s1", "r1", "act2", "t", "second blob", "ok")

    store.applyRetention()

    check store.listRecords({srkEntry}).len == 2
    check store.listRecords({srkEntry})[0].recordId == "e2"
    check store.listRecords({srkJournalEvent}).len == 1
    check store.listRecords({srkJournalEvent})[0].recordId == "j2"
    check store.hasArtifact(a1.artifactId) == false
    check store.hasArtifact(a2.artifactId) == true

  test "Retention never deletes artifacts still referenced by records (reopen stays valid)":
    # Regression: count-based retention used to prune the oldest artifact even
    # when a records.jsonl entry still referenced it; the next open then failed
    # with `Dangling artifact reference` and the session became unreadable.
    let tmpBase = getTempDir() / ("nimagent_retref_" & $getCurrentProcessId())
    if dirExists(tmpBase): removeDir(tmpBase)
    defer:
      if dirExists(tmpBase): removeDir(tmpBase)

    var ret = defaultRetentionPolicy()
    ret.artifacts.maxArtifacts = 1

    let store = newFileStorageBackend(tmpBase, "sess_retref", syncPolicy = sspFsync, retention = ret)
    let a1 = store.putArtifact("sess_retref", "run_1", "act_1", "tool", "first blob\n", "ok")
    discard store.appendRecord(srkEntry, "ref_1", %*{"artifactId": a1.artifactId})
    let a2 = store.putArtifact("sess_retref", "run_1", "act_2", "tool", "second blob\n", "ok")

    store.applyRetention()

    # The referenced artifact survives; only the unreferenced one is pruned.
    check store.hasArtifact(a1.artifactId) == true
    check store.hasArtifact(a2.artifactId) == false

    store.close()

    # Reopen must succeed instead of raising REOPEN_STORAGE_ERROR on a dangling reference.
    let reopened = newFileStorageBackend(tmpBase, "sess_retref", syncPolicy = sspFsync)
    defer: reopened.close()
    check reopened.lastRecovery.recordsLoaded == 1
    check reopened.hasArtifact(a1.artifactId) == true
    check reopened.getArtifactRaw(a1.artifactId) == "first blob\n"

    # Same contract in RAM: a referenced artifact is never pruned by count.
    let mem = newMemoryStorageBackend(ret)
    let m1 = mem.putArtifact("s", "r", "act_1", "t", "first", "ok")
    discard mem.appendRecord(srkEntry, "ref", %*{"artifactId": m1.artifactId})
    let m2 = mem.putArtifact("s", "r", "act_2", "t", "second", "ok")
    mem.applyRetention()
    check mem.hasArtifact(m1.artifactId) == true
    check mem.hasArtifact(m2.artifactId) == false

    # Age-based retention also refuses to delete a referenced artifact.
    var retAge = defaultRetentionPolicy()
    retAge.artifacts.maxAgeSeconds = 60
    let memAge = newMemoryStorageBackend(retAge)
    let aged = memAge.putArtifact("s", "r", "act_1", "t", "aged blob", "ok")
    discard memAge.appendRecord(srkEntry, "ref", %*{"artifactId": aged.artifactId})
    memAge.applyRetention(nowMs = nowUnixMs() + 120_000)
    check memAge.hasArtifact(aged.artifactId) == true
    check memAge.listRecords().len == 1

  test "Single-writer lock rejects aliased/symlink paths in same process and retains open identity on close":
    let rootDir = getTempDir() / ("nimagent_symlink_lock_" & $getCurrentProcessId())
    if dirExists(rootDir): removeDir(rootDir)
    createDir(rootDir)
    defer:
      if dirExists(rootDir): removeDir(rootDir)

    let realBase = rootDir / "real_store"
    let decoyBase = rootDir / "decoy_store"
    createDir(realBase)
    createDir(decoyBase)

    let alias1 = rootDir / "alias_1"
    let alias2 = rootDir / "alias_2"
    createSymlink(realBase, alias1)
    createSymlink(alias1, alias2)

    let storeA = newFileStorageBackend(realBase, "sess_symlink_unit", syncPolicy = sspFsync)
    let fdBefore = storeA.lockFd
    let lockFileBefore = storeA.lockPath
    check fileExists(lockFileBefore)

    # Attempt second open via direct symlink and chained symlink in the same process
    var alias1Rejected = false
    try:
      let b1 = newFileStorageBackend(alias1, "sess_symlink_unit", syncPolicy = sspFsync)
      b1.close()
    except StorageError:
      alias1Rejected = true
    check alias1Rejected == true

    var alias2Rejected = false
    try:
      let b2 = newFileStorageBackend(alias2, "sess_symlink_unit", syncPolicy = sspFsync)
      b2.close()
    except StorageError:
      alias2Rejected = true
    check alias2Rejected == true

    GC_fullCollect()

    # Backend A descriptor and lock file must be untouched and still writable
    check storeA.lockFd == fdBefore
    check fileExists(lockFileBefore)
    let rec = storeA.appendRecord(srkEntry, "still_alive", %*{"ok": true})
    check rec.seqNo == 1

    # Retarget symlink while Backend A is open (and tested also when opened via symlink):
    # first close A cleanly, reopen via symlink `alias1`, retarget `alias1 -> decoyBase`, then close!
    storeA.close()
    check not fileExists(lockFileBefore)

    let storeViaAlias = newFileStorageBackend(alias1, "sess_symlink_unit", syncPolicy = sspFsync)
    removeFile(alias1)
    createSymlink(decoyBase, alias1)
    # Even while `alias1` now points to `decoyBase`, opening `realBase` must STILL be blocked!
    expect(StorageError):
      discard newFileStorageBackend(realBase, "sess_symlink_unit", syncPolicy = sspFsync)

    # Closing `storeViaAlias` must release the open-time identity on `realBase`
    storeViaAlias.close()
    let reopenedReal = newFileStorageBackend(realBase, "sess_symlink_unit", syncPolicy = sspFsync)
    check reopenedReal.lastRecovery.recordsLoaded == 1
    reopenedReal.close()

