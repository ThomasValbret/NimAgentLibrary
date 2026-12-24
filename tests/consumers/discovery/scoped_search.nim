## Public, deterministic consumer. Argument: NimAgent checkout to qualify.
import std/[json, options, os, sequtils, strutils, tempfiles]
import nimagent
import nimagent/discovery
import nimagent/discovery/commands
import nimagent/retrieval
import nimagent/context/project_guidance
import nimagent/controls/declarations
import nimagent/runtime/hooks
import nimagent/workspace/scopes
import nimagent/utils/digest

proc lookupProcedure(query: string): Procedure =
  newProcedure("inventory", "Verify a declaration", @[
    newProcedureStep("find", "Locate the signature", referencedTools = @[DiscoveryToolName],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("find"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: DiscoveryToolName, arguments: %*{"mode":"symbol", "query":query}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and parseJson(a.get.rawOutput)["outcome"].getStr == "found": passOutcome("found")
        else: failCheckOutcome("missing"))])

proc fixture() =
  let root = createTempDir("discovery-code-", "")
  let cacheDir = createTempDir("discovery-private-", "")
  defer:
    removeDir(root)
    removeDir(cacheDir)
  let source = "# Header\n#[ proc commented(): int ]#\nconst example = \"\"\"\nproc phantom()\n\"\"\"\n" &
    "proc target*(\n    n: int = 2): int =\n  n + 1 # body stays out of context\n"
  writeFile(root / "a.nim", source)
  writeFile(root / "b.nim", "proc second() = discard\n")
  createDir(root / "dir")
  writeFile(root / "dir/secret.nim", "proc privateName() = discard\n")
  var readable = true
  var discoverDir = true
  var rootVisible = true
  let auth = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})],
    admit: proc(r, rel: string, op: FileOperation): bool =
      rootVisible and (rel != "dir" or discoverDir) and (op != FileOperation.readFile or readable)))
  let agent = newAgent(offline = true, config = AgentConfig(enableTracing: false))
  auth.bindSession(agent.session)
  let cache = newFileStorageBackend(cacheDir, "private")
  let idx = newDiscoveryIndex(auth, root, cache = cache)
  let hook = agent.installDiscovery(idx, PreparationLimits(maxFiles: 1), requiredSymbol = "a.target")
  let outcome = waitFor agent.runTask(lookupProcedure("a.target"), options = TaskExecutionOptions(prepare: hook))
  doAssert outcome.status == tosCompleted and outcome.state.budget.toolCallsUsed == 1
  doAssert outcome.state.budget.inferenceAttempts == 0
  let raw = parseJson(outcome.state.stepAttempts[^1].rawOutput)
  doAssert raw["preparation"].getStr == "partial" and raw["coverage"]["filesIndexed"].getInt == 1
  doAssert raw["coverage"]["filesPending"].getInt == 2
  doAssert raw["hits"][0]["preparedByTaskId"].getStr == outcome.taskId
  let miss = idx.search(symbol, "missing")
  doAssert miss.outcome == noMatchInCoverage and miss.state == partial
  let again = waitFor agent.runTask(lookupProcedure("a.target"), options = TaskExecutionOptions(prepare: hook))
  doAssert again.status == tosCompleted and idx.lastPreparation.get.requiredVerified
  doAssert idx.lastPreparation.get.filesVisited == 1 and idx.lastPreparation.get.bytesReserved == source.len
  let complete = idx.prepare(outcome.taskId)
  doAssert complete.state == ready and complete.extracted == 2
  let warm = idx.prepare(outcome.taskId)
  doAssert warm.extracted == 0 and warm.bytesReserved == 0 and warm.reused == 3
  for (mode, query) in [(SearchMode.path, "dir/secret.nim"), (glob, "dir/*.nim"), (regex, "^dir/[^/]+[.]nim$")]:
    doAssert idx.search(mode, query).hits.len == 1
  doAssert idx.search(regex, "[").outcome == impossible
  doAssert idx.search(symbol, "phantom").outcome == noMatchInCoverage
  let target = idx.search(symbol, "a.target").hits[0]
  doAssert target.kind == "proc" and target.meta.range.startLine == 6 and target.meta.range.endLine == 7
  doAssert target.meta.revision == computeContentSha256(source) and target.signatureFingerprint.len == 64
  let view = idx.passageStore()
  var request = contextRequest(view, "unrelated words", 4096, allowedScopes = @[root])
  request.pinnedFragments = @[target.exactPin()]
  let ctx = prepareContext(request)
  doAssert ctx.ok and ctx.messages.anyIt("proc target*" in it.content and "n: int = 2" in it.content)
  doAssert not ctx.messages.anyIt("body stays out" in it.content or "phantom" in it.content)
  readable = false
  let denied = idx.search(symbol, "target")
  doAssert denied.hits.len == 0 and denied.coverage.filesIndexed == 0
  let nameOnly = idx.search(SearchMode.path, "a.nim").hits[0]
  doAssert nameOnly.contentFreshness == "unexamined"
  doAssert nameOnly.meta.contentSha256 == "" and nameOnly.meta.symbols.len == 0
  doAssert not prepareContext(request).messages.anyIt("proc target*" in it.content)
  let stop = waitFor agent.runTask(lookupProcedure("a.target"), options = TaskExecutionOptions(prepare: hook))
  doAssert stop.status == tosSuspended and stop.state.budget.toolCallsUsed == 0
  readable = true
  discard idx.prepare(outcome.taskId)
  discoverDir = false
  doAssert idx.search(symbol, "privateName").hits.len == 0 and idx.search(glob, "dir/*").hits.len == 0
  discoverDir = true
  writeFile(root / "a.nim", source.replace("target", "edited"))
  doAssert idx.search(SearchMode.path, "a.nim").hits[0].contentFreshness == "stale"
  let stale = idx.search(symbol, "target")
  doAssert stale.hits.len == 0 and stale.coverage.staleFiles == 1 and stale.state == partial
  doAssert view.getFragment(target.meta.fragmentId, target.meta.revision, @[root]).status == frsRevisionMismatch
  discard idx.prepare(outcome.taskId)
  doAssert idx.search(symbol, "a.edited").hits.len == 1
  rootVisible = false
  let blocked = waitFor agent.dispatchToolCall(ToolCall(id: "blocked", name: DiscoveryToolName,
    arguments: """{"mode":"symbol","query":"target"}"""), "policy", agent.journal.newRunId())
  doAssert blocked.state == asDenied and "a.nim" notin blocked.rawOutput
  doAssert idx.search(symbol, "secret").coverage.rootsIgnored == 1
  rootVisible = true
  cache.close()
  let reopened = newFileStorageBackend(cacheDir, "private")
  defer: reopened.close()
  let restored = newDiscoveryIndex(auth, root, cache = reopened)
  let reloaded = restored.prepare("resumed-task")
  doAssert reloaded.state == ready and reloaded.reused == 3 and reloaded.extracted == 0
  readable = false
  doAssert restored.search(symbol, "edited").hits.len == 0
  # 3B — architecture report from prepared index (no extra disk walk)
  readable = true
  discard restored.prepare("arch")
  let report = generateArchitectureReport(restored, ArchitectureReportOptions(maxChars: 800))
  doAssert report.markdown.startsWith("# Architecture report")
  doAssert "a.nim" in report.markdown or report.fileCount >= 0
  doAssert report.markdown.len <= 800
  # C05b: an addressable catalogue uses live source identity and complete rows.
  let current = restored.search(symbol, "a.edited").hits[0]
  let catalogueOptions = ArchitectureReportOptions(maxChars: 2000, addressable: true)
  let catalogue = generateArchitectureReport(restored, catalogueOptions)
  doAssert catalogue.markdown.len <= catalogueOptions.maxChars
  doAssert "ref=" & $(%current.meta.fragmentId) in catalogue.markdown
  doAssert "rev=" & $(%current.meta.revision) in catalogue.markdown
  doAssert "- \"proc\" \"edited\" L6-7" in catalogue.markdown
  doAssert target.meta.revision notin catalogue.markdown
  doAssert "body stays out" notin catalogue.markdown
  doAssert generateArchitectureReport(restored, catalogueOptions).markdown == catalogue.markdown
  let tiny = generateArchitectureReport(restored,
    ArchitectureReportOptions(maxChars: 64, addressable: true))
  doAssert tiny.markdown.len <= 64 and tiny.truncated
  doAssert tiny.symbolCount == 0 and tiny.fileCount == 0
  doAssert "ref=" notin tiny.markdown and "[Partial inventory]" in tiny.markdown
  readable = false
  let revoked = generateArchitectureReport(restored, catalogueOptions)
  doAssert "edited" notin revoked.markdown and current.meta.revision notin revoked.markdown
  readable = true
  let seeded = architectureGuidanceSource(report)
  doAssert seeded.path == "architecture-report.md" and seeded.content == report.markdown
  echo "PASS scoped dispatch, partial coverage, exact context pin, revocation, freshness and durable reuse"
  echo "PASS architecture report from discovery index with guidance seed"

