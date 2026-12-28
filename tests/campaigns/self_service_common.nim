## Private campaign consumer helpers; no SDK API changes or credential loading.
import std/[json, options, os, strutils, uri, tables, monotimes, times]
when defined(posix): import std/posix
import nimagent
import nimagent/lab/agent_models
import nimagent/providers/[ollama, openai_compatible]
import nimagent/utils/provider_send_registry
import nimagent/utils/digest
import nimagent/validation/strict_json
import nimagent/controls/declarations
import ./editor_harnesses/registry
from ./click/registry import clickHarness
import ./self_service_oracles
import ./catalogue_multilingual_fixture

export nimagent, agent_models, self_service_oracles, catalogue_multilingual_fixture

const
  WorkerProtocol* = "nimagent-self-service-worker/1"
  Architectures* = ["react", "review", "methods", "metacognition", "compute",
    "finalization", "postures", "executive"]
  CaseIds* = ["code-routing", "code-intervals", "research-sources",
    "memory-processes", "procedural-reuse", "interrupted-resume"]
  ContextCaseIds* = ["context-documents-16k", "context-documents-64k"]
  CatalogueCaseIds* = @["catalogue-code", "catalogue-documents",
    "catalogue-code-pressure", "catalogue-documents-pressure",
    "catalogue-code-varied", "catalogue-documents-varied",
    "catalogue-code-long", "catalogue-documents-long",
    "catalogue-code-mission", "catalogue-documents-mission", "catalogue-documents-navigation-mission",
    "catalogue-code-repair", "catalogue-code-repair-clamp",
    "catalogue-code-repair-contract", "catalogue-code-repair-contract-clamp"] & @MultiRepairCases
  ClickCaseIds* = block:
    var names: seq[string]
    for row in parseJson(staticRead("click/controls.json")):
      names.add("catalogue-click-" & row["id"].getStr)
    names
  CampaignCatalogueCases* = CatalogueCaseIds & ClickCaseIds
  SourceRoot* = currentSourcePath().parentDir().parentDir().parentDir()

type
  CampaignJob* = object
    raw*: JsonNode
    jobId*, caseId*, architecture*, provider*, model*, baseUrl*, localToken*: string
    workspace*, phase*, oracleGateway*, verifierScript*, reasoningEffort*: string
    openAIToolReasoningEffort*, compositionPolicy*, corpusSha256*: string
    contextLimitTokens*, corpusTargetTokens*, scenarioSeed*, composerDocumentLimit*: int
    cataloguePlacement*: CataloguePlacement
    catalogueTokenCap*: int
    catalogueRanking*, editorMode*, effortMode*: string
    repetition*, maxCompletionTokens*, maxPosts*, maxSteps*, maxToolCalls*, requestSeconds*: int
    useMaxCompletionTokens*, standardServiceTier*: bool
  CaseOutcome* = object
    content*, format*, completion*, authority*: bool
    checks*: JsonNode
    failureClass*, status*, oracleVersion*: string
  WorkerEvidence* = ref object
    before*, after*: JsonNode
    posts*, inferences*, toolCalls*, inputTokens*, outputTokens*, totalTokens*: int
    cachedTokens*, reasoningTokens*: int
    inputKnown*, outputKnown*, totalKnown*, cachedKnown*, reasoningKnown*: bool
    completedInferences*, processes*: int
    calls*, contextManifests*, children*: JsonNode
    auxiliaryUsageUnattributed*: bool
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

