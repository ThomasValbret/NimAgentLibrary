## Public, deterministic consumer. Argument: NimAgent checkout to qualify.
import std/[json, options, os, sequtils, strutils, tempfiles]
import nimagent
import nimagent/discovery
import nimagent/workspace/scopes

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
  echo "PASS scoped dispatch, partial coverage, exact context pin, revocation, freshness and durable reuse"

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

fixture()
limitsAndPaths()
dogfood(expandFilename(if paramCount() > 0: paramStr(1) else: "."))
