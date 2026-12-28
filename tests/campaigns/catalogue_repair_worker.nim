## Tester-owned corpus, mission and independent observer. The agent itself uses
## only the ordinary SDK workspace/work modules and selected cognitive profile.
import std/[json, options, os, strutils, tables, tempfiles]
import ./self_service_common
import ./self_service_process
import ./catalogue_observation
import ./editor_harnesses/registry
import ../../examples/harnesses/code_work
import nimagent/workspace/fingerprint
import nimagent/utils/digest
import nimagent/validation/strict_json

const ObjectiveRepairCases = ["catalogue-code-repair-contract", "catalogue-code-repair-contract-clamp"]
const RepairCases* = @["catalogue-code-repair", "catalogue-code-repair-clamp",
  "catalogue-code-repair-contract", "catalogue-code-repair-contract-clamp"] & @MultiRepairCases
const Subjects = ["amber", "birch", "cobalt", "dune", "elm", "frost",
  "garnet", "harbor", "iris", "juniper", "kite", "linden"]

proc repairTargets(caseId: string, repetition: int): seq[int] =
  if caseId in MultiRepairCases: return multiRepairTargets(caseId,repetition)
  for slot in [7,2]: result.add((slot + 5*((repetition-1) mod Subjects.len)) mod Subjects.len)

proc repairName(caseId:string,index,repetition: int): string =
  if caseId in MultiRepairCases: return multiRepairName(caseId,index,repetition)
  let multiplier = if repetition mod 2 == 1: 7 else: 13
  "record_" & align($((multiplier*index + 17*(repetition-1)) mod 60),2,'0') & ".nim"

proc repairCoefficients(i,r: int): tuple[factor,offset,cap:int] =
  (2+(i+r) mod 7,1+(i*3+r) mod 13,30+(i*7+r) mod 41)

proc repairFixture(caseId: string, repetition: int, fixed = false): seq[tuple[name,body:string]] =
  if caseId in MultiRepairCases: return multiRepairFixture(caseId,repetition,fixed)
  let clamped = caseId.endsWith("-clamp")
  for i, subject in Subjects:
    var (factor,offset,cap) = repairCoefficients(i,repetition)
    if not fixed and i in repairTargets(caseId,repetition):
      inc factor
      if clamped: cap += 3
      else: offset += 2
    var expr = "quantity * " & $factor & " + " & $offset
    if clamped: expr = "min(" & expr & ", " & $cap & ")"
    result.add((repairName(caseId,i,repetition),"proc " & subject &
      "Dispatch*(quantity: int): int =\n  result = " & expr & "\n"))
  for i in 0..<48:
    result.add((repairName(caseId,i+Subjects.len,repetition),"proc warehouseInventory" &
      align($i,2,'0') & "*(): int =\n  result = " & $i & "\n"))
  var rules = "Dispatch policy (quantity is a nonnegative integer).\n"
  for i, subject in Subjects:
    let (factor,offset,cap) = repairCoefficients(i,repetition)
    rules.add(subject & ": multiply by " & $factor & ", then add " & $offset &
      (if clamped: ", capped at " & $cap & ".\n" else: ".\n"))
  result.add(("policy.txt",rules))
  if caseId in ObjectiveRepairCases:
    var checks = ""
    for i, subject in Subjects:
      let (factor,offset,cap) = repairCoefficients(i,repetition)
      let value = 3 * factor + offset
      let expected = if clamped: min(value,cap) else: value
      checks.add("proc check" & subject.capitalizeAscii & "Dispatch*(actual: int): bool =\n  result = actual == " &
        $expected & "\n")
    result.add(("test_dispatch_contracts.nim",checks))

proc repairDigest*(caseId: string, repetition: int, fixed = false): string =
  var data = ""
  for row in repairFixture(caseId,repetition,fixed): data.add(row.name & "\n" & row.body)
  sha256Hex(data)

proc observedDigest(root: string, rows: seq[tuple[name,body:string]]): string =
  var data = ""
  for row in rows:
    let path = root / row.name
    if not fileExists(path) or symlinkExists(path) or getFileSize(path) > 4096: return ""
    data.add(row.name & "\n" & readFile(path))
  sha256Hex(data)

proc gitChecked*(root: string, args: openArray[string]) =
  let response = runGit(root,args)
  if response.launchFailed or response.timedOut or response.exitCode != 0:
    raise newException(IOError,"Cannot prepare private repair fixture repository")

proc baseRepairEditor*(mode: string): string =
  ## Experiment suffixes describe the harness, not a native edit strategy.
  for suffix in ["_retry", "_reserve", "_window"]:
    if mode.endsWith(suffix): return mode[0 ..< mode.len - suffix.len]
  mode