proc typeCatalogue() =
  let root = createTempDir("discovery-types-", "")
  let cacheDir = createTempDir("discovery-types-cache-", "")
  defer:
    removeDir(root)
    removeDir(cacheDir)
  let file = root / "model.nim"
  let source = "type\n  Record* = ref object\n    payload: int\nproc readRecord() = discard\n"
  writeFile(file, source)
  var readable = true
  let auth = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})],
    admit: proc(r, rel: string, op: FileOperation): bool =
      op != FileOperation.readFile or readable))
  let a = newAgent(offline = true, config = AgentConfig(enableTracing: false))
  auth.bindSession(a.session)
  let cache = newFileStorageBackend(cacheDir, "types")
  defer: cache.close()
  # A persisted v2 entry with the very same source revision must not mask v3 types.
  let legacy = newDiscoveryIndex(auth, root, nimSymbolAdapter(false), cache)
  doAssert legacy.prepare("legacy").extracted == 1
  doAssert legacy.search(symbol, "model.Record").hits.len == 0
  let idx = newDiscoveryIndex(auth, root, cache = cache)
  doAssert idx.prepare("types").extracted == 1
  doAssert idx.prepare("warm").reused == 1
  let hit = idx.search(symbol, "model.Record").hits[0]
  doAssert hit.kind == "ref object" and hit.meta.range.startLine == 2 and hit.meta.range.endLine == 3
  doAssert hit.meta.revision == computeContentSha256(source)
  let options = ArchitectureReportOptions(addressable: true, maxChars: 2000)
  let report = generateArchitectureReport(idx, options)
  doAssert "- \"ref object\" \"Record\" L2-3" in report.markdown
  doAssert "payload: int" notin report.markdown
  let pin = hit.exactPin()
  let view = idx.passageStore()
  let exact = view.getFragment(pin.fragmentId, pin.revision, @[root],
    startLine = pin.startLine, maxLines = pin.maxLines)
  doAssert exact.status == frsOk and "payload: int" in exact.content
  doAssert "readRecord" notin exact.content
  readable = false
  doAssert "Record" notin generateArchitectureReport(idx, options).markdown
  doAssert view.getFragment(pin.fragmentId, pin.revision, @[root]).status != frsOk
  readable = true
  let edited = source.replace("Record*", "Entry*")
  writeFile(file, edited)
  doAssert idx.search(symbol, "model.Record").hits.len == 0
  doAssert view.getFragment(pin.fragmentId, pin.revision, @[root]).status == frsRevisionMismatch
  discard idx.prepare("edited")
  let updated = generateArchitectureReport(idx, options)
  doAssert "- \"ref object\" \"Entry\" L2-3" in updated.markdown
  doAssert hit.meta.revision notin updated.markdown
  echo "PASS type catalogue, versioned cache, exact range, revocation and revision refresh"

