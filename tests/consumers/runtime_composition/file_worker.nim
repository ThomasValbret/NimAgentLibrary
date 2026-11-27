## Consommateur 2 — travail sur fichiers avec composition, observation et budgets.
import std/[asyncdispatch, json, os, osproc, strutils]
import nimagent
import nimagent/worktools
import nimagent/composition

type Scripted = ref object of LLMProvider
  i: int
  streamHits: int
  readOnly: bool

method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  inc p.i
  if p.i == 1:
    let callId = if p.readOnly: "read-after-reopen" else: "r1"
    return assistantMsg("", @[ToolCall(id: callId, name: WorkReadToolName,
      arguments: "{\"path\":\"note.txt\"}")])
  if p.readOnly:
    let reply = messages[^1]
    doAssert reply.role == Role.Tool and reply.toolCallId == "read-after-reopen"
    let read = parseJson(reply.content)
    doAssert read{"path"}.getStr == "note.txt" and read{"status"}.getStr == "ok"
    return assistantMsg(read{"content"}.getStr)
  var revision = ""
  for i in countdown(messages.high, 0):
    if messages[i].role == Role.Tool and messages[i].toolName == WorkReadToolName:
      revision = parseJson(messages[i].content){"revision"}.getStr()
      break
  doAssert revision.len > 0
  let editArgs = $(%*{
    "path": "note.txt",
    "expectedRevision": revision,
    "oldText": "alpha\n",
    "newText": "beta\n"
  })
  if p.i == 2:
    return assistantMsg("", @[ToolCall(id: "e1", name: WorkEditToolName, arguments: editArgs)])
  return assistantMsg("edited")

method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  if requestOptions.sendRegistry != nil:
    raiseIfNotReservable(requestOptions.sendRegistry, newProviderSendId("simulated"))
  return await p.generate(messages, toolsSchema, forceJson)

method generateStream(p: Scripted, messages: seq[Message], onChunk: StreamCallback,
    toolsSchema: JsonNode = nil, forceJson = false): Future[Message] {.async.} =
  inc p.streamHits
  let msg = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil and msg.content.len > 0:
    await onChunk(msg.content)
  return msg

