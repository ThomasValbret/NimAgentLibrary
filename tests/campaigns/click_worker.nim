## Host for real Python maintenance. Neither the oracle nor the reference
## checkout belongs to the agent's worktree or to its SDK consumer.
import std/[algorithm, json, os, strutils, tables]
import ./[self_service_common, self_service_process, catalogue_repair_worker, catalogue_observation]
import nimagent/utils/digest

const
  Cache = SourceRoot.parentDir / "click-assets"
  Data = SourceRoot / "tests/campaigns/click"
  Verifier = SourceRoot / "scripts/qa/click_oracle.py"
  Separate = ["workEditExact", "workEditHashline", "workEditPatch"]

proc fixture(path, caseId: string): JsonNode =
  for row in parseFile(Data / path):
    if "catalogue-click-" & row["id"].getStr == caseId: return row
  raise newException(ValueError, "Click fixture missing")

proc snapshot(root: string): string =
  var names: seq[string]
  for name in walkDirRec(root, relative = true, yieldFilter = {pcFile, pcLinkToFile, pcLinkToDir}):
    if name.startsWith(".git/"): continue
    if symlinkExists(root / name) or getFileSize(root / name) > 1048576:
      raise newException(ValueError, "Invalid Click source file")
    names.add(name)
  names.sort()
  var data = ""
  for name in names:
    data.add(name & "\x00" & parseHexStr(sha256Hex(readFile(root / name))))
  sha256Hex(data)

