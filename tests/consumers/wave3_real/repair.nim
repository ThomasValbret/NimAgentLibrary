include common
import nimagent/tools/work_tools
block:
  # Resolve the campaign provider first so an API campaign without credentials
  # fails before local worktree setup and never falls back to a local model.
  let campaignProvider = provider()
  let backend = newFileStorageBackend(root.parentDir / (root.extractFilename & "-session"), "repair", syncPolicy = sspFsync)
  defer: backend.close()
  let session = newSession(storage = backend, sessionId = "repair")
  let sources = newAutonomousContextStore(backend, session.sessionId)
  discard sources.putContextSource("README.md", readFile(root / "README.md"))
  let allowed = getEnv("WAVE3_EDIT_FILE")
  var tools = newWorkTools(root, session, modifiableFiles = @[allowed],
    stateDir = root.parentDir / (root.extractFilename & "-work-state"),
    commands = @[approvedCommand("verify", "python3", @[getEnv("WAVE3_VERIFIER"), "verify-a", "--case", getEnv("WAVE3_CASE"), "--root", root], timeoutMs = 10000)])
  # Only a successful PUBLIC reader's returned bytes enter the existing context store.
  for idx in 0 ..< tools.len:
    if tools[idx].name == WorkReadToolName:
      let readAction = tools[idx].action
      tools[idx].action = proc(args: JsonNode): Future[string] {.async.} =
        let raw = await readAction(args)
        let observed = parseJson(raw)
        if observed{"status"}.getStr() == "ok" and not observed{"truncated"}.getBool():
          discard sources.putContextSource(observed["path"].getStr(), observed["content"].getStr())
        return raw
  let agent = newAgent(provider = campaignProvider, session = session, storage = backend, tools = tools,
    config = AgentConfig(enableTracing: false, maxContextTokens: 8192, maxSteps: 9, maxProviderSends: 8, maxProviderPosts: 8))
  agent.useContext(sources, 8192, 768)
  let prompt = readFile(root / "request.txt") & "\nUse public workSearch/workRead to locate and inspect the relevant source. The approved verification commandId is verify. Edit only after reading its current revision: copy that exact expectedRevision into workEdit. Use oldText and newText for one literal replacement. After editing, run workCommand verify and give a factual report tied to its actual result. Do not invent a tool result."
  save(output(agent, agent.runSync(prompt)))
