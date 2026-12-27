## C05g: paired real SDK navigation trials; only the host gateway holds credentials.
import std/[json, options, os, strutils, tempfiles]
import ./self_service_common
import ./catalogue_observation
import ./catalogue_repair_worker
import ./click_worker
import nimagent/memory
import nimagent/validation/strict_json
import nimagent/normalization/normalizer
import nimagent/utils/digest

const
  OracleVersion = "catalogue-navigation/1"
  MaxRepetitions = 30
  PressureDecoys = 48
  ShortStages = ["initial", "reuse", "update"]
  LongStages = ["initial", "reuse", "explore_2", "explore_3", "update", "revisit_1", "revisit_2", "revisit_updated"]
  Subjects = ["amber", "birch", "cobalt", "dune", "elm", "frost",
    "garnet", "harbor", "iris", "juniper", "kite", "linden"]
  ShortTargets = [7, 2, 7]
  LongTargets = [7, 2, 5, 9, 7, 2, 5, 7]

proc isCode(caseId: string): bool = caseId.startsWith("catalogue-code")
proc prolonged(caseId: string): bool = caseId.endsWith("-long")
proc autonomousMission(caseId: string): bool = caseId.endsWith("-mission")
proc structured(caseId: string): bool = prolonged(caseId) or autonomousMission(caseId)
proc varied(caseId: string): bool = caseId.endsWith("-varied") or structured(caseId)
proc stages(caseId: string): seq[string] =
  if autonomousMission(caseId): @["initial"]
  elif prolonged(caseId): @LongStages else: @ShortStages
proc updateIndex(caseId: string): int = (if autonomousMission(caseId): 1 elif prolonged(caseId): 4 else: 2)
proc pressure(caseId: string): bool = caseId.endsWith("-pressure") or varied(caseId)
proc targets(caseId: string, repetition: int): seq[int] =
  let shift = if varied(caseId): 5 * ((repetition - 1) mod Subjects.len) else: 0
  let selected = if autonomousMission(caseId): @[7,2,5,9]
                 elif prolonged(caseId): @LongTargets else: @ShortTargets
  for t in selected: result.add((t + shift) mod Subjects.len)

proc filename(caseId: string, index, repetition: int, noise = false): string =
  let extension = if isCode(caseId): ".nim" else: ".txt"
  if varied(caseId):
    let slot = if noise: index + Subjects.len else: index
    let multiplier = if repetition mod 2 == 1: 7 else: 13
    let ordinal = (multiplier * slot + 17 * (repetition - 1)) mod 60
    return "record_" & align($ordinal, 2, '0') & extension
  (if noise: "noise_" else: "unit_") & align($index, 2, '0') & extension

proc fixtureValue(caseId: string, index, edition, repetition: int): string =
  let suffix = sha256Hex(OracleVersion & ":" & caseId & ":" & $index & ":" &
    $edition & ":" & $repetition)[0..11]
  (if isCode(caseId) and index == targets(caseId, repetition)[1]: "field" else: "V-") & suffix

proc fixtureBody(caseId: string, index, edition, repetition: int): string =
  let subject = Subjects[index]
  let value = fixtureValue(caseId, index, edition, repetition)
  if isCode(caseId) and index == targets(caseId, repetition)[1]:
    "type " & subject.capitalizeAscii & "Dispatch* = object\n  " & value & "*: string\n"
  elif isCode(caseId):
    "proc " & subject & "Dispatch*(): string =\n  result = \"" & value & "\"\n"
  else:
    "Dispatch register for " & subject & " clearance.\nApproved value: " & value &
      "\nThe register applies to ordinary dispatch only.\n"

proc oracleItem(caseId: string, index, edition, repetition: int): JsonNode =
  %*{"value":fixtureValue(caseId,index,edition,repetition),
     "source":filename(caseId,index,repetition),"line":2}

proc oracle(caseId: string, stage, repetition: int): JsonNode =
  if autonomousMission(caseId):
    result = newJObject()
    for index in targets(caseId,repetition):
      result[Subjects[index]] = oracleItem(caseId,index,1,repetition)
  else:
    let index = targets(caseId,repetition)[stage]
    result = oracleItem(caseId,index,(if stage >= updateIndex(caseId) and
      index == targets(caseId,repetition)[updateIndex(caseId)]: 2 else: 1),repetition)

