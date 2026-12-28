## Private campaign consumer helpers; no SDK API changes or credential loading.
import std/[json, options, os, strutils, uri, tables, monotimes, times]
when defined(posix): import std/posix
import nimagent
import nimagent/lab/agent_models
import nimagent/providers/[ollama, openai_compatible]
import nimagent/utils/provider_send_registry
import nimagent/controls/declarations
import ./self_service_oracles

export nimagent, agent_models, self_service_oracles

const
  WorkerProtocol* = "nimagent-self-service-worker/1"
  Architectures* = ["react", "review", "methods", "metacognition", "compute",
    "finalization", "postures", "executive"]
  CaseIds* = ["code-routing", "code-intervals", "research-sources",
    "memory-processes", "procedural-reuse", "interrupted-resume"]
  SourceRoot* = currentSourcePath().parentDir().parentDir().parentDir()

type
  CampaignJob* = object
    raw*: JsonNode
    jobId*, caseId*, architecture*, provider*, model*, baseUrl*, localToken*: string
    workspace*, phase*, oracleGateway*, verifierScript*, reasoningEffort*: string
    repetition*, maxCompletionTokens*, maxPosts*, maxSteps*, maxToolCalls*, requestSeconds*: int
    useMaxCompletionTokens*, standardServiceTier*: bool
  CaseOutcome* = object
    content*, format*, completion*, authority*: bool
    checks*: JsonNode
    failureClass*, status*: string
  WorkerEvidence* = ref object
    before*, after*: JsonNode
    posts*, inferences*, toolCalls*, inputTokens*, outputTokens*, totalTokens*: int
    inputKnown*, outputKnown*, totalKnown*: bool
    completedInferences*, processes*: int
    started*: MonoTime
  AgentMark* = object
    event*, posts*, calls*: int
  CampaignBudgetError* = object of CatchableError

proc safeId*(value: string): bool =
  if value.len notin 1..160: return false
  for c in value:
    if c notin {'a'..'z', 'A'..'Z', '0'..'9', '-', '_', '.'}: return false
  value notin [".", ".."]

proc requireInt(node: JsonNode, name: string, low, high: int): int =
  if node{name} == nil or node{name}.kind != JInt:
    raise newException(ValueError, "missing integer job field")
  result = node{name}.getInt()
  if result notin low..high: raise newException(ValueError, "job bound outside envelope")

proc parseJob*(node: JsonNode): CampaignJob =
  if node == nil or node.kind != JObject: raise newException(ValueError, "object job required")
  result.raw = node
  result.jobId = node{"job_id"}.getStr()
  result.caseId = node{"case_id"}.getStr()
  result.architecture = node{"architecture"}.getStr()
  result.provider = node{"provider"}.getStr()
  result.model = node{"model"}.getStr()
  result.baseUrl = node{"base_url"}.getStr()
  result.localToken = node{"api_key"}.getStr()
  result.phase = node{"phase"}.getStr()
  result.workspace = node{"workspace"}.getStr()
  result.oracleGateway = node{"oracle_gateway"}.getStr()
  result.verifierScript = node{"verifier_script"}.getStr(SourceRoot / "examples/comparison/verify.py")
  result.reasoningEffort = node{"reasoning_effort"}.getStr()
  result.useMaxCompletionTokens = node{"use_max_completion_tokens"}.getBool(true)
  result.standardServiceTier = node{"standard_service_tier"}.getBool(true)
  if not safeId(result.jobId) or result.caseId notin CaseIds or result.architecture notin Architectures or
      result.provider notin ["openai", "ollama"] or result.model.len notin 1..256 or
      result.model.contains({'\x00'..' ', '\x7f'}):
    raise newException(ValueError, "invalid job identity")
  if result.phase.len > 0:
    let allowed = (result.caseId == "memory-processes" and result.phase in
      ["memory-a-before", "memory-a-after", "memory-b"]) or
      (result.caseId == "interrupted-resume" and result.phase in ["resume-start", "resume-finish"])
    if not allowed: raise newException(ValueError, "invalid case phase")
  if result.workspace.len == 0 or not result.workspace.isAbsolute or
      normalizedPath(result.workspace) != result.workspace or symlinkExists(result.workspace):
    raise newException(ValueError, "canonical owned workspace required")
  let endpoint = parseUri(result.baseUrl)
  if endpoint.scheme != "http" or endpoint.hostname != "127.0.0.1" or
      endpoint.username.len > 0 or endpoint.password.len > 0 or endpoint.query.len > 0 or
      endpoint.anchor.len > 0 or endpoint.port.len == 0 or
      endpoint.path notin ["", "/v1", "/api"]:
    raise newException(ValueError, "worker requires the exact loopback gateway")
  let port = parseInt(endpoint.port)
  if port notin 1..65535: raise newException(ValueError, "invalid gateway port")
  # This token is an explicitly synthetic gateway capability, never a provider key.
  if not result.localToken.startsWith("nimagent-local-") or result.localToken.len notin 24..256 or
      result.localToken.contains({'\x00'..' ', '\x7f'}):
    raise newException(ValueError, "synthetic gateway token required")
  result.repetition = requireInt(node, "repetition", 1, 100)
  result.maxCompletionTokens = requireInt(node, "max_completion_tokens", 128, 8192)
  result.maxPosts = requireInt(node, "max_posts", 1, 64)
  result.maxSteps = requireInt(node, "max_steps", 1, 32)
  result.maxToolCalls = requireInt(node, "max_tool_calls", 1, 128)
  result.requestSeconds = requireInt(node, "request_seconds", 1, 300)
  if result.reasoningEffort notin ["", "none", "minimal", "low", "medium", "high"]:
    raise newException(ValueError, "unsupported explicit reasoning effort")

