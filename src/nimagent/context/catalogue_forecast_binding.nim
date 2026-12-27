## Capture bounded pre-inference features from the current ReAct cycle.
## No retrieval of artifacts, provider requests, new authority, or persistence.
import std/[json, os, strutils, sequtils, options, tables]
import ../utils/digest
import ../validation/strict_json
import ../core/runtime
import ../core/goal
import ../messages
import ../runtime/journal
import ../tools/result_observation
import ./catalogue_forecast

const MaxFeedbackBytes = 65536
const MaxFeedbackEntries = 128

proc completedInlineResult(agent: Agent, event: JournalEvent): JsonNode =
  ## Match the durable action AND run, not model-controlled tool call IDs alone.
  ## Do not use compacted/artifact payloads or uncommitted assistant assertions.
  if event.actionId.len == 0 or event.runId.len == 0 or event.artifactId.len > 0: return
  let attrs = event.attributes
  let count = attrs{"rawResultBytes"}
  if count == nil or count.kind != JInt or count.getBiggestInt notin 1..MaxFeedbackBytes: return
  let tool = attrs{"toolName"}.getStr
  for i in countdown(agent.session.entries.high, max(0, agent.session.entries.len-MaxFeedbackEntries)):
    let entry = agent.session.entries[i]
    if entry.runId != event.runId or entry.actionId != event.actionId: continue
    let msg = entry.message
    if msg.role != Role.Tool or msg.toolName != tool or entry.artifactId.len > 0 or entry.hasProjection or
        msg.content.len != count.getInt: return
    try:
      let node = parseJson(msg.content)
      if node.kind == JObject: return node
    except CatchableError: discard
    return

proc boundWorkUri(node: JsonNode, root: string): string =
  ## A relative path alone is ambiguous between independent work mandates.
  if root.len == 0 or node == nil or node.kind != JObject or
      node{"path"} == nil or node["path"].kind != JString: return
  let path = node["path"].getStr
  if path.len == 0 or path.isAbsolute or '\0' in path or '\\' in path or
      path.split('/').anyIt(it in ["",".",".."]): return
  let uri = root / path
  if node{"catalogueSourceUriSha256"}.getStr == sha256Hex(uri): return uri

proc settledArguments(agent: Agent, event: JournalEvent): JsonNode =
  ## The argument normalizer intentionally removes raw args from journal
  ## exports. Resolve the effective call only using its bound message and hash.
  let attrs = event.attributes
  var raw = attrs{"arguments"}.getStr
  if raw.len == 0:
    let id = attrs{"sessionMessageId"}.getStr
    let index = attrs{"callIndex"}
    let digest = attrs{"argumentsSha256"}.getStr
    if id.len == 0 or index == nil or index.kind != JInt or
        index.getBiggestInt notin 0..1023 or digest.len != 64: return
    var toolTurn = -1
    for i in countdown(agent.session.entries.high,max(0,agent.session.entries.len-MaxFeedbackEntries)):
      let entry = agent.session.entries[i]
      if entry.actionId == event.actionId and entry.runId == event.runId and
          entry.message.role == Role.Tool:
        toolTurn = entry.turnId
        break
    if toolTurn < 0: return
    for i in countdown(agent.session.entries.high,max(0,agent.session.entries.len-MaxFeedbackEntries)):
      let entry = agent.session.entries[i]
      if entry.messageId != id: continue
      let msg = entry.message
      if entry.turnId != toolTurn or msg.role != Role.Assistant or
          entry.hasProjection or entry.artifactId.len > 0 or index.getInt >= msg.toolCalls.len: return
      let call = msg.toolCalls[index.getInt]
      if call.name != attrs{"toolName"}.getStr or call.id != attrs{"toolCallId"}.getStr or
          call.arguments.len notin 1..8192 or sha256Hex(call.arguments) != digest: return
      raw = call.arguments
      break
  if raw.len notin 1..8192: return
  try: result = parseStrictObject(raw)
  except CatchableError: discard

