## nimagent - Non-Destructive Session Store & Working Memory
## =========================================================
## Single source of truth for what the agent retains across turns:
## - `entries`: Immutable ordered `SessionEntry` items with `messageId`, `turnId`,
##   full/referenced message, and optional deterministic `projectedContent` + `artifactId`.
## - `workingMemory`: Structured task continuity (`goal`, `constraints`, `decisions`,
##   `openQuestions`, and exact `structuredFacts` never degraded by prose summaries).
## - `summaries`: Versioned `SummaryRecord` items stored SEPARATELY from `entries`
##   with explicit `coveredMessageIds` and `coveredTurnIds`.

import std/[tables, sets, options, json, strutils, times, locks]
import ../messages
import ../storage/backend
import ../utils/provider_send_registry

type
  OriginalToolArguments* = object
    callIndex*: int
    arguments*: string

  SessionEntry* = object
    messageId*: string
    turnId*: int
    timestampMs*: int64
    message*: Message         ## Stored message (holds inline content or compact excerpt if externalized)
    originalToolArguments*: seq[OriginalToolArguments] ## Private, sparse preimages of transformed calls.
    projectedContent*: string ## Compact context representation when externalized
    hasProjection*: bool
    artifactId*: string       ## Non-empty when full tool output lives in `StorageBackend`

  TurnSlice* = object
    turnId*: int
    entryIndices*: seq[int]
    messageIds*: seq[string]
    inProgress*: bool         ## True while turn awaits tool results or final Assistant reply

  WorkingMemory* = object
    goal*: string
    constraints*: seq[string]
    decisions*: seq[string]
    openQuestions*: seq[string]
    structuredFacts*: OrderedTable[string, string]

  SummarySourceRef* = object
    sourceUri*: string
    revision*: string
    fragmentId*: string

  SummaryRecord* = object
    summaryId*: string
    version*: int
    content*: string
    coveredMessageIds*: seq[string]
    coveredTurnIds*: seq[int]
    sourceRefs*: seq[SummarySourceRef]
    stale*: bool
    staleReason*: string
    usage*: TokenUsage
    createdAtMs*: int64

  Session* = ref object
    advancingGoalId*: string ## Transient id of the goal holding this session.
    advancingGoal*: bool ## Exclusive during a bounded goal advance, including verification.
    providerPosts*: ProviderSendRegistry
    providerSends*: ProviderSendRegistry
    sessionId*: string
    initialAutoSessionId: string
    systemPrompt*: string
    storage*: StorageBackend
    entries*: seq[SessionEntry]
    workingMemory*: WorkingMemory
    summaries*: seq[SummaryRecord]
    artifactIds*: seq[string]
    nextMsgSeq: int
    currentTurnId: int
    runLock: Lock
    runBusy: bool
    runOwner: string
    runDepth: int

var globalSessionCounter {.threadvar.}: int

proc generateSessionId(): string =
  inc globalSessionCounter
  "sess_" & $int64(epochTime() * 1000.0) & "_" & $globalSessionCounter

proc initWorkingMemory*(): WorkingMemory =
  WorkingMemory(
    goal: "",
    constraints: @[],
    decisions: @[],
    openQuestions: @[],
    structuredFacts: initOrderedTable[string, string]()
  )

proc projectedMessage*(entry: SessionEntry): Message =
  result = entry.message
  if entry.hasProjection:
    result.content = entry.projectedContent

# ── JSON Serialization Helpers for Durable Storage Records ──

proc messageToJson*(m: Message): JsonNode =
  result = %*{
    "role": $m.role,
    "content": m.content,
    "toolCallId": m.toolCallId,
    "toolName": m.toolName,
    "usage": {
      "promptTokens": m.usage.promptTokens,
      "completionTokens": m.usage.completionTokens,
      "totalTokens": m.usage.totalTokens
    }
  }
  if m.protocol.len > 0: result["protocol"] = %m.protocol
  if m.parts.len > 0:
    result["parts"] = newJArray()
    for part in m.parts: result["parts"].add(%*[ord(part.kind),part.offset,part.length])
  if m.finishReason.len > 0: result["finishReason"] = %m.finishReason
  if m.usage.isReported: result["usage"]["isReported"] = %true
  if m.usage.cacheTokens != 0: result["usage"]["cacheTokens"] = %m.usage.cacheTokens
  if m.usage.reasoningTokens != 0: result["usage"]["reasoningTokens"] = %m.usage.reasoningTokens
  if m.images.len > 0:
    result["images"] = %m.images
  var jTc = newJArray()
  for tc in m.toolCalls:
    jTc.add(%*{"id": tc.id, "name": tc.name, "arguments": tc.arguments})
  result["toolCalls"] = jTc