proc safeDigest(value: string): bool =
  if value.len != 64: return false
  for character in value:
    if character notin {'0'..'9', 'a'..'f'}: return false
  true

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
  result.openAIToolReasoningEffort = node{"openai_tool_reasoning_effort"}.getStr()
  result.contextLimitTokens = 8192
  result.useMaxCompletionTokens = node{"use_max_completion_tokens"}.getBool(true)
  result.standardServiceTier = node{"standard_service_tier"}.getBool(true)
  if not safeId(result.jobId) or (result.caseId notin CaseIds and result.caseId notin ContextCaseIds and result.caseId notin CampaignCatalogueCases) or result.architecture notin Architectures or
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
  let outputLimit = if result.caseId in ClickCaseIds: 16384 else: 8192
  result.maxCompletionTokens = requireInt(node, "max_completion_tokens", 128, outputLimit)
  result.maxPosts = requireInt(node, "max_posts", 1, 64)
  result.maxSteps = requireInt(node, "max_steps", 1, 64)
  result.maxToolCalls = requireInt(node, "max_tool_calls", 1, 128)
  result.requestSeconds = requireInt(node, "request_seconds", 1, 300)
  if result.reasoningEffort notin ["", "none", "minimal", "low", "medium", "high"]:
    raise newException(ValueError, "unsupported explicit reasoning effort")
  if result.openAIToolReasoningEffort notin ["", "none", "minimal", "low", "medium", "high"]:
    raise newException(ValueError, "unsupported explicit tool reasoning effort")
  if result.caseId in ContextCaseIds:
    result.compositionPolicy = node{"composition_policy"}.getStr()
    result.corpusSha256 = node{"corpus_sha256"}.getStr()
    result.corpusTargetTokens = requireInt(node, "corpus_target_tokens", 16384, 65536)
    result.contextLimitTokens = if node{"context_limit_tokens"} == nil: 98304
      else: requireInt(node, "context_limit_tokens", 8192, 98304)
    result.scenarioSeed = if node{"scenario_seed"} == nil: 0
      else: requireInt(node, "scenario_seed", 0, 0)
    result.composerDocumentLimit = if node{"composer_document_limit"} == nil: 32
      else: requireInt(node, "composer_document_limit", 32, 32)
    let expectedTarget = if result.caseId == ContextCaseIds[0]: 16384 else: 65536
    if result.architecture != "react" or result.compositionPolicy notin ["full", "composer"] or
        result.corpusTargetTokens != expectedTarget or not safeDigest(result.corpusSha256) or
        result.maxCompletionTokens >= result.contextLimitTokens:
      raise newException(ValueError, "invalid context experiment envelope")

  if result.caseId in CampaignCatalogueCases:
    result.catalogueRanking = node{"catalogue_ranking"}.getStr("stable")
    if node.hasKey("editor_mode"):
      result.editorMode = node{"editor_mode"}.getStr
      if result.caseId in ClickCaseIds:
        discard clickHarness(result.editorMode, node{"harness_source"}.getStr)
      elif not result.caseId.startsWith("catalogue-code-repair") or result.editorMode notin ["exact","hashline","patch","declared"]:
        raise newException(ValueError,"invalid editor panel")
    if node.hasKey("effort_mode"):
      result.effortMode = node{"effort_mode"}.getStr
      if result.editorMode.len == 0 or result.effortMode notin ["standard","budget_hints","read_guidance","reserve_report","guarded_report","budget_aware"]:
        raise newException(ValueError,"invalid effort panel")
    if result.catalogueRanking notin ["stable","lexical","reactive","progressive","cycle","objective","objective_adaptive","relational","coverage","handoff","action_silent","search_gated","recovery_only","search_handoff"]: raise newException(ValueError,"invalid catalogue ranking")
    result.cataloguePlacement = parseEnum[CataloguePlacement](node{"placement"}.getStr())
    if result.caseId in ClickCaseIds and (result.editorMode.len == 0 or result.architecture != "react" or
        result.cataloguePlacement != catOmit or result.catalogueRanking != "stable" or result.effortMode.len > 0 or
        node{"harness_source"}.getStr notin ["click_" & result.editorMode, "paired_" & result.editorMode]):
      raise newException(ValueError, "Invalid Click harness")
    result.catalogueTokenCap = requireInt(node, "catalogue_token_cap", 512, 4096)
    result.contextLimitTokens = requireInt(node, "context_limit_tokens", 8192, 131072)
    if result.provider != "ollama" or
        result.phase.len > 0 or result.maxCompletionTokens >= result.contextLimitTokens:
      raise newException(ValueError, "invalid catalogue experiment envelope")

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
  if job.caseId in ContextCaseIds:
    expected["composition_policy"] = %job.compositionPolicy
    expected["context_limit_tokens"] = %job.contextLimitTokens
    expected["corpus_target_tokens"] = %job.corpusTargetTokens
    expected["corpus_sha256"] = %job.corpusSha256
    expected["scenario_seed"] = %job.scenarioSeed
    expected["composer_document_limit"] = %job.composerDocumentLimit
  if job.caseId in CampaignCatalogueCases:
    expected["placement"] = %($job.cataloguePlacement)
    if job.catalogueRanking != "stable": expected["catalogue_ranking"] = %job.catalogueRanking
    if job.editorMode.len > 0: expected["editor_mode"] = %job.editorMode
    expected["catalogue_token_cap"] = %job.catalogueTokenCap
    expected["context_limit_tokens"] = %job.contextLimitTokens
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
    outputKnown: true, totalKnown: true, cachedKnown: true, reasoningKnown: true,
    calls: newJArray(), contextManifests: newJArray(), children: newJArray(), processes: 1, started: getMonoTime())

