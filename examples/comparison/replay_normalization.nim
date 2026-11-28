## A private input document on stdin, a single recorded proposal, a fresh SDK trial.
import std/[os, strutils, json, asyncdispatch]
import nimagent
import nimagent/lab/comparison
import nimagent/normalization/normalizer
import nimagent/tools/work_tools
import nimagent/utils/digest

type Recorded = ref object of LLMProvider
  turn: Message
  count: int

method generate(p:Recorded, messages:seq[Message], toolsSchema:JsonNode,
                forceJson:bool, requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.count
  if p.count == 1: return p.turn
  raise newException(ValueError,"End of isolated recorded proposal")

proc replay(job:JsonNode, seed, output:string, enabled:bool):JsonNode =
  let provider = Recorded(turn:messageFromJson(job["turn"]))
  let comparison = newComparison(seed,job["objective"].getStr,@["settings.ini"],
    proc():LLMProvider = provider,maxSteps=1,maxSends=1,maxPosts=1,maxToolCalls=1)
  let trial = comparison.prepareTrial(parseEnum[EditStrategy]("es" & job["strategy"].getStr),output,candidateWorkspace=true)
  defer: trial.close()
  let file = trial.workspace / "settings.ini"
  doAssert trial.baseCommit == job["base"].getStr
  doAssert sha256Hex(readFile(file)) == job["before"].getStr
  if enabled: trial.agent.enableNormalization()
  let report = trial.runTrial(proc(root:string):bool =
    sha256Hex(readFile(root / "settings.ini")) == job["after"].getStr)
  if provider.count != 1: raise newException(ValueError,"Recorded turn did not reach the runtime")
  var formatValid, applicable = newJNull()
  var repaired = false
  var validation, code:string
  var applied = false
  let recovered = recoverJournal(trial.agent.session.sessionId, trial.agent.session.storage)
  var requested, started, terminal = 0
  var editAction = ""
  for e in recovered.events:
    if e.attributes{"toolName"}.getStr == WorkEditToolName:
      case e.kind
      of jekToolRequested:
        inc requested
        editAction = e.actionId
      of jekToolStarted:
        doAssert e.actionId == editAction
        inc started
      of jekToolCompleted, jekToolDenied, jekToolFailed:
        doAssert e.actionId == editAction
        inc terminal
      else: discard
    if e.kind == jekPolicyDecision and e.attributes{"status"}.getStr == "pending_patch_validation":
      repaired = true
    if e.kind == jekToolCompleted:
      validation = e.attributes{"normalizedPatch","validation"}.getStr
  let saved = recoverSession(trial.agent.session.storage, trial.agent.session.sessionId)
  var toolResults = 0
  for e in saved.entries:
    if e.message.role == Role.Tool and e.message.toolName == WorkEditToolName:
      inc toolResults
      doAssert e.message.toolCallId == provider.turn.toolCalls[0].id
      try:
        let r = parseJson(e.message.content)
        code = r{"code"}.getStr(r{"status"}.getStr)
        applied = r{"applied"}.getBool
        if r.hasKey("formatValid"): formatValid = r["formatValid"]
        if r.hasKey("applicable"): applicable = r["applicable"]
      except ValueError:
        code = "dispatch_refused"
  if recovered.indeterminateActions.len == 0:
    doAssert requested == terminal and terminal == toolResults and requested == report["editRequests"].getInt
  if recovered.indeterminateActions.len > 0: code = "indeterminate"
  result = %*{"repairProposed":repaired,"validatorStatus":validation,"toolCode":code,"applied":applied,
    "started":started,"terminalEvents":terminal,"runStatus":report["execution"]["runStatus"],
    "formatValid":formatValid,"applicable":applicable,"exact":report["verified"],"editRequests":report["editRequests"],"final":sha256Hex(readFile(file)),
    "cpuSeconds":report["processCpuSeconds"],"elapsedNs":report["elapsedNs"],
    "estimatedPromptTokens":report["estimatedPromptTokensByInference"],
    "messageBytes":report["messageContentBytesByInference"],"realPosts":trial.agent.session.providerPosts.reservedCount}
when isMainModule:
  if paramCount() != 3: quit("replay_normalization SEED PRIVATE_TRIAL_DIR original|normalized",64)
  if paramStr(3) notin ["original","normalized"]: quit(64)
  echo replay(parseJson(stdin.readAll()),paramStr(1),paramStr(2),paramStr(3) == "normalized")
