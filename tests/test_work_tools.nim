## Acceptance of reusable work tools through the shared dispatch, without Code Zero apps.
import std/[os, strutils, json, options, unittest, osproc, sequtils, tempfiles, tables]
import nimagent
import nimagent/tools/work_tools
import nimagent/tools/edit_formats
import nimagent/utils/digest
import nimagent/context/[catalogue_forecast, catalogue_forecast_binding]

type FailingArtifactStorage = ref object of MemoryStorageBackend
method putArtifact(b: FailingArtifactStorage,
  sessionId, runId, actionId, toolName, rawContent, status: string,
  exitCode: Option[int] = none(int), preferredArtifactId: string = ""): StoredArtifactMeta =
  raiseStorageError("fixture artifact write failure")
method getArtifactMeta(b: FailingArtifactStorage, artifactId: string): Option[StoredArtifactMeta] =
  raiseStorageError("fixture artifact metadata failure")

type CompletionFailure = ref object of MemoryStorageBackend
method putArtifact(b: CompletionFailure, sessionId, runId, actionId, toolName, rawContent, status: string,
    exitCode: Option[int] = none(int), preferredArtifactId: string = ""): StoredArtifactMeta =
  if toolName == WorkEditToolName and status == "ok": raiseStorageError("completion receipt unavailable")
  procCall putArtifact(MemoryStorageBackend(b), sessionId, runId, actionId, toolName, rawContent,
    status, exitCode, preferredArtifactId)

let root = getTempDir() / ("work_tools_F1_" & $getCurrentProcessId())
createDir(root)
let repo = root / "repo"
createDir(repo)
writeFile(repo / "sample.txt", "first line\nNEEDLE_VALUE: 42\nlast line\n")
writeFile(repo / "readonly.txt", "readable NEEDLE\nNEEDLE\n")
writeFile(repo / "private.txt", "not in narrow read mandate\n")
writeFile(repo / "big.txt", repeat("x", 1280))
writeFile(repo / "emit.py", """import os, sys, time
mode = sys.argv[1]
if mode == 'ok':
    sys.stdout.write('OUT\\n'); sys.stdout.flush()
    sys.stderr.write('ERR\\n'); sys.stderr.flush()
elif mode == 'fail':
    sys.stderr.write('failure witness\\n'); sys.exit(7)
elif mode == 'large':
    sys.stdout.write('a' * 1500); sys.stderr.write('b' * 1500)
elif mode == 'limit':
    while True: os.write(1, b'z' * 4096)
elif mode == 'drift':
    open('sample.txt', 'w').write('command changed tracked source\n')
elif mode == 'timeout':
    print('before timeout', flush=True)
    time.sleep(30)
""")
for args in [@["init", "-q"], @["config", "user.name", "F1 fixture"],
             @["config", "user.email", "fixture@example.invalid"], @["add", "."],
             @["commit", "-q", "-m", "fixture"]]:
  # Test fixture setup only, argv through Python avoids shell interpolation of paths.
  var pythonArgs = @[
    "-c", "import subprocess,sys; subprocess.run(['git','-C',sys.argv[1],*sys.argv[2:]],check=True)", repo]
  pythonArgs.add(args)
  # Host setup uses the same executable/argv invocation helper exposed by stdlib.
  let p = startProcess("python3", args = pythonArgs, options = {poUsePath})
  doAssert p.waitForExit() == 0
  p.close()

let session = newSession(sessionId = "F1-acceptance")
var limits = defaultWorkToolLimits()
limits.maxFileBytes = 1024
limits.maxReadBytes = 32
limits.maxReadLines = 2
limits.maxSearchResults = 2
limits.maxSearchFiles = 10
limits.maxInlineOutputBytes = 40
limits.maxCommandOutputBytes = 4096
let tools = newWorkTools(repo, session,
  modifiableFiles = @["sample.txt"], readableFiles = @["readonly.txt", "big.txt"],
  readablePrefixes = @[],
  commands = @[
    approvedCommand("ok", "python3", @["emit.py", "ok"]),
    approvedCommand("fail", "python3", @["emit.py", "fail"]),
    approvedCommand("large", "python3", @["emit.py", "large"]),
    approvedCommand("limit", "python3", @["emit.py", "limit"]),
    approvedCommand("timeout", "python3", @["emit.py", "timeout"], timeoutMs = 50),
    approvedCommand("missing", "/missing-F1-executable"),
    approvedCommand("drift", "python3", @["emit.py", "drift"])
  ], stateDir = root / "state", limits = limits)
var workSearchSchema: JsonNode
for tool in tools:
  if tool.name == WorkSearchToolName:
    workSearchSchema = tool.schema
  if tool.name == WorkCommandToolName:
    let exposed = tool.schema["properties"]["commandId"]["description"].getStr
    check "\"ok\"" in exposed and "\"fail\"" in exposed
    check "emit.py" notin exposed and "python3" notin exposed
    check not tool.schema["properties"].hasKey("args")
check workSearchSchema["properties"].hasKey("query")
check not workSearchSchema["properties"].hasKey("maxResults")
for tool in tools:
  if tool.name == WorkSearchToolName:
    check "literal substring" in tool.description
    check "host policy" in tool.description
    check "examinedPaths" in tool.description
let agent = newAgent(offline = true, session = session, tools = tools,
  config = AgentConfig(enableTracing: false))

proc invoke(name: string, args: JsonNode): JsonNode =
  let dispatched = waitFor agent.dispatchToolCall(
    ToolCall(id: "F1-" & name, name: name, arguments: $args), "fixture", "F1-run",
    decisionSource = "deterministic")
  doAssert dispatched.state == asCompleted, dispatched.rawOutput
  parseJson(dispatched.rawOutput)

