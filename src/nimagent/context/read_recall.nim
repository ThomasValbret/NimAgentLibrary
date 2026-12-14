## Bounded documentary read feedback. The existing session and operational
## journal are the only history; no second persistent memory or tool replay.
import std/[json, options, sets, strutils, tables]
import ../messages
import ../memory/session
import ../runtime/journal
import ../storage/backend
import ../validation/strict_json
import ./[store_contract, relations, evidence]

const
  ContextReadRecallMax* = 8
  ContextReadRecallEntries* = 96
  ContextReadRecallTurns* = 2
  ContextReadRecallChecks* = 16
  ContextReadRecallBytes = 32768
  ContextReadRecallEvents = 512

proc stringField(node: JsonNode, key: string): bool =
  node{key} != nil and node[key].kind == JString

proc intField(node: JsonNode, key: string): bool =
  node{key} != nil and node[key].kind == JInt

proc effectiveReadArguments(session: Session, journal: ExecutionJournal,
    entry: SessionEntry, action: ActionRecord): string =
  if action.arguments.len > 0: return action.arguments
  # The normalizer deliberately keeps arguments out of journal diagnostics.
  # Recover the *effective* persisted call only via its recorded message ID,
  # call index and hash; never search arbitrary assistant prose for arguments.
  let earliestEvent = max(0, journal.events.len - ContextReadRecallEvents)
  if journal.events.len == 0: return
  for i in countdown(journal.events.high, earliestEvent):
    let event = journal.events[i]
    if event.kind != jekToolRequested or event.actionId != entry.actionId or
        event.sessionId != session.sessionId or event.runId != entry.runId:
      continue
    let attrs = event.attributes
    if attrs == nil or attrs.kind != JObject or
        not attrs.stringField("sessionMessageId") or
        not attrs.intField("callIndex") or not attrs.stringField("argumentsSha256"):
      return
    let messageId = attrs["sessionMessageId"].getStr
    let index = attrs["callIndex"].getInt
    if messageId.len == 0 or index < 0: return
    let earliest = max(0, session.entries.len - ContextReadRecallEntries)
    for j in countdown(session.entries.high, earliest):
      let previous = session.entries[j]
      if previous.messageId != messageId: continue
      if previous.turnId != entry.turnId or previous.message.role != Role.Assistant or
          index >= previous.message.toolCalls.len:
        return
      let call = previous.message.toolCalls[index]
      if call.name != ContextPaginationToolName or call.id != entry.message.toolCallId or
          call.arguments.len > 8192 or
          computeContentSha256(call.arguments) != attrs["argumentsSha256"].getStr:
        return
      return call.arguments
    return

