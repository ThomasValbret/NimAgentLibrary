## Consommateur 2 — travail sur fichiers avec composition, observation et budgets.
import std/[asyncdispatch, json, os, osproc, strutils]
import nimagent
import nimagent/worktools
import nimagent/composition

type Scripted = ref object of LLMProvider
  i: int
  streamHits: int

method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  inc p.i
  if p.i == 1:
    return assistantMsg("", @[ToolCall(id: "r1", name: WorkReadToolName,
      arguments: "{\"path\":\"note.txt\"}")])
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
  cfg.maxProviderPosts = 6  # finite posts ceiling (not disabled)
  let storage = newFileStorageBackend(storeRoot, "rce-files")
  let session = newSession(storage = storage)
  let tools = newToolRegistry()
  tools.registerAll(newWorkTools(root, session, modifiableFiles = @["note.txt"]))

  let prov = Scripted(options: defaultGenerationOptions())
  let agent = newAgent(provider = prov, tools = tools, session = session, storage = storage,
    config = cfg, executionMode = emReAct)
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
  doAssert agent.session.providerPosts.maxPosts == 6
  if progressive:
    doAssert prov.streamHits >= 1
  else:
    doAssert prov.streamHits == 0

  storage.close()
  # Second process: reopen durable state, reattach observation, perform an offline op.
  let childSrc = root / "reopen.nim"
  writeFile(childSrc, """
import std/[os, asyncdispatch, json]
import nimagent
proc main() =
  let storeRoot = paramStr(1)
  let note = paramStr(2)
  let storage = newFileStorageBackend(storeRoot, "rce-files")
  defer: storage.close()
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.maxProviderPosts = 6
  let agent = newAgent(offline = true, storage = storage, config = cfg)
  doAssert agent.session != nil
  doAssert agent.session.entries.len > 0
  doAssert readFile(note) == "beta" & "\n"
  doAssert agent.session.providerPosts != nil
  doAssert agent.session.providerPosts.maxPosts == 6
  var saw = 0
  let sub = agent.observe(proc(ev: JournalEvent) = inc saw)
  # Effective operation after reopen: emit a journal heartbeat via public observe path
  # and verify the file oracle still holds (no silent rewrite).
  discard agent.journal.emitEvent(jekPolicyDecision, runId = "reopen", message = "alive",
    attributes = %*{"phase": "reopen"})
  doAssert saw > 0
  doAssert readFile(note) == "beta" & "\n"
  sub.close()
  echo "file-reopen-ok"
main()
""")
  let childBin = root / "reopen"
  let srcPath = getEnv("NIMAGENT_SRC")
  let compileCmd =
    if srcPath.len > 0:
      "nim c -d:ssl --path:" & srcPath & " --hints:off -o:" & childBin & " " & childSrc
    else:
      "nim c -d:ssl --hints:off -o:" & childBin & " " & childSrc
  let (cout, ccode) = execCmdEx(compileCmd)
  doAssert ccode == 0, cout
  let (outp, code) = execCmdEx(childBin & " " & storeRoot & " " & (root / "note.txt"))
  doAssert code == 0, outp
  doAssert "file-reopen-ok" in outp
  after

proc main() =
  let a = runScenario(false)
  let b = runScenario(true)
  doAssert a == b
  doAssert a == "beta\n"
  echo "file_worker consumer OK"

when isMainModule:
  main()