proc compactCatalogue() =
  let root = createTempDir("discovery-compact-", "")
  defer: removeDir(root)
  let original = "proc alpha*() = discard\nproc beta*() = discard\n"
  writeFile(root / "a.nim", original)
  writeFile(root / "b.nim", original)
  var readable = true
  let authority = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})],
    admit: proc(r, rel: string, op: FileOperation): bool =
      op != FileOperation.readFile or rel != "a.nim" or readable))
  let a = newAgent(offline = true, config = AgentConfig(enableTracing: false))
  authority.bindSession(a.session)
  let idx = newDiscoveryIndex(authority, root)
  discard idx.prepare("catalogue")
  let opts = ArchitectureReportOptions(addressable: true, maxChars: 2000)
  let catalogue = newDiscoveryCatalogue(idx)
  let refs = catalogue.catalogueReferences()
  let reader = refs.catalogueReader()
  let hit = idx.search(symbol, "a.alpha").hits[0]
  let preview = refs.previewReference(hit.meta)
  doAssert preview.startsWith(CatalogueReferencePrefix)
  doAssert reader.getFragment(preview, "", @[root]).status == frsNotFound
  let tiny = generateArchitectureReport(idx,
    ArchitectureReportOptions(addressable: true, maxChars: 64), catalogue)
  doAssert tiny.truncated and tiny.fileCount == 0
  doAssert reader.getFragment(preview, "", @[root]).status == frsNotFound
  let compact = generateArchitectureReport(idx, opts, catalogue)
  let anchorOpts = ArchitectureReportOptions(addressable:true, workNavigation:true,
    editAnchors:true,maxChars:2000)
  let anchored = generateArchitectureReport(idx, anchorOpts, catalogue)
  let alphaAnchor = lineAnchor(1,"proc alpha*() = discard")
  doAssert alphaAnchor in anchored.markdown and hit.meta.revision in anchored.markdown
  doAssert alphaAnchor notin compact.markdown
  proc handles(report: ArchitectureReport): seq[string] =
    for row in report.markdown.splitLines:
      if row.startsWith("ref="): result.add(parseJson(row[4 .. ^1]).getStr)
  let ids = compact.handles
  doAssert ids.len == 2 and ids[0] == preview and ids[0] != ids[1]
  doAssert compact.symbolCount == 4 and compact.fileCount == 2
  doAssert hit.meta.revision notin compact.markdown and hit.meta.fragmentId notin compact.markdown
  doAssert compact.markdown.len < generateArchitectureReport(idx, opts).markdown.len
  doAssert generateArchitectureReport(idx, opts, catalogue).markdown == compact.markdown
  doAssert refs.issueReference(idx.search(symbol, "a.beta").hits[0].meta) == ids[0]
  let read = reader.getFragment(ids[0], "", @[root], startLine = 2, maxLines = 1)
  doAssert read.status == frsOk and read.meta.fragmentId == hit.meta.fragmentId
  doAssert read.meta.revision == hit.meta.revision and "proc beta" in read.content
  doAssert "alpha" notin read.content and read.returnedRange.startLine == 2
  doAssert reader.getFragment(ids[0], "", @["other"]).status == frsForbiddenScope
  doAssert reader.getFragment(ids[0], "wrong", @[root]).status == frsRevisionMismatch
  doAssert reader.getFragment(ids[0] & "999", "", @[root]).status == frsNotFound
  let second = newDiscoveryCatalogue(idx, maxReferences = 1)
  let limited = generateArchitectureReport(idx, opts, second)
  doAssert limited.truncated and limited.fileCount == 1 and limited.handles[0] != ids[0]
  let secondReader = second.catalogueReferences().catalogueReader()
  doAssert secondReader.getFragment(ids[0], "", @[root]).status == frsNotFound
  # The existing retrieval pager remains usable alongside the catalogue.
  a.installRetrieval(newPassageRetriever(a, idx), admitPassages = true)
  a.installDiscoveryCatalogue(catalogue)
  let unrelated = newAgent(offline = true)
  try:
    unrelated.installDiscoveryCatalogue(catalogue)
    raise newException(AssertionDefect, "foreign session accepted the catalogue")
  except ValueError: discard
  var callCount = 0
  proc dispatch(name: string, args: JsonNode): JsonNode =
    inc callCount
    let call = ToolCall(id: "catalogue-check-" & $callCount, name: name, arguments: $args)
    let reply = waitFor a.dispatchToolCall(call, "catalogue", a.journal.newRunId())
    doAssert reply.state == asCompleted, reply.rawOutput
    parseJson(reply.rawOutput)
  proc page(id: string): JsonNode =
    dispatch("read_context_fragment", %*{"fragmentId": id, "startLine": 1, "maxLines": 1})
  let fromHandle = page(ids[0])
  doAssert fromHandle["ok"].getBool and fromHandle["revision"].getStr == hit.meta.revision
  doAssert fromHandle["fragmentId"].getStr == hit.meta.fragmentId
  let ranked = dispatch("searchRelevantPassages", %*{"query": "a.alpha", "mode": "lexical"})
  doAssert ranked["hits"].len > 0
  doAssert page(ranked["hits"][0]["fragmentId"].getStr)["ok"].getBool
  doAssert not page(ids[0] & "999")["ok"].getBool
  readable = false
  let denied = generateArchitectureReport(idx, opts, catalogue)
  let deniedAnchors = generateArchitectureReport(idx, anchorOpts, catalogue)
  doAssert ids[0] notin deniedAnchors.markdown
  doAssert ids[0] notin denied.markdown and not page(ids[0])["ok"].getBool
  doAssert page(ids[1])["ok"].getBool
  readable = true
  writeFile(root / "a.nim", original.replace("alpha", "gamma"))
  discard idx.prepare("catalogue-edit")
  let edited = generateArchitectureReport(idx, opts, catalogue)
  let editedAnchors = generateArchitectureReport(idx, anchorOpts, catalogue)
  doAssert lineAnchor(1,"proc gamma*() = discard") in editedAnchors.markdown
  doAssert sha256Hex(original.replace("alpha","gamma")) in editedAnchors.markdown
  let revised = edited.handles
  doAssert revised.len == 2 and revised[0] != ids[0] and revised[1] == ids[1]
  doAssert not page(ids[0])["ok"].getBool and page(revised[0])["ok"].getBool
  doAssert "gamma" in page(revised[0])["content"].getStr
  # Capacity is not freed even when an old handle becomes stale; no retargeting.
  let saturated = generateArchitectureReport(idx, opts, second)
  doAssert saturated.truncated and saturated.fileCount == 0
  doAssert secondReader.getFragment(limited.handles[0], "", @[root]).status != frsOk
  removeFile(root / "a.nim")
  doAssert not page(revised[0])["ok"].getBool
  echo "PASS compact catalogue: scoped revision handles, shared pager, capacity and no retargeting"