proc messageFromJson*(node: JsonNode): Message =
  let roleStr = node{"role"}.getStr("User")
  let role = case roleStr
    of "System": Role.System
    of "User": Role.User
    of "Assistant": Role.Assistant
    of "Tool": Role.Tool
    else: Role.User
  result = Message(
    role: role,
    content: node{"content"}.getStr(""),
    toolCallId: node{"toolCallId"}.getStr(""),
    protocol: node{"protocol"}.getStr,
    finishReason: node{"finishReason"}.getStr,
    toolName: node{"toolName"}.getStr("")
  )
  if node.hasKey("usage") and node["usage"].kind == JObject:
    let u = node["usage"]
    result.usage = TokenUsage(
      promptTokens: u{"promptTokens"}.getInt(0),
      completionTokens: u{"completionTokens"}.getInt(0),
      isReported: u{"isReported"}.getBool,
      cacheTokens: u{"cacheTokens"}.getInt,
      reasoningTokens: u{"reasoningTokens"}.getInt,
      totalTokens: u{"totalTokens"}.getInt(0)
    )
  if node.hasKey("images") and node["images"].kind == JArray:
    for img in node["images"]:
      result.images.add(img.getStr())
  if node.hasKey("toolCalls") and node["toolCalls"].kind == JArray:
    for tc in node["toolCalls"]:
      result.toolCalls.add(ToolCall(
        id: tc{"id"}.getStr(""),
        name: tc{"name"}.getStr(""),
        arguments: tc{"arguments"}.getStr("")
      ))

  if node.hasKey("parts"):
    for item in node["parts"]:
      if item.kind != JArray or item.len != 3 or item[0].getInt(-1) notin 0..ord(high(PartKind)):
        raise newException(ValueError,"Invalid persisted message part")
      result.parts.add(MessagePart(kind:PartKind(item[0].getInt),offset:item[1].getInt(-1),length:item[2].getInt(-1)))

proc entryToJson(e: SessionEntry): JsonNode =
  result = %*{
    "messageId": e.messageId,
    "turnId": e.turnId,
    "timestampMs": e.timestampMs,
    "message": messageToJson(e.message),
    "projectedContent": e.projectedContent,
    "hasProjection": e.hasProjection,
    "artifactId": e.artifactId
  }

  if e.originalToolArguments.len > 0:
    let originals = newJArray()
    for item in e.originalToolArguments:
      originals.add(%*{"index": item.callIndex, "arguments": item.arguments})
    result["originalToolArguments"] = originals

