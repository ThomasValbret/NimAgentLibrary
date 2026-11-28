## Run against the loopback fixture in tests/provider_attempt_receipts.py.
import std/[json, os]
import nimagent
import nimagent/runtime/inference_receipts

let mode = paramStr(2)
let store = newFileStorageBackend(paramStr(3), mode)
let p = newOpenAIProvider(model="fixture", baseUrl=paramStr(1), apiKey="fixture", lockModel=true)
p.options.timeoutMs = if mode == "slow": 300 else: 3000
p.options.maxRetries = if mode == "retry": 1 else: 0
let agent = buildAgent("catalog", AgentOptions(provider:p, storage:store, executionMode:emDirect,
  config:AgentConfig(maxProviderSends:(if mode == "inference-limit": 1 else: 0),
    maxProviderPosts:(if mode == "refusal": 1 else: 3), enableTracing:false)))
agent.recordProviderAttempts = true
if mode == "compact":
  for i in 1..3:
    discard agent.session.appendMessage(userMsg("Record " & $i))
    discard agent.session.appendMessage(assistantMsg("Indexed " & $i))
  waitFor agent.compactContext(force=true)
  doAssert agent.session.summaries.len == 1
else:
  var stream: StreamCallback
  if mode == "stream":
    stream = proc(chunk: string): Future[void] {.async.} = discard
  let outcome = waitFor agent.runResult("summarize " & mode, onChunk=stream)
  if mode == "slow": doAssert outcome.status == rsFailed
  else: doAssert outcome.status == rsCompleted and outcome.text == "indexed"
  if mode in ["refusal", "inference-limit"]:
    let over = waitFor agent.runResult("over")
    doAssert over.status == rsSuspended and over.code == RunCodeProviderSendExhausted
let rows = agent.journal.providerAttemptReceipts()
doAssert rows.len > 0 and rows == agent.journal.providerAttemptReceipts()
doAssert rows == recoverJournal(mode, store).providerAttemptReceipts()
echo $(%*{"rows":rows, "reserved":agent.session.providerPosts.reservedCount()})
store.close()