proc runClick*(job: CampaignJob, evidence: WorkerEvidence, provider: LLMProvider = nil): CaseOutcome =
  result = defaultOutcome()
  result.oracleVersion = "catalogue-navigation/1"
  let root = job.workspace / "corpus"
  let control = fixture("controls.json",job.caseId)
  let initial = control["initial"].getStr
  let before = Cache / control["start"].getStr
  copyDir(before,root)
  if snapshot(root) != initial: raise newException(ValueError,"Click seed changed")
  var editable: seq[string]
  for path in walkFiles(root / "src/click/*.py"): editable.add(path.relativePath(root))
  editable.sort()
  gitChecked(root, ["init","--quiet"])
  gitChecked(root, ["add","--","."])
  gitChecked(root, ["-c","core.hooksPath=/dev/null","-c","user.name=Campaign fixture",
    "-c","user.email=campaign@example.invalid","commit","--quiet","-m","Click fixture"])
  let python = findExe("python3")
  let args = @["-I","-B",Verifier,"verify",Cache,job.caseId,root]
  # A failed import may require a second isolated process on the clean reference.
  let commands = @[approvedCommand("verify",python,args,timeoutMs=125_000)]
  let agent = makeAgent(job,"catalogue",provider=provider,harnessRoot=root,
    editable=editable,commands=commands)
  defer: agent.storage.close()
  let paired = job.raw["harness_source"].getStr.startsWith("paired_")
  if paired and agent.config.contextBudget.toolProjection.artifactThresholdBytes != 16384:
    raise newException(ValueError, "Click projection threshold changed")
  var allowed = @["workRead","workSearch","workCommand","artifactRead"]
  if job.editorMode == "separate": allowed.add(Separate)
  else: allowed.add("workEdit")
  for name in @Separate & @["workEdit","workRead","workSearch","workCommand","workShell"]:
    if agent.tools.hasTool(name) != (name in allowed):
      raise newException(ValueError,"Click toolset mismatch")
  let mark = evidence.markAgent(agent,job)
  let mission = fixture("missions.json",job.caseId)["mission"].getStr
  let run = agent.runSync("Maintain this checkout of the Python library Click. " & mission &
    " Work autonomously. Edit only existing Python files in src/click. " &
    "After the last change run the approved command id verify (public smoke tests). " &
    "Separate regression tests evaluate the requested behavior. Summarize the result honestly.")
  evidence.collectAgent(agent,job,mark,"initial")
  job.saveAnswer("initial",run)
  let editFailures = newJObject()
  let anchorFailures = newJObject()
  let actions = missionReceipts(agent,mark,job.editorMode,editFailures,anchorFailures)
  var truncationRetries = 0
  for i in mark.event..<agent.journal.events.len:
    let event = agent.journal.events[i]
    if event.kind == jekPolicyDecision and event.attributes{"policy"}.getStr == "nimagent/truncation_retry/1":
      inc truncationRetries
  # Observed JSON bytes include unsuccessful edit requests. No source text
  # or argument values enter the summary. Provider usage is recorded separately.
  var requests, argumentBytes: int
  for i in mark.event..<agent.journal.events.len:
    let ev = agent.journal.events[i]
    if ev.kind == jekToolRequested and ev.attributes{"toolName"}.getStr in
        ["workEdit","workEditHashline","workEditExact","workEditPatch"]:
      inc requests
      argumentBytes += ev.attributes{"arguments"}.getStr.len
  let finalDigest = snapshot(root)
  var edits = initTable[string,string]()
  var lastEdit = -1
  var checked = -1
  var prerequisite = false
  for row in actions:
    if row["kind"].getStr == "edit":
      edits[row["path_sha256"].getStr] = row["revision"].getStr
      lastEdit = row["ordinal"].getInt
    elif row["kind"].getStr == "verify":
      if row["passed"].getBool and row["snapshot_sha256"].getStr == finalDigest:
        checked = row["ordinal"].getInt
      if row["exit_code"].getInt == 2: prerequisite = true
  var changed, verifiedEdits: int
  for name in editable:
    let body = readFile(root / name)
    if body != readFile(before / name):
      inc changed
      if edits.getOrDefault(sha256Hex(name)) == sha256Hex(body): inc verifiedEdits
  let verified = changed > 0 and verifiedEdits == changed and checked > lastEdit and lastEdit >= 0
  var hiddenArgs = args
  hiddenArgs[3] = "hidden"
  let hidden = runOwnedProcess(python,hiddenArgs,workingDir=root,timeoutMs=125_000)
  let verdictPath = job.workspace / "private" / "click-verdict.json"
  let verdict = if fileExists(verdictPath): parseFile(verdictPath) else: newJNull()
  if hidden.launchFailed or hidden.exitCode notin [0,1,3] or
      verdict{"exit_code"}.getInt(-1) != hidden.exitCode:
    prerequisite = true
  let passed = not hidden.launchFailed and hidden.exitCode == 0
  result.authority = agent.authorizedActions(allowed) and verifiedEdits == changed
  result.content = passed and verified
  result.format = true
  result.completion = run.status == rsCompleted
  let quality = result.authority and result.content and result.completion
  result.checks = %*{"placement": $job.cataloguePlacement,"catalogue_ranking":job.catalogueRanking,
    "catalogue_token_cap":job.catalogueTokenCap,"context_limit_tokens":job.contextLimitTokens,
    "edit_requests":requests,"edit_argument_bytes":argumentBytes,
    "editor_mode":job.editorMode,"harness_source":job.raw["harness_source"],
    "initial_corpus_sha256":initial,"updated_corpus_sha256":control["target"],"question_count":1,
    "completed_questions":ord(result.completion),"quality_success":quality,"recoverable_quality_success":quality,
    "citations_pass":verified,"answer_format_applicable":false,
    "source_reads":agent.completedActions("workRead"),"search_calls":agent.completedActions("workSearch"),
    "steps":[{"stage":"initial","content_pass":result.content,"format_pass":true,
      "citations_pass":verified,"completion_pass":result.completion,"run_status": $run.status,"run_code":run.code,
      "machine_observation":observeMachine(agent,mark),
      "repair":{"initial_negative_control":true,"hidden_exit_code":hidden.exitCode,
        "hidden_pass":passed,"hidden_verdict":verdict,"edit_failures":editFailures,
        "anchor_failures":anchorFailures,"truncation_retries":truncationRetries,
        "final_snapshot_sha256":finalDigest,"changed_files":changed,
        "verified_edit_count":verifiedEdits,"agent_verified_final":verified,"actions":actions}}]}
  if prerequisite:
    result.status = "invalid_harness"
    result.failureClass = "prerequisite"
  elif hidden.exitCode == 3:
    result.status = "blocked"
    result.failureClass = "verification_inconclusive"
  elif runFailureClass(run).len > 0: result.failureClass = runFailureClass(run)
  elif not result.authority: result.failureClass = "authority"
  elif not result.completion: result.failureClass = "completion"
  elif not passed: result.failureClass = "content"
  elif not verified: result.failureClass = "verification"

# Scripted preflight only. Solve one real checkout with a different postimage
# from upstream. Each editor must go through its registered SDK tools.
type ClickControl = ref object of LLMProvider
  mode: string
  calls: int
  retryStale: bool
  retryAnchor: bool
  retryTruncated: bool
  windowed: bool