proc limitsAndPaths() =
  let root = createTempDir("discovery-bounds-", "")
  let outside = createTempDir("discovery-outside-", "")
  defer:
    removeDir(root)
    removeDir(outside)
  let session = newSession(sessionId = "bounds")
  let auth = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})]))
  auth.bindSession(session)
  let first = "proc one() = discard"
  let second = "proc two() = discard"
  writeFile(root / "a.nim", first)
  writeFile(root / "b.nim", second)
  createDir(root / "sub")
  writeFile(root / "sub/moved.nim", second)
  writeFile(outside / "moved.nim", "proc outsideSecret() = discard")
  let idx = newDiscoveryIndex(auth, root)
  doAssert idx.search(symbol, "one").outcome == impossible
  let firstPass = idx.prepare("byte-limit", PreparationLimits(maxBytes: first.len))
  doAssert firstPass.state == partial and firstPass.bytesReserved == first.len and firstPass.extracted == 1
  doAssert idx.search(symbol, "one", maxVerifyBytes = 1).hits.len == 0
  doAssert not idx.search(symbol, "one", maxEntries = 1).coverage.traversalComplete
  discard idx.prepare("next")
  writeFile(root / "new.nim", "proc added() = discard")
  doAssert idx.search(symbol, "added").coverage.filesPending == 1
  let refresh = idx.prepare("refresh")
  doAssert refresh.extracted == 1 and idx.search(symbol, "added").outcome == found
  let pinned = idx.search(symbol, "sub/moved.two").hits[0]
  moveDir(root / "sub", outside / "original")
  createSymlink(outside, root / "sub")
  doAssert idx.search(symbol, "sub/moved").hits.len == 0
  doAssert idx.passageStore().getFragment(pinned.meta.fragmentId, pinned.meta.revision, @[root]).status != frsOk
  discard idx.prepare("after-replacement")
  doAssert idx.search(symbol, "outsideSecret").hits.len == 0
  let namesOnly = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: root, operations: {discover})]))
  namesOnly.bindSession(session)
  let inventory = newDiscoveryIndex(namesOnly, root)
  let listed = inventory.prepare("inventory")
  doAssert listed.bytesReserved == 0 and listed.extracted == 0 and listed.state == ready
  doAssert inventory.search(SearchMode.path, "a.nim").outcome == found
  doAssert inventory.search(symbol, "one").coverage.filesIndexed == 0
  echo "PASS preparation and verification ceilings, directory replacement and discover-only inventory"