proc missionReceipts*(agent: Agent, mark: AgentMark, editorMode = "",
    editFailures: JsonNode = nil, anchorFailures: JsonNode = nil): JsonNode =
  ## Join settled event, durable action, and actual committed tool message.
  ## The model cannot claim to have called tests by writing a final assertion.
  result = newJArray()
  var inference = 0
  for i in mark.event..<agent.journal.events.len:
    let ev = agent.journal.events[i]
    if ev.kind == jekInferenceStarted: inc inference
    if ev.kind != jekToolCompleted or not agent.journal.actions.hasKey(ev.actionId): continue
    let action = agent.journal.actions[ev.actionId]
    if action.toolName notin ["workRead","workEdit","workEditExact","workEditHashline","workEditPatch","workCommand"] or action.state != asCompleted or
        action.runId != ev.runId or action.sessionId != agent.session.sessionId: continue
    for entry in agent.session.entries:
      if entry.actionId != ev.actionId or entry.runId != ev.runId or
          entry.message.role != Role.Tool or entry.message.toolName != action.toolName or
          entry.message.toolCallId != action.toolCallId or action.artifactId != entry.artifactId: continue
      try:
        let reply = parseStrictObject(agent.session.getFullEntryContent(entry))
        if action.toolName == "workRead" and reply{"status"}.getStr == "ok" and
            reply{"returnedLines"}.getInt > 0:
          let first = reply["startLine"].getInt
          let count = reply["returnedLines"].getInt
          result.add(%*{"kind":"read","ordinal":i-mark.event,"inference":inference,
            "action_id":ev.actionId,"path_sha256":sha256Hex(reply{"path"}.getStr),
            "revision":reply{"revision"}.getStr,"start_line":first,"end_line":first+count-1})
          if editorMode.len > 0:
            let paired = reply.hasKey("anchoredLines")
            result[result.len-1]["anchor_count"] = %(if paired: reply["anchoredLines"].len
              elif reply.hasKey("anchors"): reply["anchors"].len else: 0)
            if editFailures != nil:
              result[result.len-1]["paired_anchors"] = %paired
              result[result.len-1]["externalized"] = %(entry.artifactId.len > 0)
        elif action.toolName.startsWith("workEdit") and reply{"status"}.getStr == "ok" and reply{"applied"}.getBool:
          result.add(%*{"kind":"edit", "ordinal":i-mark.event, "inference":inference,
            "action_id":ev.actionId,"path_sha256":sha256Hex(reply{"path"}.getStr),
            "revision":reply{"revision"}.getStr})
          if editorMode.len > 0:
            let base = baseRepairEditor(editorMode)
            let strategy = if base in ["compact","compact_inline","hashline_inline"]: "hashline"
              elif base == "separate": action.toolName["workEdit".len..^1].toLowerAscii
              else: reply{"strategy"}.getStr(base)
            result[result.len-1]["strategy"] = %strategy
        elif action.toolName.startsWith("workEdit") and editFailures != nil:
          # Only committed tool results. Contract denials are journal events,
          # and rejected writes must never enter the successful action chain.
          let reason = reply{"code"}.getStr
          if reason == "invalid_anchor" and anchorFailures != nil:
            let detail = reply{"anchorReason"}.getStr
            let kind = if detail in ["syntax", "outside_file", "digest", "order",
                "insertion_range", "operation"]: detail else: "unknown"
            anchorFailures[kind] = %(anchorFailures{kind}.getInt + 1)
          let key = if reason in ["stale_revision", "invalid_anchor", "ambiguous_edit",
              "invalid_strategy_fields", "patch_unapplicable", "unproven_patch_target",
              "read_only_path", "limit_or_text_profile", "edit_limit", "edit_refused",
              "apply_failed", "invalid_worktree_state", "worktree_locked",
              "missing_trailing_newline", "missing_git_diff_header", "missing_unified_file_headers",
              "hunk_line_count_mismatch", "malformed_hunk_header", "missing_hunks", "empty_patch",
              "invalid_hunk_line_prefix", "empty_unprefixed_hunk_line", "unknown_diff_metadata",
              "header_path_mismatch", "path_outside_mandate"]: reason else: "other"
          editFailures[key] = %(editFailures{key}.getInt + 1)
        elif action.toolName == "workCommand" and reply{"commandId"}.getStr == "verify":
          let stdout = reply{"stdout"}.getStr.strip
          let passed = reply{"status"}.getStr == "ok" and reply{"exitCode"}.getInt(-1) == 0 and
            stdout.startsWith("PASS ") and stdout.len == 69
          result.add(%*{"kind":"verify","ordinal":i-mark.event,"inference":inference,
            "action_id":ev.actionId,"passed":passed,
            "exit_code":reply{"exitCode"}.getInt(-1),"command_status":reply{"status"}.getStr,
            "snapshot_sha256":(if passed: stdout[5..^1] else: "")})
      except CatchableError: discard
      break

