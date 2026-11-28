import std/[os, strutils, options]
import nimagent
import nimagent/runtime/journal_sql

let folder = paramStr(1)
let marker = folder / "effet"
let sid = "autorise"
if paramStr(2) == "write":
  createDir(folder)
  let complete = newSqliteJournalSink(folder / "full.db", exportMode = demFull)
  let diagnostic = newSqliteJournalSink(folder / "metadata.db", exportMode = demMetadata)
  let session = newSession(sessionId = sid)
  let a = newOfflineAgent("dossier", session = session, sinks = [JournalSink(complete), JournalSink(diagnostic)])
  let mark = Tool(name: "mark", description: "Enregistrer une référence locale",
    schema: %*{"type":"object","properties":{"ref":{"type":"string"}},"required":["ref"]},
    permissions: {tpWriteOnly, tpNoNetwork}, securityLevel: secStandard,
    action: proc(args: JsonNode): Future[string] {.async.} =
      let prior = if fileExists(marker): readFile(marker) else: ""
      writeFile(marker, prior & args["ref"].getStr)
      raise newException(ToolOutcomeUnknownError, "Accusé de réception indisponible"))
  a.tools.register(mark)
  try:
    discard waitFor a.dispatchToolCall(ToolCall(name: "mark", id: "inscription", arguments: """{"ref":"F-731"}"""),
      "marquer", a.journal.newRunId())
    doAssert false, "Issue inconnue attendue"
  except ToolOutcomeUnknownError: discard
  doAssert a.journal.indeterminateActions().len == 1
  a.journal.closeSinks()
else:
  let (j, sink) = recoverJournalFromSqlite(sid, folder / "full.db", keepOpenAsSink = false)
  let pending = j.indeterminateActions()
  doAssert pending.len == 1 and "F-731" in pending[0].arguments
  let a = newOfflineAgent("inspection", session = newSession(sessionId = sid), journal = j)
  doAssert a.journal == j and a.session.entries.len == 0
  doAssert readFile(marker) == "F-731"
  j.markActionReconciled(pending[0].actionId, "Octets vérifiés", pending[0].runId)
  doAssert j.indeterminateActions.len == 0 and readFile(marker) == "F-731"
  sink.close()
  try:
    discard recoverJournalFromSqlite(sid, folder / "metadata.db", requireOperationalResume = true)
    doAssert false, "Refus exigé pour une projection incomplète"
  except CheckpointCompatibilityError as e: doAssert e.kind == ckProjectedIncomplete
  echo "Journal complet reconstruit; projection incomplète refusée; un seul effet."