suite "Reusable working tools, public namespace and shared dispatch":
  test "read/search bounds, exact revisions and scope refusal":
    expect ValueError:
      discard newWorkTools(repo, session, stateDir = repo / "unsafe-state")
    let read = invoke(WorkReadToolName, %*{"path": "sample.txt", "maxBytes": 9999, "maxLines": 9999})
    check read["status"].getStr() == "ok"
    check read["content"].getStr().len <= limits.maxReadBytes
    check read["returnedLines"].getInt() <= limits.maxReadLines
    check read["revision"].getStr().len == 64
    let exhausted = invoke(WorkReadToolName, %*{"path": "sample.txt", "startLine": high(int)})
    check exhausted["status"].getStr() == "ok"
    check exhausted["content"].getStr().len == 0
    check exhausted["returnedLines"].getInt() == 0
    let hits = invoke(WorkSearchToolName, %*{"query": "NEEDLE"})
    check hits["hitCount"].getInt() == limits.maxSearchResults
    check hits["truncated"].getBool()
    check hits["snippetBytes"].getInt() <= limits.maxReadBytes
    check hits["hits"][0]["revision"] == read["revision"]
    check hits.hasKey("examinedPaths")
    check hits["examinedPaths"].kind == JArray
    check hits["examinedPaths"].len >= 1
    check hits["examinedPaths"].len == hits["filesExamined"].getInt() - hits["filesSkipped"].getInt()
    let miss = invoke(WorkSearchToolName, %*{"query": "NO_SUCH_LITERAL_IN_FIXTURE_ZZZ"})
    check miss["hitCount"].getInt() == 0
    check miss["examinedPaths"].len >= 1
    check "sample.txt" in miss["examinedPaths"].mapIt(it.getStr())
    let modelLimitOverride = waitFor agent.dispatchToolCall(
      ToolCall(id: "F1-search-limit", name: WorkSearchToolName,
        arguments: $(%*{"query": "NEEDLE", "maxResults": 1})),
      "fixture", "F1-run", decisionSource = "deterministic")
    check modelLimitOverride.state == asDenied
    check modelLimitOverride.errorKind == ekValidation
    check invoke(WorkReadToolName, %*{"path": "private.txt"})["status"].getStr() == "denied"
    check invoke(WorkReadToolName, %*{"path": "big.txt"})["status"].getStr() == "limit_exceeded"

  test "preferred read window preserves explicit wider reads and revisions":
    let shortSession = newSession(sessionId = "F1-read-window")
    var shortLimits = defaultWorkToolLimits()
    shortLimits.maxReadLines = 3
    shortLimits.defaultReadLines = 1
    let shortTools = newWorkTools(repo, shortSession, modifiableFiles = @["sample.txt"],
      readablePrefixes = @[], stateDir = root / "short-window", limits = shortLimits)
    let shortAgent = newAgent(offline = true, session = shortSession, tools = shortTools,
      config = AgentConfig(enableTracing: false))
    let readTool = shortAgent.tools.getTool(WorkReadToolName)
    check readTool.schema["properties"]["maxLines"]["default"].getInt == 1
    check not readTool.schema["properties"]["startLine"].hasKey("default")
    check not readTool.schema["properties"]["maxBytes"].hasKey("default")
    let first = waitFor shortAgent.dispatchToolCall(ToolCall(id:"window-default", name:WorkReadToolName,
      arguments: $(%*{"path":"sample.txt"})), "fixture", "window-run")
    let wide = waitFor shortAgent.dispatchToolCall(ToolCall(id:"window-wide", name:WorkReadToolName,
      arguments: $(%*{"path":"sample.txt","maxLines":999})), "fixture", "window-run")
    require first.state == asCompleted and wide.state == asCompleted
    let narrowRead = parseJson(first.rawOutput)
    let wideRead = parseJson(wide.rawOutput)
    check narrowRead["returnedLines"].getInt == 1
    check narrowRead["truncated"].getBool
    check wideRead["returnedLines"].getInt == 3
    check not wideRead["truncated"].getBool
    check narrowRead["revision"] == wideRead["revision"]
    check narrowRead["anchors"][0] == wideRead["anchors"][0]
    for invalid in [-1, 4]:
      var bad = shortLimits
      bad.defaultReadLines = invalid
      expect ValueError:
        discard newWorkTools(repo, shortSession, stateDir = root / "bad-window", limits = bad)

  test "catalogue locator is not a filesystem path or a write capability":
    let refId = "cat:0123456789abcdef01234567:1"
    let rejected = waitFor agent.dispatchToolCall(ToolCall(id:"locator-as-path",
      name:WorkReadToolName,arguments: $(%*{"path":refId})), "fixture", "F1-run")
    check rejected.state == asDenied and rejected.errorKind == ekValidation
    check rejected.denialStage == "argument_contract" and not rejected.denial.denied
    check "repository-relative" in rejected.rawOutput
    check invoke(WorkReadToolName, %*{"path":"sample.txt"})["status"].getStr == "ok"

  test "progressive coverage binds committed complete workRead lines to exact workspace":
    let s = newSession()
    let a = newAgent(offline=true,session=s,tools=newWorkTools(repo,s,
      modifiableFiles = @["sample.txt"],limits=limits),config=AgentConfig(enableTracing:false))
    let runId = a.journal.newRunId()
    discard a.journal.emitEvent(jekRunStarted,runId=runId,message="Inspect sample",
      attributes= %*{"mode":"emReAct"})
    discard s.appendMessage(userMsg("Inspect sample"))
    proc read(id:string,start,lines,bytes:int, commit=true): JsonNode =
      let reply = waitFor a.dispatchToolCall(ToolCall(id:id,name:WorkReadToolName,
        arguments: $(%*{"path":"sample.txt","startLine":start,"maxLines":lines,"maxBytes":bytes})), "fixture", runId)
      doAssert reply.state == asCompleted
      if commit:
        discard s.appendMessage(toolMsg(reply.rawOutput,id,WorkReadToolName),
          reply.projectedOutput,reply.artifactId,runId=runId,actionId=reply.actionId)
      parseJson(reply.rawOutput)
    let partial = read("partial",1,2,12)
    let revision = partial["revision"].getStr
    let uri = repo / "sample.txt"
    proc covered(first,last:int, root=repo): bool =
      currentCatalogueQuery(a,root).rangeCovered("source:" & uri,revision,uri,first,last,3)
    check partial["returnedLines"].getInt == 1
    check covered(1,1)
    check not covered(1,2)
    discard read("uncommitted",2,2,32,commit=false)
    check not covered(1,3)
    discard read("rest",2,2,32)
    check covered(1,3)
    check not covered(1,3,root / "another")
    discard a.journal.emitEvent(jekRunCompleted,runId=runId)
    check not covered(1,3)

  test "progressive search feedback uses distinct exact-edition workSearch hits":
    let s = newSession()
    var searchLimits = limits
    searchLimits.maxSearchResults = 6
    searchLimits.maxReadBytes = 256
    let a = newAgent(offline=true,session=s,tools=newWorkTools(repo,s,
      modifiableFiles = @["sample.txt"],readableFiles = @["readonly.txt"],
      readablePrefixes = @[],limits=searchLimits),config=AgentConfig(enableTracing:false))
    let runId = a.journal.newRunId()
    discard a.journal.emitEvent(jekRunStarted,runId=runId,message="Find NEEDLE",
      attributes= %*{"mode":"emReAct"})
    discard s.appendMessage(userMsg("Find NEEDLE"))
    proc search(id,query:string,commit=true): JsonNode =
      let reply = waitFor a.dispatchToolCall(ToolCall(id:id,name:WorkSearchToolName,
        arguments: $(%*{"query":query})), "fixture", runId)
      doAssert reply.state == asCompleted
      if commit:
        discard s.appendMessage(toolMsg(reply.rawOutput,id,WorkSearchToolName),
          reply.projectedOutput,reply.artifactId,runId=runId,actionId=reply.actionId)
      parseJson(reply.rawOutput)
    let hits = search("found","NEEDLE")["hits"]
    require hits.len == 3
    let first = hits[0]
    let second = hits[1]
    require second["path"] == hits[2]["path"]
    proc rank(hit:JsonNode, root=repo, revision=""): int =
      let uri = repo / hit["path"].getStr
      sourceFeatures(currentCatalogueQuery(a,root),"code","NEEDLE",1,
        "source:" & uri,(if revision.len > 0: revision else: hit["revision"].getStr),uri).searchRank
    check rank(first) == 1
    check rank(second) == 2
    check rank(first,root / "another") == 0
    check rank(first,revision=repeat("a",64)) == 0
    check currentCatalogueQuery(a,repo).phase == cpAfterSearch
    # The latest attempt supersedes old evidence even without a committed
    # result or when it returns a legitimate zero-hit result.
    discard search("uncommitted","NEEDLE",commit=false)
    check rank(first) == 0
    discard search("confirmed","NEEDLE")
    check rank(first) == 1
    discard search("empty","unmatched-pattern")
    check rank(first) == 0
    discard search("confirmed-again","NEEDLE")
    discard a.journal.emitEvent(jekRunCompleted,runId=runId)
    check rank(first) == 0

  test "revision-checked edit preserves a newer edit and uses the patch profile":
    let before = invoke(WorkReadToolName, %*{"path": "sample.txt"})
    check before["anchors"].len == before["returnedLines"].getInt
    check before["anchors"][0].getStr == lineAnchor(1, readFile(repo / "sample.txt").splitLines[0])
    writeFile(repo / "sample.txt", "newer edit\nNEEDLE_VALUE: 43\n")
    let stale = invoke(WorkEditToolName, %*{"path": "sample.txt", "expectedRevision": before["revision"],
      "oldText": "42", "newText": "44"})
    check stale["status"].getStr() == "stale_revision"
    check "43" in readFile(repo / "sample.txt")
    let current = invoke(WorkReadToolName, %*{"path": "sample.txt"})
    let edited = invoke(WorkEditToolName, %*{"path": "sample.txt", "expectedRevision": current["revision"],
      "oldText": "43", "newText": "44"})
    check edited["status"].getStr() == "ok"
    check edited["applied"].getBool()
    check "44" in readFile(repo / "sample.txt")
    check edited["artifactId"].getStr() in session.artifactIds
    let readonly = invoke(WorkReadToolName, %*{"path": "readonly.txt"})
    check readonly["content"].getStr() == readFile(repo / "readonly.txt")
    check readonly["revision"].getStr() == sha256Hex(readonly["content"].getStr())
    let noRoomForLf = invoke(WorkReadToolName, %*{"path": "readonly.txt", "maxBytes": readFile(repo / "readonly.txt").len - 1})
    check noRoomForLf["truncated"].getBool()
    check invoke(WorkEditToolName, %*{"path": "readonly.txt", "expectedRevision": readonly["revision"],
      "oldText": "readable", "newText": "changed"})["status"].getStr() == "denied"

  test "command streams, failure, timeout and hard capture limit remain distinct":
    let ok = invoke(WorkCommandToolName, %*{"commandId": "ok"})
    check ok["status"].getStr() == "ok"
    check ok["stdout"].getStr() == "OUT\\n"
    check ok["stderr"].getStr() == "ERR\\n"
    let failed = invoke(WorkCommandToolName, %*{"commandId": "fail"})
    check failed["status"].getStr() == "failed"
    check failed["exitCode"].getInt() == 7
    check invoke(WorkCommandToolName, %*{"commandId": "timeout"})["status"].getStr() == "timed_out"
    let capped = invoke(WorkCommandToolName, %*{"commandId": "limit"})
    check capped["status"].getStr() == "output_limit"
    check capped["outputLimitExceeded"].getBool()
    let raw = parseJson(session.storage.getArtifactRaw(capped["artifactId"].getStr()))
    check raw["stdout"].getStr().len + raw["stderr"].getStr().len <= limits.maxCommandOutputBytes
    check invoke(WorkCommandToolName, %*{"commandId": "missing"})["status"].getStr() == "launch_failed"
    check invoke(WorkCommandToolName, %*{"commandId": "unapproved"})["status"].getStr() == "denied"

  test "catalogue recovery recognizes a failed command without reading an artifact":
    let s = newSession()
    let a = newAgent(offline=true,session=s,tools=newWorkTools(repo,s,
      modifiableFiles = @["sample.txt"],limits=limits,
      commands = @[approvedCommand("fail", "python3", @["emit.py","fail"]),
                   approvedCommand("ok", "python3", @["emit.py","ok"])]),
      config=AgentConfig(enableTracing:false))
    let runId = a.journal.newRunId()
    discard a.journal.emitEvent(jekRunStarted, runId=runId,message="Verify sample",
      attributes= %*{"mode":"emReAct"})
    discard s.appendMessage(userMsg("Verify sample"))
    proc command(id:string): string =
      discard a.journal.emitEvent(jekInferenceStarted,runId=runId)
      let reply = waitFor a.dispatchToolCall(ToolCall(id:id,name:WorkCommandToolName,
        arguments: $(%*{"commandId":id})), "fixture",runId)
      doAssert reply.state == asCompleted
      let raw = parseJson(reply.rawOutput)
      doAssert raw["artifactId"].getStr.len > 0
      for ev in a.journal.events:
        if ev.kind == jekToolCompleted and ev.actionId == reply.actionId:
          result = ev.attributes{"toolResultObservation"}.getStr
          doAssert projectDiagnosticAttributes(ev.attributes)["toolResultObservation"].getStr == result
      # No result is appended and no artifact is loaded by the query observer.
    let ranking = CatalogueRanking(mode:crmSearchGated)
    check command("fail") == "failed"
    let failure = currentCatalogueQuery(a,repo,mode=ranking.mode)
    check failure.cycleStage == ccsRecovery
    check not catalogueSuppressed(ranking,failure)
    check command("ok") == "succeeded"
    let success = currentCatalogueQuery(a,repo,mode=ranking.mode)
    check success.cycleStage == ccsCommand
    check catalogueSuppressed(ranking,success)
    check not projectDiagnosticAttributes(%*{"toolResultObservation":"PRIVATE_SENTINEL"}).hasKey("toolResultObservation")

  test "large structured output is inspectable by the standard session artifact reader":
    let large = invoke(WorkCommandToolName, %*{"commandId": "large"})
    check large["stdout"].getStr().len + large["stderr"].getStr().len <= limits.maxInlineOutputBytes
    check large["inlineTruncated"].getBool()
    let id = large["artifactId"].getStr()
    check id in session.artifactIds
    let raw = parseJson(session.storage.getArtifactRaw(id))
    check raw["stdout"].getStr().len == 1500
    check raw["stderr"].getStr().len == 1500
    let read = waitFor agent.dispatchToolCall(ToolCall(id: "F1-artifact", name: ArtifactReadToolName,
      arguments: $(%*{"artifactId": id})), "fixture", "F1-run", decisionSource = "deterministic")
    check read.state == asCompleted
    check "workCommand" in read.rawOutput or "stdout" in read.rawOutput

  test "command argv and directories remain host-declared; direct model overrides fail validation":
    let bad = waitFor agent.dispatchToolCall(ToolCall(id: "F1-overrides", name: WorkCommandToolName,
      arguments: $(%*{"commandId": "ok", "args": ["-c", "malicious"]})), "fixture", "F1-run")
    check bad.state == asDenied
    check bad.errorKind == ekValidation
    expect ToolOutcomeUnknownError:
      discard invoke(WorkCommandToolName, %*{"commandId": "drift"})
    check agent.journal.indeterminateActions.len == 1
    let retry = waitFor agent.dispatchToolCall(ToolCall(id: "retry", name: WorkCommandToolName,
      arguments: "{\"commandId\":\"drift\"}"), "", "fixture")
    check retry.state == asDenied

  test "durable artifact failures propagate during calls and history reconstruction":
    let broken = newSession(sessionId = "F1-storage-failure", storage = FailingArtifactStorage())
    let brokenAgent = newAgent(offline = true, session = broken,
      tools = newWorkTools(repo, broken, modifiableFiles = @["sample.txt"],
        commands = @[approvedCommand("ok", "python3", @["emit.py", "ok"])], stateDir = root / "broken-state"),
      config = AgentConfig(enableTracing: false))
    expect StorageError:
      discard waitFor brokenAgent.dispatchToolCall(ToolCall(id: "storage-failure", name: WorkCommandToolName,
        arguments: $(%*{"commandId": "ok"})), "fixture", "F1-storage-failure")
    discard broken.appendMessage(toolMsg("{\"artifactId\":\"missing\"}", "replay", WorkCommandToolName))
    expect StorageError:
      discard newWorkTools(repo, broken, modifiableFiles = @["sample.txt"], stateDir = root / "replay-state")

