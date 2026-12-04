## nimagent - Storage Backends, Durability Contract & Retention Policies
## =====================================================================
## Provides:
## - `MemoryStorageBackend` (default, 100% RAM, zero implicit disk writes)
## - `FileStorageBackend` (single-writer per session, serialized append-only JSONL,
##   atomic artifact publication BEFORE reference recording, explicit OS `fsync` policy,
##   explicit incomplete-tail JSONL recovery, and strict `StorageError` propagation)
## - Independent `RetentionPolicy` rules for session history, tool artifacts, and diagnostics.

{.warning[LockLevel]: off.}

import std/[tables, json, os, strutils, times, options, locks, algorithm]
import ../runtime/errors
import ../utils/provider_send_registry
import ./posix_perms

export posix_perms

import ../utils/platform
when NimAgentPlatformPosix:
  import std/posix
elif NimAgentPlatformWindows:
  import ../workspace/windows_worktree_lock
  proc c_commit(fd: cint): cint {.importc: "_commit", header: "<io.h>".}

const
  CurrentStorageSchemaVersion* = 1

type
  CategoryRetention* = object
    maxItems*: int      ## 0 = unlimited
    maxAgeSeconds*: int ## 0 = unlimited

  ArtifactRetention* = object
    maxArtifacts*: int   ## 0 = unlimited
    maxTotalBytes*: int  ## 0 = unlimited
    maxAgeSeconds*: int  ## 0 = unlimited

  RetentionPolicy* = object
    history*: CategoryRetention
    artifacts*: ArtifactRetention
    diagnostics*: CategoryRetention

  StoredRecordKind* = enum
    srkEntry          ## Session message / tool result entry
    srkSummary        ## Versioned summary with covered message/turn IDs
    srkWorkingMemory  ## Structured working memory snapshot
    srkJournalEvent   ## Operational runtime event
    srkContextManifest ## Context selection manifest for an inference call
    srkCheckpoint     ## Operational checkpoint

  StoredRecord* = object
    schemaVersion*: int
    seqNo*: int64
    recordId*: string
    kind*: StoredRecordKind
    timestampMs*: int64
    payload*: JsonNode

  StoredArtifactMeta* = object
    artifactId*: string
    sessionId*: string
    runId*: string
    actionId*: string
    toolName*: string
    byteSize*: int
    lineCount*: int
    exitCode*: Option[int]
    status*: string
    filePath*: string
    createdAtMs*: int64

  ArtifactSliceResult* = object
    artifactId*: string
    startLine*: int
    endLine*: int
    totalLines*: int
    returnedBytes*: int
    totalBytes*: int
    hasMore*: bool
    nextStartLine*: int
    truncatedMidLine*: bool
    content*: string

  RecoveryReport* = object
    recordsLoaded*: int
    artifactsLoaded*: int
    truncatedIncompleteTail*: bool
    discardedTailBytes*: int
    lastValidSeqNo*: int64
    recoveredStaleLock*: bool

  StorageBackend* = ref object of RootObj
    activeSessionDispatches*: int
    sessionTransition*: bool
    liveSessionOpening*: string ## Process-local owner while lifecycle hooks manage this backend.
    providerPosts*: ProviderSendRegistry ## One storage scope = one session reservation pool
    providerSends*: ProviderSendRegistry
    toolCallBudget*: ProviderSendRegistry ## Optional shared finite dispatch allowance
    strictDurable*: bool
    retention*: RetentionPolicy
    syncPolicy*: StorageSyncPolicy
    closed*: bool

  InMemoryArtifact = object
    meta: StoredArtifactMeta
    rawContent: string

  MemoryStorageBackend* = ref object of StorageBackend
    nextSeq*: int64
    nextArtifactNum*: int
    records*: seq[StoredRecord]
    artifacts*: OrderedTable[string, InMemoryArtifact]

  FileStorageBackend* = ref object of StorageBackend
    baseDir*: string
    sessionId*: string
    sessionDir*: string
    recordsPath*: string
    artifactsDir*: string
    lockPath*: string
    lockIdentity*: string
    lockFd*: cint
    windowsWriterGuard: pointer
    ownsLock*: bool
    writeLock: Lock
    nextSeq*: int64
    nextArtifactNum*: int
    recordsCache*: seq[StoredRecord]
    artifactsIndex*: OrderedTable[string, StoredArtifactMeta]
    lastRecovery*: RecoveryReport

var gFileBackendLockMutex: Lock
var gActiveLockIdentities {.guard: gFileBackendLockMutex.}: seq[string] = @[]
initLock(gFileBackendLockMutex)

proc nowUnixMs*(): int64 =
  int64(epochTime() * 1000.0)

proc defaultRetentionPolicy*(): RetentionPolicy =
  RetentionPolicy(
    history: CategoryRetention(maxItems: 0, maxAgeSeconds: 0),
    artifacts: ArtifactRetention(maxArtifacts: 0, maxTotalBytes: 0, maxAgeSeconds: 0),
    diagnostics: CategoryRetention(maxItems: 0, maxAgeSeconds: 0)
  )

proc countLinesNormalized*(s: string): int =
  if s.len == 0:
    return 0
  result = 1
  for i in 0 ..< s.len:
    if s[i] == '\n' and i < s.len - 1:
      inc result

# ── Low-Level Sync Helpers ──

proc syncOpenFile(f: File, policy: StorageSyncPolicy, pathCtx: string) =
  if policy == sspNone:
    return
  try:
    flushFile(f)
  except CatchableError as e:
    raiseStorageError("Failed to flush file '" & pathCtx & "': " & e.msg)

  if policy == sspFsync:
    when NimAgentPlatformPosix:
      let rc = posix.fsync(getFileHandle(f))
      if rc != 0:
        raiseStorageError("fsync failed on '" & pathCtx & "' (errno=" & $errno & ")")
    elif NimAgentPlatformWindows:
      let rc = c_commit(cint(getFileHandle(f)))
      if rc != 0:
        raiseStorageError("_commit failed on '" & pathCtx & "'")

proc syncDirectory(dirPath: string, policy: StorageSyncPolicy) =
  if policy != sspFsync:
    return
  when NimAgentPlatformPosix:
    let fd = posix.open(cstring(dirPath), O_RDONLY)
    if fd >= 0:
      let rc = posix.fsync(fd)
      discard posix.close(fd)
      if rc != 0:
        raiseStorageError("Directory fsync failed on '" & dirPath & "' (errno=" & $errno & ")")