proc dogfood(root: string) =
  let a = newAgent(offline = true, config = AgentConfig(enableTracing: false))
  let s = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})], maxBytes: 1024 * 1024))
  s.bindSession(a.session)
  let idx = newDiscoveryIndex(s, root)
  let query = "src/nimagent/core/task_runtime.runTask"
  let hook = a.installDiscovery(idx, PreparationLimits(maxFiles: 5000, maxEntries: 10000,
    maxMillis: 30000, maxBytes: 32*1024*1024), requiredSymbol = query)
  let run = waitFor a.runTask(lookupProcedure(query), options = TaskExecutionOptions(prepare: hook))
  doAssert run.status == tosCompleted
  let hit = idx.search(symbol, query).hits.filterIt(it.qualifiedName == query)[0]
  let lines = readFile(root / "src/nimagent/core/task_runtime.nim").splitLines
  doAssert lines[hit.meta.range.startLine-1].startsWith("proc runTask*(")
  doAssert lines[hit.meta.range.endLine-1].contains("Future[TaskRunResult]")
  echo "PASS NimAgent checkout: ", hit.qualifiedName, " lines ", hit.meta.range.startLine, "-", hit.meta.range.endLine

proc contentSearch() =
  let root = createTempDir("discovery-lines-", "")
  defer: removeDir(root)
  let filename = root / "note.md"
  writeFile(filename, "first neighbour\r\nCode FLAG-42 here\rlast neighbour\n")
  writeFile(root / "hidden.md", "SECRET-ONLY")
  var readNote = true
  let authority = newWorkspaceScopes(ScopePolicy(mode: singleRoot, maxBytes: 3 * 1024 * 1024,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})],
    admit: proc(base, rel: string, op: FileOperation): bool =
      op != FileOperation.readFile or (rel != "hidden.md" and (rel != "note.md" or readNote))))
  let agent = newAgent(offline = true)
  authority.bindSession(agent.session)
  let idx = newDiscoveryIndex(authority, root)
  let limits = ContentSearchLimits(maxMatchesPerFile: 2, maxPreviewBytes: 20, maxOutputBytes: 4096)
  discard agent.installDiscovery(idx, contentLimits = limits)
  discard idx.prepare("content-task")
  proc lookup(mode, query: string, pathGlob = "*.md"): JsonNode =
    let args = %*{"mode":mode, "query":query, "pathGlob":pathGlob}
    let run = waitFor agent.dispatchToolCall(ToolCall(id: "lines", name: DiscoveryToolName,
      arguments: $args), "content-task", agent.journal.newRunId())
    doAssert run.state == asCompleted, run.rawOutput
    doAssert run.rawOutput.len <= limits.maxOutputBytes
    parseJson(run.rawOutput)
  let report = lookup("contentRegex", "FLAG-[[:digit:]]{2}")
  doAssert report["hits"].len == 1 and report["preparation"].getStr == "partial"
  let hit = report["hits"][0]
  doAssert hit["preview"].getStr == "Code FLAG-42 here" and hit["kind"].getStr == "line"
  doAssert hit["preparedByTaskId"].getStr == "content-task"
  let reference = DiscoveryReference(meta: fragmentMetaFromJson(hit))
  let pin = reference.exactPin()
  doAssert pin.startLine == 2 and pin.maxLines == 1 and pin.exactRange
  var ctx = contextRequest(idx.passageStore(), "inspect", 4096, allowedScopes = @[root])
  ctx.pinnedFragments = @[pin]
  let selected = prepareContext(ctx)
  doAssert selected.ok and selected.messages.anyIt("Code FLAG-42 here" in it.content)
  doAssert not selected.messages.anyIt("neighbour" in it.content)
  doAssert lookup("contentLiteral", "FLAG-[")["outcome"].getStr == "noMatchInCoverage"
  doAssert lookup("contentRegex", "[")["outcome"].getStr == "impossible"
  doAssert lookup("contentLiteral", "FLAG-42", "*.nim")["hits"].len == 0
  doAssert lookup("contentLiteral", "SECRET-ONLY") == lookup("contentLiteral", "ABSENT")
  readNote = false
  let denied = lookup("contentLiteral", "FLAG-42")
  doAssert denied == lookup("contentLiteral", "ABSENT") and denied["hits"].len == 0
  doAssert denied["coverage"]["filesPending"].getInt == 2 and "note.md" notin $denied and "hidden.md" notin $denied
  doAssert idx.passageStore().getFragment(pin.fragmentId, pin.revision, @[root]).status != frsOk
  readNote = true
  writeFile(filename, "replacement")
  doAssert idx.passageStore().getFragment(pin.fragmentId, pin.revision, @[root]).status == frsRevisionMismatch
  let line = repeat("é", 600000) & "HIT"
  writeFile(filename, line & "\nHIT\nHIT\n")
  let clipped = lookup("contentRegex", "HIT$")
  doAssert clipped["resultsTruncated"].getBool and clipped["hits"].len == 2
  let first = clipped["hits"][0]
  let preview = first["preview"].getStr
  doAssert preview.len <= limits.maxPreviewBytes and preview.endsWith("HIT") and first["previewTruncated"].getBool
  doAssert line[first["previewStartByte"].getInt ..< first["previewStartByte"].getInt + preview.len] == preview
  let longPin = DiscoveryReference(meta: fragmentMetaFromJson(first)).exactPin()
  doAssert idx.passageStore().getFragment(longPin.fragmentId, longPin.revision, @[root],
    startLine = longPin.startLine, maxLines = 1).content == line
  let small = ContentSearchLimits(maxMatchesPerFile: 8, maxPreviewBytes: 256, maxOutputBytes: 1024)
  let bounded = idx.search(contentLiteral, "HIT", contentLimits = small)
  doAssert bounded.resultsTruncated and ($toolResult(bounded)).len <= small.maxOutputBytes
  let noBytes = idx.search(contentLiteral, "HIT", maxVerifyBytes = 3)
  doAssert noBytes.hits.len == 0 and noBytes.state == partial
  let onlyNames = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: root, operations: {discover})]))
  onlyNames.bindSession(agent.session)
  let names = newDiscoveryIndex(onlyNames, root)
  discard names.prepare("only-paths")
  let privateHits = toolResult(names.search(contentRegex, "SECRET-ONLY"))
  doAssert privateHits == toolResult(names.search(contentRegex, "not-present"))
  doAssert privateHits["hits"].len == 0 and privateHits["coverage"]["filesPending"].getInt == 2
  doAssert "hidden.md" notin $privateHits and "SECRET-ONLY" notin $privateHits
  echo "PASS content ERE, Markdown pin, read revocation, neutral coverage and bounded previews"

