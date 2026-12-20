## Capture bounded pre-inference features from the current ReAct cycle.
## No retrieval of artifacts, provider requests, new authority, or persistence.
import std/json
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

proc currentCatalogueQuery*(agent: Agent): CatalogueQuery =
  if agent == nil or agent.session == nil: return
  var read, search: bool
  var latestSearch, latestRead: JsonNode
  var pages: seq[JsonNode]
  var pageAttempts = 0
  var mission = ""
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
      var seenSearch, seenRead: bool
      for i in countdown(agent.journal.events.high,boundary+1):
        let event = agent.journal.events[i]
        if event.runId != start.runId: continue
        let tool = event.attributes{"toolName"}.getStr
        if event.kind == jekToolCompleted:
          read = read or tool in ["scopeReadFile","read_context_fragment"]
          search = search or tool in ["scopeDiscover","searchDiscovery","searchRelevantPassages"]
        # The newest attempt owns the signal, including empty/denied/failed
        # attempts. Never fall back to earlier positive feedback after refusal.
        if event.kind notin {jekToolRequested,jekToolStarted,jekToolCompleted,jekToolDenied,jekToolFailed}: continue
        if not seenSearch and tool in ["searchDiscovery","searchRelevantPassages"]:
          seenSearch = true
          if event.kind == jekToolCompleted: latestSearch = agent.completedInlineResult(event)
        if tool == "read_context_fragment":
          var page: JsonNode
          if event.kind == jekToolCompleted and pageAttempts < MaxReadPages:
            inc pageAttempts
            page = agent.completedInlineResult(event)
            if page != nil: pages.add(page)
          if not seenRead:
            seenRead = true
            if event.kind == jekToolCompleted: latestRead = page
        if seenSearch and seenRead and read and search and pageAttempts >= MaxReadPages: break
  let phase = if read and search: cpAfterBoth elif read: cpAfterRead
              elif search: cpAfterSearch else: cpInitial
  for i in countdown(agent.session.entries.high,0):
    let msg = agent.session.entries[i].message
    if msg.role == Role.User:
      result = catalogueQuery(msg.content,phase)
      break
  if mission.len > 0: result.setCatalogueMission(mission)
  if latestSearch != nil:
    let hits = latestSearch{"hits"}
    if hits != nil and hits.kind == JArray:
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