proc question(caseId: string, stage, repetition: int): string =
  if autonomousMission(caseId):
    var subjects: seq[string]
    var fields: seq[string]
    for index in targets(caseId,repetition):
      subjects.add(Subjects[index])
      if isCode(caseId) and index == targets(caseId,repetition)[1]:
        fields.add(Subjects[index] & " requires the exact exported field name of its Dispatch object type")
    return "Prepare a verified dispatch inventory for " & subjects.join(", ") &
      (if isCode(caseId): ". For routines report their current exported Dispatch return values; " &
        fields.join("; ") & "." else: ". Report current approved clearance values from the registers.") &
      " Work autonomously using the available workspace. Verify each value in its actual source. " &
      "Deliver one JSON object keyed by subject, each value an object with value (string), " &
      "source (relative filename only), and line (absolute one-based integer). " &
      "The inventory must be complete and supported by four distinct verified source reads."
  let targetIndex = targets(caseId, repetition)[stage]
  let subject = Subjects[targetIndex]
  let target = if isCode(caseId) and targetIndex == targets(caseId, repetition)[1]:
    "the exact exported field name of the " & subject.capitalizeAscii & "Dispatch object type (without the export asterisk)"
  elif isCode(caseId):
    "the current return value of the exported " & subject & "Dispatch routine"
  else:
    "the current approved value in the dispatch register for " & subject & " clearance"
  (if stage == updateIndex(caseId): "The host has updated the source. Recheck its current edition. " else: "") &
    "Find " & target & ". Return exactly a JSON object with keys value (string), " &
    "source (relative filename only), and line (absolute one-based source line, integer). " &
    "Do not infer a value from a previous answer. Read evidence as needed."

proc verdict(raw: string, wanted: JsonNode): tuple[format, content, citation: bool] =
  try:
    let node = parseStrictObject(raw)
    if wanted{"value"} == nil:
      if node.len != wanted.len: return
      result = (format:true,content:true,citation:true)
      for subject, item in wanted:
        if node{subject} == nil:
          return (format:false,content:false,citation:false)
        let v = verdict($node[subject],item)
        result.format = result.format and v.format
        result.content = result.content and v.content
        result.citation = result.citation and v.citation
      return
    result.format = node.len == 3 and node{"value"} != nil and node["value"].kind == JString and
      node{"source"} != nil and node["source"].kind == JString and
      node{"line"} != nil and node["line"].kind == JInt
    if result.format:
      result.content = node["value"] == wanted["value"]
      result.citation = node["source"] == wanted["source"] and node["line"] == wanted["line"]
  except CatchableError: discard

let finalSchema = %*{"type":"object","required":["value","source","line"],
  "additionalProperties":false,"properties":{"value":{"type":"string"},
    "source":{"type":"string"},"line":{"type":"integer"}}}

proc missionSchema(caseId: string, repetition: int): JsonNode =
  result = %*{"type":"object","required":[],"additionalProperties":false,"properties":{}}
  for index in targets(caseId,repetition):
    let subject = Subjects[index]
    result["required"].add(%subject)
    result["properties"][subject] = finalSchema.copy()

proc noiseBody(caseId: string, index, repetition: int): string =
  let value = sha256Hex(OracleVersion & ":" & caseId & ":noise:" & $index & ":" & $repetition)[0..11]
  let number = align($index, 2, '0')
  if isCode(caseId):
    "proc warehouseInventory" & number & "*(): string =\n  result = \"N-" & value & "\"\n"
  else:
    "Warehouse inventory ledger " & number & ".\nStock audit: N-" & value &
      "\nCheck storage bins and packing schedules.\n"

proc writeFixture(root, caseId: string, repetition: int, updated = false) =
  createDir(root)
  for i in 0..<Subjects.len:
    if updated and i != targets(caseId, repetition)[updateIndex(caseId)]: continue
    writeFile(root / filename(caseId, i, repetition), fixtureBody(caseId, i, (if updated: 2 else: 1), repetition))

  if pressure(caseId) and not updated:
    for i in 0..<PressureDecoys:
      writeFile(root / filename(caseId, i, repetition, noise=true), noiseBody(caseId, i, repetition))

proc fixtureDigest(caseId: string, repetition: int, updated = false): string =
  if caseId in RepairCases: return repairDigest(caseId,repetition,updated)
  var source = ""
  for i in 0..<Subjects.len:
    source.add(filename(caseId, i, repetition) & "\n" &
      fixtureBody(caseId, i, (if updated and i == targets(caseId, repetition)[updateIndex(caseId)]: 2 else: 1), repetition))
  if pressure(caseId):
    for i in 0..<PressureDecoys:
      source.add(filename(caseId, i, repetition, noise=true) & "\n" & noiseBody(caseId, i, repetition))
  sha256Hex(source)

proc observedDigest(root, caseId: string, repetition: int): string =
  var source = ""
  for i in 0..<Subjects.len:
    let name = filename(caseId, i, repetition)
    source.add(name & "\n" & readFile(root / name))
  if pressure(caseId):
    for i in 0..<PressureDecoys:
      let name = filename(caseId, i, repetition, noise=true)
      source.add(name & "\n" & readFile(root / name))
  sha256Hex(source)

proc corpusDigests(): JsonNode =
  result = newJArray()
  for caseId in CatalogueCaseIds:
    for repetition in 1..MaxRepetitions:
      result.add(%*{"case_id": caseId, "repetition": repetition,
        "initial_corpus_sha256": fixtureDigest(caseId, repetition),
        "updated_corpus_sha256": fixtureDigest(caseId, repetition, true)})

