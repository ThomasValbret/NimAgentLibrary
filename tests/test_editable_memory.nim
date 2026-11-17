import std/[json, options, os, osproc, sequtils, strutils, tables, tempfiles, unittest]
import nimagent
import nimagent/memory

proc joined(messages: seq[Message]): string =
  for msg in messages: result.add(msg.content & "\n")

proc waitFile(path: string) =
  for i in 0 .. 1000:
    if fileExists(path): return
    sleep(5)
  raise newException(IOError, "fixture gate did not open: " & path)

proc childMain(): bool =
  let args = commandLineParams()
  if args.len == 0 or args[0] notin ["--memory-read", "--memory-edit"]: return false
  let memory = openMemory(args[1], @[projectMemoryScope("shared")])
  let scope = projectMemoryScope("shared")
  if args[0] == "--memory-read":
    let secondSession = newSession(sessionId = "session-two")
    let prepared = memory.memoryContextRequest("RETENTION_DAYS", 3072, 128).prepareContext(session = secondSession)
    doAssert prepared.ok and prepared.manifest.sessionId == secondSession.sessionId
    doAssert "RETENTION_DAYS: 30" in prepared.messages.joined()
    let note = memory.readMemory(scope, "note")
    doAssert note.isSome and note.get().text == "RETENTION_DAYS: 30"
    doAssert note.get().revision == args[2]
    doAssert memory.searchMemory("RETENTION_DAYS").len == 1
    doAssert memory.readMemory(sessionMemoryScope("session-one"), "private").isNone
    echo "PASS reopened memory in another process"
  else:
    let old = memory.readMemory(scope, "note").get()
    writeFile(args[4] & ".ready", "ready")
    waitFile(args[3])
    var status = ""
    try:
      let edited = memory.updateMemory(scope, "note", args[2], "winner " & args[4], old.provenance)
      status = $edited.status
    except StorageError as e:
      if "Single-writer lock contention" notin e.msg: raise
      status = "busy"
    writeFile(args[4], status)
  true

if childMain(): quit(0)

type MemoryProvider = ref object of LLMProvider
  memory: EditableMemory
  scope: MemoryScope
  captures: seq[string]

