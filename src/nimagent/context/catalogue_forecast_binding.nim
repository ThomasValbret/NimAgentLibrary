## Capture bounded pre-inference features from the current ReAct cycle.
## No retrieval of artifacts, provider requests, new authority, or persistence.
import std/[json, os, strutils, sequtils]
import ../utils/digest
import ../core/runtime
import ../messages
import ../runtime/journal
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

proc currentCatalogueQuery*(agent: Agent, workspaceRoot = ""): CatalogueQuery =
  if agent == nil or agent.session == nil: return
  var read, search: bool
  var latestSearch, latestRead: JsonNode
  var latestIsWorkSearch = false
  var pages, workPages: seq[JsonNode]
  var pageAttempts = 0
  var mission = ""
  var cycleStage = ccsUnobserved
  var cycleBatchFound, cycleBatchClosed: bool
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
      # Only these run-start messages are the actual mission, not procedural
      # task labels or goal lifecycle events.
      if start.attributes{"mode"}.getStr in ["emReAct","emDirect","emPlanAndExecute"]:
        mission = start.message
      cycleStage = ccsExplore
      var seenSearch, seenRead: bool
      for i in countdown(agent.journal.events.high,boundary+1):
        let event = agent.journal.events[i]
        if event.runId != start.runId: continue
        let tool = event.attributes{"toolName"}.getStr
        # Latest settled navigation/work batch, not cumulative phase and not
        # inferred intent from model prose. Recovery wins over sibling results;
        # command/edit completion is an observation of an attempt, not proof
        # that the command passed or that the mission is complete.
        if not cycleBatchClosed:
          if event.kind == jekInferenceStarted and cycleBatchFound:
            cycleBatchClosed = true
          elif event.kind in {jekToolCompleted,jekToolDenied,jekToolFailed}:
            let stage =
              if event.kind != jekToolCompleted: ccsRecovery
              elif tool == "workCommand": ccsCommand
              elif tool == "workEdit": ccsEdit
              elif tool in ["scopeReadFile","read_context_fragment","workRead"]: ccsRead
              elif tool in ["scopeDiscover","searchDiscovery","searchRelevantPassages","workSearch"]: ccsSearch
              else: ccsUnobserved
            if stage != ccsUnobserved:
              cycleBatchFound = true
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
          if event.kind == jekToolCompleted: latestSearch = agent.completedInlineResult(event)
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
  result.cycleStage = cycleStage
  if mission.len > 0: result.setCatalogueMission(mission)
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