proc applyObjectiveFeedback(agent: Agent, query: var CatalogueQuery,
    boundary: int, runId, workspaceRoot: string) =
  ## Latest settled decision batch ONLY. Do not recover a previous objective
  ## after a refusal, a change of mission or an unobservable batch.
  var batch: seq[JournalEvent]
  for i in countdown(agent.journal.events.high,boundary+1):
    let event = agent.journal.events[i]
    if event.runId != runId or event.sessionId != agent.session.sessionId: continue
    if event.kind == jekInferenceStarted and batch.len > 0: break
    if event.kind in {jekToolDenied,jekToolFailed}: return
    if event.kind != jekToolCompleted: continue
    if event.attributes{"toolResultObservation"}.getStr == "failed": return
    if batch.len >= 16: return # ambiguous/truncated batch
    batch.add(event)
  for event in batch:
    let tool = event.attributes{"toolName"}.getStr
    let node = agent.completedInlineResult(event)
    if node == nil: continue
    case tool
    of "reviseStrategy":
      if agent.session.advancingGoal and node{"goalId"}.getStr == agent.session.advancingGoalId and
          node{"ok"}.getBool:
        query.setCatalogueObjective(node{"nextAction"}.getStr,cooStrategy)
    of "searchDiscovery","searchRelevantPassages","workSearch":
      let hits = node{"hits"}
      if hits == nil or hits.kind != JArray: continue
      if tool == "workSearch":
        if node{"status"}.getStr != "ok": continue
        var bound = false
        for i in 0..<min(128,hits.len):
          if boundWorkUri(hits[i],workspaceRoot).len > 0: bound = true; break
        if not bound: continue
      let args = agent.settledArguments(event)
      if args != nil:
        query.setCatalogueObjective(args{"query"}.getStr,cooSearch)
    of "workRead":
      if node{"status"}.getStr != "ok" or node{"returnedLines"}.getInt <= 0: continue
      let uri = boundWorkUri(node,workspaceRoot)
      let rev = node{"revision"}.getStr
      if uri.len == 0 or rev.len != 64 or not rev.allCharsInSet({'a'..'f','0'..'9'}): continue
      query.noteCatalogueObjectiveEdition("source:" & uri,rev,uri)
    of "read_context_fragment":
      if not node{"ok"}.getBool or node{"startLine"}.getInt <= 0 or
          node{"endLine"}.getInt < node{"startLine"}.getInt: continue
      let uri = node{"sourceUri"}.getStr
      query.noteCatalogueObjectiveEdition(node{"fragmentId"}.getStr,node{"revision"}.getStr,uri)
    else: discard

proc searchDecision(events: openArray[JournalEvent]): bool =
  ## One inference can dispatch many searches. Require the complete linked
  ## batch, including successful logical receipts, before counting it once.
  let start = events[0]
  if start.actionId.len == 0: return false
  var answered = false
  var requests: Table[string, string]
  var completed = 0
  for i in 1..<events.len:
    let e = events[i]
    if e.sessionId != start.sessionId or e.runId != start.runId: return false
    case e.kind
    of jekInferenceCompleted:
      if answered or e.actionId != start.actionId: return false
      answered = true
    of jekInferenceFailed, jekToolFailed, jekToolDenied: return false
    of jekToolRequested, jekToolCompleted:
      let tool = e.attributes{"toolName"}.getStr
      if not answered or e.parentActionId != start.actionId or
          e.actionId.len == 0 or e.actionId == start.actionId or
          tool notin ["workSearch", "searchDiscovery", "scopeDiscover", "searchRelevantPassages"]:
        return false
      if e.kind == jekToolRequested:
        if requests.hasKey(e.actionId): return false
        requests[e.actionId] = tool
      else:
        if requests.getOrDefault(e.actionId) != tool or
            e.attributes{"toolResultObservation"}.getStr != "succeeded": return false
        requests[e.actionId] = ""
        inc completed
    else: discard
  completed > 0 and completed == requests.len

proc searchStreak(agent: Agent, boundary: int): range[0..3] =
  ## Inspect at most the last three decisions in the bounded open run.
  ## No mutable counter: rebuilding one manifest cannot advance the streak.
  let start = agent.journal.events[boundary]
  var last = agent.journal.events.high
  for i in countdown(last, boundary + 1):
    let e = agent.journal.events[i]
    if e.kind != jekInferenceStarted: continue
    if e.runId != start.runId or e.sessionId != start.sessionId or
        not searchDecision(agent.journal.events.toOpenArray(i, last)): break
    inc result
    if result == 3: break
    last = i - 1

