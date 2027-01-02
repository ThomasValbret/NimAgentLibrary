import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "none"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: false,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
let files = host["files"].to(seq[string])
let args = host["args"].to(seq[string])
let check = approvedCommand(host["command"].getStr, host["exe"].getStr, args)
let edit = projectEditModule(root, files, commands = @[check], strategy = esExact)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit, cognitionModule(amMeta)])
cfg.effortComponents = {ecReadHints, ecStagnationReport, ecAuthorityStop}
cfg.maxRepeatedReadTurns = 4
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false)
agent.replaceContext(newAutonomousContextStore(), cfg.maxContextTokens, reservedOutputTokens = 2048)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore(host["capture"].getStr)
agent.journal.attachExchangeCapture(captures)
setProviderExchangeCapture(proc(attemptId, requestBody, responseBody: string,
    httpCode: int, outcome: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), attemptId, requestBody,
    responseBody, httpCode, sessionId = providerCaptureSessionId(),
    outcome = (if outcome == ecoUnknown: "unknown" else: "sent")))
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