suite "Host editing strategy selection":
  test "switching keeps one schema, the binding and the host security policy":
    let s = newSession()
    let editor = newWorkEditor()
    let agent = newAgent(offline = true, session = s, tools = newWorkTools(repo, s,
      modifiableFiles = @["sample.txt"], editor = editor))
    agent.tools.setToolSecurity(WorkEditToolName, secAlways)
    let old = agent.tools.getToolsSchema()
    editor.selectEditStrategy(agent, esHashline)
    check old != agent.tools.getToolsSchema()
    check agent.tools.getToolSecurity(WorkEditToolName) == secAlways
    var names = 0
    for item in agent.tools.getToolsSchema():
      if item["function"]["name"].getStr == WorkEditToolName:
        inc names
        check item["function"]["parameters"]["properties"].hasKey("edits")
    check names == 1
    let staleSchema = waitFor agent.dispatchToolCall(ToolCall(id:"obsolete", name:WorkEditToolName,
      arguments: $(%*{"path":"sample.txt","expectedRevision":"r","oldText":"a","newText":"b"})), "", "test")
    check staleSchema.state == asDenied
    expect ValueError: editor.selectEditStrategy(newAgent(offline = true), esPatch)
    editor.selectEditStrategy(agent, esExact)
    check agent.tools.getToolsSchema() == old

  test "a patch cannot smuggle a readable file past its declared target":
    let s = newSession()
    let agent = newAgent(offline = true, session = s, tools = newWorkTools(repo, s,
      modifiableFiles = @["sample.txt"], editor = newWorkEditor(esPatch)))
    let before = readFile(repo / "readonly.txt")
    let patch = "diff --git a/readonly.txt b/readonly.txt\n--- a/readonly.txt\n+++ b/readonly.txt\n@@ -1,2 +1,2 @@\n-readable NEEDLE\n+changed\n NEEDLE\n"
    let args = %*{"path":"sample.txt","expectedRevision":sha256Hex(readFile(repo / "sample.txt")),
      "patch":patch}
    let outcome = waitFor agent.dispatchToolCall(ToolCall(id:"scope",name:WorkEditToolName,
      arguments: $args), "", "scope")
    check parseJson(outcome.rawOutput)["code"].getStr == "path_outside_mandate"
    check readFile(repo / "readonly.txt") == before

  test "switch keeps previously copied registries consistent with their own schemas":
    let s = newSession()
    let control = newWorkEditor()
    let shared = newWorkTools(repo, s, modifiableFiles = @["sample.txt"], editor = control)
    let a = newAgent(offline = true, session = s, tools = shared)
    let b = newAgent(offline = true, session = s, tools = shared)
    control.selectEditStrategy(a, esHashline)
    let request = ToolCall(id:"read",name:WorkReadToolName,arguments:"{\"path\":\"sample.txt\"}")
    let first = waitFor a.dispatchToolCall(request, "", "first")
    let other = waitFor b.dispatchToolCall(request, "", "other")
    check parseJson(first.rawOutput).hasKey("anchors")
    check parseJson(other.rawOutput)["anchors"] == parseJson(first.rawOutput)["anchors"]
    check b.tools.getTool(WorkEditToolName).schema["properties"].hasKey("oldText")

  test "unresolved work prohibits a switch and reattachment after reopening":
    let storeDir = root / "unknown"
    let backend = newFileStorageBackend(storeDir, "unknown")
    let first = newAgent(offline = true, storage = backend)
    let control = first.bindWorkTools(repo, @["sample.txt"])
    for kind in [jekToolRequested, jekToolStarted]:
      discard first.journal.emitEvent(kind, runId = "old", actionId = "unfinished",
        attributes = %*{"toolName":"workEdit","toolCallId":"old-edit","arguments":"{}"})
    expect ValueError: control.selectEditStrategy(first, esHashline)
    backend.close()
    let reopened = newFileStorageBackend(storeDir, "unknown")
    defer: reopened.close()
    let second = newAgent(offline = true, storage = reopened)
    check second.journal.indeterminateActions.len == 1
    expect ValueError: discard second.bindWorkTools(repo, @["sample.txt"], esHashline)

  test "a missing completion receipt fences the next edit":
    let owner = newAgent(offline = true, storage = CompletionFailure())
    let editor = owner.bindWorkTools(repo, @["sample.txt"])
    let prior = readFile(repo / "sample.txt")
    let edit = ToolCall(id: "write", name: WorkEditToolName, arguments: $(%*{
      "path":"sample.txt","expectedRevision":sha256Hex(prior),"oldText":prior,"newText":"once\n"}))
    expect StorageError: discard waitFor owner.dispatchToolCall(edit, "", "unknown-receipt")
    check readFile(repo / "sample.txt") == "once\n"
    check owner.journal.indeterminateActions.len == 1
    expect ValueError: editor.selectEditStrategy(owner, esPatch)
    let retry = waitFor owner.dispatchToolCall(edit, "", "retry")
    check retry.state == asDenied and readFile(repo / "sample.txt") == "once\n"

  test "a command with a missing audit receipt cannot run twice":
    let stateDir = root / "unwritten-audit"
    let marker = root / "command-count"
    let owner = newAgent(offline = true)
    owner.bindWorkTools(repo, @["sample.txt"], commands = @[approvedCommand("mark", "python3",
      @["-c", "import sys; open(sys.argv[1], 'a').write('x')", marker])], stateDir = stateDir)
    createDir(stateDir / "build" / "audit" / "command_invocations.jsonl")
    let call = ToolCall(id: "mark", name: WorkCommandToolName, arguments: "{\"commandId\":\"mark\"}")
    expect ToolOutcomeUnknownError: discard waitFor owner.dispatchToolCall(call, "", "audit")
    check readFile(marker) == "x" and owner.journal.indeterminateActions.len == 1
    let retry = waitFor owner.dispatchToolCall(call, "", "audit-retry")
    check retry.state == asDenied and readFile(marker) == "x"