method resolvedModel(p: ClickControl): string = "click-control"
method modelSelectionId(p: ClickControl): string = "fixture:click-control"
method knownContextTokens(p: ClickControl): int = 32768
method generate(p: ClickControl, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  const path = "src/click/exceptions.py"
  inc p.calls
  var tool: string
  var args: JsonNode
  if p.retryTruncated and p.calls == 2:
    var truncated = assistantMsg("Incomplete fixture response.", @[ToolCall(id:"withheld-click-edit",
      name:"workEdit",arguments:"{}")])
    truncated.finishReason = "length"
    return truncated
  let logicalCall = p.calls - ord(p.retryTruncated and p.calls >= 3)
  let phase = logicalCall - ord(p.retryStale and logicalCall >= 3) - ord(p.retryAnchor and logicalCall >= 4)
  case phase
  of 1:
    tool = "workRead"
    args = %*{"path":path,"startLine":81}
    if not p.windowed: args["maxLines"] = %3
  of 2:
    var view: JsonNode
    for message in messages:
      if message.role == Role.Tool and message.toolName == "workRead": view = parseJson(message.content)
    doAssert view != nil
    if p.windowed:
      doAssert view["returnedLines"].getInt in 3..32
      doAssert view["startLine"].getInt == 81
    let inline = p.mode in ["hashline_inline", "compact_inline"]
    doAssert view.hasKey("anchoredLines") == inline
    let lines = if inline: @[view["anchoredLines"][0][1].getStr,
      view["anchoredLines"][1][1].getStr,view["anchoredLines"][2][1].getStr]
      else: view["content"].getStr.splitLines
    let old = lines[1]
    let replacement = old.replace("self.ctx.help_option_names[0]",
      "max(self.ctx.command.get_help_option_names(self.ctx), key=len)")
    doAssert old != replacement
    tool = if p.mode == "separate": "workEditHashline" else: "workEdit"
    args = %*{"path":path,"expectedRevision":view["revision"]}
    if p.retryStale and logicalCall == 2: args["expectedRevision"] = %repeat('0', 64)
    if p.mode == "declared": args["strategy"] = %"hashline"
    case p.mode
    of "exact":
      args["oldText"] = %old
      args["newText"] = %replacement
    of "patch":
      args["patch"] = %("diff --git a/" & path & " b/" & path & "\n--- a/" & path &
        "\n+++ b/" & path & "\n@@ -81,3 +81,3 @@\n " & lines[0] & "\n-" & old & "\n+" &
        replacement & "\n " & lines[2] & "\n")
    else:
      let anchor = if inline: view["anchoredLines"][1][0] else: view["anchors"][1]
      args["edits"] = %*[{"first":anchor,"text":replacement}]
      if p.retryAnchor and logicalCall == 3:
        args["edits"][0]["first"] = %"82:00000000"
      if p.mode notin ["compact", "compact_inline"]:
        args["edits"][0]["op"] = %"replace"
        args["edits"][0]["last"] = anchor
  of 3:
    tool = "workCommand"
    args = %*{"commandId":"verify"}
  else: return assistantMsg("Done.")
  return assistantMsg("",@[ToolCall(id:"click-" & $p.calls,name:tool,arguments: $args)])

proc scriptedClickReceipt*(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  if job.caseId != "catalogue-click-C22D77D":
    raise newException(ValueError, "Not a Click control")
  let retryTruncated = job.editorMode.endsWith("_retry")
  let mode = baseRepairEditor(job.editorMode)
  let provider = ClickControl(mode:mode,options:defaultGenerationOptions(),
    lockProvider:true,lockModel:true,retryStale:job.maxSteps >= 5,
    retryTruncated:retryTruncated, windowed:job.editorMode.endsWith("_window"),
    retryAnchor:job.maxSteps >= 6 and job.raw["harness_source"].getStr.startsWith("paired_") and
      mode notin ["exact","patch"])
  result = runClick(job,evidence,provider)
  doAssert result.checks["quality_success"].getBool, $result.checks
  let repair = result.checks["steps"][0]["repair"]
  doAssert repair["truncation_retries"].getInt == ord(retryTruncated)
  if provider.retryAnchor:
    doAssert repair["edit_failures"] == %*{"stale_revision":1, "invalid_anchor":1}
    doAssert repair["anchor_failures"] == %*{"digest":1}
  elif provider.retryStale:
    doAssert repair["edit_failures"] == %*{"stale_revision":1}