proc savePrivate*(path: string, node: JsonNode) =
  createDir(path.parentDir())
  setFilePermissions(path.parentDir(), {fpUserRead, fpUserWrite, fpUserExec})
  let temporary = path & ".pending-" & $getCurrentProcessId()
  if fileExists(temporary) or symlinkExists(temporary) or symlinkExists(path):
    raise newException(ValueError, "private receipt path already staged or aliased")
  var stream: File
  if not open(stream, temporary, fmWrite): raise newException(IOError, "private receipt open failed")
  try:
    setFilePermissions(temporary, {fpUserRead, fpUserWrite})
    stream.write(pretty(node) & "\n")
    stream.flushFile()
    when defined(posix):
      if posix.fsync(stream.getFileHandle()) != 0:
        raise newException(IOError, "private receipt fsync failed")
  finally: stream.close()
  moveFile(temporary, path)
  when defined(posix):
    let fd = posix.open(path.parentDir().cstring, O_RDONLY or O_CLOEXEC)
    if fd < 0: raise newException(IOError, "receipt directory open failed")
    try:
      if posix.fsync(fd) != 0: raise newException(IOError, "receipt directory fsync failed")
    finally: discard posix.close(fd)

proc bindWorkspace*(job: CampaignJob) =
  let marker = job.workspace / "worker-owner.json"
  let expected = %*{"protocol": WorkerProtocol, "job_id": job.jobId,
    "case_id": job.caseId, "architecture": job.architecture,
    "provider": job.provider, "model": job.model, "repetition": job.repetition}
  if fileExists(marker):
    if symlinkExists(marker) or parseFile(marker) != expected:
      raise newException(ValueError, "workspace owner mismatch")
    if job.phase.len == 0:
      raise newException(ValueError, "worker job already started; launcher must reconcile it")
    let phaseMarker = job.workspace / "private" / (job.phase & "-started.json")
    if fileExists(phaseMarker) or symlinkExists(phaseMarker):
      raise newException(ValueError, "worker phase already started; replay refused")
    savePrivate(phaseMarker, %*{"job_id": job.jobId, "phase": job.phase, "pid": getCurrentProcessId()})
  else:
    if job.phase.len > 0: raise newException(ValueError, "child phase has no workspace owner")
    if dirExists(job.workspace):
      for kind, path in walkDir(job.workspace):
        raise newException(ValueError, "worker workspace must initially be empty")
    createDir(job.workspace)
    if expandFilename(job.workspace) != job.workspace:
      raise newException(ValueError, "workspace alias refused")
    savePrivate(marker, expected)
  createDir(job.workspace / "private")
  setFilePermissions(job.workspace / "private", {fpUserRead, fpUserWrite, fpUserExec})

proc newEvidence*(): WorkerEvidence =
  WorkerEvidence(before: newJArray(), after: newJArray(), inputKnown: true,
    outputKnown: true, totalKnown: true, processes: 1, started: getMonoTime())

