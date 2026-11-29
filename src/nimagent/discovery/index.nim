## A host-owned, single-root discovery index. Only a query can project its
## entries into agent-visible results. Coverage always describes the live view.
import std/[algorithm, deques, json, jsonutils, monotimes, options, os, sets, strutils, tables, times]
import ../context/[evidence, store_contract, task_assembler]
import ../workspace/[project_files, scopes]
import ../storage/backend
import ../memory/session
import ../utils/provider_send_registry
import ./[symbols, content]
export ContentSearchLimits

type
  PreparationState* = enum ready, partial, unavailable
  SearchOutcome* = enum found, noMatchInCoverage, impossible
  SearchMode* = enum path, glob, regex, symbol, contentLiteral, contentRegex
  PreparationLimits* = object
    maxFiles*: int = 1200
    maxEntries*: int = 6000
    maxBytes*: int = 8 * 1024 * 1024
    maxMillis*: int = 2000 ## Cooperative deadline between bounded filesystem operations.
  PreparationReceipt* = object
    state*: PreparationState
    taskId*: string
    elapsedUs*: int64
    requiredVerified*: bool
    filesVisited*, bytesReserved*, extracted*, reused*: int
    generation*: int
  Coverage* = object
    filesIndexed*, filesPending*, staleFiles*, rootsIgnored*, directoriesPending*, generation*: int
    traversalComplete*: bool
    adapter*, indexId*: string
  DiscoveryReference* = object
    meta*: EvidenceFragmentMeta
    relativePath*: string
    passageText*: string ## Authorized routine text, or a bounded matching line preview.
    previewStartByte*: int
    previewTruncated*: bool
    qualifiedName*, kind*, signatureFingerprint*, freshness*, contentFreshness*, preparedByTaskId*: string
  SearchResult* = object of RootObj
    state*: PreparationState
    outcome*: SearchOutcome
    coverage*: Coverage
    hits*: seq[DiscoveryReference]
    resultsTruncated*: bool
  Entry = object
    scope, pathIdentity, pathRevision, pathTaskId, stamp, revision, taskId: string
    contentStamp, contentRevision: string ## Live full-text search witness, independent of symbol preparation.
    symbols: seq[DiscoveredSymbol]
  DiscoveryIndex* = ref object
    authority: WorkspaceScopes
    root: string
    adapter: SymbolAdapter
    cache: StorageBackend
    files: Table[string, Entry]
    symbolFiles: Table[string, string] ## Private exact lookup for required evidence in a partial index.
    directories: Table[string, tuple[stamp: string, names: seq[string]]]
    queue: Deque[string]
    seen: HashSet[string]
    generation: int
    id: string
    last: Option[PreparationReceipt]
    missed, rootListed: bool

proc newDiscoveryIndex*(authority: WorkspaceScopes, root: string,
                        adapter = nimSymbolAdapter(), cache: StorageBackend = nil): DiscoveryIndex =
  if authority == nil or not root.isAbsolute or normalizedPath(root) != root or
      adapter.extract == nil or adapter.id.len == 0 or adapter.extension.len < 2:
    raise newException(ValueError, "Expected an absolute root and versioned symbol adapter")
  if cache != nil: authority.protectPrivateCache(cache)
  DiscoveryIndex(authority: authority, root: root, adapter: adapter, cache: cache, id: newProviderSendId("discovery"))

proc lastPreparation*(idx: DiscoveryIndex): Option[PreparationReceipt] = idx.last

proc checkLimits(limits: PreparationLimits) =
  if limits.maxFiles <= 0 or limits.maxEntries <= 0 or limits.maxBytes <= 0 or limits.maxMillis <= 0:
    raise newException(ValueError, "Discovery limits must be positive")