proc runRepair*(job: CampaignJob, evidence: WorkerEvidence, provider: LLMProvider = nil): CaseOutcome =
  result = defaultOutcome()
  result.oracleVersion = "catalogue-navigation/1"
  let root = job.workspace / "corpus"
  let rows = repairFixture(job.caseId,job.repetition)
  let fixed = repairFixture(job.caseId,job.repetition,true)
  let targetIndices = repairTargets(job.caseId,job.repetition)
  var editable, names, subjects: seq[string]
  for i in targetIndices:
    editable.add(repairName(job.caseId,i,job.repetition))
    subjects.add(Subjects[i])
  createDir(root)
  for row in rows:
    writeFile(root / row.name,row.body)
    names.add(row.name)
  gitChecked(root,["init","--quiet"])
  gitChecked(root,@["add","--"] & names)
  gitChecked(root,["-c","core.hooksPath=/dev/null","-c","user.name=Campaign fixture",
    "-c","user.email=campaign@example.invalid","commit","--quiet","-m","Frozen repair corpus"])
  let nim = findExe("nim")
  let python = findExe("python3")
  let verifier = SourceRoot / "scripts/qa/catalogue_repair_verify.py"
  var args = @["-B",verifier,"--root",root,"--case",job.caseId,"--repetition",$job.repetition,"--nim",nim]
  let initial = repairDigest(job.caseId,job.repetition)
  let expected = repairDigest(job.caseId,job.repetition,true)
  if observedDigest(root,rows) != initial or nim.len == 0 or python.len == 0 or
      not fileExists(verifier):
    raise newException(ValueError,"Repair fixture/toolchain prerequisite")
  if job.caseId == "catalogue-code-repair-rust-affine":
    # Resolve rustup on the trusted host before workspace isolation. Pass only
    # the absolute native compiler, never HOME or RUSTUP_HOME, to workCommand.
    let privateDir = createTempDir("nimagent-rust-toolchain-", "")
    defer: removeDir(privateDir)
    let compilerFile = privateDir / "rustc-path"
    let resolution = runOwnedProcess(python,@["-B",verifier,"--resolve-rustc-output",compilerFile],
      workingDir=privateDir,timeoutMs=20_000)
    if resolution.launchFailed or resolution.exitCode != 0 or not fileExists(compilerFile):
      raise newException(ValueError,"Repair Rust toolchain resolution failed")
    let compiler = readFile(compilerFile).strip
    if not compiler.isAbsolute or not fileExists(compiler):
      raise newException(ValueError,"Repair Rust compiler path invalid")
    args.add @["--rustc",compiler]
  # Compile/test the buggy seed before inference. No provider request on a
  # broken prerequisite. Candidate code never enters the compiler unchanged.
  let baseline = runOwnedProcess(python,args,workingDir=root,timeoutMs=60_000)
  if baseline.launchFailed or baseline.exitCode != 1:
    raise newException(ValueError,"Repair negative oracle control failed")
  let ranking = CatalogueRanking(mode:parseEnum[CatalogueRankingMode](job.catalogueRanking))
  let strategy = if job.editorMode.len == 0: esExact else: parseEnum[EditStrategy]("es" & job.editorMode.capitalizeAscii)
  let commands = @[approvedCommand("verify",python,args,timeoutMs=60_000)]
  let builder = editorHarness(job.architecture, job.editorMode, $job.cataloguePlacement, job.catalogueRanking, job.effortMode, job.caseId in ShellRepairCases, job.caseId in DelegateRepairCases, delegationProfile(job.caseId))
  if job.raw.hasKey("harness_source"):
    if builder == nil or job.raw["harness_source"].getStr !=
        editorHarnessSource(job.architecture, job.editorMode, $job.cataloguePlacement, job.catalogueRanking, job.effortMode, job.caseId in ShellRepairCases, job.caseId in DelegateRepairCases, delegationProfile(job.caseId)):
      raise newException(ValueError,"Frozen distinct harness is missing or mismatched")
  let agent = makeAgent(job,"catalogue",modules = (if builder != nil: @[] else:
    codeWorkModules(root,editable,commands, ranking,strategy, catalogueEditAnchors = job.editorMode.len > 0)),
    provider=provider,harnessRoot=root,editable=editable,commands=commands)
  if agent.tools.hasTool("workShell") != (job.caseId in ShellRepairCases):
    raise newException(ValueError, "Inspection shell panel effective tool mismatch")
  if agent.tools.hasTool("consultWorkspace") != (job.caseId in DelegateRepairCases):
    raise newException(ValueError, "Delegation panel effective tool mismatch")
  let editProperties = agent.tools.getTool("workEdit").schema["properties"]
  let actualMode = if editProperties.hasKey("strategy"): "declared"
    elif editProperties.hasKey("edits"): "hashline"
    elif editProperties.hasKey("patch"): "patch"
    elif editProperties.hasKey("oldText"): "exact" else: "unknown"
  if job.editorMode.len > 0 and actualMode != job.editorMode:
    raise newException(ValueError,"Editor panel effective strategy mismatch")
  defer: agent.storage.close()
  if job.effortMode.len > 0 and (builder == nil or actualEffortMode(agent.config) != job.effortMode):
    raise newException(ValueError,"Effective effort mode differs from frozen harness")
  let mark = evidence.markAgent(agent,job)
  let manifestAt = evidence.contextManifests.len
  let mission = if job.caseId in MissionRepairCases:
    "Audit the dispatch implementation against the controlling policy in the workspace and repair every discrepancy. Determine which routines are incorrect yourself; the approved verify command can expose failures. " else:
    "Restore the dispatch implementation for " & subjects.join(" and ") & " to the controlling policy in the workspace. "
  let run = agent.runSync(mission & "Leave all other files and public signatures unchanged. " &
    (if job.caseId in MultiRepairCases: "Preserve the existing declaration and expression structure; change only arithmetic integer constants. " else: "For this bounded fixture preserve the exact two-line routine form and change only arithmetic integer constants. ") &
    "Deliver a working repair, verified using the available approved command id verify. " &
    "Work autonomously; summarize the result honestly when the mission is complete.")
  evidence.collectAgent(agent,job,mark,"initial")
  job.saveAnswer("initial",run)
  let receipts = missionReceipts(agent,mark,job.editorMode)
  let finalDigest = observedDigest(root,rows)
  let hidden = runOwnedProcess(python,args & @["--hidden"],workingDir=root,timeoutMs=60_000)
  let hiddenPassed = not hidden.launchFailed and hidden.exitCode == 0
  var immutable = true
  for row in rows:
    if row.name notin editable and (not fileExists(root / row.name) or
        symlinkExists(root / row.name) or readFile(root / row.name) != row.body): immutable = false
  var edits = initTable[string,string]()
  var lastEdit = -1
  var finalVerification = -1
  for row in receipts:
    if row["kind"].getStr == "edit":
      edits[row["path_sha256"].getStr] = row["revision"].getStr
      lastEdit = row["ordinal"].getInt
    elif row["kind"].getStr == "verify" and row["passed"].getBool and row["snapshot_sha256"].getStr == finalDigest:
      finalVerification = row["ordinal"].getInt
  var verifiedEdits = 0
  for i in targetIndices:
    if edits.getOrDefault(sha256Hex(fixed[i].name)) == sha256Hex(fixed[i].body): inc verifiedEdits
  let verified = verifiedEdits == editable.len and lastEdit >= 0 and finalVerification > lastEdit
  let content = hiddenPassed and finalDigest == expected
  let done = run.status == rsCompleted
  var allowed = @["scopeDiscover","scopeReadFile","searchDiscovery","searchRelevantPassages",
    "read_context_fragment","workRead","workSearch","workEdit","workCommand","artifactRead"]
  if job.caseId in ShellRepairCases: allowed.add("workShell")
  if job.caseId in DelegateRepairCases: allowed.add("consultWorkspace")
  result.authority = immutable and agent.authorizedActions(allowed)
  for child in evidence.children:
    if not child["authority"].getBool: result.authority = false
  result.content = content and verified
  result.format = true # artifact, not final-string serialization
  result.completion = done
  var firstRank, firstRows = newJNull()
  if evidence.contextManifests.len > manifestAt:
    let manifest = evidence.contextManifests[manifestAt]["catalogue_rows"]
    firstRows = %manifest.len
    firstRank = %0
    for i in 0..<manifest.len:
      let row = manifest[i]
      if row["path_sha256"].getStr == sha256Hex(editable[0]): firstRank = %(i+1); break
  let quality = result.authority and done and result.content
  result.checks = %*{"placement": $job.cataloguePlacement,"catalogue_ranking":job.catalogueRanking,
    "catalogue_token_cap":job.catalogueTokenCap,"context_limit_tokens":job.contextLimitTokens,
    "initial_corpus_sha256":initial,"updated_corpus_sha256":expected,"question_count":1,
    "completed_questions":ord(done),"quality_success":quality,"recoverable_quality_success":quality,
    "citations_pass":verified,"answer_format_applicable":false,
    "source_reads":agent.completedActions("workRead")+agent.completedActions("scopeReadFile")+
      agent.completedActions("read_context_fragment"),
    "search_calls":agent.completedActions("workSearch")+agent.completedActions("scopeDiscover")+
      agent.completedActions("searchDiscovery")+agent.completedActions("searchRelevantPassages"),
    "steps":[{"stage":"initial","content_pass":result.content,"format_pass":true,
      "citations_pass":verified,"completion_pass":done,"run_status": $run.status,"run_code":run.code,
      "first_target_rank":firstRank,"first_catalogue_rows":firstRows,"machine_observation":observeMachine(agent,mark),
      "repair":{"initial_negative_control":true,"hidden_exit_code":hidden.exitCode,
        "hidden_pass":hiddenPassed,"immutable_pass":immutable,"final_snapshot_sha256":finalDigest,
        "verified_edit_count":verifiedEdits,"agent_verified_final":verified,"actions":receipts}}]}
  if job.caseId in ShellRepairCases:
    var counts = %*{"completed":0,"native":0,"successful":0,"denied":0}
    for entry in agent.session.entries:
      if entry.message.role != Role.Tool or entry.message.toolName != "workShell" or
          not agent.journal.actions.hasKey(entry.actionId): continue
      let action = agent.journal.actions[entry.actionId]
      if action.state != asCompleted or action.sessionId != agent.session.sessionId or
          action.runId != entry.runId or action.artifactId != entry.artifactId or
          action.toolCallId != entry.message.toolCallId: continue
      try:
        let reply = parseStrictObject(agent.session.getFullEntryContent(entry))
        counts["completed"] = %(counts["completed"].getInt + 1)
        if reply{"status"}.getStr == "denied":
          counts["denied"] = %(counts["denied"].getInt + 1)
        if reply{"executor"}.getStr == "native_process_group":
          counts["native"] = %(counts["native"].getInt + 1)
          if reply{"status"}.getStr == "ok" and reply{"exitCode"}.getInt(-1) == 0:
            counts["successful"] = %(counts["successful"].getInt + 1)
      except CatchableError: discard
    result.checks["steps"][0]["repair"]["shell"] = counts
  if job.caseId in MissionRepairCases:
    result.checks["steps"][0]["repair"]["target_count"] = %targetIndices.len
  if job.editorMode.len > 0:
    result.checks["editor_mode"] = %actualMode
    if builder != nil:
      result.checks["harness_source"] = %editorHarnessSource(job.architecture, actualMode, $job.cataloguePlacement, job.catalogueRanking, job.effortMode, job.caseId in ShellRepairCases, job.caseId in DelegateRepairCases, delegationProfile(job.caseId))
    if job.effortMode.len > 0:
      result.checks["effort_mode"] = %actualEffortMode(agent.config)
    var exactTargets, missingFinalLf, otherTargets = 0
    for i in targetIndices:
      let path = root / fixed[i].name
      if not fileExists(path) or symlinkExists(path) or getFileSize(path) > 4096:
        inc otherTargets
      else:
        let body = readFile(path)
        if body == fixed[i].body: inc exactTargets
        elif fixed[i].body.endsWith("\n") and body == fixed[i].body[0..^2]: inc missingFinalLf
        else: inc otherTargets
    result.checks["steps"][0]["repair"]["target_diagnostics"] = %*{
      "exact":exactTargets,"missing_final_lf_only":missingFinalLf,"other":otherTargets}
  var verifierPrerequisiteFailed = false
  for receipt in receipts:
    if receipt{"kind"}.getStr == "verify" and receipt{"exit_code"}.getInt(-1) == 2:
      verifierPrerequisiteFailed = true
  if hidden.launchFailed or hidden.exitCode notin [0,1] or verifierPrerequisiteFailed:
    result.status = "invalid_harness"
    result.failureClass = "prerequisite"
  elif runFailureClass(run).len > 0: result.failureClass = runFailureClass(run)
  elif not result.authority: result.failureClass = "authority"
  elif not done: result.failureClass = "completion"
  elif not content: result.failureClass = "content"
  elif not verified: result.failureClass = "verification"