method generate(p: MemoryProvider, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  p.captures.add(messages.joined())
  await sleepAsync(1)
  if p.captures.len == 1:
    let source = p.memory.observeMemorySource(p.scope, "policy.txt", "RETENTION_DAYS: 90")
    let current = p.memory.readMemory(p.scope, "note").get()
    let changed = p.memory.updateMemory(p.scope, "note", current.revision,
      "RETENTION_DAYS: 90", @[memoryDependency(source)])
    doAssert changed.status == mwsApplied
  return assistantMsg("fixture observed selected evidence")

suite "Durable editable public memory":
  test "explicit scope, cross-session persistence and a second process":
    let dir = createTempDir("nimagent-memory-reopen-", "")
    let scope = projectMemoryScope("shared")
    let firstSession = newSession(sessionId = "session-one")
    let memory = openMemory(dir, @[scope, sessionMemoryScope(firstSession.sessionId)])
    let source = memory.observeMemorySource(scope, "policy.txt", "RETENTION_DAYS: 30",
      producerActionId = firstSession.sessionId & ":observe-policy")
    let saved = memory.createMemory(scope, "note", "RETENTION_DAYS: 30", @[memoryDependency(source)])
    check saved.status == mwsApplied
    let hiddenSource = memory.observeMemorySource(sessionMemoryScope("session-one"), "private", "PRIVATE_VALUE")
    check memory.createMemory(sessionMemoryScope("session-one"), "private", "PRIVATE_VALUE", @[memoryDependency(hiddenSource)]).status == mwsApplied
    let secondSession = openMemory(dir, @[scope, sessionMemoryScope("session-two")])
    check secondSession.searchMemory("RETENTION_DAYS").len == 1
    check secondSession.searchMemory("PRIVATE_VALUE").len == 0
    check secondSession.readMemory(sessionMemoryScope("session-one"), "private").isNone
    check secondSession.createMemory(missionMemoryScope("foreign"), "no", "deny", @[]).status == mwsForbiddenScope
    let child = startProcess(getAppFilename(), args = @["--memory-read", dir, saved.currentRevision], options = {poUsePath, poStdErrToStdOut})
    check child.waitForExit(10000) == 0
    child.close()
    check openMemory(dir, @[missionMemoryScope("other")]).searchMemory().len == 0

  test "two real writers cannot silently overwrite the same expected revision":
    let dir = createTempDir("nimagent-memory-cas-", "")
    let scope = projectMemoryScope("shared")
    let memory = openMemory(dir, @[scope])
    let source = memory.observeMemorySource(scope, "policy", "RETENTION_DAYS: 30")
    let first = memory.createMemory(scope, "note", "RETENTION_DAYS: 30", @[memoryDependency(source)])
    let gate = dir / "gate"
    let outA = dir / "writer-a"
    let outB = dir / "writer-b"
    let a = startProcess(getAppFilename(), args = @["--memory-edit", dir, first.currentRevision, gate, outA], options = {poUsePath, poStdErrToStdOut})
    waitFile(outA & ".ready")
    let b = startProcess(getAppFilename(), args = @["--memory-edit", dir, first.currentRevision, gate, outB], options = {poUsePath, poStdErrToStdOut})
    waitFile(outB & ".ready")
    writeFile(gate, "go")
    check a.waitForExit(10000) == 0
    check b.waitForExit(10000) == 0
    a.close()
    b.close()
    let results = @[readFile(outA), readFile(outB)]
    check results.count("applied") == 1
    for status in results: check status in ["applied", "stale_revision", "busy"]
    let current = memory.readMemory(scope, "note").get()
    check current.text == "winner " & (if results[0] == "applied": outA else: outB)
    check current.revision != first.currentRevision
    check memory.updateMemory(scope, "note", first.currentRevision, "must not win", @[memoryDependency(source)]).status == mwsStaleRevision
    check memory.readMemory(scope, "note").get().text == current.text

  test "correction invalidates persisted dependents, preserving unrelated knowledge":
    let dir = createTempDir("nimagent-memory-deps-", "")
    let scope = projectMemoryScope("P")
    let memory = openMemory(dir, @[scope])
    let source = memory.observeMemorySource(scope, "policy", "RETENTION_DAYS: 30")
    let other = memory.observeMemorySource(scope, "SLA", "SLA_HOURS: 99")
    let base = memory.createMemory(scope, "base", "RETENTION_DAYS: 30", @[memoryDependency(source)]).card.get()
    let derived = memory.createMemory(scope, "derived", "Archive for RETENTION_DAYS: 30", @[memoryDependency(base)]).card.get()
    let indirect = memory.createMemory(scope, "indirect", "Derived archive decision", @[memoryDependency(derived)]).card.get()
    let independent = memory.createMemory(scope, "independent", "SLA_HOURS: 99", @[memoryDependency(other)]).card.get()
    let before = memory.memoryContextRequest("RETENTION_DAYS", 4096, 128).prepareContext()
    check before.ok
    let beforeMessages = before.messages.joined()
    let beforeManifest = $manifestToJson(before.manifest)
    let newSource = memory.observeMemorySource(scope, "policy", "RETENTION_DAYS: 90")
    let reopened = openMemory(dir, @[scope])
    for id in ["base", "derived", "indirect"]:
      check reopened.readMemory(scope, id).get().state == mcsNeedsReverification
    check reopened.readMemory(scope, "independent").get().state == mcsCurrent
    check reopened.searchMemory().len == 1
    let ledger = reopened.memoryEvidence()
    check ledger.conclusions[base.sourceUri].status == csNeedsReverification
    check ledger.conclusions[derived.sourceUri].status == csNeedsReverification
    check ledger.conclusions[indirect.sourceUri].status == csNeedsReverification
    check ledger.conclusions[independent.sourceUri].status == csSupported
    # Same existing backend really holds the ordinary serialized ledger, not just RAM.
    let backend = newFileStorageBackend(dir, MemorySessionId)
    let durable = evidenceLedgerFromJson(parseJson(backend.getArtifactRaw(MemoryLedgerArtifactId)))
    check durable.conclusions[derived.sourceUri].status == csNeedsReverification
    check durable.conclusions[independent.sourceUri].status == csSupported
    backend.close()
    expect ValueError:
      discard reopened.updateMemory(scope, "base", base.revision, "still old", @[memoryDependency(source)])
    let corrected = reopened.updateMemory(scope, "base", base.revision, "RETENTION_DAYS: 90", @[memoryDependency(newSource)]).card.get()
    check corrected.state == mcsCurrent
    check reopened.readMemory(scope, "derived").get().state == mcsNeedsReverification
    discard reopened.updateMemory(scope, "derived", derived.revision, "Archive for RETENTION_DAYS: 90", @[memoryDependency(corrected)])
    let after = reopened.memoryContextRequest("RETENTION_DAYS", 4096, 128).prepareContext()
    check after.ok
    check "RETENTION_DAYS: 90" in after.messages.joined()
    check "RETENTION_DAYS: 30" notin after.messages.joined()
    check before.messages.joined() == beforeMessages
    check $manifestToJson(before.manifest) == beforeManifest
    let history = reopened.readMemory(scope, "base", base.revision).get()
    check history.text == "RETENTION_DAYS: 30"
    check not history.isCurrentRevision

  test "withdrawal and invalidation never return current knowledge or revive on old bytes":
    let dir = createTempDir("nimagent-memory-withdraw-", "")
    let scope = missionMemoryScope("M")
    let memory = openMemory(dir, @[scope])
    let oldSource = memory.observeMemorySource(scope, "source", "original")
    let note = memory.createMemory(scope, "note", "original finding", @[memoryDependency(oldSource)]).card.get()
    discard memory.withdrawMemory(scope, "note", note.revision, "operator retired this finding")
    check memory.readMemory(scope, "note").get().state == mcsWithdrawn
    check memory.searchMemory().len == 0
    let withdrawn = memory.memoryContextRequest("original", 2048, 128).prepareContext()
    check withdrawn.manifest.includedFragments.len == 0
    discard memory.observeMemorySource(scope, "source", "changed")
    let returned = memory.observeMemorySource(scope, "source", "original")
    check returned.revision != oldSource.revision
    check returned.contentSha256 == oldSource.contentSha256
    let stale = memory.readMemory(scope, "note").get()
    let refreshed = memory.updateMemory(scope, "note", stale.revision, "reverified finding", @[memoryDependency(returned)]).card.get()
    check refreshed.state == mcsCurrent
    discard memory.invalidateMemory(scope, "note", refreshed.revision, "verification cancelled")
    check memory.readMemory(scope, "note").get().state == mcsInvalidated
    check memory.searchMemory().len == 0

  test "ordinary agent sees the new revision and keeps an earlier inference snapshot":
    let dir = createTempDir("nimagent-memory-agent-", "")
    let scope = projectMemoryScope("P")
    let memory = openMemory(dir, @[scope])
    let source = memory.observeMemorySource(scope, "policy.txt", "RETENTION_DAYS: 30")
    let longText = repeat("Unrelated archival paragraph.\n", 130) & "RETENTION_DAYS: 30\n"
    let original = memory.createMemory(scope, "note", longText, @[memoryDependency(source)]).card.get()
    let provider = MemoryProvider(memory: memory, scope: scope)
    let agent = newAgent(provider = provider,
      config = AgentConfig(enableTracing: false, maxContextTokens: 4096))
    agent.useContext(memory.memoryContextStore(), 3072, 128, allowedScopes = memory.memoryScopes())
    check agent.runSync("What is RETENTION_DAYS?").status == rsCompleted
    let first = agent.lastContextManifest.get()
    check first.includedFragments.len == 1
    check first.includedFragments[0].revision == original.revision
    check first.includedFragments[0].startLine > 60
    check agent.runSync("What is RETENTION_DAYS now?").status == rsCompleted
    check provider.captures.len == 2
    check "RETENTION_DAYS: 30" in provider.captures[0]
    check "RETENTION_DAYS: 90" notin provider.captures[0]
    check "RETENTION_DAYS: 90" in provider.captures[1]
    check agent.lastContextManifest.get().includedFragments[0].revision != original.revision
    check first.includedFragments[0].revision == original.revision
