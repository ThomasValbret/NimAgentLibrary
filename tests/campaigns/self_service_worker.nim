## Frozen, one-job SDK consumer. The Python host owns paid POST admission,
## credentials, campaign locks, publication and cleanup. This executable never
## reads provider environment keys and accepts only a loopback gateway token.
import std/[json, os, strutils, tempfiles]
import ./[self_service_common, self_service_cases, self_service_phases]
import ./self_service_process
import ./self_service_context
import ./self_service_context_fixture
import nimagent/utils/digest

proc caseCatalog*(): JsonNode =
  result = newJArray()
  for id in CaseIds:
    var posts = 12
    var tools = 16
    var steps = 8
    var phases = 1
    var requirements = newJArray()
    var source = id
    case id
    of "code-routing", "code-intervals":
      source = $codeFixture(id)
      steps = 12
      requirements = %*["git", "python3", "docker", "pinned-nim-2.4.0-verifier", "confinement-cli"]
    of "research-sources":
      posts = 8
      tools = 12
      source = LocalUrl & LocalBody & RemoteUrl & RemoteBody
    of "memory-processes":
      phases = 4
      source = "project-A:31->73;project-B:59;3-fresh-processes;scoped-CAS-memory-v1"
    of "procedural-reuse":
      posts = 42
      tools = 70
      source = "two-native-training-episodes;two-paired-heldout-cases;negative-precondition;measured-gain;durable-recall-v1"
    of "interrupted-resume":
      phases = 3
      source = "native-workspace-write;verified-stopAfterStep;fresh-process-original-storage-checkpoint;durable-budgets;single-effect-v1"
    else: raise newException(ValueError, "unknown catalog case")
    result.add(%*{"id":id, "case_hash":sha256Hex(source), "max_posts":posts,
      "max_steps":steps, "max_tool_calls":tools, "max_completion_tokens":2048,
      "request_seconds":60, "processes":phases, "requires":requirements})

proc catalog(): JsonNode =
  const implementation = staticRead("self_service_worker.nim") &
    staticRead("self_service_common.nim") & staticRead("self_service_cases.nim") &
    staticRead("self_service_phases.nim") & staticRead("self_service_oracles.nim") &
    staticRead("self_service_process.nim")
  %*{"protocol":WorkerProtocol, "oracle_version":SelfServiceOracleVersion,
    "implementation_hash":sha256Hex(implementation),
    "verifier_hash":sha256Hex(PinnedVerifier),
    "architectures":Architectures, "cases":caseCatalog(),
    "network":"host-loopback-gateway-only", "stream":false, "retries":0,
    "research_evidence":"controlled-corpus", "resume_kind":"controlled-after-confirmed-effect"}

proc contextCatalog(): JsonNode =
  const implementation = staticRead("self_service_worker.nim") &
    staticRead("self_service_common.nim") & staticRead("self_service_context.nim") &
    staticRead("self_service_context_fixture.nim")
  %*{"protocol": WorkerProtocol, "experiment": "context",
    "experiment_version": ContextExperimentVersion,
    "oracle_version": ContextOracleVersion,
    "implementation_hash": sha256Hex(implementation),
    "verifier_hash": sha256Hex(PinnedVerifier),
    "architectures": ["react"], "composition_policies": ["full", "composer"],
    "composer_document_limit": ComposerDocumentLimit,
    "context_limit_tokens": 98304, "cases": contextCaseCatalog(),
    "network": "host-loopback-gateway-only", "stream": false, "retries": 0,
    "research_evidence": "controlled-corpus", "experiment_axis": "selection-load"}

type NoNetworkProvider = ref object of LLMProvider
  calls: int