proc loadSymbols(idx: DiscoveryIndex, rel, content, revision, taskId: string,
                 receipt: var PreparationReceipt): seq[DiscoveredSymbol] =
  let key = "discovery_" & computeContentSha256($(%[idx.adapter.id, rel, revision]))
  if idx.cache != nil and idx.cache.hasArtifact(key):
    try:
      result = parseJson(idx.cache.getArtifactRaw(key)).jsonTo(seq[DiscoveredSymbol])
      inc receipt.reused
      return
    except ValueError, IOError: discard # A missing/obsolete cache can be rebuilt from authorized input.
  result = idx.adapter.extract(rel, content)
  inc receipt.extracted
  if idx.cache != nil:
    discard idx.cache.putArtifact(idx.cache.fixedSessionId(), taskId, "", "discovery",
      $toJson(result), "indexed", preferredArtifactId = key)

proc forgetSymbols(idx: DiscoveryIndex, rel: string) =
  for item in idx.files.getOrDefault(rel).symbols:
    if idx.symbolFiles.getOrDefault(item.qualifiedName) == rel:
      idx.symbolFiles.del(item.qualifiedName)

proc hasSymbol(entry: Entry, qualifiedName: string): bool =
  if qualifiedName.len == 0: return false
  for item in entry.symbols:
    if item.qualifiedName == qualifiedName: return true

proc rootAuthorized*(idx: DiscoveryIndex): bool =
  try: return idx.authority.inspectScopedEntry(idx.root, "").info.isDirectory
  except CatchableError: return false

proc prepare*(idx: DiscoveryIndex, taskId: string, limits = PreparationLimits(),
              requiredSymbol = ""): PreparationReceipt =
  limits.checkLimits()
  if taskId.len == 0: raise newException(ValueError, "Expected existing task id")
  let started = getMonoTime()
  result.taskId = taskId
  if idx.queue.len == 0:
    inc idx.generation
    idx.seen.clear()
    idx.queue.addLast("")
    idx.rootListed = idx.directories.hasKey("") and idx.rootAuthorized()
    idx.missed = false
  result.generation = idx.generation
  let deadline = started + initDuration(milliseconds = limits.maxMillis)
  var visited = 0
  var witness = ""
  var preferred = idx.symbolFiles.getOrDefault(requiredSymbol)
  while (idx.queue.len > 0 or preferred.len > 0) and visited < limits.maxEntries and result.filesVisited < limits.maxFiles and
      getMonoTime() < deadline:
    let rel = if preferred.len > 0: preferred else: idx.queue.popFirst()
    preferred = ""
    inc visited
    try:
      let entry = idx.authority.inspectScopedEntry(idx.root, rel)
      if entry.info.isDirectory:
        var names = idx.authority.scopedEntryNames(idx.root, rel)
        names.sort()
        idx.directories[rel] = (entry.info.stamp, names)
        idx.seen.incl(rel)
        for name in names: idx.queue.addLast(rel / name)
        if rel.len == 0: idx.rootListed = true
        continue
      inc result.filesVisited
      idx.seen.incl(rel)
      var old = idx.files.getOrDefault(rel)
      if old.scope != entry.scope or old.pathIdentity != entry.info.identity:
        idx.forgetSymbols(rel)
        old = Entry(scope: entry.scope, pathIdentity: entry.info.identity, pathTaskId: taskId,
          pathRevision: "path-" & computeContentSha256($(%[entry.scope, rel, entry.info.identity])))
        idx.files[rel] = old
      if not rel.endsWith(idx.adapter.extension): continue
      try: discard idx.authority.inspectScopedEntry(idx.root, rel, content = true)
      except ValueError: continue # Discover-only file contributes a path only.
      let current = old.stamp == entry.info.stamp and old.revision.len > 0
      let verifyCached = current and witness.len == 0 and old.hasSymbol(requiredSymbol)
      if current and not verifyCached:
        inc result.reused
        continue
      if entry.info.size > limits.maxBytes:
        idx.missed = true
        continue
      if entry.info.size > limits.maxBytes - result.bytesReserved:
        idx.queue.addFirst(rel)
        break
      let size = int(entry.info.size)
      result.bytesReserved += size
      let content = idx.authority.readScopedText(idx.root, rel, size)
      let revision = computeContentSha256(content)
      var symbols: seq[DiscoveredSymbol]
      if current and old.revision == revision:
        symbols = old.symbols
        inc result.reused
      else:
        symbols = idx.loadSymbols(rel, content, revision, taskId, result)
      let after = idx.authority.inspectScopedEntry(idx.root, rel, content = true)
      if after.info.stamp == entry.info.stamp and after.scope == entry.scope:
        if revision != old.revision:
          idx.forgetSymbols(rel)
          for item in symbols: idx.symbolFiles[item.qualifiedName] = rel
        old.stamp = entry.info.stamp
        old.revision = revision
        old.taskId = taskId
        old.symbols = symbols
        idx.files[rel] = old
        if old.hasSymbol(requiredSymbol): witness = rel
      else: idx.missed = true
    except CatchableError:
      if rel.len == 0: idx.rootListed = false
      idx.missed = true
  if idx.queue.len == 0:
    var removed: seq[string]
    for rel in idx.files.keys:
      if rel notin idx.seen: removed.add(rel)
    for rel in removed:
      idx.forgetSymbols(rel)
      idx.files.del(rel)
    removed.setLen(0)
    for rel in idx.directories.keys:
      if rel notin idx.seen: removed.add(rel)
    for rel in removed: idx.directories.del(rel)
  result.state = if not idx.rootListed: unavailable
                 elif idx.queue.len > 0 or idx.missed: partial
                 else: ready
  if witness.len > 0:
    try:
      let check = idx.authority.inspectScopedEntry(idx.root, witness, content = true)
      let entry = idx.files[witness]
      result.requiredVerified = check.scope == entry.scope and check.info.stamp == entry.stamp
    except CatchableError: discard
  result.elapsedUs = (getMonoTime() - started).inMicroseconds
  idx.last = some(result)

