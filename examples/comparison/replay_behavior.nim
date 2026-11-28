## Real recorded assistant turns, fake transport, original tools, fresh checkout for each arm.
import std/[os, json, strutils, asyncdispatch]
import nimagent
import nimagent/lab/comparison
import nimagent/adaptation/editing
import nimagent/utils/digest

type Recording = ref object of LLMProvider
  turns: seq[Message]
  consumed: int
  exhausted: bool

method generate(p: Recording, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  if p.consumed >= p.turns.len:
    p.exhausted = true
    raise newException(ValueError, "No recorded response to this decision")
  result = p.turns[p.consumed]
  inc p.consumed
  result.usage = TokenUsage() # Recorded usage does not measure a replay.

proc replay(row: JsonNode, jobDir, root: string, mode: PolicyMode, minimal: bool): JsonNode =
  let id = row["session"].getStr
  let raw = readFile(jobDir / id / "storage" / id / "records.jsonl")
  doAssert sha256Hex(raw) == row["journalSha256"].getStr
  let strategy = parseEnum[EditStrategy]("es" & row["strategy"].getStr)
  let job = parseFile(jobDir / "job.json")
  var provider = Recording(options: defaultGenerationOptions())
  var finish = ""
  for line in raw.splitLines:
    if line.len == 0: continue
    let r = parseJson(line)
    let body = r["payload"]
    if body{"kind"}.getStr == "jekInferenceCompleted":
      finish = body{"attributes","finishReason"}.getStr
    if r["kind"].getStr == "srkEntry" and body{"message","role"}.getStr == "Assistant":
      var turn = messageFromJson(body["message"])
      turn.finishReason = finish
      provider.turns.add(turn)
  let comp = newComparison(jobDir / "seed", job["objective"].getStr, @["settings.ini"],
    provider = proc(): LLMProvider = provider, maxSteps=6, maxSends=6, maxPosts=6, maxToolCalls=12)
  var limits = defaultWorkToolLimits()
  limits.enrichedFeedback = true
  let trial = comp.prepareTrial(strategy, root, limits, candidateWorkspace=true)
  defer: trial.close()
  doAssert trial.baseCommit == row["base"].getStr
  doAssert sha256Hex(readFile(trial.workspace / "settings.ini")) == job["before"].getStr
  if mode != pmFixed:
    let task = observeEditTask(readFile(trial.workspace / "settings.ini"))
    # Recorded arguments can only be replayed against their original edit contract.
    trial.agent.configureEditing(trial.editor, AdaptivePolicy(mode: mode, minimalFeedback:minimal,
      overrideTechnique: row["strategy"].getStr.toLowerAscii()),task)
  let report = trial.runTrial(proc(workspace: string): bool =
    sha256Hex(readFile(workspace / "settings.ini")) == job["after"].getStr)
  let finalDigest = sha256Hex(readFile(trial.workspace / "settings.ini"))
  result = %*{"trial":id, "mode": $mode,"policy":AdaptationVersion,"turns":provider.consumed,
    "events":report["events"],"edits":report["editRequests"],"verified":report["verified"],
    "execution":report["execution"],"cpuSeconds":report["processCpuSeconds"],"ns":report["elapsedNs"],
    "estimatedPromptTokens":report["estimatedPromptTokensByInference"],
    "messageBytes":report["messageContentBytesByInference"],"schemaBytes":report["schemaBytesByInference"],"finalMatchesHistory":finalDigest == row["finalSha256"].getStr,
    "realPosts":0,"counterfactualModelOutcome":newJNull()}
  var hints = newJArray()
  for event in trial.agent.journal.events:
    if event.kind == jekPolicyDecision and event.attributes{"feedbackBytes"}.getInt > 0:
      hints.add(%*{"code":event.attributes{"code"},"bytes":event.attributes{"feedbackBytes"}})
  result["feedback"] = hints
  if provider.exhausted:
    result["replayBoundary"] = %(if row["events"]{"jekInferenceFailed"}.getInt > 0:
      "historical_inference_failure" else: "no_recorded_continuation")
  if mode == pmFixed and not result["finalMatchesHistory"].getBool:
    raise newException(ValueError, "Fixed replay diverged from historical file " & id)

when isMainModule:
  if paramCount() notin [4,5] or (paramCount() == 5 and paramStr(5) != "--minimal-feedback"): quit("replay_behavior historical-root audit.jsonl fresh-output-dir mode",64)
  let root = paramStr(3)
  if dirExists(root): quit("Require a new output directory",64)
  createDir(root)
  var output = open(root / "replay.jsonl", fmWrite)
  let mode = parseEnum[PolicyMode](paramStr(4))
  for rowText in lines(paramStr(2)):
    let row = parseJson(rowText)
    var found = false
    for jobDir in walkPattern(paramStr(1) / "*" / row["task"].getStr):
      if dirExists(jobDir / row["session"].getStr):
        output.writeLine($replay(row,jobDir,root,mode,paramCount() == 5))
        output.flushFile()
        found = true
        break
    if not found: quit("Missing trial " & row["session"].getStr, 1)
  output.close()