proc writeFileAtomicSynced(targetPath: string, content: string, policy: StorageSyncPolicy) =
  let tmpPath = targetPath & ".tmp"
  let parent = parentDir(targetPath)
  try:
    if parent.len > 0 and not dirExists(parent):
      createDurableDir(parent)
  except CatchableError as e:
    raiseStorageError("Cannot create directory '" & parent & "': " & e.msg)

  var f: File
  try:
    f = openDurable(tmpPath, append = false, policy = sspNone)
  except StorageError:
    raise
  except CatchableError as e:
    raiseStorageError("Cannot open temporary file for atomic write: '" & tmpPath & "': " & e.msg)
  try:
    f.write(content)
    syncOpenFile(f, policy, tmpPath)
  except StorageError:
    f.close()
    try: removeFile(tmpPath) except CatchableError: discard
    raise
  except CatchableError as e:
    f.close()
    try: removeFile(tmpPath) except CatchableError: discard
    raiseStorageError("Failed writing '" & tmpPath & "': " & e.msg)
  f.close()

  try:
    moveFile(tmpPath, targetPath)
  except CatchableError as e:
    try: removeFile(tmpPath) except CatchableError: discard
    raiseStorageError("Atomic publish rename failed ('" & tmpPath & "' -> '" & targetPath & "'): " & e.msg)

  tightenDurableFile(targetPath)
  if parent.len > 0:
    syncDirectory(parent, policy)

# ── JSON Serialization for Envelope & Metadata ──

proc parseRecordKind(s: string): StoredRecordKind =
  case s
  of "srkEntry": srkEntry
  of "srkSummary": srkSummary
  of "srkWorkingMemory": srkWorkingMemory
  of "srkJournalEvent": srkJournalEvent
  of "srkContextManifest": srkContextManifest
  of "srkCheckpoint": srkCheckpoint
  else:
    raiseStorageError("Unknown StoredRecordKind: '" & s & "'")

proc toJson(rec: StoredRecord): JsonNode =
  %*{
    "schemaVersion": rec.schemaVersion,
    "seqNo": rec.seqNo,
    "recordId": rec.recordId,
    "kind": $rec.kind,
    "timestampMs": rec.timestampMs,
    "payload": (if rec.payload != nil: rec.payload else: newJObject())
  }