when defined(linux):
  import std/posix

proc hitJson(hit: DiscoveryReference): JsonNode =
  result = fragmentMetaToJson(hit.meta)
  result["kind"] = %hit.kind
  result["qualifiedName"] = %hit.qualifiedName
  result["signatureFingerprint"] = %hit.signatureFingerprint
  result["freshness"] = %hit.freshness
  result["contentFreshness"] = %hit.contentFreshness
  result["preparedByTaskId"] = %hit.preparedByTaskId
  if hit.kind == "line":
    result["preview"] = %hit.passageText
    result["previewStartByte"] = %hit.previewStartByte
    result["previewTruncated"] = %hit.previewTruncated

proc toolResult*(r: SearchResult): JsonNode =
  result = %*{"preparation": $r.state, "outcome": $r.outcome, "coverage": toJson(r.coverage),
    "resultsTruncated": r.resultsTruncated, "hits": newJArray()}
  for hit in r.hits: result["hits"].add(hitJson(hit))

proc boundOutput(r: var SearchResult, budget: int) =
  let hits = move(r.hits)
  var used = ($toolResult(r)).len
  if used > budget:
    raise newException(ValueError, "Content output limit cannot hold the coverage metadata")
  for hit in hits:
    let size = ($hitJson(hit)).len + ord(r.hits.len > 0)
    if size > budget - used:
      r.resultsTruncated = true
      break
    used += size
    r.hits.add(hit)

proc addHit(r: var SearchResult, hit: DiscoveryReference, limit: int) =
  if r.hits.len < limit: r.hits.add(hit)
  else: r.resultsTruncated = true

proc contentFreshness(idx: DiscoveryIndex, rel, scope: string, info: ProjectEntryInfo, entry: Entry): string =
  if not rel.endsWith(idx.adapter.extension): return "unexamined"
  let current = try: idx.authority.inspectScopedEntry(idx.root, rel, content = true)
                except ValueError: return "unexamined"
                except CatchableError: return "pending"
  if entry.revision.len == 0 or entry.scope != current.scope: return "pending"
  if current.scope != scope or entry.stamp != current.info.stamp or entry.stamp != info.stamp: return "stale"
  "current"

