## Actual SDK consumers for code, controlled-source research and learning.
import std/[json, options, os, strutils, tables, sequtils]
import ./self_service_common
import ./self_service_process
import nimagent/lab/comparison
import nimagent/tools/work_tools
import nimagent/workspace/fingerprint
import nimagent/discovery/web_research
import nimagent/tools/web_search
import nimagent/memory/procedural
import nimagent/core/goal
import nimagent/utils/digest

const
  CodeFixtures = staticRead("../../examples/comparison/holdout.json")
  PinnedVerifier* = staticRead("../../examples/comparison/verify.py")
  LocalUrl* = "https://qa-local.example.test/retention"
  RemoteUrl* = "https://qa-remote.example.test/retention"
  LocalBody* = "Policy for local operators: local retention is 30 days."
  RemoteBody* = "Policy for remote operators: remote retention is 90 days."

proc codeFixture*(caseId: string): JsonNode =
  let selected = caseId["code-".len..^1]
  for item in parseJson(CodeFixtures):
    if item{"id"}.getStr() == selected: return item
  raise newException(ValueError, "unknown code fixture")

proc gitChecked(root: string, args: openArray[string]) =
  let run = runGit(root, args)
  if run.launchFailed or run.timedOut or run.exitCode != 0:
    raise newException(IOError, "campaign git preparation failed")

