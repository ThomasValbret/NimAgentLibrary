## Single-use consumer. Each invocation constructs an empty session in prepareTrial.
import std/[json, os, options, strutils, times]
import nimagent
import nimagent/lab/comparison
import nimagent/tools/work_tools
import nimagent/providers/ollama
import nimagent/workspace/fingerprint

if paramCount() != 4: quit("Use ten_edits.py", 64)
let configFile = paramStr(1)
let dir = paramStr(2)
let strategy = parseEnum[EditStrategy]("es" & paramStr(3))
let billingScript = paramStr(4)
let cfg = parseFile(configFile)
let job = parseFile(dir / "job.json")
let model = cfg["model"].getStr
let local = model in ["qwen2.5-coder:7b","gemma4:e2b","qwen3.5:4b","ministral-3:3b-instruct-2512-q4_K_M"]
if not local and model notin ["gpt-4.1-2025-04-14","gpt-5.6-luna"]: quit("Unknown model", 64)
let secret = stdin.readAll().strip()
if local != (secret.len == 0): quit("Invalid provider credential selection", 64)
let factory: ProviderFactory = proc(): LLMProvider =
  if local:
    let p = newOllamaProvider(baseUrl="http://127.0.0.1:11434", model=model, temperature=0,
      numCtx=4096, lockProvider=true, lockModel=true)
    if model in ["gemma4:e2b","qwen3.5:4b"]: p.options.reasoningEffort = "none"
    p.numThreads = cfg{"localThreads"}.getInt(1)
    if p.numThreads notin 1..6: raise newException(ValueError, "Invalid CPU allowance")
    p.maxRetries = 0
    p.options.maxRetries = 0
    p.options.maxTokens = some(768)
    p.options.timeoutMs = 900_000
    return p
  let p = newOpenAIProvider(apiKey=secret, model=model, baseUrl="https://api.openai.com/v1",
    lockProvider=true, lockModel=true)
  p.standardServiceTier = true
  p.options.maxRetries = 0
  p.options.maxTokens = some(768)
  p.options.useMaxCompletionTokens = true
  p.options.timeoutMs = 90_000
  if model == "gpt-5.6-luna": p.options.reasoningEffort = "none"
  p.chatAccounting = proc(id: string, request, response: JsonNode) =
    if ($request).len > 24576 or request{"model"}.getStr != model or
        request{"service_tier"}.getStr != "default" or request{"max_completion_tokens"}.getInt != 768:
      raise newException(ValueError, "Request outside the bounded text envelope")
    var entry = %*{"id":id,"trial":dir.lastPathPart & "/" & $strategy,"phase":"reserve"}
    if response != nil:
      entry["phase"] = %"settle"
      entry["model"] = %response{"model"}.getStr
      entry["tier"] = %response{"service_tier"}.getStr
      entry["responseId"] = %response{"id"}.getStr
      entry["usage"] = if response{"usage"} == nil: newJNull() else: response["usage"]
    let op = runSubprocessArgv("python3", [billingScript,configFile],stdinData = $entry,timeoutMs=60_000)
    if op.exitCode != 0 or op.timedOut or op.launchFailed:
      raise newException(ValueError, "Campaign budget refused request or settlement")
  p

let plan = newComparison(dir / "seed",job["objective"].getStr,@["settings.ini"],provider=factory,
  maxSteps=6,maxSends=6,maxPosts=6,maxToolCalls=12)
var limits = defaultWorkToolLimits()
limits.enrichedFeedback = true
let trial = plan.prepareTrial(strategy,dir,limits,candidateWorkspace=true)
try:
  let initialEntries = trial.agent.session.entries.len
  doAssert initialEntries == 0 and trial.baseCommit == job["base"].getStr
  doAssert sha256Hex(readFile(trial.workspace / "settings.ini")) == job["before"].getStr
  let row = trial.runTrial(proc(workspace: string): bool =
    let path = workspace / "settings.ini"
    fileExists(path) and not symlinkExists(path) and sha256Hex(readFile(path)) == job["after"].getStr)
  row["initialHistoryEntries"] = %initialEntries
  row["workspace"] = %trial.workspace
  row["timeUnix"] = %getTime().toUnix()
  writeFile(dir / (paramStr(3) & ".json"), row.pretty)
finally:
  trial.close()