type EditingConversation = ref object of LLMProvider
  hashline: bool
  reads, writes: int
  sawHistory: bool

method generate(p: EditingConversation, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  var editors = 0
  for spec in toolsSchema:
    if spec["function"]["name"].getStr == WorkEditToolName:
      inc editors
      let props = spec["function"]["parameters"]["properties"]
      doAssert props.hasKey("edits") == p.hashline and props.hasKey("oldText") != p.hashline
  doAssert editors == 1
  if p.hashline:
    for msg in messages:
      for call in msg.toolCalls:
        if call.name == WorkEditToolName and "oldText" in call.arguments: p.sawHistory = true
  let last = messages[^1]
  if last.role == Role.User:
    inc p.reads
    return assistantMsg("", @[ToolCall(id: "read" & $p.reads, name: WorkReadToolName,
      arguments: "{\"path\":\"sample.txt\"}")])
  if last.role == Role.Tool and last.toolName == WorkReadToolName:
    let read = parseJson(last.content)
    var edit = %*{"path":"sample.txt","expectedRevision":read["revision"]}
    if p.hashline:
      let anchor = read["anchors"][0]
      edit["edits"] = %*[{"op":"replace","first":anchor,"last":anchor,"text":"third\n"}]
    else:
      doAssert read["anchors"].len == read["returnedLines"].getInt
      edit["oldText"] = %"first"
      edit["newText"] = %"second"
    inc p.writes
    return assistantMsg("", @[ToolCall(id: "edit" & $p.writes, name: WorkEditToolName, arguments: $edit)])
  doAssert parseJson(last.content)["status"].getStr == "ok"
  return assistantMsg("done")

suite "Conversation with multiple editor contracts":
  test "old turns remain readable while only the active contract executes":
    writeFile(repo / "sample.txt", "first\n")
    let provider = EditingConversation(options: defaultGenerationOptions())
    let backend = newFileStorageBackend(root / "history", "editing-history")
    let current = newAgent(provider, storage = backend)
    let editor = current.bindWorkTools(repo, @["sample.txt"])
    check current.runSync("First edit").status == rsCompleted
    check readFile(repo / "sample.txt") == "second\n"
    editor.selectEditStrategy(current, esHashline)
    provider.hashline = true
    check current.runSync("Second edit").status == rsCompleted
    check provider.sawHistory
    check provider.writes == 2
    check readFile(repo / "sample.txt") == "third\n"
    let obsolete = waitFor current.dispatchToolCall(ToolCall(id: "old-shape", name: WorkEditToolName,
      arguments: $(%*{"path":"sample.txt","expectedRevision":sha256Hex("third\n"),
        "oldText":"third","newText":"wrong"})), "", "obsolete-contract")
    check obsolete.state == asDenied
    check readFile(repo / "sample.txt") == "third\n"
    backend.close()
    let restored = newFileStorageBackend(root / "history", "editing-history")
    defer: restored.close()
    let reopened = newAgent(offline = true, storage = restored)
    reopened.bindWorkTools(repo, @["sample.txt"], esPatch)
    let active = reopened.tools.getTool(WorkEditToolName)
    check active.schema["properties"].hasKey("patch")
    check reopened.session.entries.len == current.session.entries.len
    let rejected = waitFor reopened.dispatchToolCall(ToolCall(id: "historic", name: WorkEditToolName,
      arguments: $(%*{"path":"sample.txt","expectedRevision":sha256Hex("third\n"),
        "oldText":"third","newText":"wrong"})), "", "reopened")
    check rejected.state == asDenied and readFile(repo / "sample.txt") == "third\n"


suite "One workEdit contract declares the concrete format per call":
  test "exact, hashline and patch without a selector; mixed fields and stale anchors refuse":
    let target = repo / "sample.txt"
    writeFile(target, "one\ntwo\nthree\n")
    let a = newAgent(offline=true, config=AgentConfig(enableTracing:false))
    let editor = a.bindWorkTools(repo, @["sample.txt"], esDeclared)
    let schema = a.tools.getTool(WorkEditToolName).schema
    check schema["properties"]["strategy"]["enum"] == %*["exact","patch","hashline"]
    check not a.tools.hasTool("selectEditStrategy")
    var ordinal = 0
    proc call(name: string, args: JsonNode): JsonNode =
      inc ordinal
      let dispatched = waitFor a.dispatchToolCall(ToolCall(id:"declared-" & $ordinal,
        name:name,arguments: $args), "declared", a.journal.newRunId())
      doAssert dispatched.state == asCompleted, dispatched.rawOutput
      parseJson(dispatched.rawOutput)
    let read = call(WorkReadToolName,%*{"path":"sample.txt"})
    let bounded = call(WorkReadToolName,%*{"path":"sample.txt","maxBytes":5})
    check bounded["anchors"].len == 1
    check bounded["anchors"][0].getStr == lineAnchor(1,"one")
    let exact = %*{"strategy":"exact","path":"sample.txt","expectedRevision":read["revision"],
      "oldText":"one","newText":"first"}
    var mixed = exact.copy()
    mixed["patch"] = %"wrong strategy"
    check call(WorkEditToolName,mixed)["code"].getStr == "invalid_strategy_fields"
    check readFile(target) == "one\ntwo\nthree\n"
    check call(WorkEditToolName,exact)["strategy"].getStr == "exact"
    let revised = call(WorkReadToolName,%*{"path":"sample.txt"})
    let hashed = %*{"strategy":"hashline","path":"sample.txt","expectedRevision":revised["revision"],
      "edits":[{"op":"replace","first":revised["anchors"][1],"last":revised["anchors"][1],"text":"second\n"}]}
    check call(WorkEditToolName,hashed)["strategy"].getStr == "hashline"
    check call(WorkEditToolName,hashed)["status"].getStr == "stale_revision"
    let patch = %*{"strategy":"patch","path":"sample.txt","expectedRevision":sha256Hex(readFile(target)),
      "patch":"diff --git a/sample.txt b/sample.txt\n--- a/sample.txt\n+++ b/sample.txt\n@@ -1,3 +1,3 @@\n first\n second\n-three\n+third\n"}
    check call(WorkEditToolName,patch)["strategy"].getStr == "patch"
    check readFile(target) == "first\nsecond\nthird\n"
    check editor.activeStrategy == esDeclared
    check a.journal.indeterminateActions.len == 0

type CatalogueEditProvider = ref object of LLMProvider
  strategy: EditStrategy
  calls, catalogueViews: int

method generate(p: CatalogueEditProvider, messages:seq[Message], toolsSchema:JsonNode,
    forceJson:bool, requestOptions:GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  if p.calls > 1: return assistantMsg("Done")
  # Strictly consume the delivered model context, never a private index or
  # precomputed revision. No workRead request in this scripted interaction.
  var revision = ""
  var anchors: JsonNode
  for message in messages:
    for row in message.content.splitLines:
      if row.startsWith("ref=") and " rev=" in row:
        let start = row.find(" rev=") + 5
        revision = parseJson(row[start..<start+66]).getStr
      if "dispatch" in row and " anchors=" in row:
        let start = row.find(" anchors=")+9
        let stop = row.find(']',start)
        if stop >= start: anchors = parseJson(row[start..stop])
  if revision.len != 64 or anchors == nil or anchors.len != 2:
    raise newException(ValueError,"No edition-bound catalogue anchors delivered to first inference")
  inc p.catalogueViews
  var args = %*{"path":"dispatch.py","expectedRevision":revision}
  case p.strategy
  of esExact:
    args["oldText"] = %"quantity + 1"
    args["newText"] = %"quantity + 2"
  of esPatch:
    args["patch"] = %"diff --git a/dispatch.py b/dispatch.py\n--- a/dispatch.py\n+++ b/dispatch.py\n@@ -1 +1 @@\n-def dispatch(quantity): return quantity + 1\n+def dispatch(quantity): return quantity + 2\n"
  of esHashline,esDeclared:
    if p.strategy == esDeclared: args["strategy"] = %"hashline"
    args["edits"] = %*[{ "op":"replace","first":anchors[0],"last":anchors[1],
      "text":"def dispatch(quantity): return quantity + 2\n"}]
  return assistantMsg("",@[ToolCall(id:"catalogue-edit",name:"workEdit",arguments: $args)])

suite "Automatically admitted catalogue anchors":
  test "all editor contracts see catalogue before first inference and edit without workRead":
    for strategy in [esExact,esPatch,esHashline,esDeclared]:
      let checkout = createTempDir("nimagent-anchored-catalogue-", "")
      defer: removeDir(checkout)
      let path = checkout / "dispatch.py"
      writeFile(path,"def dispatch(quantity): return quantity + 1\n")
      for command in ["init -q", "add dispatch.py",
          "-c user.name=Fixture -c user.email=fixture@example.invalid commit -qm fixture"]:
        let r = execCmdEx("git -C " & quoteShell(checkout) & " " & command)
        require r.exitCode == 0
      let p = CatalogueEditProvider(strategy:strategy,options:defaultGenerationOptions())
      let agent = newAgent(provider=p,config=buildConfig(workspaceTools=false,
        modules = @[workspaceModule(checkout,catalogueEditAnchors=true),
          workModule(checkout,@["dispatch.py"],strategy=strategy)]))
      let outcome = agent.runSync("In dispatch.py replace quantity + 1 with quantity + 2; retain the inline function.")
      check outcome.status == rsCompleted
      check p.catalogueViews == 1
      check readFile(path) == "def dispatch(quantity): return quantity + 2\n"
      var edits, reads = 0
      for _,action in agent.journal.actions:
        if action.toolName == "workEdit" and action.state == asCompleted: inc edits
        if action.toolName == "workRead": inc reads
      check edits == 1
      check reads == 0
      var admittedAnchorRows = 0
      for record in agent.storage.listRecords({srkContextManifest}):
        for row in record.payload{"catalogueRows"}:
          if row{"edit_anchor_count"}.getInt == 2: inc admittedAnchorRows
      check admittedAnchorRows > 0
      agent.storage.close()


suite "Hashline replacement boundary":
  test "preserve consumed newline on an inclusive line replacement":
    let source = "head\nold\ntail\n"
    let anchor = lineAnchor(2, "old")
    let edit = %*[{"op":"replace","first":anchor,"last":anchor,"text":"new"}]
    check hashlineText(source, edit, 100) == "head\nnew\ntail\n"
    edit[0]["literalLineEndings"] = %true
    check hashlineText(source, edit, 100) == "head\nnewtail\n"
    edit[0].delete("literalLineEndings")
    edit[0]["text"] = %""
    check hashlineText(source, edit, 100) == "head\ntail\n"
  test "terminal LF, CRLF and unterminated file":
    for ending in ["\n","\r\n",""]:
      let source = "head\nold" & ending
      let anchor = lineAnchor(2, "old" & (if ending == "\r\n": "\r" else: ""))
      let edit = %*[{"op":"replace","first":anchor,"last":anchor,"text":"new"}]
      check hashlineText(source,edit,100) == "head\nnew" & ending
  test "byte budget includes preserved terminator":
    let source = "old\n"
    let anchor = lineAnchor(1,"old")
    expect ValueError:
      discard hashlineText(source,%*[{"op":"replace","first":anchor,"last":anchor,"text":"new"}],3)

suite "Optional editor presentations":
  test "paired reads preserve source bytes, use absolute anchors and leave partial lines unanchored":
    let target = repo / "sample.txt"
    let source = "head\r\n  abc\r\néclair\r\n"
    writeFile(target, source)
    let a = newAgent(offline=true, config=AgentConfig(enableTracing:false))
    defer: a.storage.close()
    let editor = a.bindWorkTools(repo, @["sample.txt"], esHashline,
      limits=WorkToolLimits(pairedAnchors:true, enrichedFeedback:true))
    var calls = 0
    proc callPaired(name: string, args: JsonNode): JsonNode =
      inc calls
      let action = waitFor a.dispatchToolCall(ToolCall(id:"paired-" & $calls, name:name,
        arguments: $args), "paired", a.journal.newRunId())
      doAssert action.state == asCompleted
      parseJson(action.rawOutput)
    let page = callPaired("workRead", %*{"path":"sample.txt","startLine":2,"maxBytes":10})
    check page["revision"].getStr == sha256Hex(source)
    check not page.hasKey("content") and not page.hasKey("anchors")
    check page["anchoredLines"] == %*[[lineAnchor(2,"  abc\r"),"  abc\r"]]
    check page["partialLine"].getStr == "\néc"
    check page["returnedLines"].getInt == 1
    check page["truncated"].getBool
    let first = page["anchoredLines"][0][0]
    let edit = %*{"path":"sample.txt","expectedRevision":page["revision"],
      "edits":[{"op":"replace","first":first,"last":first,"text":"  updated"}]}
    for (anchor, reason) in [("bad","syntax"), ("8:00000000","outside_file"), ("2:00000000","digest")]:
      edit["edits"][0]["first"] = %anchor
      let rejection = callPaired("workEdit",edit)
      check rejection{"code"}.getStr == "invalid_anchor"
      check rejection{"anchorReason"}.getStr == reason
      check readFile(target) == source
    edit["edits"][0]["first"] = first
    check callPaired("workEdit",edit)["applied"].getBool
    check readFile(target) == "head\r\n  updated\r\néclair\r\n"
    check callPaired("workEdit",edit)["code"].getStr == "stale_revision"
    editor.selectEditStrategy(a, esExact)
    check "anchoredLines" in a.tools.getTool("workRead").description
    let after = callPaired("workRead", %*{"path":"sample.txt"})
    check after["anchoredLines"].len == 3
    check after["anchoredLines"][2][0].getStr == lineAnchor(3,"éclair\r")
    check after["partialLine"].getStr == "\n"

  test "compact defaults preserve explicit ranges, revisions and line endings":
    expect ValueError: discard newWorkEditor(esExact, epCompactHashline)
    expect ValueError: discard newWorkEditor(esPatch, epSeparateEditors)
    let target = repo / "sample.txt"
    writeFile(target, "one\ntwo\nthree\nfour\n")
    let a = newAgent(offline=true, config=AgentConfig(enableTracing:false))
    let editor = a.bindWorkTools(repo, @["sample.txt"], esHashline, presentation=epCompactHashline)
    expect ValueError: editor.selectEditStrategy(a, esExact)
    let args = %*{"path":"sample.txt","expectedRevision":sha256Hex(readFile(target)),
      "edits":[{"first":lineAnchor(1,"one"),"text":"first"},
               {"first":lineAnchor(2,"two"),"last":lineAnchor(3,"three"),"text":"middle"}]}
    let schema = a.tools.getTool("workEdit").schema
    check schema["properties"]["edits"]["items"]["required"] == %*["first","text"]
    for i in 1..2:
      let call = waitFor a.dispatchToolCall(ToolCall(id:"compact-" & $i,
        name:"workEdit",arguments: $args), "compact", a.journal.newRunId())
      require call.state == asCompleted
      check parseJson(call.rawOutput)["status"].getStr == (if i == 1: "ok" else: "stale_revision")
    check readFile(target) == "first\nmiddle\nfour\n"
    check not args["edits"][0].hasKey("op")
  test "three named editors share one checked worktree without a fourth selector":
    let target = repo / "sample.txt"
    writeFile(target, "one\ntwo\nthree\n")
    let a = newAgent(offline=true, config=AgentConfig(enableTracing:false))
    let editor = a.bindWorkTools(repo, @["sample.txt"], esDeclared, presentation=epSeparateEditors)
    check not a.tools.hasTool("workEdit")
    expect ValueError: editor.selectEditStrategy(a, esPatch)
    proc apply(name: string, args: JsonNode) =
      args["path"] = %"sample.txt"
      args["expectedRevision"] = %sha256Hex(readFile(target))
      let call = waitFor a.dispatchToolCall(ToolCall(id:"named-" & name,
        name:name,arguments: $args), "separate", a.journal.newRunId())
      doAssert call.state == asCompleted and parseJson(call.rawOutput)["applied"].getBool, call.rawOutput
    apply("workEditExact", %*{"oldText":"one","newText":"first"})
    apply("workEditHashline", %*{"edits":[{"op":"replace","first":lineAnchor(2,"two"),
      "last":lineAnchor(2,"two"),"text":"second"}]})
    apply("workEditPatch", %*{"patch":"diff --git a/sample.txt b/sample.txt\n--- a/sample.txt\n+++ b/sample.txt\n@@ -1,3 +1,3 @@\n first\n second\n-three\n+third\n"})
    check readFile(target) == "first\nsecond\nthird\n"