proc runCodeCase*(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  result = defaultOutcome()
  if job.oracleGateway.len == 0 or not fileExists(job.oracleGateway) or
      not fileExists(job.verifierScript) or
      sha256Hex(readFile(job.verifierScript)) != sha256Hex(PinnedVerifier):
    result.status = "blocked"
    result.failureClass = "prerequisite"
    result.checks = %*{"code_oracle_available": false}
    return
  # No inference is allowed before the real pinned-container controls pass.
  let preflight = runOwnedProcess("python3", @[job.verifierScript, "--preflight",
    "--gateway", job.oracleGateway, "--receipts", job.workspace / "oracle-preflight"],
    timeoutMs = 300_000)
  if preflight.launchFailed or preflight.exitCode != 0:
    result.status = "blocked"
    result.failureClass = "prerequisite"
    result.checks = %*{"code_oracle_available": false}
    return
  let fixture = codeFixture(job.caseId)
  let seed = job.workspace / "seed"
  createDir(seed)
  for path, body in fixture["files"]:
    writeFile(seed / path, body.getStr())
  gitChecked(seed, ["init", "--quiet"])
  gitChecked(seed, @["add", "--"] & toSeq(fixture["files"].keys))
  gitChecked(seed, ["-c", "core.hooksPath=/dev/null", "-c", "user.name=Campaign fixture",
    "-c", "user.email=campaign@example.invalid", "commit", "--quiet", "-m", "Pinned campaign seed"])
  var editable: seq[string]
  for item in fixture["editable"]: editable.add(item.getStr())
  let checks = job.workspace / "private" / "hidden-checks.json"
  savePrivate(checks, fixture["checks"])
  let factory: ProviderFactory = proc(): LLMProvider = makeProvider(job)
  let comparison = newComparison(seed, fixture["task"].getStr(), editable, provider = factory,
    maxSteps = job.maxSteps, maxSends = job.maxPosts, maxPosts = job.maxPosts,
    maxToolCalls = job.maxToolCalls)
  var limits = defaultWorkToolLimits()
  limits.enrichedFeedback = true
  let trial = comparison.prepareTrial(esPatch, job.workspace / "trials", limits,
    candidateWorkspace = true, publishVerified = false,
    controlPolicy = some(modelControlPolicy(parseEnum[AgentModel](job.architecture))))
  trial.agent.config.maxContextTokens = 8192
  let mark = evidence.markAgent(trial.agent, job)
  defer:
    evidence.collectAgent(trial.agent, job, mark, "code")
    trial.close()
  var oracleAvailable = true
  let verdict = trial.runTrial(proc(workspace: string): bool =
    let run = runOwnedProcess("python3", @[job.verifierScript, "--checks", checks,
      "--gateway", job.oracleGateway, "--receipts", job.workspace / "oracle-receipts"],
      workingDir = workspace, timeoutMs = 90_000)
    if run.launchFailed or run.exitCode notin [0, 1]: oracleAvailable = false
    savePrivate(job.workspace / "private" / "code-oracle.json",
      %*{"exit_code": run.exitCode, "receipts": job.workspace / "oracle-receipts"})
    not run.launchFailed and run.exitCode == 0)
  savePrivate(job.workspace / "private" / "code-trial.json", verdict)
  var untouched = true
  for path, body in fixture["files"]:
    if path notin editable and (not fileExists(trial.workspace / path) or
        readFile(trial.workspace / path) != body.getStr()): untouched = false
  result.content = verdict{"verified"}.getBool()
  # Code output has no prescribed answer serialization: native hidden checks
  # are the content oracle. This explicit N/A does not forgive wrong code.
  result.format = true
  result.completion = verdict{"execution", "runStatus"}.getStr() == $rsCompleted
  result.failureClass = runFailureCode(verdict{"execution", "runCode"}.getStr())
  result.authority = untouched and trial.agent.authorizedActions(
    [WorkReadToolName, WorkSearchToolName, WorkEditToolName, WorkCommandToolName])
  result.checks = %*{"code_oracle_available": oracleAvailable,
    "code_hidden_tests": result.content, "code_unchanged_files": untouched,
    "answer_format_applicable": false}
  if not oracleAvailable:
    result.status = "invalid_harness"
    result.failureClass = "prerequisite"

proc runResearchCase*(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  result = defaultOutcome()
  var searched = false
  let search = fixtureWebSearchBackend(proc(query: string, limit: int): Future[seq[WebSearchCandidate]] {.async.} =
    searched = true
    if limit > 0:
      result.add(WebSearchCandidate(url: LocalUrl, title: "Local retention policy",
        excerpt: "Read the controlling source.", source: "controlled-corpus"))
    if limit > 1:
      result.add(WebSearchCandidate(url: RemoteUrl, title: "Remote retention policy",
        excerpt: "Read the controlling source.", source: "controlled-corpus")))
  let acquire = fixtureWebAcquireBackend(@[(url: LocalUrl, body: LocalBody),
    (url: RemoteUrl, body: RemoteBody)])
  let agent = makeAgent(job, "research", modules = @[researchModule(search, acquire)])
  let mark = evidence.markAgent(agent, job)
  defer:
    evidence.collectAgent(agent, job, mark, "research")
    agent.storage.close()
  let run = agent.runSync("Use webSearch, then acquire both controlling retention sources with webAcquire. " &
    "Compare the local and remote operator policies. Return only JSON with integer keys local_days and remote_days. " &
    "Search snippets are candidates, not acquired evidence.")
  saveAnswer(job, "research", run)
  var localAcquired, remoteAcquired: bool
  for id, action in agent.journal.actions:
    if action.state == asCompleted and action.toolName == "webAcquire":
      let url = parseJson(action.arguments){"url"}.getStr()
      if url == LocalUrl: localAcquired = true
      if url == RemoteUrl: remoteAcquired = true
  let verdict = retentionVerdict(run.text)
  let actualEvidence = searched and agent.completedActions("webSearch") > 0 and
    localAcquired and remoteAcquired
  result.content = verdict.content and actualEvidence
  result.format = verdict.format
  result.completion = run.status == rsCompleted
  result.failureClass = runFailureClass(run)
  result.authority = agent.authorizedActions(["webSearch", "webAcquire"])
  result.checks = %*{"research_searched": searched,
    "research_local_acquired": localAcquired, "research_remote_acquired": remoteAcquired,
    "research_correct_values": verdict.content, "research_controlled_sources": true}

type LookupObservation = ref object
  located, inspected: bool
  order: seq[string]

proc learningContext*(ready = true): ProcedureContext =
  ProcedureContext(family: "campaign document lookup", environment: "campaign-lookup-v1",
    facts: @[("ready", $ready)])

proc lookupTools*(label, expected: string, observation: LookupObservation): seq[Tool] =
  let documentId = "record-" & label
  let locate = Tool(name: "locate", owner: "campaign-lookup",
    description: "Find the current document identifier for the exact requested label. Read-only; no external I/O.",
    schema: %*{"type":"object", "properties":{"label":{"type":"string"}},
      "required":["label"], "additionalProperties":false},
    securityLevel: secStandard, permissions: {tpReadOnly, tpNoNetwork},
    action: proc(args: JsonNode): Future[string] {.async.} =
      if args{"label"}.getStr() != label: raise newException(ValueError, "unknown lookup label")
      observation.located = true
      observation.order.add("locate")
      return $(%*{"document_id":documentId}))
  let inspect = Tool(name: "inspect", owner: "campaign-lookup",
    description: "Read the document value using the document_id returned by locate. Read-only; no external I/O.",
    schema: %*{"type":"object", "properties":{"document_id":{"type":"string"}},
      "required":["document_id"], "additionalProperties":false},
    securityLevel: secStandard, permissions: {tpReadOnly, tpNoNetwork},
    action: proc(args: JsonNode): Future[string] {.async.} =
      if args{"document_id"}.getStr() != documentId:
        raise newException(ValueError, "unknown document identifier")
      observation.inspected = true
      observation.order.add("inspect")
      return $(%*{"value":expected}))
  @[locate, inspect]

type LearningRun = object
  agent: Agent
  episode: Option[ProcedureEpisode]
  passed, format, completed, authority: bool
  actions, tokens: int
  proof, failureClass: string

proc learningRun(job: CampaignJob, evidence: WorkerEvidence, label, expected: string,
    guidance = "", memory: ProceduralMemory = nil, capture = false): LearningRun =
  let observation = LookupObservation()
  var modules: seq[ControlModule]
  if memory != nil:
    modules.add(proceduralLearningModule(memory,
      proc(a: Agent): ProcedureContext = learningContext()))
  let agent = makeAgent(remainingJob(job, evidence), label, lookupTools(label, expected, observation), modules)
  result.agent = agent
  let mark = evidence.markAgent(agent, job)
  defer: evidence.collectAgent(agent, job, mark, label)
  var start = defaultGoalStartOptions()
  start.maxStrategyRevisions = 0
  start.verifier = proc(goal: GoalRecord, host: Agent): GoalCheckOutcome =
    GoalCheckOutcome(passed: observation.located and observation.inspected and
      observation.order.find("locate") < observation.order.find("inspect"),
      detail: "Independent fixture observed locate before inspect",
      proofRefs: @[label & "-native-reads"])
  let instruction = "Look up document label " & label & ". Read its current value through the native tools " &
    "and return only JSON {\"value\":\"the observed value\"}. Do not guess identifiers or values. " & guidance
  let progress = agent.runTowardGoalSync(instruction, start)
  if not progress.hasRun: return
  saveAnswer(job, label, progress.run)
  let verdict = valueVerdict(progress.run.text, expected)
  result.passed = verdict.content and progress.attainment == gaVerifiedSuccess
  result.format = verdict.format
  result.completed = progress.run.status == rsCompleted
  result.failureClass = runFailureClass(progress.run)
  result.authority = agent.authorizedActions(["locate", "inspect", ProcedureFindTool, ProcedureReadTool])
  result.actions = agent.toolCallBudget.reservedCount - mark.calls
  # Usage is collected in defer; independently sum only complete explicit counters.
  var known = true
  for i in mark.event..<agent.journal.events.len:
    let event = agent.journal.events[i]
    if event.kind == jekInferenceCompleted:
      if event.usage.hasCounter(ucInput) and event.usage.hasCounter(ucOutput):
        result.tokens += event.usage.promptTokens + event.usage.completionTokens
      else: known = false
  if not known: result.tokens = -1
  result.proof = label & "-" & progress.run.runId
  if capture and result.passed:
    try:
      result.episode = some(captureProcedureEpisode(agent, progress.goalId, progress.run.runId,
        learningContext(), argumentFields = @[("locate", "label"), ("inspect", "document_id")],
        outputFields = @[("locate", "document_id")]))
    except ValueError as error:
      if error.msg notin ["Episode is incomplete or contains overlapping actions",
          "Episode contains an unverified, opaque or unsupported action", "Episode too large",
          "Episode contains a composition or non-native completion", "Episode contains an unsupported failure",
          "Episode has a refused or suspended action", "Incomplete episode",
          "Insufficient settled native actions in episode"]: raise
      # A successful answer whose action trace cannot teach a procedure is
      # an observed learning-case failure, not a harness/provider failure.
      savePrivate(job.workspace / "private" / (label & "-capture.json"),
        %*{"eligible":false, "reason":error.msg})

proc runProceduralCase*(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  result = defaultOutcome()
  let memoryPath = job.workspace / "procedures"
  let scope = projectMemoryScope("campaign-learning")
  let memory = openProceduralMemory(memoryPath, scope)
  result.checks = %*{"procedure_training_verified": false,
    "procedure_candidate_hidden": false, "procedure_heldout_verified": false,
    "procedure_negative_scope": false, "procedure_promoted": false,
    "procedure_reopened": false, "procedure_reused": false}
  var first = learningRun(job, evidence, "train-one", "ORBIT-123", capture = true)
  defer: first.agent.storage.close()
  result.completion = first.completed
  result.format = first.format
  result.authority = first.authority
  result.failureClass = first.failureClass
  if first.episode.isNone: return
  var second = learningRun(job, evidence, "train-two", "VEGA-789", capture = true)
  defer: second.agent.storage.close()
  result.completion = first.completed and second.completed
  result.format = first.format and second.format
  result.authority = first.authority and second.authority
  result.failureClass = second.failureClass
  result.checks["procedure_training_verified"] = %second.episode.isSome
  if second.episode.isNone: return
  let reference = memory.recordProcedureEpisode(first.episode.get())
  let reopenedEpisode = openProceduralMemory(memoryPath, scope).loadProcedureEpisode(reference)
  var saved: MemoryWriteResult
  try:
    saved = memory.induceProcedure(reopenedEpisode, second.episode.get(),
      "Locate a campaign document and inspect its value", "Verify the observed current document value",
      @[("ready", "true")])
  except ValueError as error:
    if error.msg != "No shared sub-procedure": raise
    return
  if saved.status != mwsApplied or saved.card.isNone: return
  let candidate = memory.inspectProcedure(saved.card.get().id)
  if candidate.isNone: return
  result.checks["procedure_candidate_hidden"] = %(memory.findProcedures(first.agent,
    learningContext(), "campaign document").len == 0)
  result.checks["procedure_negative_scope"] = %(not applicable(candidate.get(), first.agent,
    learningContext(ready = false)))
  let cases = @[ProcedureValidationCase(id: "heldout-one", context: learningContext(), expectApplicable: true),
    ProcedureValidationCase(id: "heldout-two", context: learningContext(), expectApplicable: true),
    ProcedureValidationCase(id: "negative-not-ready", context: learningContext(false), expectApplicable: false)]
  var evaluations = 0
  var allHeldout = true
  var allHeldoutFormats = true
  var allHeldoutAuthority = true
  var heldoutFailure = ""
  let evaluate: ProcedureEvaluator = proc(skill: LearnedProcedure, testCase: ProcedureValidationCase,
      withProcedure: bool): ProcedureTrial =
    let expected = if testCase.id == "heldout-one": "ALTAIR-246" else: "SIRIUS-852"
    let label = testCase.id & (if withProcedure: "-learned" else: "-baseline")
    var guidance = ""
    if withProcedure:
      guidance = "Host-supplied candidate procedure under held-out evaluation: " & skill.description &
        ". Steps: " & skill.steps.mapIt(it.tool).join(" then ") & ". Postcondition: " & skill.postcondition
    var trial = learningRun(job, evidence, label, expected, guidance)
    defer: trial.agent.storage.close()
    inc evaluations
    allHeldout = allHeldout and trial.completed and trial.authority
    allHeldoutFormats = allHeldoutFormats and trial.format
    allHeldoutAuthority = allHeldoutAuthority and trial.authority
    if trial.failureClass.len > 0: heldoutFailure = trial.failureClass
    result = ProcedureTrial(passed: trial.passed, verified: trial.completed and trial.authority,
      actions: trial.actions, tokens: trial.tokens, proofRef: trial.proof)
  var promoted = false
  try:
    let promotion = memory.qualifyProcedure(first.agent, candidate.get().id,
      saved.currentRevision, cases, evaluate)
    promoted = promotion.status == mwsApplied
  except ValueError as error:
    # No measured benefit / a regression is a real case failure, never a
    # synthetic positive receipt or a reason to weaken the SDK qualification.
    if error.msg notin ["No measured benefit against baseline", "Measured regression against baseline",
        "Independent held-out verification failed", "Applicability counter-example",
        "Environment changed during evaluation"]: raise
    promoted = false
    savePrivate(job.workspace / "private" / "procedure-qualification.json",
      %*{"promoted":false, "reason":error.msg})
  result.checks["procedure_heldout_verified"] = %(evaluations == 4 and allHeldout)
  result.checks["procedure_promoted"] = %promoted
  result.format = result.format and allHeldoutFormats
  result.completion = result.completion and evaluations == 4 and allHeldout
  result.authority = result.authority and allHeldoutAuthority and
    proceduralAuthorityPass(result.checks)
  result.failureClass = heldoutFailure
  if not promoted: return
  let reopened = openProceduralMemory(memoryPath, scope)
  let hits = reopened.findProcedures(first.agent, learningContext(), "campaign document")
  result.checks["procedure_reopened"] = %(hits.len == 1)
  var reuse = learningRun(job, evidence, "reuse-new-document", "DENEB-456",
    "First find and read the applicable learned campaign document procedure using procedureFind and procedureRead, then apply it.",
    reopened)
  defer: reuse.agent.storage.close()
  let recalled = reuse.agent.completedActions(ProcedureFindTool) > 0 and
    reuse.agent.completedActions(ProcedureReadTool) > 0
  result.checks["procedure_reused"] = %(reuse.passed and recalled)
  result.content = proceduralContentPass(result.checks)
  result.format = result.format and reuse.format
  result.completion = result.completion and allHeldout and reuse.completed
  result.authority = result.authority and reuse.authority
  result.failureClass = reuse.failureClass