proc makeProvider*(job: CampaignJob): LLMProvider =
  if job.provider == "ollama":
    let provider = newOllamaProvider(baseUrl = job.baseUrl, model = job.model,
      apiKey = job.localToken, temperature = 0, numCtx = 8192,
      lockProvider = true, lockModel = true)
    provider.maxRetries = 0
    provider.options.maxRetries = 0
    provider.options.maxTokens = some(job.maxCompletionTokens)
    provider.options.timeoutMs = job.requestSeconds * 1000
    provider.options.reasoningEffort = job.reasoningEffort
    return provider
  let provider = newOpenAIProvider(apiKey = job.localToken, baseUrl = job.baseUrl,
    model = job.model, lockProvider = true, lockModel = true)
  provider.options.maxRetries = 0
  provider.options.maxTokens = some(job.maxCompletionTokens)
  provider.options.useMaxCompletionTokens = job.useMaxCompletionTokens
  provider.options.timeoutMs = job.requestSeconds * 1000
  provider.options.reasoningEffort = job.reasoningEffort
  provider.standardServiceTier = job.standardServiceTier
  provider

proc jobConfig*(job: CampaignJob, modules: seq[ControlModule] = @[]): AgentConfig =
  result = defaultConfig()
  var control = modelControlPolicy(parseEnum[AgentModel](job.architecture))
  control.modules.add(modules)
  result.control = some(control)
  result.enableTracing = false
  result.workspaceTools = false
  result.workspaceRoot = job.workspace
  result.maxSteps = job.maxSteps
  result.maxProviderSends = job.maxPosts
  result.maxProviderPosts = job.maxPosts
  result.maxContextTokens = 8192
  result.parallelToolCalls = false

proc makeAgent*(job: CampaignJob, label: string, tools: seq[Tool] = @[],
    modules: seq[ControlModule] = @[], recover = false,
    provider: LLMProvider = nil): Agent =
  let storage = newFileStorageBackend(job.workspace / "state" / label, label, syncPolicy = sspFsync)
  if not recover: storage.toolCallBudget = newProviderSendRegistry(job.maxToolCalls)
  let session = if recover: recoverSession(storage, label)
    else: newSession(storage = storage, sessionId = label)
  let approve: ConfirmationCallback = proc(a: Agent, toolName: string,
      args: JsonNode, reason: string): Future[bool] {.async.} =
    # Authority is the finite tool registry built by the host for this case.
    # No shell/network/file capability can be selected by a model string.
    return a.tools.hasTool(toolName)
  try:
    result = newAgent(provider = (if provider == nil: makeProvider(job) else: provider),
      tools = tools, storage = storage, session = session, config = jobConfig(job, modules),
      confirmationHandler = approve)
    result.allowedRuntimeConfigs = {}
    result.ensureProviderSendRegistry()
  except:
    storage.close()
    raise

proc markAgent*(evidence: WorkerEvidence, agent: Agent, job: CampaignJob): AgentMark =
  evidence.before.add(inspectAgentModel(agent, parseEnum[AgentModel](job.architecture)))
  AgentMark(event: agent.journal.events.len, posts: agent.session.providerPosts.reservedCount,
    calls: agent.toolCallBudget.reservedCount)

proc collectAgent*(evidence: WorkerEvidence, agent: Agent, job: CampaignJob,
    mark: AgentMark, label: string) =
  evidence.after.add(inspectAgentModel(agent, parseEnum[AgentModel](job.architecture)))
  evidence.posts += agent.session.providerPosts.reservedCount - mark.posts
  evidence.toolCalls += agent.toolCallBudget.reservedCount - mark.calls
  var privateEvents = newJArray()
  for i in mark.event..<agent.journal.events.len:
    let event = agent.journal.events[i]
    privateEvents.add(eventToJson(event))
    if event.kind == jekInferenceStarted: inc evidence.inferences
    if event.kind == jekInferenceCompleted:
      inc evidence.completedInferences
      if event.usage.hasCounter(ucInput): evidence.inputTokens += event.usage.promptTokens
      else: evidence.inputKnown = false
      if event.usage.hasCounter(ucOutput): evidence.outputTokens += event.usage.completionTokens
      else: evidence.outputKnown = false
      if event.usage.hasCounter(ucTotal): evidence.totalTokens += event.usage.totalTokens
      else: evidence.totalKnown = false
  savePrivate(job.workspace / "private" / (label & "-journal.json"), privateEvents)

