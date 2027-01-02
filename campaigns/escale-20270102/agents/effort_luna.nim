import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOpenAIProvider(h.ticket, h.model, h.url & "/v1", lockProvider = true, lockModel = true)
model.standardServiceTier = true
model.options = GenerationOptions(reasoningEffort: "none", useMaxCompletionTokens: true,
  maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements", effortComponents: {ecReadHints})
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
