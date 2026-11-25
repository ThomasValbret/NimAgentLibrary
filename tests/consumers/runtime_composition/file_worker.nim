## Consommateur 2 — travail sur fichiers avec contrôles communs et observation.
## Oracle indépendant: octets du fichier + réouverture du stockage durable.
import std/[asyncdispatch, json, os, osproc, strutils]
import nimagent
import nimagent/worktools

type Scripted = ref object of LLMProvider
  i: int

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

proc git(root, args: string) =
  let p = startProcess(command = "git", workingDir = root, args = args.splitWhitespace(),
    options = {poUsePath, poStdErrToStdOut})
  discard waitForExit(p)
  close(p)

proc main() =
  let root = getTempDir() / "nimagent-rce-file-worker"
  let storeRoot = getTempDir() / "nimagent-rce-file-worker-store"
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
  # Stockage hors worktree: sinon invalid_worktree_state (fichiers non suivis).
  let storage = newFileStorageBackend(storeRoot, "rce-files")
  let session = newSession(storage = storage)
  let tools = newToolRegistry()
  tools.registerAll(newWorkTools(root, session, modifiableFiles = @["note.txt"]))

  let prov = Scripted(options: defaultGenerationOptions())
  let agent = newAgent(provider = prov, tools = tools, session = session, storage = storage,
    config = cfg, executionMode = emReAct)
  var kinds: seq[string]
  var editOk = false
  agent.observe(proc(ev: JournalEvent) =
    kinds.add($ev.kind)
    if ev.kind == jekToolCompleted and ev.attributes.hasKey("toolName") and
        ev.attributes["toolName"].getStr() == WorkEditToolName:
      editOk = true
  )
  let before = readFile(root / "note.txt")
  let r = agent.runSync("replace alpha with beta")
  for entry in session.entries:
    if entry.message.role == Role.Tool and entry.message.toolName == WorkEditToolName:
      let body = parseJson(entry.message.content)
      doAssert body{"status"}.getStr() == "ok", $body
      doAssert body{"applied"}.getBool(), $body
  doAssert r.status == rsCompleted, $r
  let after = readFile(root / "note.txt")
  doAssert before == "alpha\n"
  doAssert after == "beta\n", after
  doAssert editOk
  doAssert "jekToolCompleted" in kinds

  # Réouverture: budgets/session durables + fichier effectivement modifié.
  storage.close()
  let storage2 = newFileStorageBackend(storeRoot, "rce-files")
  defer: storage2.close()
  let agent2 = newAgent(offline = true, storage = storage2, config = cfg)
  doAssert agent2.session != nil
  doAssert agent2.session.entries.len > 0
  doAssert readFile(root / "note.txt") == "beta\n"
  echo "file_worker consumer OK"

when isMainModule:
  main()