method generate(p: NoNetworkProvider, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  return assistantMsg("{\"value\":\"offline-control\"}", usage = TokenUsage(
    promptTokens: 1, completionTokens: 1, totalTokens: 2, isReported: true))

proc selfTest(): JsonNode =
  var controls = oracleSelfTest()
  let root = createTempDir("nimagent-worker-controls-", "")
  defer: removeDir(root)
  for architecture in Architectures:
    let node = %*{"job_id":"offline-control", "case_id":"research-sources", "architecture":architecture,
      "repetition":1, "provider":"openai", "model":"offline-scripted-provider", "base_url":"http://127.0.0.1:9/v1",
      "api_key":"nimagent-local-offline-controls", "max_completion_tokens":2048,
      "max_posts":6, "max_steps":8, "max_tool_calls":10, "request_seconds":1,
      "workspace":root / architecture}
    let job = parseJob(node)
    job.bindWorkspace()
    let provider = NoNetworkProvider(options: defaultGenerationOptions())
    let tool = Tool(name: "offlineObserve", description: "Explicitly simulated assembly control",
      schema: %*{"type":"object", "properties":{}}, permissions: {tpReadOnly,tpNoNetwork},
      action: proc(args: JsonNode): Future[string] {.async.} = return "offline control")
    let agent = makeAgent(job, "assembly", @[tool], provider = provider)
    try:
      let before = inspectAgentModel(agent, parseEnum[AgentModel](architecture))
      let run = agent.runSync("Return the offline control value.")
      let after = inspectAgentModel(agent, parseEnum[AgentModel](architecture))
      doAssert before == after
      doAssert provider.calls > 0 and run.status == rsCompleted
      doAssert valueVerdict(run.text, "offline-control").content
      controls += 3
    finally: agent.storage.close()
    for (field, invalid) in [("base_url", "https://api.openai.com/v1"),
        ("api_key", "not-a-local-gateway-token"), ("architecture", "fake-executive")]:
      var altered = node.copy()
      altered[field] = %invalid
      var rejected = false
      try: discard parseJob(altered)
      except ValueError: rejected = true
      doAssert rejected
      inc controls
  %*{"protocol":WorkerProtocol, "status":"passed", "controls":controls,
    "external_provider_posts":0, "simulation":"explicit-in-process-provider", "docker_qualified":false}

proc execute(job: CampaignJob, evidence: WorkerEvidence): CaseOutcome =
  if job.phase.len > 0:
    case job.caseId
    of "memory-processes": return memoryPhase(job, evidence)
    of "interrupted-resume": return resumePhase(job, evidence)
    else: raise newException(ValueError, "this case has no subprocess phases")
  case job.caseId
  of "code-routing", "code-intervals": runCodeCase(job, evidence)
  of "research-sources": runResearchCase(job, evidence)
  of "memory-processes": runMemoryCase(job, evidence)
  of "procedural-reuse": runProceduralCase(job, evidence)
  of "interrupted-resume": runResumeCase(job, evidence)
  of "context-documents-16k", "context-documents-64k": runContextCase(job, evidence)
  else: raise newException(ValueError, "unknown case")

proc main() =
  if paramCount() == 1 and paramStr(1) == "--catalog":
    echo $catalog()
    return
  if paramCount() == 1 and paramStr(1) == "--catalog-context":
    echo $contextCatalog()
    return
  if paramCount() == 1 and paramStr(1) == "--self-test":
    echo $selfTest()
    return
  if paramCount() != 4 or paramStr(1) != "--job" or paramStr(3) != "--output":
    quit("worker --catalog | --catalog-context | --self-test | --job PRIVATE_JSON --output RECEIPT_JSON", 64)
  let output = absolutePath(paramStr(4))
  if fileExists(output) or symlinkExists(output): quit("worker output already exists", 64)
  let job = parseJob(parseFile(paramStr(2)))
  # Ownership/replay refusal happens before the diagnostic writer is enabled.
  # An invalid invocation must never mutate a previous job's private evidence.
  job.bindWorkspace()
  let evidence = newEvidence()
  var outcome: CaseOutcome
  try:
    outcome = execute(job, evidence)
  except OwnedProcessInterruptedError:
    # The host must reconcile the full inherited process group and Docker
    # receipts. No terminal success/failure receipt may authorize a replay.
    quit("worker child lifetime remains indeterminate", 124)
  except CatchableError as error:
    # Private diagnostics are never copied into the public result. In-flight
    # request uncertainty remains the gateway ledger's responsibility.
    if dirExists(job.workspace / "private"):
      savePrivate(job.workspace / "private" / (if job.phase.len > 0: job.phase & "-error.json" else: "worker-error.json"),
        %*{"error_type": $error.name, "message": error.msg})
    outcome = defaultOutcome()
    outcome.authority = false
    outcome.failureClass = if error of CampaignBudgetError: "budget" else: "invalid_harness"
    outcome.status = if error of CampaignBudgetError: "failed" else: "invalid_harness"
  let receipt = finishReceipt(job, evidence, outcome)
  savePrivate(output, receipt)
  # A failed oracle is a terminal result, not a process launch failure.
  echo $(%*{"job_id":job.jobId, "status":receipt["status"], "failure_class":receipt["failure_class"]})

when isMainModule: main()