proc currentCatalogueQuery*(agent: Agent, workspaceRoot = "",
    mode = crmStable): CatalogueQuery =
  if agent == nil or agent.session == nil: return
  var read, search: bool
  var latestSearch, latestRead: JsonNode
  var latestSearchEvent: JournalEvent
  var latestIsWorkSearch = false
  var pages, workPages: seq[JsonNode]
  var pageAttempts = 0
  var mission = ""
  var cycleStage = ccsUnobserved
  var cycleBatchFound, cycleBatchClosed, cycleBatchUncertain: bool
  var objectiveBoundary = -1
  var objectiveInferenceObserved = false
  var objectiveRun = ""
  if agent.journal != nil:
    let first = max(0,agent.journal.events.len-512)
    # First locate the current open run. Host dispatch outside a run and
    # historical runs cannot supply feedback to the next mission.
    var boundary = -1
    for i in countdown(agent.journal.events.high,first):
      let event = agent.journal.events[i]
      if event.kind in {jekRunStarted,jekRunCompleted,jekRunFailed,jekTaskSuspended}:
        boundary = i
        break
    if first > 0 and boundary < 0: return
    if boundary >= 0 and agent.journal.events[boundary].kind == jekRunStarted:
      let start = agent.journal.events[boundary]
      if start.sessionId != agent.session.sessionId: return
      objectiveBoundary = boundary
      objectiveRun = start.runId
      # Only these run-start messages are the actual mission, not procedural
      # task labels or goal lifecycle events.
      if start.attributes{"mode"}.getStr in ["emReAct","emDirect","emPlanAndExecute"]:
        mission = start.message
      cycleStage = ccsExplore
      var seenSearch, seenRead: bool
      for i in countdown(agent.journal.events.high,boundary+1):
        let event = agent.journal.events[i]
        if event.runId != start.runId: continue
        if event.kind == jekInferenceStarted: objectiveInferenceObserved = true
        let tool = event.attributes{"toolName"}.getStr
        # Latest settled navigation/work batch, not cumulative phase and not
        # inferred intent from model prose. Recovery wins over sibling results;
        # a logical failure receipt also triggers recovery, even when the
        # dispatcher completed normally. Unknown observed outcomes fail open.
        if not cycleBatchClosed:
          if event.kind == jekInferenceStarted and cycleBatchFound:
            cycleBatchClosed = true
          elif event.kind in {jekToolCompleted,jekToolDenied,jekToolFailed}:
            let receipt = event.attributes{"toolResultObservation"}.getStr
            if event.kind == jekToolCompleted and observesToolResult(tool) and receipt == "unobserved":
              cycleBatchUncertain = true
            let stage =
              if event.kind != jekToolCompleted or receipt == "failed": ccsRecovery
              elif tool == "workCommand": ccsCommand
              elif tool in ["workEdit","workEditHashline","workEditExact","workEditPatch"]: ccsEdit
              elif tool in ["scopeReadFile","read_context_fragment","workRead"]: ccsRead
              elif tool in ["scopeDiscover","searchDiscovery","searchRelevantPassages","workSearch"]: ccsSearch
              else: ccsUnobserved
            if not cycleBatchFound:
              cycleBatchFound = true
              cycleStage = ccsUnobserved
            cycleStage = max(cycleStage,stage)
        if event.kind == jekToolCompleted:
          read = read or tool in ["scopeReadFile","read_context_fragment"] or
            (workspaceRoot.len > 0 and tool == "workRead")
          search = search or tool in ["scopeDiscover","searchDiscovery","searchRelevantPassages"] or
            (workspaceRoot.len > 0 and tool == "workSearch")
        # The newest attempt owns the signal, including empty/denied/failed
        # attempts. Never fall back to earlier positive feedback after refusal.
        if event.kind notin {jekToolRequested,jekToolStarted,jekToolCompleted,jekToolDenied,jekToolFailed}: continue
        if not seenSearch and (tool in ["searchDiscovery","searchRelevantPassages"] or
            (workspaceRoot.len > 0 and tool == "workSearch")):
          seenSearch = true
          latestIsWorkSearch = tool == "workSearch"
          if event.kind == jekToolCompleted:
            latestSearch = agent.completedInlineResult(event)
            latestSearchEvent = event
        if workspaceRoot.len > 0 and tool == "workRead" and event.kind == jekToolCompleted and pageAttempts < MaxReadPages:
          inc pageAttempts
          let page = agent.completedInlineResult(event)
          if page != nil: workPages.add(page)
        if tool == "read_context_fragment":
          var page: JsonNode
          if event.kind == jekToolCompleted and pageAttempts < MaxReadPages:
            inc pageAttempts
            page = agent.completedInlineResult(event)
            if page != nil: pages.add(page)
          if not seenRead:
            seenRead = true
            if event.kind == jekToolCompleted: latestRead = page
        if seenSearch and seenRead and read and search and pageAttempts >= MaxReadPages and cycleBatchClosed: break
  let phase = if read and search: cpAfterBoth elif read: cpAfterRead
              elif search: cpAfterSearch else: cpInitial
  for i in countdown(agent.session.entries.high,0):
    let msg = agent.session.entries[i].message
    if msg.role == Role.User:
      result = catalogueQuery(msg.content,phase)
      break
  result.cycleStage = if cycleBatchUncertain and cycleStage != ccsRecovery: ccsUnobserved else: cycleStage
  if mission.len > 0: result.setCatalogueMission(mission)
  if mode.objectiveRanking and objectiveBoundary >= 0 and objectiveRun.len > 0:
    if mode == crmSearchHandoff and result.cycleStage == ccsSearch:
      result.searchOnlyDecisions = agent.searchStreak(objectiveBoundary)
    if agent.session.advancingGoal:
      # Goal advancement binds the immutable requested objective to working
      # memory. Its decorated prompt also contains plans and observations.
      result.setCatalogueMission(agent.session.workingMemory.goal)
      # A previously accepted strategy may seed only the first inference.
      # The board is an existing in-memory session fact; no storage fetch.
      if not objectiveInferenceObserved and agent.session.getFact(GoalsFact).len in 1..65536:
        try:
          let active = agent.getGoal(agent.session.advancingGoalId)
          if active.isSome and active.get.active and active.get.strategy.revision > 0 and
              active.get.requested == agent.session.workingMemory.goal:
            result.setCatalogueObjective(active.get.strategy.nextAction,cooStrategy)
        except CatchableError: discard
    agent.applyObjectiveFeedback(result,objectiveBoundary,objectiveRun,workspaceRoot)
  if latestSearch != nil:
    let hits = latestSearch{"hits"}
    if hits != nil and hits.kind == JArray:
      if latestIsWorkSearch:
        if latestSearch{"status"}.getStr == "ok":
          # Traverse a bounded prefix. Multiple matching lines must not crowd
          # out other source editions; rank the first eight distinct files.
          var seen: seq[string]
          for i in 0..<min(128,hits.len):
            let hit = hits[i]
            let uri = boundWorkUri(hit,workspaceRoot)
            if uri.len == 0 or uri in seen: continue
            let revision = hit{"revision"}.getStr
            if revision.len != 64 or not revision.allCharsInSet({'a'..'f','0'..'9'}): continue
            seen.add(uri)
            result.noteCatalogueSearchHit("source:" & uri,revision,uri,seen.len)
            if seen.len >= 8: break
      else:
        for i in 0..<min(8,hits.len):
          let hit = hits[i]
          if hit.kind != JObject: continue
          let freshness = hit{"contentFreshness"}.getStr(hit{"freshness"}.getStr)
          if freshness != "current": continue
          result.noteCatalogueSearchHit(hit{"fragmentId"}.getStr, hit{"revision"}.getStr,
            hit{"sourceUri"}.getStr, i+1)
  if mode.objectiveRanking and latestSearch != nil and result.objectiveReadMatchesSearch():
    let args = agent.settledArguments(latestSearchEvent)
    if args != nil:
      result.setCatalogueObjective(args{"query"}.getStr,cooRead)
  if latestRead != nil and latestRead{"ok"}.getBool and
      latestRead{"startLine"}.getInt > 0 and latestRead{"endLine"}.getInt >= latestRead{"startLine"}.getInt:
    result.noteCatalogueRead(latestRead{"fragmentId"}.getStr, latestRead{"revision"}.getStr,
      latestRead{"sourceUri"}.getStr)

  for page in pages:
    if page{"ok"}.getBool and page{"content"} != nil and page{"content"}.kind == JString and
        page{"startLine"} != nil and page{"startLine"}.kind == JInt and
        page{"endLine"} != nil and page{"endLine"}.kind == JInt and
        page{"totalLines"} != nil and page{"totalLines"}.kind == JInt and
        page{"lastLineTruncated"} != nil and page{"lastLineTruncated"}.kind == JBool:
      # Reject excessively large integers before any narrowing conversion.
      let first = page["startLine"].getBiggestInt
      let last = page["endLine"].getBiggestInt
      let total = page["totalLines"].getBiggestInt
      if 1 <= first and first <= last and last <= total and total <= 1_000_000_000:
        result.noteCataloguePage(page{"fragmentId"}.getStr,page{"revision"}.getStr,
          page{"sourceUri"}.getStr,int(first),int(last)-ord(page["lastLineTruncated"].getBool),int(total))

  # workRead uses a relative path, so the active workspace contributor must
  # match a location digest emitted by the actual work tool. Another work
  # mandate with identical relative paths/content must never bind here.
  for page in workPages:
    if page{"status"}.getStr != "ok": continue
    var valid = true
    for key in ["path","revision","content"]:
      if page{key} == nil or page[key].kind != JString: valid = false
    for key in ["startLine","returnedLines","totalLines"]:
      if page{key} == nil or page[key].kind != JInt: valid = false
    if not valid: continue
    let uri = boundWorkUri(page,workspaceRoot)
    if uri.len == 0: continue
    let first = page["startLine"].getBiggestInt
    let count = page["returnedLines"].getBiggestInt
    let total = page["totalLines"].getBiggestInt
    if first >= 1 and count >= 1 and total <= 1_000_000_000 and
        first <= total and count <= total-first+1:
      result.noteCataloguePage("source:" & uri,page["revision"].getStr,uri,
        int(first),int(first+count-1),int(total))