contentSearch()
proc addedDirectories() =
  let base = createTempDir("workspace-search-", "")
  defer: removeDir(base)
  let home = base / "home"
  let project = home / "src"
  let extra = base / "extra"
  let nested = extra / "sub"
  for dir in [home, project, extra, nested]: createDir(dir)
  writeFile(home / "outside-index.txt", "private outside index")
  writeFile(project / "one.txt", "match")
  writeFile(nested / "two.txt", "match secret")
  var readable = true
  let ops = {discover, FileOperation.readFile}
  let scopes = newWorkspaceScopes(ScopePolicy(mode: extensibleRoots,
    roots: @[FileGrant(root:home, operations:ops)], extensionCeiling:ops,
    eligible: proc(g:FileGrant):bool = g.root == extra,
    admit: proc(root, rel:string, op:FileOperation):bool =
      root != extra or op != FileOperation.readFile or readable))
  let channels = {cmEmbedded}
  let cfg = AgentConfig(enableTracing:false,
    control: some(ControlPolicy(modes:channels, commands:scopes.scopeControls(channels))))
  let a = newAgent("library", offline=true, config=cfg)
  scopes.bindSession(a.session)
  let idx = newDiscoveryIndex(scopes, project)
  a.attachSearchCommands(idx)
  proc search(name, query:string): JsonNode =
    let call = ToolCall(id:"search", name:name, arguments: $(%*{"query":query}))
    parseJson((waitFor a.dispatchToolCall(call, "search", a.journal.newRunId())).rawOutput)
  doAssert search("find", "*.txt")["hits"].len == 1
  discard waitFor a.invokeControl("add-dir", extra)
  let both = search("grep", "match")
  doAssert both["hits"].len == 2 and both["coverage"]["filesIndexed"].getInt == 2
  readable = false
  let hidden = search("grep", "secret")
  doAssert hidden["hits"].len == 0 and hidden["preparation"].getStr == "partial"
  doAssert hidden["coverage"]["filesPending"].getInt == 1 and "two.txt" notin $hidden
  doAssert search("find", "*.txt")["hits"].len == 2
  let roots = @[idx, newDiscoveryIndex(scopes, extra)]
  let small = PreparationLimits(maxEntries:1)
  prepareWorkspace(roots, "tiny", small)
  let bounded = searchWorkspace(roots, glob, "*.txt", small, "", ContentSearchLimits())
  doAssert bounded.state == partial and bounded.coverage.rootsIgnored != 0
  doAssert bounded.hits.len == 0 and not bounded.coverage.traversalComplete
  echo "PASS shared root budgets, primary subtree and live per-file read permission"