proc inspectFile(idx: DiscoveryIndex, rel, scope: string, info: ProjectEntryInfo, mode: SearchMode,
                 pattern: string, limit: int, verifyBytes: var int, passages: bool,
                 matchesPath: proc(rel: string): bool {.closure.}, r: var SearchResult) =
  let entry = idx.files.getOrDefault(rel)
  let uri = idx.root / rel
  var meta = EvidenceFragmentMeta(fragmentId: "source:" & uri, sourceUri: uri, scope: scope, sourceKind: eskFile)
  if mode != symbol:
    if entry.scope != scope or entry.pathIdentity != info.identity:
      inc r.coverage.filesPending
      return
    inc r.coverage.filesIndexed
    if matchesPath(rel):
      meta.revision = entry.pathRevision
      r.addHit(DiscoveryReference(meta: meta, relativePath: rel, kind: "file", freshness: "current", preparedByTaskId: entry.pathTaskId,
        contentFreshness: idx.contentFreshness(rel, scope, info, entry)), limit)
    return
  case idx.contentFreshness(rel, scope, info, entry)
  of "current": discard
  of "unexamined": return
  of "stale":
    inc r.coverage.staleFiles
    inc r.coverage.filesPending
    return
  else:
    inc r.coverage.filesPending
    return
  var verified = false
  for item in entry.symbols:
    if pattern notin item.qualifiedName: continue
    if not verified:
      if info.size > verifyBytes:
        inc r.coverage.filesPending
        return
      verifyBytes -= int(info.size)
      let content = try: idx.authority.readScopedText(idx.root, rel, int(info.size))
                    except CatchableError:
                      inc r.coverage.filesPending
                      return
      if computeContentSha256(content) != entry.revision:
        idx.files[rel].stamp = ""
        inc r.coverage.staleFiles
        inc r.coverage.filesPending
        return
      verified = true
      meta.revision = entry.revision
      meta.contentSha256 = entry.revision
    meta.symbols = @[item.qualifiedName]
    meta.range = item.range
    var text = ""
    if passages:
      text = item.signatureText
      if item.docText.len > 0:
        text.add("\n" & item.docText)
        meta.range.endLine = max(meta.range.endLine, item.docEndLine)
    r.addHit(DiscoveryReference(meta: meta, relativePath: rel, passageText: text, qualifiedName: item.qualifiedName, kind: item.kind,
      signatureFingerprint: item.signatureFingerprint, freshness: "current", contentFreshness: "current",
      preparedByTaskId: entry.taskId), limit)
  inc r.coverage.filesIndexed

proc inspectContent(idx: DiscoveryIndex, rel, scope: string, info: ProjectEntryInfo,
                    limits: ContentSearchLimits, limit: int, verifyBytes: var int,
                    deadline: MonoTime, locate: proc(line: string): int {.closure.},
                    r: var SearchResult) =
  # Commit hits and match-dependent flags only after the last permission check.
  let entry = idx.files.getOrDefault(rel)
  try:
    let before = idx.authority.inspectScopedEntry(idx.root, rel, content = true)
    if before.scope != scope or entry.scope != scope or entry.pathIdentity != before.info.identity or
        before.info.stamp != info.stamp or before.info.size > verifyBytes:
      inc r.coverage.filesPending
      return
    verifyBytes -= int(before.info.size)
    let text = idx.authority.readScopedText(idx.root, rel, int(before.info.size))
    let matched = matchingLines(text, locate, limits, limit - r.hits.len, deadline)
    let revision = if matched.lines.len > 0: computeContentSha256(text) else: ""
    let after = idx.authority.inspectScopedEntry(idx.root, rel, content = true)
    if matched.timedOut or getMonoTime() >= deadline or after.scope != scope or after.info.stamp != before.info.stamp:
      inc r.coverage.filesPending
      return
    inc r.coverage.filesIndexed
    r.resultsTruncated = r.resultsTruncated or matched.truncated
    if matched.lines.len == 0: return
    idx.files[rel].contentStamp = before.info.stamp
    idx.files[rel].contentRevision = revision
    let uri = idx.root / rel
    for m in matched.lines:
      let meta = EvidenceFragmentMeta(fragmentId: "source:" & uri, sourceUri: uri, scope: scope,
        sourceKind: eskFile, revision: revision, contentSha256: revision, range: m.location)
      r.hits.add(DiscoveryReference(meta: meta, relativePath: rel, kind: "line",
        freshness: "current", contentFreshness: "current", preparedByTaskId: entry.pathTaskId,
        passageText: m.preview, previewStartByte: m.previewStartByte, previewTruncated: m.previewTruncated))
  except CatchableError:
    inc r.coverage.filesPending

