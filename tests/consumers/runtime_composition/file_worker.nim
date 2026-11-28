## Consommateur 2 — travail sur fichiers avec composition, observation et budgets.
import std/[asyncdispatch, json, os, osproc, strutils, sequtils, tables]
import nimagent
import nimagent/tools/work_tools
import nimagent/context/presentation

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

# Explicit live acceptance, two separate command invocations over one file-backed session.
# The caller seeds and commits note.txt and supplies the existing credential on stdin.
const
  LiveModel = "gpt-4o-mini-2024-07-18"
  LiveSession = "runtime-composition-api"
  MaxPosts = 8
  MaxCompletion = 512
  # Standard text USD per million, in nanodollars per token (uncached input).
  HoldNanoUsd = 128_000'i64 * 150 + MaxCompletion * 600
  Before = "value=40\n"
  After = "value=42\n"

static: doAssert MaxPosts * HoldNanoUsd <= 500_000_000

proc confirmedEdit(agent: Agent): ActionRecord =
  let edits = toSeq(agent.journal.actions.values).filterIt(it.toolName == WorkEditToolName)
  doAssert edits.len == 1 and edits[0].state == asCompleted
  let edit = edits[0]
  let replies = agent.session.entries.filterIt(it.message.role == Role.Tool and
    it.message.toolCallId == edit.toolCallId and it.message.toolName == WorkEditToolName)
  doAssert replies.len == 1
  let receipt = parseJson(agent.session.getFullEntryContent(replies[0]))
  doAssert receipt{"status"}.getStr == "ok" and receipt{"applied"}.getBool
  doAssert receipt{"path"}.getStr == "note.txt"
  doAssert receipt{"previousRevision"}.getStr == parseJson(edit.arguments){"expectedRevision"}.getStr
  return edit

proc verifyLiveResult(agent: Agent, events: seq[JournalEvent], beforeLedger: JsonNode,
    previousRun, finalValue, note, wirePath: string, editing: bool,
    chunkCalls, chunks: int = 0, chunkActions: seq[string] = @[]): JsonNode =
  let previousPosts = beforeLedger["reservedIds"].len
  if not editing:
    let answer = parseJson(finalValue)
    doAssert answer == %42 or answer == %*{"value":42}
  let ends = events.filterIt(it.kind in {jekRunCompleted, jekRunFailed})
  doAssert ends.len == 1 and ends[0].attributes{"outcome"}.getStr == "completed"
  let runId = ends[0].runId
  doAssert runId != previousRun and events.allIt(it.runId == runId and it.sessionId == LiveSession)
  let plans = events.filterIt(it.kind == jekPlanGenerated)
  doAssert plans.len == (if editing: 1 else: 0)
  let completed = events.filterIt(it.kind == jekToolCompleted)
  let names = completed.mapIt(it.attributes{"toolName"}.getStr)
  doAssert names == (if editing: @[WorkReadToolName, WorkEditToolName] else: @[WorkReadToolName]), $names
  let readAction = agent.journal.actions[completed[0].actionId]
  doAssert readAction.state == asCompleted and readAction.runId == runId
  let readMessages = agent.session.entries.filterIt(
    it.message.role == Role.Tool and it.message.toolCallId == readAction.toolCallId)
  doAssert readMessages.len == 1
  let body = parseJson(agent.session.getFullEntryContent(readMessages[0]))
  doAssert body{"status"}.getStr == "ok" and body{"path"}.getStr == "note.txt"
  doAssert body{"content"}.getStr == (if editing: Before else: After)
  let editAction = agent.confirmedEdit()
  doAssert editAction.runId == (if editing: runId else: previousRun)
  if editing:
    doAssert parseJson(editAction.arguments){"expectedRevision"}.getStr == body{"revision"}.getStr
  doAssert readFile(note) == After

  let posts = reservedCount(agent.session.providerPosts)
  let responses = events.filterIt(it.kind == jekInferenceCompleted)
  doAssert responses.len == posts - previousPosts and posts <= MaxPosts
  for i, id in beforeLedger["reservedIds"].getElems:
    doAssert id == agent.session.providerPosts.toJson()["reservedIds"][i]
  let wire = readFile(wirePath).strip().splitLines()
  doAssert wire.len == responses.len
  for i, line in wire:
    let exchange = parseJson(line)
    let req = parseJson(exchange["requestBody"].getStr)
    doAssert exchange["runId"].getStr == runId and exchange["sessionId"].getStr == LiveSession
    doAssert agent.session.providerPosts.toJson()["reservedIds"][previousPosts + i].getStr ==
      exchange["attemptId"].getStr
    doAssert exchange["httpCode"].getInt == 200 and exchange["outcome"].getStr == "sent"
    doAssert req{"model"}.getStr == LiveModel and req{"service_tier"}.getStr == "default"
    doAssert req{"max_completion_tokens"}.getInt == MaxCompletion
    doAssert req{"stream"}.getBool == (editing and i > 0)
    doAssert req.hasKey("response_format") == (editing and i > 0)
  var usage = newJArray()
  for ev in responses:
    var row = %*{"actionId": ev.actionId, "reported": ev.usage.isReported}
    if ev.usage.hasCounter(ucInput): row["input"] = %ev.usage.promptTokens
    if ev.usage.hasCounter(ucOutput): row["output"] = %ev.usage.completionTokens
    usage.add(row)
  result = %*{"sessionId":LiveSession, "model":LiveModel,
    "runId":runId, "manifestId":ends[0].manifestId, "checkpointId":ends[0].attributes{"checkpointId"},
    "planCount":plans.len, "chunkCalls":chunkCalls, "chunkBytes":chunks, "chunkActions":chunkActions,
    "tools":names, "readAction":readAction.actionId, "editAction":editAction.actionId,
    "readBytes":body{"content"}, "fileBytes":After, "answer":finalValue, "usage":usage,
    "ledgerBefore":beforeLedger, "ledger":agent.session.providerPosts.toJson(),
    "reservedNanoUsd":posts * HoldNanoUsd}