proc makeProvider*(job: CampaignJob): LLMProvider =
  if job.provider == "ollama":
    let provider = newOllamaProvider(baseUrl = job.baseUrl, model = job.model,
      apiKey = job.localToken, temperature = 0, numCtx = max(8192, job.contextLimitTokens),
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
  provider.options.openAIToolReasoningEffort = job.openAIToolReasoningEffort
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
  result.maxContextTokens = max(8192, job.contextLimitTokens)
  if job.caseId in ContextCaseIds or job.caseId in CampaignCatalogueCases:
    # This is the host's frozen campaign envelope, not a provider capacity probe.
    result.useDeclaredContextWindow = true
    result.modelCapacityEvidence = "campaign-context-host-envelope/1"
    result.contextBudget.fullOutputReservation = true
    result.contextBudget.reservedOutputTokens = job.maxCompletionTokens
  if job.caseId in CampaignCatalogueCases:
    result.systemPrompt = GeneralistAgentPrompt
    result.contextBudget.cataloguePlacement = job.cataloguePlacement
    result.contextBudget.maxCatalogueTokens = job.catalogueTokenCap
  result.parallelToolCalls = false

proc makeAgent*(job: CampaignJob, label: string, tools: seq[Tool] = @[],
    modules: seq[ControlModule] = @[], recover = false,
    provider: LLMProvider = nil, harnessRoot = "", editable: seq[string] = @[],
    commands: seq[ApprovedCommandSpec] = @[]): Agent =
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
    let adapter = if provider == nil: makeProvider(job) else: provider
    let builder = if job.caseId in ClickCaseIds: clickHarness(job.editorMode, job.raw{"harness_source"}.getStr)
      elif harnessRoot.len > 0: editorHarness(job.architecture, job.editorMode,
        $job.cataloguePlacement, job.catalogueRanking, job.effortMode, job.caseId in ShellRepairCases, job.caseId in DelegateRepairCases, delegationProfile(job.caseId)) else: nil
    if builder != nil:
      result = builder(jobConfig(job), adapter, storage, session, approve, harnessRoot, editable, commands)
    else:
      result = newAgent(provider = adapter, tools = tools, storage = storage, session = session,
        config = jobConfig(job, modules), confirmationHandler = approve)
    result.allowedRuntimeConfigs = {}
    result.ensureProviderSendRegistry()
  except:
    storage.close()
    raise

proc inspectCampaignAgent(agent: Agent, job: CampaignJob): JsonNode =
  result = inspectAgentModel(agent, parseEnum[AgentModel](job.architecture))
  if job.caseId in ClickCaseIds and agent.tools.hasTool("workRead"):
    let limits = agent.tools.getTool("workRead").schema["properties"]["maxLines"]
    if limits.hasKey("default"):
      result["work_read_default_lines"] = limits["default"]

proc markAgent*(evidence: WorkerEvidence, agent: Agent, job: CampaignJob): AgentMark =
  evidence.before.add(inspectCampaignAgent(agent, job))
  AgentMark(event: agent.journal.events.len, posts: agent.session.providerPosts.reservedCount,
    calls: agent.toolCallBudget.reservedCount)

proc reportedCounter(usage: TokenUsage, counter: UsageCounter, value: int): JsonNode =
  # Cache/reasoning counters require explicit presence. Older adapters' all-or-none
  # contract does not establish that an unreported optional counter is zero.
  let present = usage.hasCounter(counter) and
    (counter notin {ucCache, ucReasoning} or usage.counterPresence.isSome)
  if present: %value else: newJNull()

proc publicContextManifest*(node: JsonNode, stage: string): JsonNode =
  ## Numeric metadata and hashes only; no source URI, question, excerpt or answer.
  var fragments = newJArray()
  var sourceTokens = 0
  var recalledFragments, refreshedFragments, linkedFragments = 0
  if node{"includedFragments"} != nil:
    for item in node["includedFragments"]:
      sourceTokens += item{"estimatedTokens"}.getInt()
      let reason = item{"selectionReason"}.getStr
      if "observed_read" in reason: inc recalledFragments
      if "observed_revision_changed" in reason: inc refreshedFragments
      if "linked_reference" in reason: inc linkedFragments
      fragments.add(%*{
        "fragment_id_sha256": sha256Hex(item{"fragmentId"}.getStr()),
        "revision_sha256": sha256Hex(item{"revision"}.getStr()),
        "start_line": item{"startLine"}.getInt(),
        "end_line": item{"endLine"}.getInt(),
        "total_lines": item{"totalLines"}.getInt(),
        "estimated_tokens": item{"estimatedTokens"}.getInt(),
        "signal": (if "observed_revision_changed" in reason: "refreshed_read"
          elif "observed_read" in reason: "observed_read"
          elif "linked_reference" in reason: "linked_reference" else: "other"),
        "forecast": "reference_forecast" in reason,
        "complete_source": item{"completeSource"}.getBool(),
        "complete_lines": item{"completeLines"}.getBool()})
  result = %*{"manifest_id": node{"manifestId"}.getStr(), "stage": stage,
    "step": node{"step"}.getInt(), "context_limit_tokens": node{"maxContextTokens"}.getInt(),
    "usable_input_tokens": node{"usableInputBudget"}.getInt(),
    "reserved_output_tokens": node{"reservedOutputTokens"}.getInt(),
    "estimated_prompt_tokens": node{"estimatedPromptTokens"}.getInt(),
    "fixed_overhead_tokens": node{"fixedOverheadTokens"}.getInt(),
    "tool_schema_tokens": node{"toolsSchemaTokens"}.getInt(), "source_tokens": sourceTokens,
    "stable_prefix_bytes": node{"stablePrefixBytes"}.getInt(),
    "stable_prefix_sha256": node{"stablePrefixSha256"}.getStr(),
    "tool_schema_sha256": node{"toolSchemaSha256"}.getStr(),
    "budget_failure_code": node{"budgetFailureCode"}.getStr(),
    "included_fragments": fragments,
    "recalled_read_fragments": recalledFragments,
    "refreshed_read_fragments": refreshedFragments,
    "linked_reference_fragments": linkedFragments,
    "omitted_fragments_count": (if node{"omittedFragments"} == nil: 0 else: node["omittedFragments"].len),
    "selected_tool_count": (if node{"selectedToolNames"} == nil: 0 else: node["selectedToolNames"].len),
    "selected_turn_count": (if node{"selectedTurnIds"} == nil: 0 else: node["selectedTurnIds"].len),
    "omitted_turn_count": (if node{"omittedTurnIds"} == nil: 0 else: node["omittedTurnIds"].len)}

proc collectJournal(evidence: WorkerEvidence, journal: ExecutionJournal, storage: StorageBackend,
    job: CampaignJob, eventStart: int, label: string) =
  var privateEvents = newJArray()
  var callIndices = initTable[string, int]()
  var manifestIds: seq[string]
  for i in eventStart..<journal.events.len:
    let event = journal.events[i]
    privateEvents.add(eventToJson(event))
    if (job.caseId in ContextCaseIds or job.caseId in CampaignCatalogueCases) and event.kind in {jekCompactionCompleted, jekCompactionFallback}:
      # The ordinary journal has no paired inference-start record for automatic
      # compaction. Until its complete attempt is correlated here, do not claim
      # that SDK inference sums cover every billed request in this trajectory.
      # The host gateway's physical-request ledger remains authoritative.
      evidence.inputKnown = false
      evidence.outputKnown = false
      evidence.totalKnown = false
      evidence.cachedKnown = false
      evidence.reasoningKnown = false
      evidence.auxiliaryUsageUnattributed = true
    if event.manifestId.len > 0 and event.manifestId notin manifestIds:
      manifestIds.add(event.manifestId)
    if event.kind == jekInferenceStarted:
      inc evidence.inferences
      callIndices[event.actionId] = evidence.calls.len
      evidence.calls.add(%*{"index": evidence.inferences, "stage": label,
        "status": "unresolved", "manifest_id": event.manifestId,
        "input_tokens": newJNull(), "output_tokens": newJNull(),
        "cached_prompt_tokens": newJNull(), "reasoning_tokens": newJNull(),
        "reported_total_tokens": newJNull()})
    if event.kind in {jekInferenceCompleted, jekInferenceFailed} and event.actionId in callIndices:
      let call = evidence.calls[callIndices[event.actionId]]
      call["status"] = %(if event.kind == jekInferenceCompleted: "completed" else: "failed")
      call["input_tokens"] = reportedCounter(event.usage, ucInput, event.usage.promptTokens)
      call["output_tokens"] = reportedCounter(event.usage, ucOutput, event.usage.completionTokens)
      call["cached_prompt_tokens"] = reportedCounter(event.usage, ucCache, event.usage.cacheTokens)
      call["reasoning_tokens"] = reportedCounter(event.usage, ucReasoning, event.usage.reasoningTokens)
      call["reported_total_tokens"] = reportedCounter(event.usage, ucTotal, event.usage.totalTokens)
    if event.kind == jekInferenceCompleted:
      inc evidence.completedInferences
      if event.usage.hasCounter(ucInput): evidence.inputTokens += event.usage.promptTokens
      else: evidence.inputKnown = false
      if event.usage.hasCounter(ucOutput): evidence.outputTokens += event.usage.completionTokens
      else: evidence.outputKnown = false
      if event.usage.hasCounter(ucTotal): evidence.totalTokens += event.usage.totalTokens
      else: evidence.totalKnown = false
      if reportedCounter(event.usage, ucCache, event.usage.cacheTokens).kind != JNull:
        evidence.cachedTokens += event.usage.cacheTokens
      else: evidence.cachedKnown = false
      if reportedCounter(event.usage, ucReasoning, event.usage.reasoningTokens).kind != JNull:
        evidence.reasoningTokens += event.usage.reasoningTokens
      else: evidence.reasoningKnown = false
  if (job.caseId in ContextCaseIds or job.caseId in CampaignCatalogueCases) and storage != nil:
    var recorded: seq[string]
    for record in storage.listRecords({srkContextManifest}):
      let id = record.payload{"manifestId"}.getStr()
      if id in manifestIds and id notin recorded:
        let projected = publicContextManifest(record.payload, label)
        if job.caseId in CampaignCatalogueCases:
          # C05f produces only typed counters, statuses and hashes; no source text.
          projected["catalogue_layout"] = (if record.payload{"catalogueLayout"} != nil:
            record.payload["catalogueLayout"] else: newJNull())
          projected["catalogue_rows"] = (if record.payload{"catalogueRows"} != nil and
            record.payload["catalogueRows"].kind == JArray: record.payload["catalogueRows"] else: newJArray())
          var preparationUs = 0
          if record.payload{"preparations"} != nil and record.payload["preparations"].kind == JObject:
            for contributor, row in record.payload["preparations"]:
              if contributor in ["recipe-architecture", "live-documentary-catalogue"]:
                preparationUs += row{"us"}.getInt()
          projected["catalogue_preparation_us"] = %preparationUs
        evidence.contextManifests.add(projected)
        recorded.add(id)
  savePrivate(job.workspace / "private" / (label & "-journal.json"), privateEvents)

proc collectAgent*(evidence: WorkerEvidence, agent: Agent, job: CampaignJob,
    mark: AgentMark, label: string) =
  evidence.after.add(inspectCampaignAgent(agent, job))
  # Parent registries already include the full reserved child allocations.
  # Never charge those twice. Journal counters include actual child decisions.
  evidence.posts += agent.session.providerPosts.reservedCount - mark.posts
  evidence.toolCalls += agent.toolCallBudget.reservedCount - mark.calls
  evidence.collectJournal(agent.journal, agent.storage, job, mark.event, label)
  var states = initOrderedTable[string, JsonNode]()
  for i in mark.event..<agent.journal.events.len:
    let ev = agent.journal.events[i]
    if ev.attributes{"event"}.getStr == "bounded_delegation_v1":
      let state = ev.attributes["state"]
      states[state["id"].getStr] = state
  var delegationOrdinal = 0
  for id, state in states:
    inc delegationOrdinal
    for childIndex in 0..<state["children"].len:
      let child = state["children"][childIndex]
      let sid = child["sessionId"].getStr
      let stage = label & "-child-" & $(evidence.children.len + 1)
      var row = %*{"stage":stage,"parent_stage":label,"delegation_ordinal":delegationOrdinal,"child_ordinal":childIndex + 1,
        "status":child["outcome"]["status"],
        "run_code":child["outcome"]["code"], "budget_report":child["outcome"]{"budgetReport"}.getBool(),
        "reply_delivered":newJNull(), "reply_bytes":newJNull(),
        "control":child["control"],"reserved_posts":state["reservedPosts"],
        "reserved_inferences":state["reservedInferences"],"reserved_tools":state["reservedToolCalls"],
        "trace_available":false,"authority":false,"inferences":newJNull(),"tools":newJNull()}
      # Only reopen stopped child sessions; do not create missing sessions.
      if agent.storage of FileStorageBackend and child["control"].getStr == "dcStoppedConfirmed" and
          sid.startsWith("delegation_") and safeId(sid):
        let base = FileStorageBackend(agent.storage)
        if dirExists(base.baseDir / sid):
          try:
            let stored = newFileStorageBackend(base.baseDir,sid,recoverStaleLock=false)
            try:
              let journal = recoverJournal(sid,stored)
              var origin = false
              var authority = true
              var toolCount = 0
              for ev in journal.events:
                if ev.attributes{"event"}.getStr == "bounded_delegation_child_v1":
                  origin = ev.attributes{"parentSessionId"}.getStr == agent.session.sessionId and
                    ev.attributes{"delegationId"}.getStr == id
                if ev.kind == jekToolStarted:
                  inc toolCount
                  if ev.attributes{"toolName"}.getStr notin ["workRead","workSearch"]:
                    authority = false
              if origin:
                let before = evidence.inferences
                evidence.collectJournal(journal,stored,job,0,stage)
                row["trace_available"] = %true
                row["authority"] = %(authority and journal.indeterminateActions().len == 0)
                row["inferences"] = %(evidence.inferences - before)
                row["tools"] = %toolCount
            finally:
              stored.close()
          except CatchableError: discard
      let notLaunched = child["control"].getStr == "dcStoppedConfirmed" and
        child["outcome"]["code"].getStr in ["delegation_budget_exhausted","delegation_child_setup_failed"]
      row["not_launched"] = %notLaunched
      if notLaunched:
        row["authority"] = %true
        row["inferences"] = %0
        row["tools"] = %0
      if not row["trace_available"].getBool and not notLaunched:
        evidence.inputKnown = false
        evidence.outputKnown = false
        evidence.totalKnown = false
        evidence.cachedKnown = false
        evidence.reasoningKnown = false
        evidence.auxiliaryUsageUnattributed = true
      # Only correlate a completed parent tool response with this exact
      # assignment. Observe bytes/status, never export the reply payload.
      for entry in agent.session.entries:
        if entry.message.role != Role.Tool or entry.message.toolName != "consultWorkspace" or
            not agent.journal.actions.hasKey(entry.actionId): continue
        let action = agent.journal.actions[entry.actionId]
        if action.state != asCompleted or action.sessionId != agent.session.sessionId or
            action.runId != entry.runId or action.artifactId != entry.artifactId or
            action.toolCallId != entry.message.toolCallId: continue
        try:
          let reply = parseStrictObject(agent.session.getFullEntryContent(entry))
          if id != "subagent:consultWorkspace:" & reply{"requestId"}.getStr(): continue
          if reply{"status"}.getStr != child["outcome"]["status"].getStr or
              reply{"control"}.getStr != child["control"].getStr: continue
          let content = reply{"reply"}.getStr()
          row["reply_delivered"] = %(content.len > 0)
          row["reply_bytes"] = %content.len
        except CatchableError: discard
      evidence.children.add(row)

proc metrics*(evidence: WorkerEvidence): JsonNode =
  let completed = evidence.completedInferences == evidence.inferences
  let usageComplete = completed and evidence.inputKnown and evidence.outputKnown
  let observedCalls = evidence.calls.len == evidence.inferences
  let cachedComplete = completed and observedCalls and evidence.completedInferences > 0 and evidence.cachedKnown
  let reasoningComplete = completed and observedCalls and evidence.completedInferences > 0 and evidence.reasoningKnown
  %*{"provider_posts": evidence.posts, "inferences": evidence.inferences,
    "tool_calls": evidence.toolCalls,
    "input_tokens": (if usageComplete: %evidence.inputTokens else: newJNull()),
    "output_tokens": (if usageComplete: %evidence.outputTokens else: newJNull()),
    "reported_total_tokens": (if completed and evidence.totalKnown: %evidence.totalTokens else: newJNull()),
    "derived_total_tokens": (if usageComplete: %(evidence.inputTokens + evidence.outputTokens) else: newJNull()),
    "cached_prompt_tokens": (if cachedComplete: %evidence.cachedTokens else: newJNull()),
    "reasoning_tokens": (if reasoningComplete: %evidence.reasoningTokens else: newJNull()),
    "cached_usage_complete": cachedComplete, "reasoning_usage_complete": reasoningComplete,
    "auxiliary_usage_unattributed": evidence.auxiliaryUsageUnattributed,
    "calls": evidence.calls, "context_manifests": evidence.contextManifests,
    "delegated_children": evidence.children,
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
    "oracle_version": (if outcome.oracleVersion.len > 0: outcome.oracleVersion else: SelfServiceOracleVersion),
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
  var answer = %*{"status": $run.status, "code": run.code, "text": run.text,
    "run_id": run.runId, "pid": getCurrentProcessId()}
  if run.finalObject.status != fosNotRequested:
    answer["final_object"] = %*{"status": $run.finalObject.status,
      "text": run.finalObject.text, "code": run.finalObject.code,
      "level": run.finalObject.level, "contract": run.finalObject.contract,
      "receipts": run.finalObject.receipts}
  savePrivate(job.workspace / "private" / (label & "-answer.json"), answer)