proc scan(idx: DiscoveryIndex, mode: SearchMode, pattern: string, passages: bool,
             maxResults = 20, maxEntries = 6000, maxMillis = 2000,
             maxVerifyBytes = 4 * 1024 * 1024, pathGlob = "",
             contentLimits = ContentSearchLimits()): SearchResult =
  result = SearchResult(state: unavailable, outcome: impossible,
    coverage: Coverage(generation: idx.generation, adapter: idx.adapter.id, indexId: idx.id))
  let searchContent = mode in {contentLiteral, contentRegex}
  if searchContent:
    if not contentLimits.valid: raise newException(ValueError, "Invalid content search limits")
    if ($toolResult(result)).len + 128 > contentLimits.maxOutputBytes:
      raise newException(ValueError, "Content output limit cannot hold the coverage metadata")
  if idx.generation == 0 or (not passages and pattern.len notin 1..256) or '\0' in pattern or
      maxResults notin 1..(if passages: 8192 else: 64) or maxEntries <= 0 or maxMillis <= 0 or maxVerifyBytes <= 0: return
  if pathGlob.len > 256 or '\0' in pathGlob or (pathGlob.len > 0 and not searchContent): return
  when defined(linux):
    var compiled {.noinit.}: PosixRegex
    let useEre = mode in {regex, contentRegex}
    if useEre and not compiled.compileEre(pattern): return
    defer:
      if useEre: compiled.close()
    proc matchesPath(rel: string): bool =
      case mode
      of path: rel == pattern
      of glob: fnmatch(pattern.cstring, rel.cstring, FNM_PATHNAME) == 0
      of regex: compiled.matchOffset(rel) >= 0
      of symbol, contentLiteral, contentRegex: false
    proc locate(line: string): int =
      if mode == contentRegex: compiled.matchOffset(line) else: line.find(pattern)
    let deadline = getMonoTime() + initDuration(milliseconds = maxMillis)
    var pending = initDeque[string]()
    pending.addLast("")
    var visited = 0
    var verifyBytes = maxVerifyBytes
    var listedRoot = false
    var interrupted = false
    while pending.len > 0:
      if visited >= maxEntries or getMonoTime() >= deadline:
        interrupted = true
        break
      let rel = pending.popFirst()
      inc visited
      try:
        let current = idx.authority.inspectScopedEntry(idx.root, rel)
        if current.info.isDirectory:
          let known = idx.directories.getOrDefault(rel)
          var names = known.names
          if known.stamp != current.info.stamp or idx.authority.hasDynamicVisibility():
            names = idx.authority.scopedEntryNames(idx.root, rel)
            names.sort()
          for name in names: pending.addLast(rel / name)
          if rel.len == 0: listedRoot = true
          continue
        if searchContent:
          if pathGlob.len == 0 or fnmatch(pathGlob.cstring, rel.cstring, FNM_PATHNAME) == 0:
            idx.inspectContent(rel, current.scope, current.info, contentLimits, maxResults,
              verifyBytes, deadline, locate, result)
          continue
        inspectFile(idx, rel, current.scope, current.info, mode, pattern, maxResults,
          verifyBytes, passages, matchesPath, result)
      except CatchableError:
        if rel.len == 0: inc result.coverage.rootsIgnored
        else: inc result.coverage.directoriesPending
    result.coverage.traversalComplete = listedRoot and not interrupted and result.coverage.directoriesPending == 0
    if not listedRoot: return
    result.state = if result.coverage.traversalComplete and result.coverage.filesPending == 0: ready else: partial
    result.outcome = if result.hits.len > 0: found
                     elif result.state == partial and result.coverage.filesIndexed == 0: impossible
                     else: noMatchInCoverage
    if searchContent: result.boundOutput(contentLimits.maxOutputBytes)