proc live(root, evidence: string, editing: bool) =
  let secret = stdin.readAll().strip()
  doAssert secret.len > 0 and root.isAbsolute and evidence.isAbsolute
  let note = root / "note.txt"
  doAssert readFile(note) == (if editing: Before else: After)
  let storeRoot = evidence / "session"
  doAssert dirExists(storeRoot / LiveSession) != editing
  let storage = newFileStorageBackend(storeRoot, LiveSession)
  defer: storage.close()
  let provider = newOpenAIProvider(apiKey = secret, model = LiveModel,
    baseUrl = "https://api.openai.com/v1", lockProvider = true, lockModel = true)
  provider.standardServiceTier = true
  provider.options.maxRetries = 0
  provider.options.maxTokens = some(MaxCompletion)
  provider.options.useMaxCompletionTokens = true
  provider.options.temperature = some(0.0)
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = root
  cfg.maxContextTokens = 8192
  cfg.maxProviderPosts = MaxPosts
  cfg.maxProviderSends = MaxPosts
  cfg.maxSteps = if editing: 4 else: 2
  let agent = newAgent(provider = provider, storage = storage, config = cfg,
    executionMode = (if editing: emPlanAndExecute else: emReAct))
  doAssert agent.session.sessionId == LiveSession and agent.session.providerPosts.maxPosts == MaxPosts
  let beforeLedger = agent.session.providerPosts.toJson()
  let previousPosts = reservedCount(agent.session.providerPosts)
  let firstEntry = agent.session.entries.len
  let editor = newWorkEditor(esExact)
  let writable = if editing: @["note.txt"] else: newSeq[string]()
  agent.tools.registerAll(newWorkTools(root, agent.session, modifiableFiles = writable,
    readableFiles = @["note.txt"], readablePrefixes = @[], editor = editor))
  var presentation = PresentationOptions(tools: some(@[WorkReadToolName, WorkEditToolName]))
  presentation.setPrompt("host", "module.instruction", PromptChange(replacement:
    some("Use native workspace tool calls. Read note.txt before editing. Use the revision returned by workRead unchanged.")))
  agent.configurePresentation(presentation)

  let phase = if editing: "A" else: "B"
  let exchanges = newExchangeCaptureStore(evidence / (phase & "-private.jsonl"))
  setProviderExchangeCapture(proc(id, request, response: string, code: int, outcome: ExchangeCaptureOutcome) =
    exchanges.recordExchangeCapture(providerCaptureRunId(), id, request, response,
      httpCode = code, sessionId = providerCaptureSessionId(),
      outcome = (if outcome == ecoUnknown: "unknown" else: "sent")))
  defer: clearProviderExchangeCapture()

  var previousRun = ""
  if editing:
    doAssert firstEntry == 0 and previousPosts == 0
    editor.forceEditStrategy(agent, esExact)
  else:
    let prior = parseFile(evidence / "A.json")
    doAssert prior["pid"].getInt != getCurrentProcessId()
    doAssert prior["ledger"] == beforeLedger and prior["sessionId"].getStr == agent.session.sessionId
    doAssert previousPosts + 2 <= MaxPosts
    previousRun = prior["runId"].getStr
    let priorEdit = agent.confirmedEdit()
    doAssert priorEdit.actionId == prior["editAction"].getStr and priorEdit.runId == previousRun
    doAssert agent.journal.indeterminateActions.len == 0 and editor.forcedStrategy == some(esExact)
    exposeTools(agent, @[WorkReadToolName])

  var events: seq[JournalEvent]
  var chunks, chunkCalls: int
  var activeInference = ""
  var chunkActions: seq[string]
  let sub = agent.observe(proc(ev: JournalEvent) =
    events.add(ev)
    if ev.kind == jekInferenceStarted: activeInference = ev.actionId
    if ev.kind == jekInferenceCompleted: activeInference = "")
  defer: sub.close()
  var finalValue = ""
  if editing:
    type Answer = object
      value: int
    let value = waitFor agent.runStructured(Answer,
      "In note.txt change the value from 40 to 42, preserving the exact line ending. " &
      "Read it with workRead, apply the change using workEdit, then return the stored numeric value.",
      onChunk = proc(s: string): Future[void] {.async.} =
        doAssert activeInference.len > 0
        if s.len > 0:
          chunks += s.len
          inc chunkCalls
          if activeInference notin chunkActions: chunkActions.add(activeInference))
    doAssert value.value == 42 and chunks > 0
    finalValue = $value.value
  else:
    let read = agent.runSync("Use workRead now to read note.txt. Report just the numeric value found.")
    doAssert read.status == rsCompleted, $read
    finalValue = read.text.strip()

  let report = verifyLiveResult(agent, events, beforeLedger, previousRun, finalValue, note,
    exchanges.path, editing, chunkCalls, chunks, chunkActions)
  report["pid"] = %getCurrentProcessId()
  writeFile(evidence / (phase & ".json"), pretty(report) & "\n")