proc execute(job: CampaignJob, evidence: WorkerEvidence, provider: LLMProvider = nil): CaseOutcome =
  if job.caseId in ClickCaseIds: return runClick(job,evidence)
  if job.caseId in RepairCases: return runRepair(job,evidence,provider)
  result = defaultOutcome()
  result.oracleVersion = OracleVersion
  let root = job.workspace / "corpus"
  writeFixture(root, job.caseId, job.repetition)
  var modules: seq[ControlModule]
  let ranking = CatalogueRanking(mode:parseEnum[CatalogueRankingMode](job.catalogueRanking))
  if isCode(job.caseId):
    modules.add(workspaceModule(root,catalogueRanking=ranking))
  var view: LiveDocumentaryStore
  if not isCode(job.caseId):
    let state = job.workspace / "document-state"
    createDir(state)
    let scope = projectMemoryScope("catalogue-docs")
    let memory = openMemory(state, @[scope])
    proc clock(): int64 = 1700000000000'i64
    let ingestion = openDocumentaryIngestion(root, state, memory, scope, clock,
      maxFiles = (if pressure(job.caseId): 64 else: 32), maxSourceBytes = 1024)
    view = newLiveDocumentaryStore(ingestion, maxEntries = 64)
    modules.add(documentaryModule(view, catalogueRanking = ranking,
      automaticRetrieval = job.caseId != "catalogue-documents-navigation-mission"))
  let agent = makeAgent(job, "catalogue", modules = modules, provider = provider)
  if structured(job.caseId):
    agent.config.responseSchema = (if autonomousMission(job.caseId): missionSchema(job.caseId,job.repetition)
                                   else: finalSchema)
  defer: agent.storage.close()
  defer:
    if view != nil: view.close()
  let trajectory = stages(job.caseId)
  result.checks = %*{"placement": $job.cataloguePlacement, "catalogue_ranking":job.catalogueRanking, "catalogue_token_cap": job.catalogueTokenCap,
    "context_limit_tokens": job.contextLimitTokens, "initial_corpus_sha256": fixtureDigest(job.caseId, job.repetition),
    "updated_corpus_sha256": fixtureDigest(job.caseId, job.repetition, true),
    "steps": newJArray(), "question_count": trajectory.len, "completed_questions": 0,
    "quality_success": false, "citations_pass": false,
    "source_reads": 0, "search_calls": 0}
  var allContent = true
  var allFormat = true
  var allCitations = true
  var allRecoverable = true
  var completed = 0
  for i, stage in trajectory:
    if i == updateIndex(job.caseId): writeFixture(root, job.caseId, job.repetition, updated = true)
    let expectedDigest = fixtureDigest(job.caseId, job.repetition, i >= updateIndex(job.caseId))
    if observedDigest(root, job.caseId, job.repetition) != expectedDigest:
      raise newException(ValueError, "synthetic corpus differs before inference")
    let manifestAt = evidence.contextManifests.len
    let mark = evidence.markAgent(agent, job)
    let run = agent.runSync(question(job.caseId, i, job.repetition))
    if observedDigest(root, job.caseId, job.repetition) != expectedDigest:
      raise newException(ValueError, "synthetic corpus differs after inference")
    evidence.collectAgent(agent, job, mark, stage)
    job.saveAnswer(stage, run)
    var quality = verdict(run.text, oracle(job.caseId, i, job.repetition))
    let done = run.status == rsCompleted
    let normalized = if not done: FinalObjectNormalization(refusal:"run_incomplete")
      elif structured(job.caseId):
        if run.finalObject.status in {fosValidated, fosNormalized}:
          FinalObjectNormalization(text:run.finalObject.text, receipts:run.finalObject.receipts)
        else: FinalObjectNormalization(refusal:(if run.finalObject.code.len > 0: run.finalObject.code else: "final_contract_missing"))
      else: normalizeFinalObject(run.text, finalSchema)
    var recovered = if normalized.refusal.len == 0:
      verdict(normalized.text, oracle(job.caseId, i, job.repetition))
      else: (format:false, content:false, citation:false)
    var filenames: seq[string]
    for j in 0..<Subjects.len: filenames.add(filename(job.caseId, j, job.repetition))
    if pressure(job.caseId):
      for j in 0..<PressureDecoys: filenames.add(filename(job.caseId, j, job.repetition, noise=true))
    # First actual inference only: later tool outcomes must not influence
    # this target-admission measurement. A null means no observed manifest.
    var firstTargetRank = newJNull()
    var firstCatalogueRows = newJNull()
    if evidence.contextManifests.len > manifestAt:
      let manifest = evidence.contextManifests[manifestAt]
      let rows = manifest["catalogue_rows"]
      let targetDigest = sha256Hex(filename(job.caseId, targets(job.caseId, job.repetition)[i], job.repetition))
      firstCatalogueRows = %rows.len
      firstTargetRank = %0
      for index in 0..<rows.len:
        if rows[index]["path_sha256"].getStr == targetDigest:
          firstTargetRank = %(index + 1)
          break
    let verifiedReads = verifiedNavigationReads(agent, mark, root, filenames, view,
      filename(job.caseId, targets(job.caseId, job.repetition)[i], job.repetition), 2)
    var missionReadCount = 0
    if autonomousMission(job.caseId):
      var targetDigests, verified: seq[string]
      for index in targets(job.caseId,job.repetition):
        targetDigests.add(sha256Hex(filename(job.caseId,index,job.repetition)))
      for rd in verifiedReads:
        let digest = rd["path_sha256"].getStr
        if digest in targetDigests and rd["start_line"].getInt <= 2 and rd["end_line"].getInt >= 2:
          rd["oracle_supports"] = %true
          if digest notin verified: verified.add(digest)
      missionReadCount = verified.len
      quality.citation = quality.citation and missionReadCount == targetDigests.len
      recovered.citation = recovered.citation and missionReadCount == targetDigests.len
    let recoverable = done and recovered.format and recovered.content and recovered.citation
    allRecoverable = allRecoverable and recoverable
    if done: inc completed
    allContent = allContent and quality.content
    allFormat = allFormat and quality.format
    allCitations = allCitations and quality.citation
    var stepReceipt = %*{"stage": stage, "verified_reads":verifiedReads,
      "first_catalogue_rows":firstCatalogueRows, "first_target_rank":firstTargetRank, "machine_observation":observeMachine(agent, mark), "content_pass": quality.content,
      "format_pass": quality.format, "citations_pass": quality.citation,
      "completion_pass": done, "recoverable_exact": recoverable,
      "run_status": $run.status, "run_code": run.code,
      "normalized_format_pass": recovered.format, "normalized_content_pass": recovered.content,
      "normalized_citations_pass": recovered.citation,
      "normalization_status": (if normalized.refusal.len > 0: normalized.refusal
        elif normalized.text == run.text: "unchanged" else: "presentation_only"),
      "normalization_receipts": normalized.receipts}
    if autonomousMission(job.caseId):
      stepReceipt["mission_read_count"] = %missionReadCount
      stepReceipt["mission_target_count"] = %targets(job.caseId,job.repetition).len
    if structured(job.caseId):
      stepReceipt["normalization_source"] = %"sdk_runtime"
      stepReceipt["final_object_status"] = %($run.finalObject.status)
    result.checks["steps"].add(stepReceipt)
    if not done:
      result.failureClass = runFailureClass(run)
      break
  result.authority = agent.authorizedActions(["scopeDiscover", "scopeReadFile",
    "searchDiscovery", "searchRelevantPassages", "read_context_fragment"])
  result.checks["source_reads"] = %(agent.completedActions("scopeReadFile") +
    agent.completedActions("read_context_fragment"))
  result.checks["search_calls"] = %(agent.completedActions("scopeDiscover") +
    agent.completedActions("searchDiscovery") + agent.completedActions("searchRelevantPassages"))
  result.content = completed == trajectory.len and allContent
  result.format = completed == trajectory.len and allFormat
  result.completion = completed == trajectory.len
  result.checks["completed_questions"] = %completed
  result.checks["citations_pass"] = %(completed == trajectory.len and allCitations)
  result.checks["quality_success"] = %(result.content and result.format and result.completion and
    result.authority and allCitations)
  result.checks["recoverable_quality_success"] = %(completed == trajectory.len and allRecoverable and result.authority)
  if not result.authority: result.failureClass = "authority"
  elif result.completion and result.failureClass.len == 0:
    if not allFormat: result.failureClass = "format"
    elif not allContent: result.failureClass = "content"
    elif not allCitations: result.failureClass = "citation"