proc entryFromJson(node: JsonNode): SessionEntry =
  result = SessionEntry(
    messageId: node{"messageId"}.getStr(""),
    turnId: node{"turnId"}.getInt(0),
    timestampMs: (if node.hasKey("timestampMs"): node["timestampMs"].getBiggestInt() else: 0'i64),
    message: messageFromJson(node["message"]),
    projectedContent: node{"projectedContent"}.getStr(""),
    hasProjection: node{"hasProjection"}.getBool(false),
    artifactId: node{"artifactId"}.getStr("")
  )

  if node.hasKey("originalToolArguments"):
    if node["originalToolArguments"].kind != JArray:
      raise newException(ValueError, "Invalid stored tool preimage list")
    var previous = -1
    for item in node["originalToolArguments"]:
      let index = item{"index"}.getInt(-1)
      if index <= previous or index >= result.message.toolCalls.len or item{"arguments"} == nil or item["arguments"].kind != JString:
        raise newException(ValueError, "Invalid stored tool argument preimage")
      result.originalToolArguments.add(OriginalToolArguments(callIndex: index, arguments: item["arguments"].getStr))
      previous = index

proc summaryToJson*(s: SummaryRecord): JsonNode =
  var jRefs = newJArray()
  for sr in s.sourceRefs:
    jRefs.add(%*{
      "sourceUri": sr.sourceUri,
      "revision": sr.revision,
      "fragmentId": sr.fragmentId
    })
  %*{
    "summaryId": s.summaryId,
    "version": s.version,
    "content": s.content,
    "coveredMessageIds": s.coveredMessageIds,
    "coveredTurnIds": s.coveredTurnIds,
    "sourceRefs": jRefs,
    "stale": s.stale,
    "staleReason": s.staleReason,
    "usage": {
      "promptTokens": s.usage.promptTokens,
      "completionTokens": s.usage.completionTokens,
      "totalTokens": s.usage.totalTokens
    },
    "createdAtMs": s.createdAtMs
  }

proc summaryFromJson*(node: JsonNode): SummaryRecord =
  var covMsgs: seq[string] = @[]
  if node.hasKey("coveredMessageIds") and node["coveredMessageIds"].kind == JArray:
    for x in node["coveredMessageIds"]:
      covMsgs.add(x.getStr())
  var covTurns: seq[int] = @[]
  if node.hasKey("coveredTurnIds") and node["coveredTurnIds"].kind == JArray:
    for x in node["coveredTurnIds"]:
      covTurns.add(x.getInt())
  var srcRefs: seq[SummarySourceRef] = @[]
  if node.hasKey("sourceRefs") and node["sourceRefs"].kind == JArray:
    for x in node["sourceRefs"]:
      if x.kind == JObject:
        srcRefs.add(SummarySourceRef(
          sourceUri: x{"sourceUri"}.getStr(""),
          revision: x{"revision"}.getStr(""),
          fragmentId: x{"fragmentId"}.getStr("")
        ))
  var usage = TokenUsage()
  if node.hasKey("usage") and node["usage"].kind == JObject:
    let u = node["usage"]
    usage = TokenUsage(
      promptTokens: u{"promptTokens"}.getInt(0),
      completionTokens: u{"completionTokens"}.getInt(0),
      totalTokens: u{"totalTokens"}.getInt(0)
    )
  SummaryRecord(
    summaryId: node{"summaryId"}.getStr(""),
    version: node{"version"}.getInt(1),
    content: node{"content"}.getStr(""),
    coveredMessageIds: covMsgs,
    coveredTurnIds: covTurns,
    sourceRefs: srcRefs,
    stale: node{"stale"}.getBool(false),
    staleReason: node{"staleReason"}.getStr(""),
    usage: usage,
    createdAtMs: (if node.hasKey("createdAtMs"): node["createdAtMs"].getBiggestInt() else: 0'i64)
  )

proc workingMemoryToJson(wm: WorkingMemory, systemPrompt: string): JsonNode =
  var factsObj = newJObject()
  for k, v in wm.structuredFacts.pairs:
    factsObj[k] = %v
  %*{
    "systemPrompt": systemPrompt,
    "goal": wm.goal,
    "constraints": wm.constraints,
    "decisions": wm.decisions,
    "openQuestions": wm.openQuestions,
    "structuredFacts": factsObj
  }

proc applyWorkingMemoryJson(wm: var WorkingMemory, sysPromptOut: var string, node: JsonNode) =
  if node == nil or node.kind != JObject:
    return
  if node.hasKey("systemPrompt") and node["systemPrompt"].kind == JString:
    sysPromptOut = node["systemPrompt"].getStr()
  wm.goal = node{"goal"}.getStr("")
  wm.constraints = @[]
  if node.hasKey("constraints") and node["constraints"].kind == JArray:
    for c in node["constraints"]: wm.constraints.add(c.getStr())
  wm.decisions = @[]
  if node.hasKey("decisions") and node["decisions"].kind == JArray:
    for d in node["decisions"]: wm.decisions.add(d.getStr())
  wm.openQuestions = @[]
  if node.hasKey("openQuestions") and node["openQuestions"].kind == JArray:
    for q in node["openQuestions"]: wm.openQuestions.add(q.getStr())
  wm.structuredFacts = initOrderedTable[string, string]()
  if node.hasKey("structuredFacts") and node["structuredFacts"].kind == JObject:
    for k, v in node["structuredFacts"].pairs:
      wm.structuredFacts[k] = v.getStr()

# ── Session Creation & Durable Recovery ──

proc hasWorkingMemoryState*(wm: WorkingMemory): bool =
  if wm.goal.strip().len > 0 or wm.constraints.len > 0 or wm.decisions.len > 0 or wm.openQuestions.len > 0:
    return true
  for key, value in wm.structuredFacts:
    if key == "_nimagent.providerBudgets":
      try:
        let budget = parseJson(value)
        for kind in ["posts", "inferences"]:
          if budget{kind}{"reservedIds"}.kind == JArray and budget[kind]["reservedIds"].len > 0:
            return true
      except CatchableError:
        return true # Unknown ledger must never be treated as a fresh empty session.
    elif key.startsWith("_nimagent."):
      if value.strip().len > 0:
        return true
    else:
      return true
  false

proc hasSessionState*(s: Session): bool =
  s != nil and (
    s.entries.len > 0 or
    s.summaries.len > 0 or
    s.artifactIds.len > 0 or
    s.nextMsgSeq > 0 or
    s.currentTurnId > 0 or
    hasWorkingMemoryState(s.workingMemory)
  )

proc hasPinnedSessionId*(s: Session): bool =
  s != nil and s.sessionId.strip().len > 0 and s.sessionId != s.initialAutoSessionId

proc bindImportedSessionId*(s: Session, sid: string) =
  if s != nil and sid.strip().len > 0:
    s.sessionId = sid.strip()
    s.initialAutoSessionId = ""

proc newSession*(
  systemPrompt: string = "You are a helpful AI assistant.",
  sessionId: string = "",
  storage: StorageBackend = nil
): Session =
  let backend = if storage != nil: storage else: newMemoryStorageBackend()
  let fixedSid = if backend != nil: backend.fixedSessionId() else: ""
  var sid = ""
  var autoSid = ""
  if sessionId.strip().len > 0:
    sid = sessionId.strip()
  elif fixedSid.len > 0:
    sid = fixedSid
  else:
    sid = generateSessionId()
    if backend == nil or not backend.hasStoredState():
      autoSid = sid
  result = Session(
    sessionId: sid,
    initialAutoSessionId: autoSid,
    systemPrompt: systemPrompt,
    storage: backend,
    entries: @[],
    workingMemory: initWorkingMemory(),
    summaries: @[],
    artifactIds: @[],
    nextMsgSeq: 0,
    currentTurnId: 0,
    runBusy: false,
    runOwner: "",
    runDepth: 0
  )
  initLock(result.runLock)

proc tryAcquireSessionRun*(s: Session, owner: string): bool =
  ## Reentrant per-owner run guard. Distinct owners sharing the same `Session`
  ## instance are refused so concurrent mutations cannot interleave.
  if s == nil:
    return true
  let oid = owner.strip()
  if oid.len == 0:
    return false
  withLock s.runLock:
    if s.runBusy and s.runOwner != oid:
      return false
    s.runBusy = true
    s.runOwner = oid
    inc s.runDepth
    return true

proc releaseSessionRun*(s: Session, owner: string) =
  if s == nil:
    return
  let oid = owner.strip()
  withLock s.runLock:
    if not s.runBusy:
      return
    if oid.len > 0 and s.runOwner != oid:
      return
    if s.runDepth > 0:
      dec s.runDepth
    if s.runDepth <= 0:
      s.runDepth = 0
      s.runBusy = false
      s.runOwner = ""

proc isSessionRunBusy*(s: Session): bool =
  if s == nil:
    return false
  withLock s.runLock:
    return s.runBusy

proc recoverSession*(
  storage: StorageBackend,
  sessionId: string = "",
  defaultSystemPrompt: string = "You are a helpful AI assistant."
): Session =
  ## Reconstructs a `Session` (entries, working memory, summaries, and accessible artifactIds)
  ## from `storage` (`FileStorageBackend` or `MemoryStorageBackend`).
  let fixedSid = if storage != nil: storage.fixedSessionId() else: ""
  var sid =
    if sessionId.strip().len > 0: sessionId.strip()
    elif fixedSid.len > 0: fixedSid
    else: ""

  if sid.len == 0 and storage != nil:
    for r in storage.listRecords({srkJournalEvent, srkCheckpoint}):
      let foundSid = r.payload{"sessionId"}.getStr("").strip()
      if foundSid.len > 0:
        sid = foundSid
        break

  var autoSid = ""
  if sid.len == 0:
    sid = generateSessionId()
    if storage == nil or not storage.hasStoredState():
      autoSid = sid

  result = Session(
    sessionId: sid,
    initialAutoSessionId: autoSid,
    systemPrompt: defaultSystemPrompt,
    storage: storage,
    entries: @[],
    workingMemory: initWorkingMemory(),
    summaries: @[],
    artifactIds: @[],
    nextMsgSeq: 0,
    currentTurnId: 0,
    runBusy: false,
    runOwner: "",
    runDepth: 0
  )
  initLock(result.runLock)

  if storage == nil:
    return

  let recs = storage.listRecords({srkEntry, srkSummary, srkWorkingMemory})
  for r in recs:
    case r.kind
    of srkEntry:
      let entry = entryFromJson(r.payload)
      result.entries.add(entry)
      inc result.nextMsgSeq
      if entry.turnId > result.currentTurnId:
        result.currentTurnId = entry.turnId
      if entry.artifactId.len > 0 and entry.artifactId notin result.artifactIds:
        result.artifactIds.add(entry.artifactId)
    of srkSummary:
      let sumRec = summaryFromJson(r.payload)
      var updatedExisting = false
      for idx in 0 ..< result.summaries.len:
        if result.summaries[idx].summaryId == sumRec.summaryId:
          result.summaries[idx] = sumRec
          updatedExisting = true
          break
      if not updatedExisting:
        result.summaries.add(sumRec)
    of srkWorkingMemory:
      applyWorkingMemoryJson(result.workingMemory, result.systemPrompt, r.payload)
    else:
      discard

# ── Appending Messages, Registering Artifacts & Managing Working Memory ──

proc registerArtifact*(s: Session, artifactId: string) =
  if artifactId.len > 0 and artifactId notin s.artifactIds:
    s.artifactIds.add(artifactId)

proc appendMessage*(
  s: Session,
  msg: Message,
  projectedContent: string = "",
  artifactId: string = "",
  originalToolArguments: seq[OriginalToolArguments] = @[]
): SessionEntry =
  ## Appends a message to the session's non-destructive history and persists it to `s.storage`.
  inc s.nextMsgSeq
  let msgId = "msg_" & align($s.nextMsgSeq, 4, '0')
  let ts = nowUnixMs()

  var assignedTurn = s.currentTurnId
  if msg.role == Role.User:
    inc s.currentTurnId
    assignedTurn = s.currentTurnId
  elif msg.role == Role.System and s.entries.len == 0:
    assignedTurn = 0
  elif assignedTurn == 0:
    s.currentTurnId = 1
    assignedTurn = 1

  let hasProj = projectedContent.len > 0 and projectedContent != msg.content
  var storedMsg = msg
  if artifactId.len > 0 and hasProj:
    # Avoid duplicating multi-megabyte raw payloads inside `records.jsonl`; full content is in `storage`!
    storedMsg.content = projectedContent

  let entry = SessionEntry(
    messageId: msgId,
    turnId: assignedTurn,
    timestampMs: ts,
    message: storedMsg,
    originalToolArguments: originalToolArguments,
    projectedContent: (if hasProj: projectedContent else: ""),
    hasProjection: hasProj,
    artifactId: artifactId
  )

  if artifactId.len > 0:
    s.registerArtifact(artifactId)

  if s.storage != nil:
    discard s.storage.appendRecord(srkEntry, msgId, entryToJson(entry), ts)

  s.entries.add(entry)
  return entry

proc getFullEntryContent*(s: Session, entry: SessionEntry): string =
  ## Retrieves the full unprojected content of an entry, fetching from `s.storage` if externalized.
  if entry.artifactId.len > 0 and s.storage != nil and s.storage.hasArtifact(entry.artifactId):
    return s.storage.getArtifactRaw(entry.artifactId)
  return entry.message.content

proc getFullEntryContent*(s: Session, index: int): string =
  ## Retrieves the full unprojected content of `s.entries[index]`.
  if s == nil or index < 0 or index >= s.entries.len:
    return ""
  return s.getFullEntryContent(s.entries[index])

proc persistWorkingMemory*(s: Session) =
  if s.storage != nil:
    let recId = "wm_" & $nowUnixMs()
    discard s.storage.appendRecord(srkWorkingMemory, recId, workingMemoryToJson(s.workingMemory, s.systemPrompt))

proc setGoal*(s: Session, goal: string) =
  s.workingMemory.goal = goal.strip()
  s.persistWorkingMemory()

proc addConstraint*(s: Session, constraint: string) =
  let c = constraint.strip()
  if c.len > 0 and c notin s.workingMemory.constraints:
    s.workingMemory.constraints.add(c)
    s.persistWorkingMemory()

proc addDecision*(s: Session, decision: string) =
  let d = decision.strip()
  if d.len > 0 and d notin s.workingMemory.decisions:
    s.workingMemory.decisions.add(d)
    s.persistWorkingMemory()

proc addOpenQuestion*(s: Session, question: string) =
  let q = question.strip()
  if q.len > 0 and q notin s.workingMemory.openQuestions:
    s.workingMemory.openQuestions.add(q)
    s.persistWorkingMemory()

proc resolveOpenQuestion*(s: Session, question: string) =
  let q = question.strip()
  var nextQ: seq[string] = @[]
  for item in s.workingMemory.openQuestions:
    if item != q:
      nextQ.add(item)
  s.workingMemory.openQuestions = nextQ
  s.persistWorkingMemory()

proc setFact*(s: Session, key, value: string) =
  ## Stores an exact structured key/value fact (IDs, paths, strict values, explicit denials).
  if key.strip().len > 0:
    let name = key.strip()
    let existed = s.workingMemory.structuredFacts.hasKey(name)
    let previous = s.workingMemory.structuredFacts.getOrDefault(name)
    s.workingMemory.structuredFacts[name] = value
    try:
      s.persistWorkingMemory()
    except CatchableError:
      if existed: s.workingMemory.structuredFacts[name] = previous
      else: s.workingMemory.structuredFacts.del(name)
      raise

proc getFact*(s: Session, key: string, default: string = ""): string =
  s.workingMemory.structuredFacts.getOrDefault(key.strip(), default)

proc formatWorkingMemoryBlock*(wm: WorkingMemory): string =
  var sections: seq[string] = @[]
  if wm.goal.len > 0:
    sections.add("Goal: " & wm.goal)
  if wm.constraints.len > 0:
    var lines = @["Active Constraints:"]
    for c in wm.constraints: lines.add("- " & c)
    sections.add(lines.join("\n"))
  if wm.structuredFacts.len > 0:
    var lines = @["Exact Facts & Identifiers:"]
    for k, v in wm.structuredFacts.pairs:
      if k.startsWith("_nimagent."): continue
      lines.add("- " & k & ": " & v)
    if lines.len > 1: sections.add(lines.join("\n"))
  if wm.decisions.len > 0:
    var lines = @["Recorded Decisions:"]
    for d in wm.decisions: lines.add("- " & d)
    sections.add(lines.join("\n"))
  if wm.openQuestions.len > 0:
    var lines = @["Open Questions:"]
    for q in wm.openQuestions: lines.add("- " & q)
    sections.add(lines.join("\n"))
  if sections.len == 0:
    return ""
  return "--- WORKING MEMORY ---\n" & sections.join("\n\n") & "\n----------------------"

# ── Versioned Referenced Summaries (Stored Separately from `entries`) ──

proc latestSummary*(s: Session): Option[SummaryRecord] =
  if s != nil and s.summaries.len > 0:
    return some(s.summaries[^1])
  return none(SummaryRecord)

proc latestValidSummary*(s: Session): Option[SummaryRecord] =
  if s == nil or s.summaries.len == 0:
    return none(SummaryRecord)
  for idx in countdown(s.summaries.high, 0):
    if not s.summaries[idx].stale:
      return some(s.summaries[idx])
  return none(SummaryRecord)

proc coveredMessageIdSet*(s: Session): HashSet[string] =
  ## Message ids covered by the latest *valid* summary that carries an explicit
  ## coverage proof. Stale summaries and historical summaries without
  ## `coveredMessageIds`/`coveredTurnIds` contribute nothing (messages stay selectable).
  result = initHashSet[string]()
  let latest = s.latestValidSummary()
  if latest.isNone:
    return
  let sum = latest.get()
  if sum.coveredMessageIds.len == 0 and sum.coveredTurnIds.len == 0:
    return
  for id in sum.coveredMessageIds:
    result.incl(id)

proc recordSummary*(
  s: Session,
  content: string,
  coveredMessageIds: seq[string],
  coveredTurnIds: seq[int],
  usage: TokenUsage = TokenUsage(),
  sourceRefs: seq[SummarySourceRef] = @[]
): SummaryRecord =
  ## Records a new versioned summary WITHOUT deleting any entry from `s.entries`.
  let nextVer = s.summaries.len + 1
  let sumId = "sum_v" & $nextVer
  let ts = nowUnixMs()

  # Cumulative union with previously covered IDs from the latest non-stale summary
  var mergedMsgs: seq[string] = @[]
  var seenMsgs = initHashSet[string]()
  var mergedTurns: seq[int] = @[]
  var seenTurns = initHashSet[int]()

  let prevValid = s.latestValidSummary()
  if prevValid.isSome:
    for id in prevValid.get().coveredMessageIds:
      if id notin seenMsgs:
        seenMsgs.incl(id)
        mergedMsgs.add(id)
    for tid in prevValid.get().coveredTurnIds:
      if tid notin seenTurns:
        seenTurns.incl(tid)
        mergedTurns.add(tid)

  for id in coveredMessageIds:
    if id notin seenMsgs:
      seenMsgs.incl(id)
      mergedMsgs.add(id)
  for tid in coveredTurnIds:
    if tid notin seenTurns:
      seenTurns.incl(tid)
      mergedTurns.add(tid)

  let rec = SummaryRecord(
    summaryId: sumId,
    version: nextVer,
    content: content.strip(),
    coveredMessageIds: mergedMsgs,
    coveredTurnIds: mergedTurns,
    sourceRefs: sourceRefs,
    stale: false,
    staleReason: "",
    usage: usage,
    createdAtMs: ts
  )

  if s.storage != nil:
    discard s.storage.appendRecord(srkSummary, sumId, summaryToJson(rec), ts)

  s.summaries.add(rec)
  return rec

proc invalidateSummariesForSource*(
  s: Session,
  sourceUri: string,
  newRevision: string
): seq[string] =
  ## Marks any non-stale summary referencing `sourceUri` at an older revision as `stale = true`,
  ## preserving source provenance and persisting the invalidation record to `s.storage`.
  result = @[]
  if s == nil or sourceUri.strip().len == 0:
    return
  let ts = nowUnixMs()
  for idx in 0 ..< s.summaries.len:
    if s.summaries[idx].stale:
      continue
    for sr in s.summaries[idx].sourceRefs:
      if sr.sourceUri == sourceUri and sr.revision != newRevision:
        s.summaries[idx].stale = true
        s.summaries[idx].staleReason =
          "Source '" & sourceUri & "' changed revision from '" & sr.revision &
          "' to '" & newRevision & "'."
        result.add(s.summaries[idx].summaryId)
        if s.storage != nil:
          discard s.storage.appendRecord(
            srkSummary,
            s.summaries[idx].summaryId,
            summaryToJson(s.summaries[idx]),
            ts
          )
        break

# ── Complete Turn Computation (`TurnSlice`) ──

proc computeTurns*(s: Session): seq[TurnSlice] =
  ## Partitions non-header session entries into complete conversational turns.
  ## A turn begins at `Role.User`, includes all intermediate `Assistant(toolCalls)` + `Tool`
  ## cycles, and completes only when a `Role.Assistant` message has `toolCalls.len == 0`.
  result = @[]
  if s == nil or s.entries.len == 0:
    return

  var idxByTurn = initOrderedTable[int, seq[int]]()
  for idx, e in s.entries:
    if e.turnId <= 0 and e.message.role == Role.System:
      continue
    let tid = max(1, e.turnId)
    if not idxByTurn.hasKey(tid):
      idxByTurn[tid] = @[]
    idxByTurn[tid].add(idx)

  let totalGroups = idxByTurn.len
  var groupCounter = 0
  for tid, indices in idxByTurn.pairs:
    inc groupCounter
    let isLastGroup = (groupCounter == totalGroups)
    var msgIds: seq[string] = @[]
    for i in indices:
      msgIds.add(s.entries[i].messageId)

    let lastMsg = s.entries[indices[^1]].message
    let finished = (lastMsg.role == Role.Assistant and lastMsg.toolCalls.len == 0)
    # Only the latest active turn can genuinely be `inProgress`
    let inProg = isLastGroup and (not finished)

    result.add(TurnSlice(
      turnId: tid,
      entryIndices: indices,
      messageIds: msgIds,
      inProgress: inProg
    ))

proc clearEntries*(s: Session) =
  s.entries = @[]
  s.summaries = @[]
  s.nextMsgSeq = 0
  s.currentTurnId = 0
