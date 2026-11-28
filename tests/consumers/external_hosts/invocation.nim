import std/[json, os, sequtils, tempfiles, strutils]
import nimagent
import nimagent/workspace/scopes

proc run() =
  let root = createTempDir("host-records-", "")
  defer: removeDir(root)
  proc host(id: string, ops: set[FileOperation]): Agent =
    let s = newSession(sessionId = id)
    let area = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
      roots: @[FileGrant(root: root, operations: ops)], confirmations: {createFile}))
    area.bindSession(s)
    buildAgent(id, AgentOptions(offline: true, session: s, tools: area.scopeTools(),
      config: AgentConfig(enableTracing: false)))
  let writer = host("writer", {createFile})
  let editor = host("editor", {FileOperation.readFile, editFile})
  doAssert writer.session != editor.session and writer.journal != editor.journal
  doAssert not writer.tools.hasTool("scopeEditFile") and not editor.tools.hasTool("scopeCreateFile")
  let path = root/"entry"
  let args = $(%*{"path": path, "content": "one"})
  proc issue(a: Agent, id, name, arguments: string): ToolDispatchResult =
    waitFor a.dispatchToolCall(ToolCall(id: id, name: name, arguments: arguments), "catalog", a.journal.newRunId())
  let missing = writer.issue("missing-handler", "scopeCreateFile", args)
  doAssert missing.state == asDenied and "Confirmation required" in missing.rawOutput
  doAssert not fileExists(path)
  var approved = false
  var asked = 0
  writer.confirmationHandler = proc(a: Agent, name: string, args: JsonNode, reason: string): Future[bool] {.async.} =
    inc asked
    return approved
  let no = writer.issue("declined", "scopeCreateFile", args)
  doAssert no.state == asDenied and "Denied by user" in no.rawOutput and asked == 1
  approved = true
  writer.mandateCheck = proc(a: Agent, name: string, args: JsonNode): MandateCheckResult =
    MandateCheckResult(scope: msEffect, code: "catalog_sealed", reason: "Archive closed")
  let sealed = writer.issue("sealed", "scopeCreateFile", args)
  doAssert sealed.state == asDenied and sealed.denial.code == "catalog_sealed" and asked == 2
  for refusal in [missing, no, sealed]:
    doAssert writer.journal.events.anyIt(it.kind == jekToolDenied and it.actionId == refusal.actionId)
    doAssert not writer.journal.events.anyIt(it.kind == jekToolStarted and it.actionId == refusal.actionId)
  doAssert not fileExists(path)
  writer.mandateCheck = nil
  let yes = writer.issue("approved", "scopeCreateFile", args)
  doAssert yes.state == asCompleted and asked == 3 and readFile(path) == "one"
  let read = editor.issue("read", "scopeReadFile", $(%*{"path": path}))
  let edited = editor.issue("edit", "scopeEditFile", $(%*{"path": path, "content":"two", "revision":parseJson(read.rawOutput)["revision"]}))
  doAssert edited.state == asCompleted and readFile(path) == "two"
  doAssert not writer.journal.events.anyIt(it.attributes{"toolName"}.getStr == "scopeEditFile")
  let rawPath = root/"native"
  let native = waitFor writer.tools.invokeToolRaw("scopeCreateFile", $(%*{"path":rawPath,"content":"native"}))
  doAssert parseJson(native)["status"].getStr == "applied" and readFile(rawPath) == "native" and asked == 3
  echo "PASS raw host, governed denial/approval/mandate and two independent editors"

run()