method generateStream(p: Scripted, messages: seq[Message], onChunk: StreamCallback,
    toolsSchema: JsonNode, forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  if requestOptions.sendRegistry != nil:
    raiseIfNotReservable(requestOptions.sendRegistry, newProviderSendId("simulated"))
  return await p.generateStream(messages, onChunk, toolsSchema, forceJson)

proc git(root, args: string) =
  let p = startProcess(command = "git", workingDir = root, args = args.splitWhitespace(),
    options = {poUsePath, poStdErrToStdOut})
  discard waitForExit(p)
  close(p)

proc runScenario(progressive: bool): string =
  let root = getTempDir() / ("nimagent-rce-file-" & (if progressive: "prog" else: "full"))
  let storeRoot = getTempDir() / ("nimagent-rce-file-store-" & (if progressive: "prog" else: "full"))
  if dirExists(root): removeDir(root)
  if dirExists(storeRoot): removeDir(storeRoot)
  createDir(root)
  createDir(storeRoot)
  writeFile(root / "note.txt", "alpha\n")
  git(root, "init")
  git(root, "config user.email test@example.com")
  git(root, "config user.name test")
  git(root, "add note.txt")
  git(root, "commit -m init")

  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = root
  cfg.maxProviderPosts = 5  # finite posts ceiling (not disabled)
  let storage = newFileStorageBackend(storeRoot, "rce-files")
  let session = newSession(storage = storage)
  let tools = newToolRegistry()
  let editor = newWorkEditor(esExact)
  tools.registerAll(newWorkTools(root, session, modifiableFiles = @["note.txt"], editor = editor))

  let prov = Scripted(options: defaultGenerationOptions())
  let agent = newAgent(provider = prov, tools = tools, session = session, storage = storage,
    config = cfg, executionMode = emReAct)
  editor.forceEditStrategy(agent, esExact)
  customizePrompt(agent, "host", "module.instruction",
    PromptChange(replacement: some("Edit only note.txt with work tools.")))
  var kinds: seq[string]
  discard agent.observe(proc(ev: JournalEvent) = kinds.add($ev.kind))
  let before = readFile(root / "note.txt")
  let cb =
    if progressive: (proc(s: string): Future[void] {.async.} = discard)
    else: nil
  let r = agent.runSync("replace alpha with beta", onChunk = cb)
  for entry in session.entries:
    if entry.message.role == Role.Tool and entry.message.toolName == WorkEditToolName:
      let body = parseJson(entry.message.content)
      doAssert body{"status"}.getStr() == "ok", $body
      doAssert body{"applied"}.getBool(), $body
  doAssert r.status == rsCompleted, $r
  let after = readFile(root / "note.txt")
  doAssert before == "alpha\n"
  doAssert after == "beta\n", after
  doAssert "jekToolCompleted" in kinds
  doAssert agent.session.providerPosts != nil
  doAssert reservedCount(agent.session.providerPosts) == 3 and prov.i == 3
  if progressive:
    doAssert prov.streamHits >= 1
  else:
    doAssert prov.streamHits == 0

  storage.close()
  let (outp, code) = execCmdEx(quoteShellCommand(@[getAppFilename(), "--reopen",
    root, storeRoot, r.runId]))
  doAssert code == 0, outp
  doAssert "file-reopen-ok" in outp
  after

proc reopen(root, storeRoot, editedRunId: string) =
  let storage = newFileStorageBackend(storeRoot, "rce-files")
  defer: storage.close()
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = root
  cfg.maxProviderPosts = 5
  let prov = Scripted(readOnly: true, options: defaultGenerationOptions())
  let agent = newAgent(provider = prov, storage = storage, config = cfg, executionMode = emReAct)
  let editor = newWorkEditor(esExact)
  agent.tools.registerAll(newWorkTools(root, agent.session, modifiableFiles = @["note.txt"], editor = editor))
  doAssert editor.forcedStrategy == some(esExact)
  customizePrompt(agent, "host", "module.instruction",
    PromptChange(replacement: some("Edit only note.txt with work tools.")))
  var originalEdits = 0
  for ev in agent.journal.events:
    if ev.kind == jekToolCompleted and ev.runId == editedRunId and
        ev.attributes{"toolName"}.getStr == WorkEditToolName: inc originalEdits
  doAssert originalEdits == 1
  doAssert reservedCount(agent.session.providerPosts) == 3
  var tools, terminals: seq[JournalEvent]
  let sub = agent.observe(proc(ev: JournalEvent) =
    if ev.kind == jekToolCompleted: tools.add(ev)
    if ev.kind == jekRunCompleted: terminals.add(ev))
  let read = agent.runSync("read note.txt")
  doAssert read.status == rsCompleted and read.text == "beta\n", $read
  doAssert read.runId != editedRunId and tools.len == 1
  doAssert tools[0].runId == read.runId and tools[0].attributes{"toolName"}.getStr == WorkReadToolName
  doAssert terminals.len == 1 and terminals[0].runId == read.runId
  doAssert reservedCount(agent.session.providerPosts) == 5 and prov.i == 2
  let refused = agent.runSync("over")
  doAssert refused.status == rsSuspended and refused.code == RunCodeProviderSendExhausted
  doAssert reservedCount(agent.session.providerPosts) == 5 and prov.i == 2
  doAssert tools.len == 1 and readFile(root / "note.txt") == read.text
  sub.close()
  echo "file-reopen-ok"

proc main() =
  let a = runScenario(false)
  let b = runScenario(true)
  doAssert a == b
  doAssert a == "beta\n"
  echo "file_worker consumer OK"

when isMainModule:
  if paramCount() == 4 and paramStr(1) == "--reopen": reopen(paramStr(2), paramStr(3), paramStr(4))
  else: main()
