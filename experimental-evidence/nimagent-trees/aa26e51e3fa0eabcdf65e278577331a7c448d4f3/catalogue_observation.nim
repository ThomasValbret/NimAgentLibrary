## Read-only campaign observations. No additional provider/tool requests.
import std/[json, options, tables, strutils, os]
import ./self_service_common
import nimagent/context/store_contract
import nimagent/context/documentary_ingestion
import nimagent/validation/strict_json
import nimagent/utils/digest
import nimagent/state_machine

proc effectiveArgs(agent: Agent, entry: SessionEntry, action: ActionRecord,
    firstEvent: int): string =
  if action.arguments.len > 0: return action.arguments
  for i in firstEvent..<agent.journal.events.len:
    let ev = agent.journal.events[i]
    if ev.kind != jekToolRequested or ev.actionId != entry.actionId or
        ev.runId != entry.runId or ev.sessionId != action.sessionId: continue
    let attrs = ev.attributes
    let index = attrs{"callIndex"}.getInt(-1)
    for previous in agent.session.entries:
      if previous.messageId != attrs{"sessionMessageId"}.getStr: continue
      if previous.turnId != entry.turnId or previous.message.role != Role.Assistant or
          index < 0 or index >= previous.message.toolCalls.len: return
      let call = previous.message.toolCalls[index]
      if call.name == action.toolName and call.id == action.toolCallId and
          sha256Hex(call.arguments) == attrs{"argumentsSha256"}.getStr:
        return call.arguments
      return

proc verifiedNavigationReads*(agent: Agent, mark: AgentMark, root: string,
    filenames: seq[string], view: LiveDocumentaryStore, target: string,
    targetLine: int): JsonNode =
  ## Synthetic corpus only. Revalidate exact current bytes, action provenance,
  ## actual tool output, and requested page. No content/locator enters reports.
  result = newJArray()
  var requested: Table[string, string]
  for i in mark.event..<agent.journal.events.len:
    let ev = agent.journal.events[i]
    if ev.kind == jekToolRequested: requested[ev.actionId] = ev.runId
  for entry in agent.session.entries:
    if entry.message.role != Role.Tool or not requested.hasKey(entry.actionId) or
        requested[entry.actionId] != entry.runId or
        not agent.journal.actions.hasKey(entry.actionId): continue
    let action = agent.journal.actions[entry.actionId]
    if action.toolName notin ["scopeReadFile", "read_context_fragment"] or
        action.state != asCompleted or action.sessionId != agent.session.sessionId or
        action.runId != entry.runId or action.toolCallId != entry.message.toolCallId or
        action.toolName != entry.message.toolName or action.artifactId != entry.artifactId:
      continue
    if entry.hasProjection and (entry.artifactId.len == 0 or
        "after_hook_failed" in entry.projectedContent): continue
    if entry.artifactId.len > 0:
      let meta = agent.session.storage.getArtifactMeta(entry.artifactId)
      if meta.isNone or meta.get.sessionId != action.sessionId or
          meta.get.runId != action.runId or meta.get.actionId != entry.actionId or
          meta.get.toolName != action.toolName or meta.get.byteSize notin 1..32768: continue
    try:
      let args = parseStrictObject(effectiveArgs(agent, entry, action, mark.event))
      let raw = agent.session.getFullEntryContent(entry)
      if raw.len notin 1..32768: continue
      let answer = parseStrictObject(raw)
      var path, fragment, handle, revision, contentDigest: string
      var first, last: int
      if action.toolName == "scopeReadFile":
        let actualPath = args{"path"}.getStr
        for name in filenames:
          if actualPath == root / name: path = name
        if path.len == 0 or answer{"status"}.getStr != "ok": continue
        let body = readFile(root / path)
        revision = computeContentSha256(body)
        if answer{"content"}.getStr != body or answer{"revision"}.getStr != revision: continue
        fragment = "source:" & (root / path)
        first = 1
        last = splitNormalizedLines(body).len
      else:
        if not answer{"ok"}.getBool: continue
        fragment = answer{"fragmentId"}.getStr
        revision = answer{"revision"}.getStr
        let uri = answer{"sourceUri"}.getStr
        let refId = args{"fragmentId"}.getStr
        if fragment.len == 0 or revision.len == 0 or uri.len == 0 or refId.len == 0: continue
        if args{"revision"}.getStr.len > 0 and args["revision"].getStr != revision: continue
        if refId != fragment:
          if not refId.startsWith("cat:"): continue
          handle = sha256Hex(refId)
        if view == nil:
          for name in filenames:
            if uri == root / name: path = name
          if path.len == 0 or fragment != "source:" & uri: continue
          contentDigest = revision
        else:
          for src in view.liveCatalogueSources(@[view.corpusScope()]).sources:
            if src.meta.fragmentId == fragment and src.meta.sourceUri == uri and
                src.meta.revision == revision and src.document.relativePath in filenames:
              path = src.document.relativePath
              contentDigest = src.document.sourceSha256
          if path.len == 0: continue
        let body = readFile(root / path)
        if computeContentSha256(body) != contentDigest: continue
        let page = sliceLinesBounded(body, max(1,args{"startLine"}.getInt(1)),
          clamp(args{"maxLines"}.getInt(60),1,120), 4096)
        if page.text != answer{"content"}.getStr or page.text.len == 0 or
            page.sliceRange.startLine != answer{"startLine"}.getInt or
            page.sliceRange.endLine != answer{"endLine"}.getInt or
            page.sliceRange.totalLines != answer{"totalLines"}.getInt or
            page.nextStartLine != answer{"nextStartLine"}.getInt: continue
        first = page.sliceRange.startLine
        last = page.sliceRange.endLine - ord(page.sliceRange.lastLineTruncated)
      if first < 1 or last < first: continue
      result.add(%*{"fragment_id_sha256":sha256Hex(fragment),
        "revision_sha256":sha256Hex(revision), "path_sha256":sha256Hex(path),
        "handle_sha256":handle, "action_id":entry.actionId,
        "start_line":first, "end_line":last,
        "oracle_supports":path == target and targetLine in first..last,
        "tool":action.toolName})
    except CatchableError: continue