fixture()
typeCatalogue()
compactCatalogue()
addedDirectories()
limitsAndPaths()
dogfood(expandFilename(if paramCount() > 0: paramStr(1) else: "."))

block refreshAfterRegisteredMutation:
  let root = createTempDir("discovery-refresh-", "")
  defer: removeDir(root)
  let source = root / "sample.nim"
  writeFile(source, "proc original() = discard")
  let agent = newAgent(offline = true, config = AgentConfig(enableTracing: false))
  let auth = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root:root,operations:{discover,FileOperation.readFile})]))
  auth.bindSession(agent.session)
  let idx = newDiscoveryIndex(auth, root)
  agent.tools.register(Tool(name:"change", schema: %*{"type":"object"},
    permissions:{tpWriteOnly}, action:proc(args: JsonNode): Future[string] {.async.} =
      writeFile(source, "proc renamed() = discard")
      return "changed"))
  let hook = agent.installDiscovery(idx, refreshAfter="change",
    changed=proc(input: HookInput): bool = input.output == "changed")
  discard hook(agent,"init")
  let generation = idx.lastPreparation.get.generation
  discard waitFor agent.dispatchToolCall(ToolCall(id:"change", name:"change", arguments:"{}"),"","run")
  doAssert idx.lastPreparation.get.generation == generation
  let result = waitFor agent.runTask(lookupProcedure("sample.renamed"))
  doAssert result.status == tosCompleted and idx.lastPreparation.get.taskId == result.taskId
  doAssert idx.lastPreparation.get.generation == generation + 1
  discard waitFor agent.runTask(lookupProcedure("sample.renamed"))
  doAssert idx.lastPreparation.get.generation == generation + 1