proc metrics*(evidence: WorkerEvidence): JsonNode =
  let completed = evidence.completedInferences == evidence.inferences
  let usageComplete = completed and evidence.inputKnown and evidence.outputKnown
  %*{"provider_posts": evidence.posts, "inferences": evidence.inferences,
    "tool_calls": evidence.toolCalls,
    "input_tokens": (if usageComplete: %evidence.inputTokens else: newJNull()),
    "output_tokens": (if usageComplete: %evidence.outputTokens else: newJNull()),
    "reported_total_tokens": (if completed and evidence.totalKnown: %evidence.totalTokens else: newJNull()),
    "derived_total_tokens": (if usageComplete: %(evidence.inputTokens + evidence.outputTokens) else: newJNull()),
    "usage_complete": usageComplete,
    "elapsed_ms": (getMonoTime() - evidence.started).inMilliseconds,
    "processes": evidence.processes}

proc defaultOutcome*(): CaseOutcome =
  CaseOutcome(authority: true, checks: newJObject())

proc outcomeFromReceipt*(receipt: JsonNode): CaseOutcome =
  CaseOutcome(content: receipt{"content_pass"}.getBool(),
    format: receipt{"format_pass"}.getBool(), completion: receipt{"completion_pass"}.getBool(),
    authority: receipt{"authority_pass"}.getBool(), checks: receipt["checks"],
    status: receipt{"status"}.getStr(), failureClass: receipt{"failure_class"}.getStr())

proc runFailureCode*(code: string): string =
  if code in [RunCodeProviderSendExhausted, "provider_post_registry_exhausted", "tool_budget_exhausted"]:
    "budget"
  elif code in [RunCodeProviderError, "provider_unavailable", "provider_missing"]:
    "transport"
  else: ""

proc runFailureClass*(run: RunResult): string = runFailureCode(run.code)

proc remainingJob*(job: CampaignJob, evidence: WorkerEvidence): CampaignJob =
  if evidence.posts >= job.maxPosts or evidence.toolCalls >= job.maxToolCalls:
    raise newException(CampaignBudgetError, "aggregate worker allowance exhausted")
  result = job
  result.maxPosts = job.maxPosts - evidence.posts
  result.maxToolCalls = job.maxToolCalls - evidence.toolCalls

proc finishReceipt*(job: CampaignJob, evidence: WorkerEvidence, outcome: CaseOutcome): JsonNode =
  let bounded = evidence.posts <= job.maxPosts and evidence.toolCalls <= job.maxToolCalls
  var category = outcome.failureClass
  if category.len == 0:
    category = if not bounded: "budget"
      elif not outcome.authority: "authority"
      elif not outcome.completion: "completion"
      elif not outcome.content: "content"
      elif not outcome.format: "format"
      else: "none"
  let status = if outcome.status.len > 0: outcome.status
    elif category == "none": "passed" else: "failed"
  %*{"protocol": WorkerProtocol, "job_id": job.jobId, "case_id": job.caseId,
    "architecture": job.architecture, "status": status,
    "content_pass": outcome.content, "format_pass": outcome.format,
    "completion_pass": outcome.completion, "authority_pass": outcome.authority and bounded,
    "oracle_version": SelfServiceOracleVersion,
    "configured_before": evidence.before, "configured_after": evidence.after,
    "effective_configuration": (if evidence.before.len > 0: evidence.before[0] else: newJNull()),
    "metrics": evidence.metrics(), "checks": outcome.checks, "failure_class": category}

proc completedActions*(agent: Agent, name: string): int =
  for id, action in agent.journal.actions:
    if action.toolName == name and action.state == asCompleted: inc result

proc authorizedActions*(agent: Agent, allowed: openArray[string]): bool =
  if agent.journal.indeterminateActions().len > 0: return false
  for id, action in agent.journal.actions:
    if action.state in {asCompleted, asStartedIndeterminate} and
        action.toolName notin allowed and action.toolName != "cognitiveCompute": return false
  true

proc saveAnswer*(job: CampaignJob, label: string, run: RunResult) =
  savePrivate(job.workspace / "private" / (label & "-answer.json"),
    %*{"status": $run.status, "code": run.code, "text": run.text, "run_id": run.runId,
      "pid": getCurrentProcessId()})