proc verifiedReceipt(session: Session, journal: ExecutionJournal,
    entry: SessionEntry, store: ContextFragmentStore,
    scopes, subjects: seq[string]): Option[tuple[observation: ContextReadRecall,
        preview: string, currentMeta: EvidenceFragmentMeta]] =
  # A user/assistant quotation of a tool result, an unattested imported
  # message, a failed call, or a differently scoped reader cannot seed recall.
  if entry.message.role != Role.Tool or entry.message.toolName != ContextPaginationToolName or
      entry.actionId.len == 0 or entry.runId.len == 0 or
      not journal.actions.hasKey(entry.actionId):
    return
  let action = journal.actions[entry.actionId]
  if action.state != asCompleted or action.sessionId != session.sessionId or
      action.runId != entry.runId or action.toolCallId != entry.message.toolCallId or
      action.toolName != ContextPaginationToolName or action.artifactId != entry.artifactId:
    return
  if entry.hasProjection and "after_hook_failed" in entry.projectedContent:
    return
  let effectiveArgs = effectiveReadArguments(session, journal, entry, action)
  if effectiveArgs.len == 0 or effectiveArgs.len > 8192: return
  if entry.artifactId.len > 0:
    if session.storage == nil or not session.storage.hasArtifact(entry.artifactId): return
    let meta = session.storage.getArtifactMeta(entry.artifactId)
    if meta.isNone or meta.get.sessionId != session.sessionId or
        meta.get.runId != entry.runId or meta.get.actionId != entry.actionId or
        meta.get.toolName != ContextPaginationToolName or
        meta.get.byteSize < 0 or meta.get.byteSize > ContextReadRecallBytes:
      return
  elif entry.hasProjection:
    # Without a backing artifact, refuse a transformed observation.
    return
  var raw = ""
  try:
    raw = session.getFullEntryContent(entry)
  except CatchableError:
    return
  if raw.len == 0 or raw.len > ContextReadRecallBytes: return
  var args, answer: JsonNode
  try:
    args = parseStrictObject(effectiveArgs)
    answer = parseStrictObject(raw)
  except CatchableError:
    return
  if answer{"ok"} == nil or answer["ok"].kind != JBool or not answer["ok"].getBool:
    return
  for key in ["fragmentId", "sourceUri", "revision", "content"]:
    if not answer.stringField(key): return
  for key in ["startLine", "endLine", "totalLines", "nextStartLine"]:
    if not answer.intField(key): return
  if not args.stringField("fragmentId"): return
  for key in ["startLine", "maxLines"]:
    if args{key} != nil and not args.intField(key): return
  if args{"revision"} != nil and not args.stringField("revision"): return
  let id = answer["fragmentId"].getStr
  let uri = answer["sourceUri"].getStr
  let observedRevision = answer["revision"].getStr
  if id.len == 0 or uri.len == 0 or observedRevision.len == 0 or
      id != args["fragmentId"].getStr.strip():
    return
  let requestedRevision = args{"revision"}.getStr.strip()
  if requestedRevision.len > 0 and requestedRevision != observedRevision: return
  # Revalidate current authority before opening historical content. A source
  # that has been withdrawn or moved outside the mandate cannot seed recall.
  let latest = store.latestRevision(uri)
  if latest.isNone or latest.get.len == 0: return
  let current = store.getFragment(id, revision = latest.get, allowedScopes = scopes,
    forbiddenDataSubjects = subjects, maxLines = 120, maxBytes = 4096)
  if current.status != frsOk or current.meta.fragmentId != id or
      current.meta.sourceUri != uri or current.meta.revision != latest.get or
      not isScopeAllowed(current.meta.scope, scopes) or
      isDataSubjectForbidden(current.meta.dataSubject, subjects):
    return
  # Match the actual historic pager result byte-for-byte, including its page.
  # This is read-only verification against the store, not redispatch of a tool.
  let observed = store.getFragment(id, revision = observedRevision,
    allowedScopes = scopes, forbiddenDataSubjects = subjects,
    startLine = max(1, args{"startLine"}.getInt(1)),
    maxLines = clamp(args{"maxLines"}.getInt(60), 1, 120), maxBytes = 4096)
  if observed.status != frsOk or observed.meta.fragmentId != id or
      observed.meta.sourceUri != uri or observed.meta.revision != observedRevision or
      not isScopeAllowed(observed.meta.scope, scopes) or
      isDataSubjectForbidden(observed.meta.dataSubject, subjects) or
      observed.content != answer["content"].getStr or
      observed.returnedRange.startLine != answer["startLine"].getInt or
      observed.returnedRange.endLine != answer["endLine"].getInt or
      observed.returnedRange.totalLines != answer["totalLines"].getInt or
      observed.nextStartLine != answer["nextStartLine"].getInt:
    return
  let confirmedLatest = store.latestRevision(uri)
  if confirmedLatest.isNone or confirmedLatest.get != current.meta.revision: return
  var recall = ContextReadRecall(fragmentId: id, sourceUri: uri,
    revision: current.meta.revision, observedRevision: observedRevision,
    actionId: entry.actionId)
  if observedRevision == current.meta.revision:
    recall.startLine = observed.returnedRange.startLine
    recall.endLine = observed.returnedRange.endLine - ord(observed.returnedRange.lastLineTruncated)
    if recall.endLine < recall.startLine:
      recall.startLine = 0
      recall.endLine = 0
  some((observation: recall,
    preview: (if observedRevision == current.meta.revision: observed.content else: current.content),
    currentMeta: current.meta))

proc collectContextReads*(session: Session, journal: ExecutionJournal,
    store: ContextFragmentStore, query: string, currentTurn: int,
    allowedScopes, forbiddenDataSubjects: seq[string], ledger: EvidenceLedger = nil,
    updateContinuity = false): seq[ContextReadRecall] =
  ## One recent verified page per source; within this turn it is directly
  ## relevant to the active task. Earlier turns need an exact source reference
  ## or a shared compound identifier, never mere generic word overlap.
  if session == nil or journal == nil or store == nil or currentTurn <= 0 or
      session.entries.len == 0:
    return
  let queryIds = compoundIdentifiers(query)
  var seen = initHashSet[string]()
  var checked = 0
  let earliest = max(0, session.entries.len - ContextReadRecallEntries)
  for i in countdown(session.entries.high, earliest):
    if result.len >= ContextReadRecallMax or checked >= ContextReadRecallChecks: break
    let entry = session.entries[i]
    if entry.turnId < currentTurn - ContextReadRecallTurns: break
    if entry.turnId > currentTurn or entry.message.role != Role.Tool or
        entry.message.toolName != ContextPaginationToolName:
      continue
    inc checked
    let verified = verifiedReceipt(session, journal, entry, store, allowedScopes, forbiddenDataSubjects)
    if verified.isNone: continue
    var read = verified.get.observation
    read.sameTurn = entry.turnId == currentTurn
    if not read.sameTurn:
      var related = (read.fragmentId.len >= 8 and containsWholeReference(query, read.fragmentId)) or
        (read.sourceUri.len >= 8 and containsWholeReference(query, read.sourceUri))
      if not related and queryIds.len > 0:
        let ids = compoundIdentifiers(verified.get.preview)
        for id in queryIds:
          if id in ids:
            related = true
            break
      if not related: continue
    if seen.containsOrIncl(read.sourceUri): continue
    if updateContinuity:
      # Preserve the ledger's authority and never regress it to a revision
      # unrelated to the read. No conclusion is generated from a page.
      if ledger != nil:
        let known = ledger.latestRevisions.getOrDefault(read.sourceUri, "")
        if known.len > 0 and known != read.observedRevision and known != read.revision:
          ledger.markEvidenceUnavailable(read.sourceUri,
            "Bound ledger and current read disagree; reverify source", session)
          continue
        ledger.markEvidenceAvailable(verified.get.currentMeta, session)
      elif read.observedRevision != read.revision:
        discard session.invalidateSummariesForSource(read.sourceUri, read.revision)
    result.add(read)