proc observeMachine*(agent: Agent, mark: AgentMark): JsonNode =
  ## A real SDK state machine replaying the settled journal, not an installed
  ## controlling machine. Unhandled events remain explicit and chronological.
  const phases = ["idle","active","context","inference","tools","terminal"]
  var spec = MachineDefinition(id:"catalogue-react-observer",version:"1",
    regions: @[MachineRegion(id:"cycle",initial:"idle")])
  for phase in phases: spec.states.add(MachineState(id:phase,region:"cycle"))
  template rule(before, after: string, eventKind: JournalEventKind) =
    spec.transitions.add(MachineTransition(id:before & "." & $eventKind & "." & after,
      source:before,target:after,event: $eventKind))
  rule("idle","active",jekRunStarted)
  for phase in ["active","context","inference","tools"]:
    rule(phase,"context",jekContextBuilt)
    rule(phase,"inference",jekInferenceStarted)
    rule(phase,"active",jekInferenceCompleted)
    rule(phase,"active",jekInferenceFailed)
    rule(phase,"tools",jekToolRequested)
    rule(phase,"tools",jekToolStarted)
    rule(phase,"tools",jekToolCompleted)
    rule(phase,"tools",jekToolDenied)
    rule(phase,"tools",jekToolFailed)
    rule(phase,"terminal",jekRunCompleted)
    rule(phase,"terminal",jekRunFailed)
    rule(phase,"terminal",jekTaskSuspended)
  let machine = compileStateMachine(spec)
  var snapshot = machine.initialSnapshot("campaign-stage")
  let length = agent.journal.events.len - mark.event
  var transitions = newJArray()
  for i in 0..<min(length,2048):
    let event = agent.journal.events[mark.event+i]
    let decision = machine.advanceMachine(snapshot, MachineEvent(id:"e" & $i,kind: $event.kind))
    for selection in decision.selections:
      transitions.add(%*{"i":i,"event": $event.kind,"region":selection.region,
        "transition":selection.transitionId,"from":selection.fromLeaf,"to":selection.toLeaf,
        "revision":snapshot.revision})
  %*{"definition_sha256":machine.definitionDigest,"mode":"shadow_journal_replay",
    "events":min(length,2048),"complete":length <= 2048,"transitions":transitions,
    "unhandled":min(length,2048)-transitions.len,"final":snapshot.active[0].leaf}