proc auditRead(root, evidence: string) =
  # Run over a private copy. Agent construction can persist session configuration.
  let prior = parseFile(evidence / "A.json")
  let wire = evidence / "B-private.jsonl"
  let runId = parseJson(readFile(wire).splitLines()[0])["runId"].getStr
  let storage = newFileStorageBackend(evidence / "session", LiveSession)
  defer: storage.close()
  let agent = newAgent(offline = true, storage = storage)
  let events = agent.journal.events.filterIt(it.runId == runId)
  let reply = agent.session.entries[^1].message
  doAssert reply.role == Role.Assistant
  doAssert events[^1].kind == jekRunCompleted and events[^1].message == reply.content
  let report = verifyLiveResult(agent, events, prior["ledger"], prior["runId"].getStr,
    reply.content, root / "note.txt", wire, false)
  report["verifierPid"] = %getCurrentProcessId()
  writeFile(evidence / "B-audit.json", pretty(report) & "\n")

proc main() =
  let a = runScenario(false)
  let b = runScenario(true)
  doAssert a == b
  doAssert a == "beta\n"
  echo "file_worker consumer OK"

when isMainModule:
  if paramCount() == 4 and paramStr(1) == "--reopen": reopen(paramStr(2), paramStr(3), paramStr(4))
  elif paramCount() == 3 and paramStr(1) in ["--live-edit", "--live-read"]:
    live(paramStr(2), paramStr(3), paramStr(1) == "--live-edit")
  elif paramCount() == 3 and paramStr(1) == "--audit-read": auditRead(paramStr(2), paramStr(3))
  else: main()