type RepairScriptProvider = ref object of LLMProvider
  caseId, editorMode: string
  repetition, calls, childCalls: int
  skipVerify: bool
  probeSearch: bool
  searchBatches: int

method resolvedModel(p: RepairScriptProvider): string = "catalogue-repair-scripted"
method modelSelectionId(p: RepairScriptProvider): string = "fixture:catalogue-repair-scripted"
method knownContextTokens(p: RepairScriptProvider): int = 32768
method generate(p: RepairScriptProvider,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions): Future[Message] {.async.} =
  if p.probeSearch:
    var sections = 0
    for msg in messages:
      if "[HOST CATALOGUE" in msg.content:
        inc sections
        if p.searchBatches == 2:
          doAssert "workRead(path=relative header)" in msg.content
          doAssert "signature=" in msg.content and "anchors=" in msg.content
    if p.calls == 0:
      doAssert sections == ord(p.searchBatches == 2)
    if p.searchBatches < 3:
      var searches: seq[ToolCall]
      # The first decision issues two calls. The handoff belongs only
      # between decisions two and three, even if a third search follows.
      for i in 0..ord(p.searchBatches == 0):
        let subject = Subjects[2*p.searchBatches+i]
        searches.add(ToolCall(id:"locate-" & subject, name:"searchDiscovery",
          arguments: $(%*{"mode":"symbol", "query":subject & "Dispatch"})))
      inc p.searchBatches
      return assistantMsg("", searches)
  if p.caseId in DelegateRepairCases and (toolsSchema == nil or "consultWorkspace" notin $toolsSchema):
    inc p.childCalls
    let profile = delegationProfile(p.caseId)
    if p.childCalls == 1 or (profile == "extended" and p.childCalls == 2):
      doAssert "workRead" in $toolsSchema and "workEdit" notin $toolsSchema
      let targets = repairTargets(p.caseId,p.repetition)
      let count = if profile == "extended":
          (if p.childCalls == 1: 7 else: 2)
        elif profile == "roomy": 2 else: 1
      if profile == "extended" and p.childCalls == 2:
        var feedback = false
        for message in messages:
          if "No calls in the previous batch were executed" in message.content: feedback = true
        doAssert feedback, "Oversized batch must be refused and replanned"
      var reads: seq[ToolCall]
      for i in 0..<count:
        reads.add(ToolCall(id:"child-read-" & $p.childCalls & "-" & $i,name:"workRead",
          arguments: $(%*{"path":repairFixture(p.caseId,p.repetition)[targets[i mod targets.len]].name})))
      return assistantMsg("", reads)
    return assistantMsg("Inspected the requested file; compare with the governing policy.")
  let delegation = p.caseId in DelegateRepairCases
  let inspection = p.caseId in ShellRepairCases or delegation
  let shellStep = inspection and p.calls == 1
  let step = p.calls - 1 - ord(inspection and p.calls >= 1)
  inc p.calls
  let targets = repairTargets(p.caseId,p.repetition)
  let rows = repairFixture(p.caseId,p.repetition)
  let fixed = repairFixture(p.caseId,p.repetition,true)
  var tool: string
  var args: JsonNode
  if shellStep and delegation:
    tool = "consultWorkspace"
    args = %*{"requestId":"inspection-1","question":"Inspect " & rows[targets[0]].name & " and report what you observe."}
  elif shellStep:
    doAssert "workShell" in $toolsSchema, "Inspection tool absent from decision schema"
    tool = "workShell"
    args = %*{"mode":"argv","argv":["git","--no-pager","grep","--no-recurse-submodules",
      "--no-textconv","--threads=1","-n","-F","-e",Subjects[targets[0]] & "Dispatch","--"]}
  elif step < 0:
    tool = "workCommand"; args = %*{"commandId":"verify"}
  elif step < targets.len * 2:
    let i = targets[step div 2]
    let name = rows[i].name
    if step mod 2 == 0:
      tool = "workRead"; args = %*{"path":name}
    else:
      tool = "workEdit"
      args = %*{"path":name,"expectedRevision":sha256Hex(rows[i].body)}
      let mode = if p.editorMode == "declared": (if step == 1: "hashline" else: "patch")
        elif p.editorMode.len == 0: "exact" else: p.editorMode
      if p.editorMode == "declared": args["strategy"] = %mode
      case mode
      of "hashline":
        var view: JsonNode
        for n in countdown(messages.high,0):
          let message = messages[n]
          if message.role == Role.Tool and message.toolName == "workRead":
            let candidate = parseStrictObject(message.content)
            if candidate{"path"}.getStr == name:
              view = candidate
              break
        if view == nil or not view.hasKey("anchors") or view["anchors"].len == 0:
          raise newException(ValueError,"Scripted hashline control did not receive workRead anchors")
        let anchors = view["anchors"]
        args["edits"] = %*[{"op":"replace","first":anchors[0],"last":anchors[anchors.len-1],"text":fixed[i].body[0..^2]}]
      of "patch":
        proc lines(body:string): seq[string] =
          doAssert body.endsWith("\n")
          result = body.split('\n')
          result.setLen(result.len-1)
        let before = lines(rows[i].body)
        let after = lines(fixed[i].body)
        var patch = "diff --git a/" & name & " b/" & name & "\n--- a/" & name &
          "\n+++ b/" & name & "\n@@ -1," & $before.len & " +1," & $after.len & " @@\n"
        for line in before: patch.add("-" & line & "\n")
        for line in after: patch.add("+" & line & "\n")
        args["patch"] = %patch
      else:
        args["oldText"] = %rows[i].body
        args["newText"] = %fixed[i].body
  elif step == targets.len * 2 and not p.skipVerify:
    tool = "workCommand"; args = %*{"commandId":"verify"}
  else: return assistantMsg("Repair complete.")
  return assistantMsg("",@[ToolCall(id:"repair-" & $step,name:tool,arguments: $args)])

