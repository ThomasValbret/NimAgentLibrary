import nimagent

let h = parseJson(stdin.readLine()).to(tuple[
  url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOpenAIProvider(h.ticket, h.model, h.url & "/v1", lockProvider = true, lockModel = true)
model.options = GenerationOptions(reasoningEffort: "none", useMaxCompletionTokens: true, maxRetries: 0)
let check = approvedCommand("test", h.exe, h.args)

var cfg = roleConfig(role = coder, modules = [
  documentaryModule(h.docs, "/tmp/index", separateSearch = true),
  projectSearchModule("."),
  projectEditModule(".", h.files, commands = @[check])
])
cfg.maxSteps = 26
let agent = newAgent(provider = model, config = cfg)

agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