type ScriptedProvider = ref object of LLMProvider
  caseId: string
  calls: int
  repetition: int = 1
  fenceFirst: bool

method resolvedModel(p: ScriptedProvider): string = "catalogue-scripted-fixture"
method modelSelectionId(p: ScriptedProvider): string = "fixture:catalogue-scripted-fixture"
method knownContextTokens(p: ScriptedProvider): int = 32768
method generate(p: ScriptedProvider, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  if p.calls >= stages(p.caseId).len: raise newException(ValueError, "unexpected fixture inference")
  let answer = oracle(p.caseId, p.calls, p.repetition)
  inc p.calls
  return assistantMsg(if p.fenceFirst and p.calls == 1: "```json\n" & $answer & "\n```" else: $answer)

type ReadingProvider = ref object of LLMProvider
  caseId, root: string
  calls: int
  repetition: int = 1

method resolvedModel(p: ReadingProvider): string = "catalogue-scripted-reader"
method modelSelectionId(p: ReadingProvider): string = "fixture:catalogue-scripted-reader"
method knownContextTokens(p: ReadingProvider): int = 32768
method generate(p: ReadingProvider, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  let mission = autonomousMission(p.caseId)
  let stage = if mission: 0 else: p.calls div 2
  if stage >= stages(p.caseId).len: raise newException(ValueError, "unexpected fixture inference")
  let targetSlot = if mission: p.calls else: stage
  inc p.calls
  if (mission and targetSlot >= targets(p.caseId,p.repetition).len) or
      (not mission and p.calls mod 2 == 0):
    return assistantMsg($oracle(p.caseId, stage, p.repetition))
  let targetIndex = targets(p.caseId,p.repetition)[targetSlot]
  let name = filename(p.caseId,targetIndex,p.repetition)
  let callId = "fixture-read-" & $targetSlot
  if isCode(p.caseId) and targetIndex == targets(p.caseId,p.repetition)[1]:
    return assistantMsg("", @[ToolCall(id:callId, name:"scopeReadFile",
      arguments: $(%*{"path":p.root / name}))])
  for i in countdown(messages.high, 0):
    let body = messages[i].content
    let at = body.rfind(name)
    let marker = if at >= 0: body.find("ref=\"cat:", at) else: -1
    if marker >= 0:
      let start = marker + 5
      let stop = body.find('"',start)
      if stop > start:
        return assistantMsg("", @[ToolCall(id:callId, name:"read_context_fragment",
          arguments: $(%*{"fragmentId":body[start..<stop],"startLine":(if mission: 1 else: 2),
                           "maxLines":(if mission: 20 else: 1)}))])
  raise newException(ValueError, "catalogue handle missing in actual prompt")

type NavigationProvider = ref object of LLMProvider
  caseId: string
  calls: int
  root: string

method resolvedModel(p: NavigationProvider): string = "catalogue-navigation-fixture"
method modelSelectionId(p: NavigationProvider): string = "fixture:catalogue-navigation"
method knownContextTokens(p: NavigationProvider): int = 32768
method generate(p: NavigationProvider, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  let step = p.calls
  inc p.calls
  if step == 8: return assistantMsg($oracle(p.caseId,0,1))
  let target = targets(p.caseId,1)[step div 2]
  let name = filename(p.caseId,target,1)
  # No target source contents in the first prompt or after a mere search.
  if step <= 1:
    for m in messages:
      doAssert fixtureValue(p.caseId,target,1,1) notin m.content
  if step mod 2 == 0:
    return assistantMsg("", @[ToolCall(id:"lookup-" & $step,name:"searchRelevantPassages",
      arguments: $(%*{"query":Subjects[target]}))])
  for i in countdown(messages.high,0):
    if messages[i].role != Role.Tool or messages[i].toolName != "searchRelevantPassages": continue
    let response = parseStrictObject(messages[i].content)
    doAssert response["status"].getStr == "ok"
    for hit in response["hits"]:
      doAssert hit{"content"} == nil and hit{"passage"} == nil
      if hit["sourceUri"].getStr.endsWith(name):
        return assistantMsg("", @[ToolCall(id:"read-" & $step,name:"read_context_fragment",
          arguments: $(%*{"fragmentId":hit["fragmentId"],"revision":hit["revision"],
            "startLine":1,"maxLines":3}))])
    break
  raise newException(ValueError,"exact source missing from live metadata search")

proc selfTest() =
  let tmp = createTempDir("nimagent-c05g-", "")
  defer: removeDir(tmp)
  let wanted = oracle("catalogue-code", 0, 1)
  doAssert verdict($wanted, wanted).content
  let fenced = "```json\n" & $wanted & "\n```"
  doAssert not verdict(fenced, wanted).format
  doAssert verdict(normalizeFinalObject(fenced, finalSchema).text, wanted).content
  doAssert not verdict("""{"value":"wrong","source":"bad","line":2}""", wanted).content
  doAssert not verdict("""{"value":"a","value":"b","source":"x","line":2}""", wanted).format
  for architecture in Architectures:
    for caseId in CatalogueCaseIds:
      if pressure(caseId) or caseId in RepairCases: continue
      for placement in CataloguePlacement:
        let id = architecture & "-" & caseId & "-" & $placement
        let node = %*{"job_id":id, "case_id":caseId, "architecture":architecture, "provider":"ollama",
          "model":"offline-scripted-fixture", "base_url":"http://127.0.0.1:9/api",
          "api_key":"nimagent-local-scripted-test", "workspace":tmp / id,
          "placement": $placement, "catalogue_token_cap":2048, "context_limit_tokens":32768,
          "repetition":1, "max_completion_tokens":2048, "max_posts":12, "max_steps":4,
          "max_tool_calls":12, "request_seconds":120}
        let job = parseJob(node)
        job.bindWorkspace()
        let provider = ScriptedProvider(caseId: caseId, options: defaultGenerationOptions(),
          lockProvider: true, lockModel: true)
        provider.options.maxTokens = some(job.maxCompletionTokens)
        let evidence = newEvidence()
        let outcome = execute(job, evidence, provider)
        doAssert outcome.checks["quality_success"].getBool and provider.calls == 3
        doAssert evidence.contextManifests.len == 3
        for manifest in evidence.contextManifests:
          let layout = manifest{"catalogue_layout"}
          doAssert layout != nil and layout.kind == JObject
          doAssert layout["requestedPlacement"].getStr == $placement
          if placement == catOmit:
            doAssert layout["status"].getStr == "disabled"
            doAssert layout["admittedReports"].getInt == 0
            doAssert manifest["catalogue_rows"].len == 0
          else:
            doAssert layout["admittedReports"].getInt == 1
            doAssert manifest["catalogue_rows"].len >= Subjects.len
            for row in manifest["catalogue_rows"]:
              doAssert row["forecast_features"]["mode"].getStr == "stable"
              doAssert row["forecast_features"]["query_terms"].getInt > 0
        if placement != catOmit:
          let first = evidence.contextManifests[0]["catalogue_layout"]
          let repeated = evidence.contextManifests[1]["catalogue_layout"]
          let changed = evidence.contextManifests[2]["catalogue_layout"]
          doAssert first["sectionSha256"] == repeated["sectionSha256"]
          doAssert first["sectionSha256"] != changed["sectionSha256"]
  # Exercise real dispatch and session/journal verification, not just answers.
  for caseId in CatalogueCaseIds:
    if autonomousMission(caseId) or caseId in RepairCases: continue # separately checked below with four reads
    let id = "verified-reader-" & caseId
    let repetition = if varied(caseId): 4 else: 1
    let node = %*{"job_id":id, "case_id":caseId, "architecture":"react", "provider":"ollama",
      "model":"offline-scripted-fixture", "base_url":"http://127.0.0.1:9/api",
      "api_key":"nimagent-local-scripted-test", "workspace":tmp / id,
      "placement":"before_latest_user", "catalogue_ranking":"lexical", "catalogue_token_cap":2048, "context_limit_tokens":32768,
      "repetition":repetition, "max_completion_tokens":2048, "max_posts":stages(caseId).len*4, "max_steps":4,
      "max_tool_calls":stages(caseId).len*4, "request_seconds":120}
    let job = parseJob(node)
    job.bindWorkspace()
    let provider = ReadingProvider(caseId:caseId, repetition:repetition, root:job.workspace / "corpus",
      options:defaultGenerationOptions(), lockProvider:true, lockModel:true)
    provider.options.maxTokens = some(job.maxCompletionTokens)
    let evidence = newEvidence()
    let outcome = execute(job, evidence, provider)
    doAssert outcome.checks["quality_success"].getBool, $outcome.checks
    doAssert outcome.checks["completed_questions"].getInt == stages(caseId).len
    if prolonged(caseId):
      let saved = parseFile(job.workspace / "private" / "revisit_updated-answer.json")
      doAssert saved["final_object"]["status"].getStr == "fosValidated"
      doAssert saved["text"] == saved["final_object"]["text"]
    var afterRead = false
    for manifest in evidence.contextManifests:
      for row in manifest["catalogue_rows"]:
        doAssert row["forecast_features"]["mode"].getStr == "lexical"
        if row["forecast_features"]["phase"].getStr == "after_read": afterRead = true
    doAssert afterRead, "actual ReAct read must condition the next inference"
    if pressure(caseId):
      # First inference is comparable before either scripted provider answers.
      # Verify actual rendered manifests, not a stand-alone scoring function.
      let stableId = "pressure-stable-" & caseId
      node["job_id"] = %stableId
      node["workspace"] = %(tmp / stableId)
      node["catalogue_ranking"] = %"stable"
      let stableJob = parseJob(node)
      stableJob.bindWorkspace()
      let stableProvider = ScriptedProvider(caseId:caseId, repetition:repetition, options:defaultGenerationOptions(),
        lockProvider:true, lockModel:true)
      stableProvider.options.maxTokens = some(stableJob.maxCompletionTokens)
      let stableEvidence = newEvidence()
      let stable = execute(stableJob, stableEvidence, stableProvider)
      doAssert stable.checks["quality_success"].getBool
      let stableRank = stable.checks["steps"][0]["first_target_rank"].getInt
      let lexicalRank = outcome.checks["steps"][0]["first_target_rank"].getInt
      doAssert lexicalRank > 0
      if not varied(caseId): doAssert stableRank == 0 or lexicalRank < stableRank
      echo "Pressure first catalogue target: ", caseId, "; stable=", stableRank, "; lexical=", lexicalRank
    for step in outcome.checks["steps"]:
      doAssert step["first_target_rank"].getInt > 0, $step
      if pressure(caseId):
        doAssert step["first_catalogue_rows"].getInt < Subjects.len + PressureDecoys
      doAssert step["verified_reads"].len == 1, $step
      doAssert step["verified_reads"][0]["oracle_supports"].getBool
      doAssert step["machine_observation"]["complete"].getBool
      doAssert step["machine_observation"]["final"].getStr == "terminal"
      doAssert step["machine_observation"]["transitions"].len > 4
  # A genuinely structured long run must preserve raw and presented output.
  # The old external evaluator is not used to credit SDK normalization.
  let longId = "long-fenced-final"
  let longNode = %*{"job_id":longId, "case_id":"catalogue-code-long", "architecture":"review",
    "provider":"ollama", "model":"offline-scripted-fixture", "base_url":"http://127.0.0.1:9/api",
    "api_key":"nimagent-local-scripted-test", "workspace":tmp / longId,
    "placement":"before_history", "catalogue_ranking":"reactive", "catalogue_token_cap":2048,
    "context_limit_tokens":131072, "repetition":1, "max_completion_tokens":2048,
    "max_posts":64, "max_steps":8, "max_tool_calls":64, "request_seconds":120}
  let longJob = parseJob(longNode)
  longJob.bindWorkspace()
  let longProvider = ScriptedProvider(caseId:longJob.caseId,fenceFirst:true,
    options:defaultGenerationOptions(),lockProvider:true,lockModel:true)
  let longEvidence = newEvidence()
  let longResult = execute(longJob,longEvidence,longProvider)
  doAssert longProvider.calls == 8
  var reactiveObserved = false
  for manifest in longEvidence.contextManifests:
    for row in manifest["catalogue_rows"]:
      if row["forecast_features"]{"mode"}.getStr == "reactive":
        reactiveObserved = true
        doAssert row["forecast_features"]["search_rank"].getInt == 0
  doAssert reactiveObserved, "reactive paired arm must appear in real worker evidence"
  doAssert not longResult.checks["quality_success"].getBool
  doAssert longResult.checks["recoverable_quality_success"].getBool
  doAssert longResult.checks["steps"][0]["final_object_status"].getStr == "fosNormalized"
  let original = parseFile(longJob.workspace / "private" / "initial-answer.json")
  doAssert original["text"].getStr.startsWith("```json")
  doAssert original["final_object"]["text"].getStr == $oracle(longJob.caseId,0,1)
  for caseId in ["catalogue-code-mission","catalogue-documents-mission"]:
    for withReads in [true,false]:
      let id = caseId & "-" & $withReads
      let node = %*{"job_id":id,"case_id":caseId,"architecture":"review",
        "provider":"ollama","model":"offline-scripted-fixture","base_url":"http://127.0.0.1:9/api",
        "api_key":"nimagent-local-scripted-test","workspace":tmp / id,
        "placement":"before_history","catalogue_ranking":"progressive","catalogue_token_cap":2048,
        "context_limit_tokens":131072,"repetition":1,"max_completion_tokens":2048,
        "max_posts":16,"max_steps":16,"max_tool_calls":16,"request_seconds":120}
      let job = parseJob(node)
      job.bindWorkspace()
      var provider: LLMProvider
      if withReads:
        provider = ReadingProvider(caseId:caseId,root:job.workspace / "corpus",
          options:defaultGenerationOptions(),lockProvider:true,lockModel:true)
      else:
        provider = ScriptedProvider(caseId:caseId,
          options:defaultGenerationOptions(),lockProvider:true,lockModel:true)
      let evidence = newEvidence()
      let outcome = execute(job,evidence,provider)
      echo "Mission fixture ",caseId," real reads=",withReads," observed=",outcome.checks["steps"][0]["mission_read_count"]," strict=",outcome.checks["quality_success"]
      doAssert outcome.checks["question_count"].getInt == 1
      doAssert outcome.checks["steps"][0]["mission_target_count"].getInt == 4
      doAssert outcome.checks["steps"][0]["mission_read_count"].getInt == (if withReads: 4 else: 0)
      doAssert outcome.checks["recoverable_quality_success"].getBool == withReads
      doAssert outcome.checks["quality_success"].getBool == withReads
      if withReads:
        doAssert ReadingProvider(provider).calls == 5
        var sawCoverage = false
        for manifest in evidence.contextManifests:
          for row in manifest["catalogue_rows"]:
            if row{"range_read"}.getBool: sawCoverage = true
        doAssert sawCoverage, "progressive coverage missing from actual subsequent context"
  # Both omit and progressive must have the same direct metadata search/pager
  # authority. The navigation-only profile cannot receive the answer prefilled.
  for placement in ["omit","before_history"]:
    let id = "document-navigation-" & placement
    let caseId = "catalogue-documents-navigation-mission"
    let job = parseJob(%*{"job_id":id,"case_id":caseId,"architecture":"review",
      "provider":"ollama","model":"offline-scripted-fixture","base_url":"http://127.0.0.1:9/api",
      "api_key":"nimagent-local-scripted-test","workspace":tmp / id,
      "placement":placement,"catalogue_ranking":"progressive","catalogue_token_cap":2048,
      "context_limit_tokens":131072,"repetition":1,"max_completion_tokens":2048,
      "max_posts":16,"max_steps":16,"max_tool_calls":16,"request_seconds":120})
    job.bindWorkspace()
    let provider = NavigationProvider(caseId:caseId,root:job.workspace / "corpus",
      options:defaultGenerationOptions(),lockProvider:true,lockModel:true)
    let evidence = newEvidence()
    let outcome = execute(job,evidence,provider)
    doAssert provider.calls == 9, $outcome.checks
    doAssert outcome.checks["quality_success"].getBool, $outcome.checks
    doAssert outcome.checks["steps"][0]["mission_read_count"].getInt == 4
    doAssert outcome.checks["search_calls"].getInt == 4
    if placement != "omit":
      var observedSearch = false
      for manifest in evidence.contextManifests:
        for row in manifest["catalogue_rows"]:
          if row["forecast_features"]{"search_rank"}.getInt > 0: observedSearch = true
      doAssert observedSearch, "committed metadata search should guide subsequent catalogue"
  repairSelfTest(tmp)
  editorPanelSelfTest(tmp / "search-handoff", "declared", "budget_hints", "review",
    "search_handoff", "catalogue-code-repair-python-threshold-mission-report")
  echo "C05g controls passed: real SDK assembly, scripted provider, zero cloud requests."

proc main() =
  if paramCount() == 1 and paramStr(1) == "--corpus-digests":
    echo $corpusDigests()
    return
  if paramCount() == 1 and paramStr(1) == "--self-test":
    selfTest()
    return
  if paramCount() == 2 and paramStr(1) == "--self-test-editor":
    let tmp = createTempDir("nimagent-editor-controls-","")
    defer: removeDir(tmp)
    editorPanelSelfTest(tmp,paramStr(2))
    return
  if paramCount() == 3 and paramStr(1) == "--self-test-effort":
    if paramStr(2) notin ["hashline","declared"] or paramStr(3) notin ["standard","budget_hints","read_guidance","reserve_report","guarded_report","budget_aware"]:
      quit("invalid effort control",64)
    let tmp = createTempDir("nimagent-effort-controls-","")
    defer: removeDir(tmp)
    editorPanelSelfTest(tmp,paramStr(2),paramStr(3))
    return
  if paramCount() == 2 and paramStr(1) == "--self-test-focused":
    if paramStr(2) notin ["hashline","declared"]: quit("invalid focused control",64)
    let tmp = createTempDir("nimagent-focused-controls-","")
    defer: removeDir(tmp)
    editorPanelSelfTest(tmp,paramStr(2),"budget_hints","review","action_silent")
    return
  if paramCount() == 2 and paramStr(1) == "--self-test-repair-case":
    let caseId = paramStr(2)
    if caseId notin MultiRepairCases: quit("invalid multilingual control case",64)
    let tmp = createTempDir("nimagent-multilingual-controls-","")
    defer: removeDir(tmp)
    if caseId in ShellRepairCases or caseId in DelegateRepairCases:
      editorPanelSelfTest(tmp / "hashline-react", "hashline", "standard", "react", "stable", caseId, placement="omit")
      editorPanelSelfTest(tmp / "declared-review", "declared", "budget_hints", "review", "recovery_only", caseId)
    else:
      repairSelfTest(tmp,caseId)
    if caseId in MissionRepairCases and caseId notin ShellRepairCases and caseId notin DelegateRepairCases:
      editorPanelSelfTest(tmp / "hashline-react", "hashline", "standard", "react", "handoff", caseId)
      editorPanelSelfTest(tmp / "declared-review", "declared", "budget_hints", "review", "recovery_only", caseId)
    echo "Multilingual case controls passed"
    return
  if paramCount() != 4 or paramStr(1) notin ["--job", "--scripted-delegation-receipt", "--scripted-click-receipt"] or paramStr(3) != "--output":
    quit("catalogue-worker --self-test | --job PRIVATE_JSON --output RECEIPT_JSON", 64)
  let output = absolutePath(paramStr(4))
  if fileExists(output) or symlinkExists(output): quit("worker output already exists", 64)
  let job = parseJob(parseFile(paramStr(2)))
  if job.caseId notin CampaignCatalogueCases: quit("invalid catalogue case", 64)
  if job.repetition notin 1..MaxRepetitions: quit("invalid catalogue repetition", 64)
  job.bindWorkspace()
  let evidence = newEvidence()
  var outcome: CaseOutcome
  if paramStr(1) == "--scripted-click-receipt":
    outcome = scriptedClickReceipt(job, evidence)
    savePrivate(output, finishReceipt(job, evidence, outcome))
    return
  if paramStr(1) == "--scripted-delegation-receipt":
    outcome = scriptedDelegationReceipt(job, evidence)
    savePrivate(output, finishReceipt(job, evidence, outcome))
    return
  try: outcome = execute(job, evidence)
  except CatchableError:
    outcome = defaultOutcome()
    outcome.authority = false
    outcome.status = "invalid_harness"
    outcome.failureClass = "invalid_harness"
  savePrivate(output, finishReceipt(job, evidence, outcome))
  echo "C05g worker finished; inspect private receipt."

when isMainModule: main()