proc search*(idx: DiscoveryIndex, mode: SearchMode, pattern: string,
             maxResults = 20, maxEntries = 6000, maxMillis = 2000, maxVerifyBytes = 4 * 1024 * 1024,
             pathGlob = "", contentLimits = ContentSearchLimits()): SearchResult =
  idx.scan(mode, pattern, false, maxResults, maxEntries, maxMillis, maxVerifyBytes, pathGlob, contentLimits)

proc authorizedPassages*(idx: DiscoveryIndex, limit = 2048): SearchResult =
  ## Both rankers see the same bounded inventory. All names and text in this
  ## snapshot are content-derived and must be reauthorized before admission.
  result = idx.scan(symbol, "", true, maxResults = limit)
  if result.resultsTruncated: result.state = partial

proc exactPin*(reference: DiscoveryReference): PinnedFragmentRequest =
  let m = reference.meta
  if m.range.startLine < 1 or m.range.endLine < m.range.startLine or m.contentSha256.len == 0:
    raise newException(ValueError, "Expected a versioned content range")
  PinnedFragmentRequest(fragmentId: m.fragmentId, revision: m.revision, exactRange: true,
    startLine: m.range.startLine, maxLines: m.range.endLine - m.range.startLine + 1)

type DiscoveryPassageStore = ref object of ContextFragmentStore
  index: DiscoveryIndex

proc passageStore*(idx: DiscoveryIndex): ContextFragmentStore =
  ## Read-through view for exact pins. It retains no content between preparations.
  DiscoveryPassageStore(index: idx)

method getFragment(store: DiscoveryPassageStore, fragmentId: string, revision = "",
    allowedScopes: seq[string], forbiddenDataSubjects: seq[string] = @[],
    startLine = 1, maxLines = 0, maxBytes = 0): FragmentReadResult =
  let idx = store.index
  let prefix = "source:" & (if idx.root.endsWith(DirSep): idx.root else: idx.root & DirSep)
  if not fragmentId.startsWith(prefix): return FragmentReadResult(status: frsNotFound)
  let rel = fragmentId[prefix.len..^1]
  try:
    let live = idx.authority.inspectScopedEntry(idx.root, rel, content = true)
    if not isScopeAllowed(live.scope, allowedScopes):
      return FragmentReadResult(status: frsForbiddenScope)
    let entry = idx.files.getOrDefault(rel)
    if entry.scope != live.scope or entry.pathIdentity != live.info.identity:
      return FragmentReadResult(status: frsNotFound)
    let wanted = if revision.len > 0: revision
                 elif entry.revision.len > 0: entry.revision
                 else: entry.contentRevision
    if wanted.len == 0: return FragmentReadResult(status: frsNotFound)
    if not ((wanted == entry.revision and live.info.stamp == entry.stamp) or
            (wanted == entry.contentRevision and live.info.stamp == entry.contentStamp)):
      return FragmentReadResult(status: frsRevisionMismatch)
    let content = idx.authority.readScopedText(idx.root, rel, int(live.info.size))
    if computeContentSha256(content) != wanted: return FragmentReadResult(status: frsRevisionMismatch)
    let sliced = sliceLinesBounded(content, startLine, maxLines, maxBytes)
    let meta = EvidenceFragmentMeta(fragmentId: fragmentId, sourceUri: idx.root / rel, scope: live.scope,
      sourceKind: eskFile, revision: wanted, contentSha256: wanted,
      range: FragmentRange(startLine: 1, endLine: sliced.sliceRange.totalLines,
        totalLines: sliced.sliceRange.totalLines, totalBytes: content.len))
    return FragmentReadResult(status: frsOk, meta: meta, content: sliced.text,
      returnedRange: sliced.sliceRange, nextStartLine: sliced.nextStartLine)
  except CatchableError:
    return FragmentReadResult(status: frsContentUnavailable)

proc boundTo*(idx: DiscoveryIndex, s: Session): bool =
  idx.authority.belongsTo(s)
