import nimagent

let h = parseJson(stdin.readLine()).to(tuple[
  url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, temperature = 0.2,
  numCtx = 131072, lockProvider = true, lockModel = true)
let check = approvedCommand("test", h.exe, h.args)

let limits = AgentConfig(maxSteps: 26, maxRepeatedReadTurns: 4, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements", effortComponents: {ecReadHints, ecStagnationReport, ecAuthorityStop})
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."),
  projectEditModule(".", h.files, commands = @[check]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))
])
let agent = newAgent(provider = model, config = cfg, security = false)

agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