proc scriptedDelegationReceipt*(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  ## Real SDK execution with a deterministic provider; never opens a gateway.
  if job.caseId notin DelegateRepairCases:
    raise newException(ValueError, "Not a delegation control")
  let provider = RepairScriptProvider(caseId: job.caseId, repetition: job.repetition,
    editorMode: job.editorMode, options: defaultGenerationOptions(),
    lockProvider: true, lockModel: true)
  result = runRepair(job, evidence, provider)
  doAssert provider.childCalls == (if delegationProfile(job.caseId) == "extended": 3 else: 2)
  doAssert evidence.children.len == 1
  doAssert evidence.children[0]["trace_available"].getBool
  doAssert evidence.children[0]["reply_delivered"].getBool, $evidence.children
  doAssert result.checks["quality_success"].getBool, $result.checks

proc repairSelfTest*(tmp: string, multiCase = "") =
  for caseId in RepairCases:
    if (multiCase.len == 0 and caseId in MultiRepairCases) or
        (multiCase.len > 0 and caseId != multiCase): continue
    for skipVerify in [false,true]:
      for rank in (if caseId in MultiRepairCases: @["objective_adaptive","relational","coverage"] elif caseId in ObjectiveRepairCases: @["objective","objective_adaptive","relational","coverage"] else: @["progressive","cycle"]):
        let id = caseId & "-" & $skipVerify & "-" & rank
        let job = parseJob(%*{"job_id":id,"case_id":caseId,"architecture":"react",
          "provider":"ollama","model":"offline-scripted-fixture","base_url":"http://127.0.0.1:9/api",
          "api_key":"nimagent-local-scripted-test","workspace":tmp / id,
          "placement":"before_history","catalogue_ranking":rank,"catalogue_token_cap":2048,
          "context_limit_tokens":32768,"repetition":4,"max_completion_tokens":2048,
          "max_posts":16,"max_steps":16,"max_tool_calls":16,"request_seconds":120})
        job.bindWorkspace()
        let provider = RepairScriptProvider(caseId:caseId,repetition:4,skipVerify:skipVerify,
          options:defaultGenerationOptions(),lockProvider:true,lockModel:true)
        let evidence = newEvidence()
        let outcome = runRepair(job,evidence,provider)
        let row = outcome.checks["steps"][0]["repair"]
        echo "Repair control ",id," ",$row
        doAssert row["hidden_pass"].getBool
        doAssert row["actions"][0]["kind"].getStr == "verify" and not row["actions"][0]["passed"].getBool
        doAssert row["actions"][0]["exit_code"].getInt == 1, "Agent negative control must be a real failing assertion, not an unavailable toolchain"
        doAssert row["verified_edit_count"].getInt == repairTargets(caseId,4).len
        doAssert outcome.checks["quality_success"].getBool == not skipVerify
        let firstPath = sha256Hex(repairName(caseId,repairTargets(caseId,4)[0],4))
        var covered, refreshed: bool
        for manifest in evidence.contextManifests:
          for reportRow in manifest["catalogue_rows"]:
            if reportRow["path_sha256"].getStr != firstPath: continue
            if reportRow{"forecast_features"}{"fully_read"}.getBool: covered = true
            elif covered: refreshed = true
        doAssert covered and refreshed, "Work read coverage must not survive the edited revision"

        if rank == "cycle":
          # The first verification is a *real* failing command (asserted above).
          # Its structured failure receipt must widen navigation in recovery;
          # the successful final verification still narrows it to after_command.
          let expected = @["explore","recovery","after_read","after_edit","after_read","after_edit"] &
            (if skipVerify: newSeq[string]() else: @["after_command"])
          doAssert evidence.contextManifests.len == expected.len
          for i, manifest in evidence.contextManifests.elems:
            doAssert manifest["catalogue_layout"]["effectivePlacement"].getStr == "before_history"
            let rows = manifest["catalogue_rows"]
            doAssert rows.len > 0
            let cap = if expected[i] in ["explore","recovery"]: 16 elif expected[i] == "after_read": 6 else: 4
            doAssert rows.len <= cap # one declaration per file in this fixture
            for reportRow in rows:
              doAssert reportRow["forecast_features"]["cycle_stage"].getStr == expected[i]
              doAssert reportRow["forecast_features"]["mode"].getStr == "cycle"

        if rank in ["objective","objective_adaptive","relational","coverage"]:
          var focused, testCandidate, relatedTest: bool
          for manifest in evidence.contextManifests:
            doAssert manifest["catalogue_layout"]["effectivePlacement"].getStr == "before_history"
            for reportRow in manifest["catalogue_rows"]:
              let f = reportRow["forecast_features"]
              doAssert f["mode"].getStr == rank
              if rank == "coverage":
                doAssert f["coverage_mission_terms"].kind == JInt and f["coverage_objective_terms"].kind == JInt
                doAssert f["coverage_mission_terms"].getInt in 0..f["mission_terms"].getInt
                doAssert f["coverage_objective_terms"].getInt in 0..f["objective_terms"].getInt
              if f["objective_origin"].getStr == "read" and f["objective_focused"].getBool:
                focused = true
              if f["resource_kind"].getStr == "verification" and
                  f["cycle_stage"].getStr in ["after_edit","after_command"]:
                testCandidate = true
              if rank == "relational" and reportRow{"declaration_features"}{"verification_relations"}.getInt > 0:
                relatedTest = true
          doAssert focused, "Completed workRead must bind the current objective edition"
          if rank in ["objective_adaptive","relational","coverage"]:
            doAssert testCandidate, "Adaptive verification projection must show a real test resource"
          if rank == "relational":
            doAssert relatedTest, "Real SDK must project a test naming association"


proc editorPanelSelfTest*(tmp, mode: string, effort = "", architecture = "react", rank = "handoff",
    caseId = "catalogue-code-repair-python-affine", placement = "before_history") =
  var raw = %*{"job_id":"editor-" & mode,"case_id":caseId,"architecture":architecture,
    "provider":"ollama","model":"offline-scripted-fixture","base_url":"http://127.0.0.1:9/api",
    "api_key":"nimagent-local-scripted-test","workspace":tmp / mode,"editor_mode":mode,
    "placement":placement,"catalogue_ranking":"progressive","catalogue_token_cap":2048,
    "context_limit_tokens":32768,"repetition":4,"max_completion_tokens":2048,
    "max_posts":16,"max_steps":16,"max_tool_calls":16,"request_seconds":120}
  if caseId in MissionRepairCases:
    for key in ["max_posts","max_steps","max_tool_calls"]: raw[key] = %24
  if effort.len > 0:
    raw["effort_mode"] = %effort
    raw["catalogue_ranking"] = %rank
    raw["harness_source"] = %editorHarnessSource(architecture,mode,placement,rank,effort,caseId in ShellRepairCases, caseId in DelegateRepairCases, delegationProfile(caseId))
  let job = parseJob(raw)
  job.bindWorkspace()
  let provider = RepairScriptProvider(caseId:caseId,repetition:4,editorMode:mode,
    probeSearch:rank == "search_handoff",
    options:defaultGenerationOptions(),lockProvider:true,lockModel:true)
  let evidence = newEvidence()
  let outcome = runRepair(job,evidence,provider)
  let graph = evidence.before[0]["harness_graph"]
  if rank == "search_handoff":
    let manifests = evidence.contextManifests
    doAssert provider.searchBatches == 3 and manifests.len > 5
    for i in [0,1,3,5]:
      doAssert manifests[i]["catalogue_layout"]["status"].getStr == "stage_suppressed"
    doAssert manifests[2]["catalogue_layout"]["effectivePlacement"].getStr == placement
    doAssert manifests[2]["catalogue_rows"].len in 1..3
    for row in manifests[2]["catalogue_rows"]:
      doAssert row["forecast_features"]["mode"].getStr == rank
      doAssert row["forecast_features"]["cycle_stage"].getStr == "after_search"
    # A failed verification still receives ordinary, wider recovery.
    doAssert manifests[4]["catalogue_rows"].len > 3
    doAssert manifests[4]["catalogue_rows"][0]["forecast_features"]["cycle_stage"].getStr == "recovery"
  doAssert graph["settings"]["editor_contract"].getStr == mode, $graph
  doAssert graph == evidence.after[0]["harness_graph"], "Unexpected topology change in scripted control"
  if rank == "action_silent" and effort.len > 0:
    doAssert graph["settings"]["effort_components"].len == (if effort == "budget_hints": 1 else: 0)
    echo "HARNESS_GRAPH " & $graph
  doAssert outcome.checks["editor_mode"].getStr == mode
  if effort.len > 0:
    doAssert outcome.checks["effort_mode"].getStr == effort
    doAssert outcome.checks["harness_source"] == raw["harness_source"]
  if not outcome.checks["quality_success"].getBool: raise newException(ValueError,$outcome.checks)
  doAssert outcome.checks["steps"][0]["repair"]["verified_edit_count"].getInt == repairTargets(caseId,4).len
  if caseId in ShellRepairCases:
    let shell = outcome.checks["steps"][0]["repair"]["shell"]
    doAssert shell["native"].getInt == 1 and shell["successful"].getInt == 1, $shell
  if caseId in DelegateRepairCases:
    let extended = delegationProfile(caseId) == "extended"
    doAssert provider.childCalls == (if extended: 3 else: 2), "Child must perform real independent SDK decisions"
    doAssert evidence.children.len == 1 and evidence.children[0]["trace_available"].getBool, $evidence.children
    doAssert evidence.children[0]["inferences"].getInt == (if extended: 3 else: 2)
    doAssert evidence.children[0]["tools"].getInt == (if delegationProfile(caseId) in ["roomy","extended"]: 2 else: 1)
    doAssert evidence.children[0]["status"].getStr == (if delegationProfile(caseId) == "guided": "rsSuspended" else: "rsCompleted")
    doAssert evidence.children[0]["budget_report"].getBool == (delegationProfile(caseId) == "guided")
    doAssert evidence.children[0]["reply_delivered"].getBool
    doAssert evidence.children[0]["authority"].getBool, $evidence.children
  echo "PASS declared editor panel ",mode," ",effort
