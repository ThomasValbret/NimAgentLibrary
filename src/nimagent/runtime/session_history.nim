## Local, full-fidelity history. Callers choose where to present sensitive content.
import std/[json, options, tables]
import ../memory/session
import ../messages
import ../storage/backend
import ./journal

iterator sessionHistory*(session: Session, journal: ExecutionJournal): JsonNode =
  if session.sessionId != journal.sessionId or session.storage != journal.storage:
    raise newException(ValueError, "Session and journal must have the same storage and identity")
  type Identity = tuple[run, action, call, tool: string]
  var entries = initTable[Identity, seq[SessionEntry]]()
  var legacy = initTable[(string,string),seq[SessionEntry]]()
  var terminalCounts = initCountTable[(string,string)]()
  for event in journal.events:
    if event.sessionId == session.sessionId and event.kind in {jekToolCompleted,jekToolDenied,jekToolFailed}:
      terminalCounts.inc((event.attributes{"toolCallId"}.getStr,event.attributes{"toolName"}.getStr))
  for entry in session.entries:
    yield %*{"event":"sessionEntry","sessionId":session.sessionId,"runId":entry.runId,
      "actionId":entry.actionId,"messageId":entry.messageId,"turnId":entry.turnId,
      "message":messageToJson(entry.message),"artifactId":entry.artifactId}
    let msg = entry.message
    if msg.role != Role.Tool: continue
    var run = entry.runId
    var action = entry.actionId
    if action.len == 0 and entry.artifactId.len > 0:
      let meta = session.storage.getArtifactMeta(entry.artifactId)
      if meta.isSome and meta.get.sessionId == session.sessionId and meta.get.toolName == msg.toolName:
        run = meta.get.runId
        action = meta.get.actionId
    if action.len > 0 and run.len > 0:
      entries.mgetOrPut((run,action,msg.toolCallId,msg.toolName), @[]).add(entry)
    else:
      legacy.mgetOrPut((msg.toolCallId,msg.toolName), @[]).add(entry)
  for ev in journal.events:
    if ev.sessionId != session.sessionId: continue
    var row = %*{"sessionId":session.sessionId,"runId":ev.runId,"event": $ev.kind,
      "actionId":ev.actionId,"attributes":ev.attributes,"message":ev.message,"artifactId":ev.artifactId}
    if ev.kind in {jekToolCompleted, jekToolDenied, jekToolFailed}:
      let call = ev.attributes{"toolCallId"}.getStr
      let tool = ev.attributes{"toolName"}.getStr
      var matches = entries.getOrDefault((ev.runId,ev.actionId,call,tool))
      if matches.len == 0 and terminalCounts.getOrDefault((call,tool)) == 1:
        matches = legacy.getOrDefault((call,tool))
      if matches.len == 1 and matches[0].artifactId == ev.artifactId:
        row["result"] = %matches[0].message.content
        row["messageId"] = %matches[0].messageId
        row["correlation"] = %"matched"
      elif matches.len > 0 or legacy.getOrDefault((call,tool)).len > 0:
        row["correlation"] = %"unresolved"
      else: row["correlation"] = %"no_entry"
    yield row