proc fromJsonRecord(node: JsonNode, lineNo: int): StoredRecord =
  if node == nil or node.kind != JObject:
    raiseStorageError("Corrupted JSONL record at line " & $lineNo & ": expected JSON object")
  if not node.hasKey("schemaVersion") or node["schemaVersion"].kind != JInt:
    raiseStorageError("Corrupted JSONL record at line " & $lineNo & ": missing integer schemaVersion")
  let ver = node["schemaVersion"].getInt()
  if ver != CurrentStorageSchemaVersion:
    raiseStorageError("Unsupported storage schemaVersion " & $ver & " at line " & $lineNo)
  if not node.hasKey("seqNo") or node["seqNo"].kind != JInt:
    raiseStorageError("Corrupted JSONL record at line " & $lineNo & ": missing integer seqNo")
  if not node.hasKey("recordId") or node["recordId"].kind != JString or node["recordId"].getStr().len == 0:
    raiseStorageError("Corrupted JSONL record at line " & $lineNo & ": missing recordId")
  if not node.hasKey("kind") or node["kind"].kind != JString:
    raiseStorageError("Corrupted JSONL record at line " & $lineNo & ": missing kind")

  StoredRecord(
    schemaVersion: ver,
    seqNo: node["seqNo"].getBiggestInt(),
    recordId: node["recordId"].getStr(),
    kind: parseRecordKind(node["kind"].getStr()),
    timestampMs: (if node.hasKey("timestampMs"): node["timestampMs"].getBiggestInt() else: 0'i64),
    payload: (if node.hasKey("payload"): node["payload"] else: newJObject())
  )

proc metaToJson(m: StoredArtifactMeta): JsonNode =
  result = %*{
    "schemaVersion": CurrentStorageSchemaVersion,
    "artifactId": m.artifactId,
    "sessionId": m.sessionId,
    "runId": m.runId,
    "actionId": m.actionId,
    "toolName": m.toolName,
    "byteSize": m.byteSize,
    "lineCount": m.lineCount,
    "status": m.status,
    "filePath": m.filePath,
    "createdAtMs": m.createdAtMs
  }
  if m.exitCode.isSome:
    result["exitCode"] = %m.exitCode.get()
  else:
    result["exitCode"] = newJNull()

proc metaFromJson(node: JsonNode): StoredArtifactMeta =
  if node == nil or node.kind != JObject:
    raiseStorageError("Corrupted artifact metadata JSON")
  var ec = none(int)
  if node.hasKey("exitCode") and node["exitCode"].kind == JInt:
    ec = some(node["exitCode"].getInt())
  StoredArtifactMeta(
    artifactId: node{"artifactId"}.getStr(""),
    sessionId: node{"sessionId"}.getStr(""),
    runId: node{"runId"}.getStr(""),
    actionId: node{"actionId"}.getStr(""),
    toolName: node{"toolName"}.getStr(""),
    byteSize: node{"byteSize"}.getInt(0),
    lineCount: node{"lineCount"}.getInt(0),
    exitCode: ec,
    status: node{"status"}.getStr("ok"),
    filePath: node{"filePath"}.getStr(""),
    createdAtMs: (if node.hasKey("createdAtMs"): node["createdAtMs"].getBiggestInt() else: 0'i64)
  )

# ── Shared Paginated Slice Helper (Line Range + Strict Byte Ceiling + Optional Filter) ──

proc sliceTextBounded(
  raw: string,
  meta: StoredArtifactMeta,
  startLine: int,
  maxLines: int,
  maxBytes: int,
  query: string
): ArtifactSliceResult =
  let safeStart = max(1, startLine)
  let safeMaxLines = max(1, maxLines)
  let safeMaxBytes = max(64, maxBytes)
  let needle = query.strip().toLowerAscii()

  if raw.len == 0:
    return ArtifactSliceResult(
      artifactId: meta.artifactId,
      startLine: 1,
      endLine: 0,
      totalLines: 0,
      returnedBytes: 0,
      totalBytes: 0,
      hasMore: false,
      nextStartLine: 1,
      truncatedMidLine: false,
      content: ""
    )

  var lines = raw.split('\n')
  if lines.len > 1 and lines[^1].len == 0 and raw.endsWith("\n"):
    lines.setLen(lines.len - 1)
  let totalLines = lines.len

  if safeStart > totalLines:
    return ArtifactSliceResult(
      artifactId: meta.artifactId,
      startLine: safeStart,
      endLine: totalLines,
      totalLines: totalLines,
      returnedBytes: 0,
      totalBytes: meta.byteSize,
      hasMore: false,
      nextStartLine: totalLines + 1,
      truncatedMidLine: false,
      content: ""
    )

  var outLines: seq[string] = @[]
  var usedBytes = 0
  var lastLineRead = safeStart - 1
  var truncatedMidLine = false
  var stoppedEarly = false

  for idx in (safeStart - 1) ..< totalLines:
    let lineNo = idx + 1
    let lineText = lines[idx].strip(leading = false, trailing = true, chars = {'\r'})
    if needle.len > 0 and needle notin lineText.toLowerAscii():
      lastLineRead = lineNo
      continue

    let formatted = $lineNo & ": " & lineText
    if outLines.len >= safeMaxLines:
      stoppedEarly = true
      break

    let sepBytes = if outLines.len > 0: 1 else: 0
    if usedBytes + sepBytes + formatted.len > safeMaxBytes:
      if outLines.len == 0:
        # First requested line alone exceeds `safeMaxBytes`: slice cleanly so progress is guaranteed!
        let budget = max(16, safeMaxBytes - 32)
        let prefix = formatted[0 ..< min(formatted.len, budget)] & " ...[line truncated at maxBytes]"
        outLines.add(prefix)
        usedBytes = prefix.len
        lastLineRead = lineNo
        truncatedMidLine = true
        stoppedEarly = (lineNo < totalLines)
      else:
        stoppedEarly = true
      break

    outLines.add(formatted)
    usedBytes += sepBytes + formatted.len
    lastLineRead = lineNo

  let hasMore = stoppedEarly or truncatedMidLine or (lastLineRead < totalLines)
  ArtifactSliceResult(
    artifactId: meta.artifactId,
    startLine: safeStart,
    endLine: max(safeStart, lastLineRead),
    totalLines: totalLines,
    returnedBytes: usedBytes,
    totalBytes: meta.byteSize,
    hasMore: hasMore,
    nextStartLine: lastLineRead + 1,
    truncatedMidLine: truncatedMidLine,
    content: outLines.join("\n")
  )

# ── Base Polymorphic Interface ──

method appendRecord*(
  b: StorageBackend,
  kind: StoredRecordKind,
  recordId: string,
  payload: JsonNode,
  timestampMs: int64 = 0
): StoredRecord {.base.} =
  raiseStorageError("appendRecord not implemented for abstract StorageBackend")

method listRecords*(b: StorageBackend, kinds: set[StoredRecordKind] = {}): seq[StoredRecord] {.base.} =
  raiseStorageError("listRecords not implemented for abstract StorageBackend")

method putArtifact*(
  b: StorageBackend,
  sessionId, runId, actionId, toolName, rawContent, status: string,
  exitCode: Option[int] = none(int),
  preferredArtifactId: string = ""
): StoredArtifactMeta {.base.} =
  raiseStorageError("putArtifact not implemented for abstract StorageBackend")

method hasArtifact*(b: StorageBackend, artifactId: string): bool {.base.} =
  return false

method getArtifactMeta*(b: StorageBackend, artifactId: string): Option[StoredArtifactMeta] {.base.} =
  return none(StoredArtifactMeta)

method getArtifactRaw*(b: StorageBackend, artifactId: string): string {.base.} =
  raiseStorageError("getArtifactRaw not implemented for abstract StorageBackend")

method readArtifactSlice*(
  b: StorageBackend,
  artifactId: string,
  startLine: int = 1,
  maxLines: int = 80,
  maxBytes: int = 4096,
  query: string = ""
): ArtifactSliceResult {.base.} =
  raiseStorageError("readArtifactSlice not implemented for abstract StorageBackend")

method applyRetention*(b: StorageBackend, nowMs: int64 = 0) {.base.} =
  discard

method hasStoredState*(b: StorageBackend): bool {.base.} =
  b != nil and b.listRecords().len > 0

method fixedSessionId*(b: StorageBackend): string {.base.} =
  ""

method isDurable*(b: StorageBackend): bool {.base.} =
  false

method close*(b: StorageBackend) {.base.} =
  b.closed = true

# =============================================================================
# 1. In-Memory Storage Backend (Default — 100% RAM)
# =============================================================================

proc newMemoryStorageBackend*(
  retention: RetentionPolicy = defaultRetentionPolicy()
): MemoryStorageBackend =
  MemoryStorageBackend(
    strictDurable: false,
    retention: retention,
    syncPolicy: sspNone,
    closed: false,
    nextSeq: 0,
    nextArtifactNum: 0,
    records: @[],
    artifacts: initOrderedTable[string, InMemoryArtifact]()
  )

proc enforceMemoryRetention(b: MemoryStorageBackend, currentMs: int64) =
  let ts = if currentMs > 0: currentMs else: nowUnixMs()

  # 1. History vs Diagnostics record retention
  if b.retention.history.maxItems > 0 or b.retention.history.maxAgeSeconds > 0 or
     b.retention.diagnostics.maxItems > 0 or b.retention.diagnostics.maxAgeSeconds > 0:
    var histIndices: seq[int] = @[]
    var diagIndices: seq[int] = @[]
    for idx, r in b.records:
      if r.kind == srkEntry:
        histIndices.add(idx)
      elif r.kind in {srkJournalEvent, srkContextManifest}:
        diagIndices.add(idx)

    var dropSet: Table[int, bool] = initTable[int, bool]()

    if b.retention.history.maxAgeSeconds > 0:
      let cutoff = ts - int64(b.retention.history.maxAgeSeconds) * 1000
      for idx in histIndices:
        if b.records[idx].timestampMs < cutoff:
          dropSet[idx] = true
    if b.retention.history.maxItems > 0:
      var kept = 0
      for i in countdown(histIndices.high, 0):
        let idx = histIndices[i]
        if idx notin dropSet:
          inc kept
          if kept > b.retention.history.maxItems:
            dropSet[idx] = true

    if b.retention.diagnostics.maxAgeSeconds > 0:
      let cutoff = ts - int64(b.retention.diagnostics.maxAgeSeconds) * 1000
      for idx in diagIndices:
        if b.records[idx].timestampMs < cutoff:
          dropSet[idx] = true
    if b.retention.diagnostics.maxItems > 0:
      var kept = 0
      for i in countdown(diagIndices.high, 0):
        let idx = diagIndices[i]
        if idx notin dropSet:
          inc kept
          if kept > b.retention.diagnostics.maxItems:
            dropSet[idx] = true

    if dropSet.len > 0:
      var filtered: seq[StoredRecord] = @[]
      for idx, r in b.records:
        if idx notin dropSet:
          filtered.add(r)
      b.records = filtered

  # 2. Artifact retention (age, count, total bytes)
  if b.retention.artifacts.maxAgeSeconds > 0 or
     b.retention.artifacts.maxArtifacts > 0 or
     b.retention.artifacts.maxTotalBytes > 0:
    # An artifact still referenced by a stored record is a retention root: the
    # strict reopen/publish-before-reference validation rejects dangling
    # artifactId references, so pruning a referenced artifact would poison the
    # session. Scan every record exactly like the reference validation does.
    var referenced: Table[string, bool] = initTable[string, bool]()
    for r in b.records:
      if r.payload != nil and r.payload.kind == JObject and r.payload.hasKey("artifactId"):
        let refArtId = r.payload["artifactId"].getStr()
        if refArtId.len > 0:
          referenced[refArtId] = true

    var keys: seq[string] = @[]
    for k in b.artifacts.keys:
      keys.add(k)

    if b.retention.artifacts.maxAgeSeconds > 0:
      let cutoff = ts - int64(b.retention.artifacts.maxAgeSeconds) * 1000
      for k in keys:
        if not referenced.hasKey(k) and
           b.artifacts.hasKey(k) and b.artifacts[k].meta.createdAtMs < cutoff:
          b.artifacts.del(k)

    keys = @[]
    for k in b.artifacts.keys:
      keys.add(k)

    if b.retention.artifacts.maxArtifacts > 0 and keys.len > b.retention.artifacts.maxArtifacts:
      let excess = keys.len - b.retention.artifacts.maxArtifacts
      var removed = 0
      for k in keys:
        if removed >= excess:
          break
        if not referenced.hasKey(k):
          b.artifacts.del(k)
          inc removed

    if b.retention.artifacts.maxTotalBytes > 0:
      var totalBytes = 0
      keys = @[]
      for k, v in b.artifacts.pairs:
        keys.add(k)
        totalBytes += v.meta.byteSize
      var idx = 0
      while totalBytes > b.retention.artifacts.maxTotalBytes and idx < keys.len:
        let k = keys[idx]
        if b.artifacts.hasKey(k) and not referenced.hasKey(k):
          totalBytes -= b.artifacts[k].meta.byteSize
          b.artifacts.del(k)
        inc idx

method appendRecord*(
  b: MemoryStorageBackend,
  kind: StoredRecordKind,
  recordId: string,
  payload: JsonNode,
  timestampMs: int64 = 0
): StoredRecord =
  if b.closed:
    raiseStorageError("Cannot append to closed MemoryStorageBackend")
  if payload != nil and payload.kind == JObject and payload.hasKey("artifactId"):
    let artId = payload["artifactId"].getStr()
    if artId.len > 0 and not b.artifacts.hasKey(artId):
      raiseStorageError("Cannot record reference to unpublished artifact '" & artId & "'")
  inc b.nextSeq
  let ts = if timestampMs > 0: timestampMs else: nowUnixMs()
  let rec = StoredRecord(
    schemaVersion: CurrentStorageSchemaVersion,
    seqNo: b.nextSeq,
    recordId: (if recordId.len > 0: recordId else: "rec_" & $b.nextSeq),
    kind: kind,
    timestampMs: ts,
    payload: payload
  )
  b.records.add(rec)
  b.enforceMemoryRetention(ts)
  return rec

method listRecords*(b: MemoryStorageBackend, kinds: set[StoredRecordKind] = {}): seq[StoredRecord] =
  if kinds.card == 0:
    return b.records
  result = @[]
  for r in b.records:
    if r.kind in kinds:
      result.add(r)

method putArtifact*(
  b: MemoryStorageBackend,
  sessionId, runId, actionId, toolName, rawContent, status: string,
  exitCode: Option[int] = none(int),
  preferredArtifactId: string = ""
): StoredArtifactMeta =
  if b.closed:
    raiseStorageError("Cannot store artifact in closed MemoryStorageBackend")
  inc b.nextArtifactNum
  let artId =
    if preferredArtifactId.len > 0: preferredArtifactId
    else: "art_" & align($b.nextArtifactNum, 4, '0')
  let ts = nowUnixMs()
  let meta = StoredArtifactMeta(
    artifactId: artId,
    sessionId: sessionId,
    runId: runId,
    actionId: actionId,
    toolName: toolName,
    byteSize: rawContent.len,
    lineCount: countLinesNormalized(rawContent),
    exitCode: exitCode,
    status: status,
    filePath: "",
    createdAtMs: ts
  )
  b.artifacts[artId] = InMemoryArtifact(meta: meta, rawContent: rawContent)
  b.enforceMemoryRetention(ts)
  return meta

method hasArtifact*(b: MemoryStorageBackend, artifactId: string): bool =
  b.artifacts.hasKey(artifactId)

method getArtifactMeta*(b: MemoryStorageBackend, artifactId: string): Option[StoredArtifactMeta] =
  if b.artifacts.hasKey(artifactId):
    return some(b.artifacts[artifactId].meta)
  return none(StoredArtifactMeta)

method getArtifactRaw*(b: MemoryStorageBackend, artifactId: string): string =
  if not b.artifacts.hasKey(artifactId):
    raiseStorageError("Artifact not found in MemoryStorageBackend: '" & artifactId & "'")
  return b.artifacts[artifactId].rawContent

method readArtifactSlice*(
  b: MemoryStorageBackend,
  artifactId: string,
  startLine: int = 1,
  maxLines: int = 80,
  maxBytes: int = 4096,
  query: string = ""
): ArtifactSliceResult =
  if not b.artifacts.hasKey(artifactId):
    raiseStorageError("Artifact not found: '" & artifactId & "'")
  let item = b.artifacts[artifactId]
  return sliceTextBounded(item.rawContent, item.meta, startLine, maxLines, maxBytes, query)

method applyRetention*(b: MemoryStorageBackend, nowMs: int64 = 0) =
  b.enforceMemoryRetention(nowMs)

method hasStoredState*(b: MemoryStorageBackend): bool =
  b != nil and (b.records.len > 0 or b.artifacts.len > 0 or b.nextSeq > 0 or b.nextArtifactNum > 0)

method fixedSessionId*(b: MemoryStorageBackend): string =
  if b == nil:
    return ""
  result = ""
  for r in b.records:
    if r.kind in {srkJournalEvent, srkCheckpoint} and r.payload != nil and r.payload.kind == JObject:
      let sid = r.payload{"sessionId"}.getStr("").strip()
      if sid.len > 0:
        if result.len == 0:
          result = sid
        elif result != sid:
          raiseCheckpointError(
            ckSessionMismatch,
            "MemoryStorageBackend contains records from conflicting sessions '" &
            result & "' and '" & sid & "'."
          )
  for _, item in b.artifacts.pairs:
    let sid = item.meta.sessionId.strip()
    if sid.len > 0:
      if result.len == 0:
        result = sid
      elif result != sid:
        raiseCheckpointError(
          ckSessionMismatch,
          "MemoryStorageBackend contains artifacts from conflicting sessions '" &
          result & "' and '" & sid & "'."
        )

# =============================================================================
# 2. Durable File Storage Backend (Single-Writer per Session, Atomic + fsync)
# =============================================================================

when NimAgentPlatformPosix:
  proc lockGuardFileBlocking(guardPath: string): cint =
    let gfd = posix.open(cstring(guardPath), O_CREAT or O_RDWR, 0o600)
    if gfd < 0:
      return -1
    var flk: Tflock
    flk.l_type = cshort(F_WRLCK)
    flk.l_whence = cshort(SEEK_SET)
    flk.l_start = 0
    flk.l_len = 0
    while posix.fcntl(gfd, F_SETLKW, addr flk) < 0:
      if errno != EINTR:
        discard posix.close(gfd)
        return -1
    return gfd

  proc unlockGuardFile(gfd: cint) =
    if gfd >= 0:
      var flk: Tflock
      flk.l_type = cshort(F_UNLCK)
      flk.l_whence = cshort(SEEK_SET)
      flk.l_start = 0
      flk.l_len = 0
      discard posix.fcntl(gfd, F_SETLK, addr flk)
      discard posix.close(gfd)

  proc tryNonBlockingWriteLock(fd: cint): bool =
    var flk: Tflock
    flk.l_type = cshort(F_WRLCK)
    flk.l_whence = cshort(SEEK_SET)
    flk.l_start = 0
    flk.l_len = 0
    return posix.fcntl(fd, F_SETLK, addr flk) >= 0

proc resolveSessionPhysicalIdentity(
  sessDir: string
): tuple[physicalSessionDir: string, lockIdentity: string] =
  ## Resolves the canonical physical session directory and its OS identity
  ## AFTER directory creation and BEFORE lock acquisition so equivalent paths
  ## (symlinks, chained symlinks, relative paths) map to one physical identity.
  var physDir = ""
  try:
    physDir = expandFilename(sessDir)
  except CatchableError as e:
    raiseStorageError("Cannot resolve physical session directory '" & sessDir & "': " & e.msg)
  if physDir.len == 0:
    raiseStorageError("Resolved empty physical session directory for '" & sessDir & "'")

  when NimAgentPlatformPosix:
    var st: Stat
    if posix.stat(cstring(physDir), st) != 0:
      raiseStorageError(
        "Cannot stat physical session directory '" & physDir & "' (errno=" & $errno & ")"
      )
    let ident = "posix:" & $st.st_dev & ":" & $st.st_ino
    return (physicalSessionDir: physDir, lockIdentity: ident)
  else:
    var norm = physDir
    normalizePath(norm)
    when NimAgentPlatformWindows or NimAgentPlatformMacOS:
      norm = norm.toLowerAscii()
    return (physicalSessionDir: physDir, lockIdentity: "path:" & norm)

proc acquireSingleWriterLock(
  lockPath, lockIdentity, sessionId: string,
  policy: StorageSyncPolicy,
  recoverStaleLock: bool = true
): tuple[reclaimed: bool, lockFd: cint, winGuard: pointer] =
  ## Atomically acquires single-writer `writer.lock` across both threads (`gFileBackendLockMutex`
  ## + `gActiveLockIdentities`) and OS processes (POSIX `.writer.guard` `F_SETLKW` serialization +
  ## live `F_SETLK` record lock held open on `lockFd` until `close()`).
  ## Rejecting a second open in the same process happens strictly BEFORE opening any descriptor
  ## on `.writer.guard` or `writer.lock`, preserving the first owner's POSIX `F_WRLCK` intact.
  {.gcsafe.}:
    withLock(gFileBackendLockMutex):
      if lockIdentity in gActiveLockIdentities:
        raiseStorageError(
          "Single-writer lock contention for session '" & sessionId &
          "': lock file already held in current process at '" & lockPath &
          "' (identity '" & lockIdentity & "')"
        )

      when NimAgentPlatformPosix:
        let guardPath = parentDir(lockPath) / ".writer.guard"
        let gfd = lockGuardFileBlocking(guardPath)
        if gfd < 0:
          raiseStorageError("Failed acquiring lock guard for session '" & sessionId & "' at '" & guardPath & "'")
        defer: unlockGuardFile(gfd)

        var reclaimed = false
        var fd = posix.open(cstring(lockPath), O_CREAT or O_EXCL or O_RDWR, 0o600)
        if fd >= 0:
          if not tryNonBlockingWriteLock(fd):
            discard posix.close(fd)
            raiseStorageError(
              "Single-writer lock contention for session '" & sessionId &
              "': failed acquiring kernel record lock on '" & lockPath & "'"
            )
        else:
          if not recoverStaleLock:
            raiseStorageError(
              "Single-writer lock contention for session '" & sessionId &
              "': lock file already exists at '" & lockPath & "'"
            )
          fd = posix.open(cstring(lockPath), O_RDWR, 0o600)
          if fd < 0:
            raiseStorageError(
              "Single-writer lock contention for session '" & sessionId &
              "': cannot open existing lock file at '" & lockPath & "'"
            )
          if not tryNonBlockingWriteLock(fd):
            discard posix.close(fd)
            raiseStorageError(
              "Single-writer lock contention for session '" & sessionId &
              "': lock file actively held by another live writer at '" & lockPath & "'"
            )
          discard posix.ftruncate(fd, 0)
          discard posix.lseek(fd, 0, SEEK_SET)
          reclaimed = true

        let lockInfo = "pid=" & $getCurrentProcessId() & "\nsessionId=" & sessionId & "\n"
        discard posix.write(fd, cstring(lockInfo), lockInfo.len)
        if policy == sspFsync:
          discard posix.fsync(fd)
        syncDirectory(parentDir(lockPath), policy)
        gActiveLockIdentities.add(lockIdentity)
        return (reclaimed: reclaimed, lockFd: fd, winGuard: nil)
      elif NimAgentPlatformWindows:
        # Keep a persistent, kernel-locked guard separate from the marker
        # so the marker can retain its historical clean-close semantics.
        # A legacy marker with no native guard is NOT safe to reclaim:
        # the previous implementation held no OS lock.
        let guardPath=parentDir(lockPath)/".writer.win32.guard"
        if fileExists(lockPath) and not fileExists(guardPath):
          raiseStorageError("Legacy Windows writer marker requires explicit offline review: " & lockPath)
        var winError:uint32
        let guard=tryWindowsWorktreeLock(guardPath,winError)
        if guard==nil:
          raiseStorageError("Single-writer lock contention for session '" & sessionId &
            "' (Win32 " & $winError & "): " & guardPath)
        var accepted=false
        defer:
          if not accepted: releaseWindowsWorktreeLock(guard)
        let reclaimed=fileExists(lockPath)
        if reclaimed and not recoverStaleLock:
          raiseStorageError("Single-writer lock contention for session '" & sessionId &
            "': lock file already exists at '" & lockPath & "'")
        writeFileAtomicSynced(lockPath,"pid=" & $getCurrentProcessId() &
          "\nsessionId=" & sessionId & "\n",policy)
        gActiveLockIdentities.add(lockIdentity)
        accepted=true
        return (reclaimed:reclaimed,lockFd:cint(-1),winGuard:guard)
      else:
        if fileExists(lockPath):
          raiseStorageError(
            "Single-writer lock contention for session '" & sessionId &
            "': lock file already exists at '" & lockPath & "'"
          )
        writeFileAtomicSynced(lockPath, "sessionId=" & sessionId & "\n", policy)
        gActiveLockIdentities.add(lockIdentity)
        return (reclaimed: false, lockFd: cint(-1), winGuard: nil)

proc releaseSingleWriterLock(
  lockPath, lockIdentity: string,
  lockFd: var cint,
  winGuard: var pointer,
  ownsLock: var bool
) =
  if not ownsLock:
    return
  {.gcsafe.}:
    withLock(gFileBackendLockMutex):
      when NimAgentPlatformPosix:
        let guardPath = parentDir(lockPath) / ".writer.guard"
        let gfd = lockGuardFileBlocking(guardPath)
        defer: unlockGuardFile(gfd)
        if fileExists(lockPath):
          try: removeFile(lockPath) except CatchableError: discard
        if lockFd >= 0:
          discard posix.close(lockFd)
          lockFd = cint(-1)
      elif NimAgentPlatformWindows:
        # Remove the marker while still holding the guard. The persistent
        # guard inode/handle protocol is never unlinked.
        if winGuard != nil:
          try:
            if fileExists(lockPath): removeFile(lockPath)
          except CatchableError: discard
          finally:
            releaseWindowsWorktreeLock(winGuard)
            winGuard=nil
      else:
        if fileExists(lockPath):
          try: removeFile(lockPath) except CatchableError: discard

      let idx = gActiveLockIdentities.find(lockIdentity)
      if idx >= 0:
        gActiveLockIdentities.delete(idx)
      ownsLock = false

proc truncateIncompleteTail(recordsPath: string, validPrefix: string, policy: StorageSyncPolicy) =
  writeFileAtomicSynced(recordsPath, validPrefix, policy)

proc recoverFromDisk(b: FileStorageBackend): RecoveryReport =
  result = RecoveryReport()

  # 1. Load all published artifacts (`*.meta.json` where corresponding `.blob` exists)
  if dirExists(b.artifactsDir):
    var metaPaths: seq[string] = @[]
    for kind, p in walkDir(b.artifactsDir):
      if kind == pcFile and p.endsWith(".meta.json"):
        metaPaths.add(p)
      elif kind == pcFile and p.endsWith(".tmp"):
        # Clean up uncommitted temporary artifact remnants from an interrupted write
        try: removeFile(p) except CatchableError: discard
    metaPaths.sort()

    for mp in metaPaths:
      var parsedMeta: JsonNode
      try:
        parsedMeta = parseFile(mp)
      except CatchableError as e:
        raiseStorageError("Corrupted artifact metadata file '" & mp & "': " & e.msg)
      let meta = metaFromJson(parsedMeta)
      if meta.artifactId.len == 0 or not fileExists(meta.filePath):
        raiseStorageError("Published artifact metadata '" & mp & "' is missing its blob file '" & meta.filePath & "'")
      b.artifactsIndex[meta.artifactId] = meta
      inc result.artifactsLoaded
      if meta.artifactId.startsWith("art_"):
        try:
          let num = parseInt(meta.artifactId[4 .. ^1])
          if num > b.nextArtifactNum:
            b.nextArtifactNum = num
        except ValueError:
          discard

  # 2. Recover ordered JSONL records (`records.jsonl`)
  if not fileExists(b.recordsPath):
    return result

  var raw = ""
  try:
    raw = readFile(b.recordsPath)
  except CatchableError as e:
    raiseStorageError("Cannot read session journal '" & b.recordsPath & "': " & e.msg)

  if raw.len == 0:
    return result

  type RawLineSpan = object
    text: string
    startOffset: int
    endOffset: int
    endedWithNewline: bool

  var spans: seq[RawLineSpan] = @[]
  var pos = 0
  while pos < raw.len:
    let startPos = pos
    while pos < raw.len and raw[pos] != '\n':
      inc pos
    let hasNl = (pos < raw.len and raw[pos] == '\n')
    var lineStr = raw[startPos ..< pos]
    if lineStr.endsWith("\r"):
      lineStr.setLen(lineStr.len - 1)
    if hasNl:
      inc pos
    if lineStr.strip().len > 0 or not hasNl:
      if lineStr.len > 0:
        spans.add(RawLineSpan(
          text: lineStr,
          startOffset: startPos,
          endOffset: pos,
          endedWithNewline: hasNl
        ))

  var lastSeq: int64 = 0
  for idx, sp in spans:
    let isLast = (idx == spans.high)
    let lineNo = idx + 1

    if isLast and not sp.endedWithNewline:
      # Incomplete final JSONL line (crash before newline): truncate cleanly back to `sp.startOffset`
      result.truncatedIncompleteTail = true
      result.discardedTailBytes = raw.len - sp.startOffset
      truncateIncompleteTail(b.recordsPath, raw[0 ..< sp.startOffset], b.syncPolicy)
      break

    var parsed: JsonNode
    try:
      parsed = parseJson(sp.text)
    except CatchableError as e:
      if isLast and sp.text.strip().startsWith("{") and not sp.text.strip().endsWith("}"):
        # Truncated JSON object at very end of file
        result.truncatedIncompleteTail = true
        result.discardedTailBytes = raw.len - sp.startOffset
        truncateIncompleteTail(b.recordsPath, raw[0 ..< sp.startOffset], b.syncPolicy)
        break
      raiseStorageError("Corrupted JSONL record at line " & $lineNo & " in '" & b.recordsPath & "': " & e.msg)

    let rec = fromJsonRecord(parsed, lineNo)
    if rec.seqNo <= lastSeq:
      raiseStorageError(
        "Out-of-order seqNo at line " & $lineNo & " in '" & b.recordsPath &
        "': got " & $rec.seqNo & " after " & $lastSeq
      )
    lastSeq = rec.seqNo

    # Verify any referenced artifact was durably published before its reference
    if rec.payload != nil and rec.payload.kind == JObject and rec.payload.hasKey("artifactId"):
      let refArtId = rec.payload["artifactId"].getStr()
      if refArtId.len > 0 and not b.artifactsIndex.hasKey(refArtId):
        raiseStorageError(
          "Dangling artifact reference '" & refArtId & "' at line " & $lineNo &
          " in '" & b.recordsPath & "'"
        )

    b.recordsCache.add(rec)
    inc result.recordsLoaded

  b.nextSeq = lastSeq
  result.lastValidSeqNo = lastSeq

proc newFileStorageBackend*(
  baseDir: string,
  sessionId: string,
  syncPolicy: StorageSyncPolicy = sspFsync,
  retention: RetentionPolicy = defaultRetentionPolicy(),
  recoverStaleLock: bool = true
): FileStorageBackend =
  let cleanSession = sessionId.strip()
  if cleanSession.len == 0 or '/' in cleanSession or '\\' in cleanSession or ".." in cleanSession:
    raiseStorageError("Invalid sessionId for FileStorageBackend: '" & sessionId & "'")

  let requestedSessDir = baseDir / cleanSession
  try:
    createDurableDir(requestedSessDir)
    createDurableDir(requestedSessDir / "artifacts")
  except CatchableError as e:
    raiseStorageError("Cannot initialize storage directories at '" & requestedSessDir & "': " & e.msg)

  let (physSessDir, lockIdentity) = resolveSessionPhysicalIdentity(requestedSessDir)
  let artDir = physSessDir / "artifacts"
  try:
    createDurableDir(artDir)
  except CatchableError as e:
    raiseStorageError("Cannot initialize artifacts directory at '" & artDir & "': " & e.msg)
  let lockPath = physSessDir / "writer.lock"
  let (reclaimedStale, acquiredFd, acquiredGuard) = acquireSingleWriterLock(
    lockPath = lockPath,
    lockIdentity = lockIdentity,
    sessionId = cleanSession,
    policy = syncPolicy,
    recoverStaleLock = recoverStaleLock
  )

  result = FileStorageBackend(
    strictDurable: true,
    retention: retention,
    syncPolicy: syncPolicy,
    closed: false,
    baseDir: baseDir,
    sessionId: cleanSession,
    sessionDir: physSessDir,
    recordsPath: physSessDir / "records.jsonl",
    artifactsDir: artDir,
    lockPath: lockPath,
    lockIdentity: lockIdentity,
    lockFd: acquiredFd,
    windowsWriterGuard: acquiredGuard,
    ownsLock: true,
    nextSeq: 0,
    nextArtifactNum: 0,
    recordsCache: @[],
    artifactsIndex: initOrderedTable[string, StoredArtifactMeta]()
  )
  initLock(result.writeLock)

  try:
    result.lastRecovery = recoverFromDisk(result)
    result.lastRecovery.recoveredStaleLock = reclaimedStale
    tightenDurableDir(result.sessionDir)
    tightenDurableDir(result.artifactsDir)
    tightenDurableFile(result.recordsPath)
    tightenDurableFile(result.lockPath)
    if dirExists(result.artifactsDir):
      for kind, p in walkDir(result.artifactsDir):
        if kind == pcFile and (p.endsWith(".blob") or p.endsWith(".meta.json")):
          tightenDurableFile(p)
  except Exception:
    releaseSingleWriterLock(result.lockPath, result.lockIdentity, result.lockFd,
      result.windowsWriterGuard, result.ownsLock)
    deinitLock(result.writeLock)
    raise

method appendRecord*(
  b: FileStorageBackend,
  kind: StoredRecordKind,
  recordId: string,
  payload: JsonNode,
  timestampMs: int64 = 0
): StoredRecord =
  acquire(b.writeLock)
  defer: release(b.writeLock)

  if b.closed:
    raiseStorageError("Cannot append to closed FileStorageBackend ('" & b.sessionId & "')")

  # Enforce invariant: any referenced artifact MUST already be published!
  if payload != nil and payload.kind == JObject and payload.hasKey("artifactId"):
    let artId = payload["artifactId"].getStr()
    if artId.len > 0 and not b.artifactsIndex.hasKey(artId):
      raiseStorageError("Cannot record reference to unpublished artifact '" & artId & "'")

  let nextSeq = b.nextSeq + 1
  let ts = if timestampMs > 0: timestampMs else: nowUnixMs()
  let rec = StoredRecord(
    schemaVersion: CurrentStorageSchemaVersion,
    seqNo: nextSeq,
    recordId: (if recordId.len > 0: recordId else: "rec_" & $nextSeq),
    kind: kind,
    timestampMs: ts,
    payload: payload
  )
  let line = $toJson(rec) & "\n"

  var f: File
  let existed = fileExists(b.recordsPath)
  try:
    f = openDurable(b.recordsPath, append = true, policy = sspNone)
  except StorageError:
    raise
  except CatchableError as e:
    raiseStorageError("Cannot open '" & b.recordsPath & "' for append: " & e.msg)
  try:
    f.write(line)
    syncOpenFile(f, b.syncPolicy, b.recordsPath)
  except StorageError:
    f.close()
    raise
  except CatchableError as e:
    f.close()
    raiseStorageError("Failed writing record to '" & b.recordsPath & "': " & e.msg)
  f.close()
  tightenDurableFile(b.recordsPath)

  if not existed:
    syncDirectory(b.sessionDir, b.syncPolicy)

  b.nextSeq = nextSeq
  b.recordsCache.add(rec)
  return rec

method listRecords*(b: FileStorageBackend, kinds: set[StoredRecordKind] = {}): seq[StoredRecord] =
  acquire(b.writeLock)
  defer: release(b.writeLock)

  if kinds.card == 0:
    return b.recordsCache
  result = @[]
  for r in b.recordsCache:
    if r.kind in kinds:
      result.add(r)

method putArtifact*(
  b: FileStorageBackend,
  sessionId, runId, actionId, toolName, rawContent, status: string,
  exitCode: Option[int] = none(int),
  preferredArtifactId: string = ""
): StoredArtifactMeta =
  acquire(b.writeLock)
  defer: release(b.writeLock)

  if b.closed:
    raiseStorageError("Cannot store artifact in closed FileStorageBackend ('" & b.sessionId & "')")

  let nextNum = b.nextArtifactNum + 1
  let artId =
    if preferredArtifactId.len > 0: preferredArtifactId
    else: "art_" & align($nextNum, 4, '0')
  if '/' in artId or '\\' in artId or ".." in artId:
    raiseStorageError("Invalid artifactId: '" & artId & "'")

  let blobPath = b.artifactsDir / (artId & ".blob")
  let metaPath = b.artifactsDir / (artId & ".meta.json")
  let ts = nowUnixMs()

  let meta = StoredArtifactMeta(
    artifactId: artId,
    sessionId: sessionId,
    runId: runId,
    actionId: actionId,
    toolName: toolName,
    byteSize: rawContent.len,
    lineCount: countLinesNormalized(rawContent),
    exitCode: exitCode,
    status: status,
    filePath: blobPath,
    createdAtMs: ts
  )

  # 1. Atomically write & fsync blob BEFORE metadata
  writeFileAtomicSynced(blobPath, rawContent, b.syncPolicy)
  # 2. Atomically write & fsync metadata BEFORE returning `meta` (so blob + meta are published before any reference)
  writeFileAtomicSynced(metaPath, $metaToJson(meta), b.syncPolicy)

  b.nextArtifactNum = nextNum
  b.artifactsIndex[artId] = meta
  return meta

method hasArtifact*(b: FileStorageBackend, artifactId: string): bool =
  acquire(b.writeLock)
  defer: release(b.writeLock)
  b.artifactsIndex.hasKey(artifactId)

method getArtifactMeta*(b: FileStorageBackend, artifactId: string): Option[StoredArtifactMeta] =
  acquire(b.writeLock)
  defer: release(b.writeLock)
  if b.artifactsIndex.hasKey(artifactId):
    return some(b.artifactsIndex[artifactId])
  return none(StoredArtifactMeta)

method getArtifactRaw*(b: FileStorageBackend, artifactId: string): string =
  acquire(b.writeLock)
  defer: release(b.writeLock)
  if not b.artifactsIndex.hasKey(artifactId):
    raiseStorageError("Artifact not found in FileStorageBackend: '" & artifactId & "'")
  let blobPath = b.artifactsIndex[artifactId].filePath
  try:
    return readFile(blobPath)
  except CatchableError as e:
    raiseStorageError("Failed reading artifact blob '" & blobPath & "': " & e.msg)

method readArtifactSlice*(
  b: FileStorageBackend,
  artifactId: string,
  startLine: int = 1,
  maxLines: int = 80,
  maxBytes: int = 4096,
  query: string = ""
): ArtifactSliceResult =
  var meta: StoredArtifactMeta
  acquire(b.writeLock)
  if not b.artifactsIndex.hasKey(artifactId):
    release(b.writeLock)
    raiseStorageError("Artifact not found: '" & artifactId & "'")
  meta = b.artifactsIndex[artifactId]
  release(b.writeLock)

  var raw = ""
  try:
    raw = readFile(meta.filePath)
  except CatchableError as e:
    raiseStorageError("Failed reading artifact '" & meta.filePath & "': " & e.msg)

  return sliceTextBounded(raw, meta, startLine, maxLines, maxBytes, query)

method applyRetention*(b: FileStorageBackend, nowMs: int64 = 0) =
  acquire(b.writeLock)
  defer: release(b.writeLock)

  let ts = if nowMs > 0: nowMs else: nowUnixMs()

  # Enforce artifact file retention on disk
  if b.retention.artifacts.maxAgeSeconds > 0 or
     b.retention.artifacts.maxArtifacts > 0 or
     b.retention.artifacts.maxTotalBytes > 0:
    # Artifacts still referenced by a stored record are retention roots. The
    # strict reopen validation raises 'Dangling artifact reference' when a
    # records.jsonl entry points to a pruned artifact, so retention must
    # never delete a live reference. Scan recordsCache with the same
    # payload-shape rule the reopen validation applies.
    var referenced: Table[string, bool] = initTable[string, bool]()
    for r in b.recordsCache:
      if r.payload != nil and r.payload.kind == JObject and r.payload.hasKey("artifactId"):
        let refArtId = r.payload["artifactId"].getStr()
        if refArtId.len > 0:
          referenced[refArtId] = true

    var keys: seq[string] = @[]
    for k in b.artifactsIndex.keys:
      keys.add(k)

    proc removeArtifactFiles(artId: string) =
      if b.artifactsIndex.hasKey(artId):
        let blobP = b.artifactsIndex[artId].filePath
        let metaP = b.artifactsDir / (artId & ".meta.json")
        try:
          if fileExists(blobP): removeFile(blobP)
          if fileExists(metaP): removeFile(metaP)
        except CatchableError as e:
          raiseStorageError("Failed removing expired artifact '" & artId & "': " & e.msg)
        b.artifactsIndex.del(artId)

    if b.retention.artifacts.maxAgeSeconds > 0:
      let cutoff = ts - int64(b.retention.artifacts.maxAgeSeconds) * 1000
      for k in keys:
        if not referenced.hasKey(k) and
           b.artifactsIndex.hasKey(k) and b.artifactsIndex[k].createdAtMs < cutoff:
          removeArtifactFiles(k)

    # Count and byte budgets remove the oldest unreferenced artifacts first;
    # referenced artifacts survive until their records are themselves retained.
    keys = @[]
    for k in b.artifactsIndex.keys:
      keys.add(k)

    if b.retention.artifacts.maxArtifacts > 0 and keys.len > b.retention.artifacts.maxArtifacts:
      let excess = keys.len - b.retention.artifacts.maxArtifacts
      var removed = 0
      for k in keys:
        if removed >= excess:
          break
        if not referenced.hasKey(k):
          removeArtifactFiles(k)
          inc removed

    if b.retention.artifacts.maxTotalBytes > 0:
      var totalBytes = 0
      keys = @[]
      for k, m in b.artifactsIndex.pairs:
        keys.add(k)
        totalBytes += m.byteSize
      var idx = 0
      while totalBytes > b.retention.artifacts.maxTotalBytes and idx < keys.len:
        let k = keys[idx]
        if b.artifactsIndex.hasKey(k) and not referenced.hasKey(k):
          totalBytes -= b.artifactsIndex[k].byteSize
          removeArtifactFiles(k)
        inc idx

method hasStoredState*(b: FileStorageBackend): bool =
  if b == nil:
    return false
  acquire(b.writeLock)
  defer: release(b.writeLock)
  return b.recordsCache.len > 0 or b.artifactsIndex.len > 0 or b.nextSeq > 0 or b.nextArtifactNum > 0

method fixedSessionId*(b: FileStorageBackend): string =
  if b == nil:
    return ""
  return b.sessionId.strip()

method isDurable*(b: FileStorageBackend): bool =
  b != nil and b.baseDir.strip().len > 0

method close*(b: FileStorageBackend) =
  acquire(b.writeLock)
  if not b.closed:
    b.closed = true
    releaseSingleWriterLock(b.lockPath, b.lockIdentity, b.lockFd,
      b.windowsWriterGuard, b.ownsLock)
  release(b.writeLock)
  deinitLock(b.writeLock)
