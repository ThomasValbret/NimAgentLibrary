## Opt-in Git-backed trials. Agent execution, budgets and event storage belong
## to the ordinary SDK. Workspaces and durable receipts remain with the host.
## Mission-document diffs go through `mission_trace/compare` — this module does
## not own a parallel JSON diff.
import std/[json, os, strutils, tempfiles, times, monotimes, sets, options]
import nimagent
import ../tools/work_tools
import ../workspace/candidate
import ../workspace/fingerprint
import ../utils/provider_send_registry
import ../mission_trace/[compare, trace_export]

export compare

type
  ProviderFactory* = proc(): LLMProvider {.closure.}
  Comparison* = ref object
    repo, base, objective: string
    files: seq[string]
    commands: seq[ApprovedCommandSpec]
    provider: ProviderFactory
    steps, sends, posts, toolCalls: int

  ComparisonTrial* = ref object
    workspace*, directory*, objective*, baseCommit*: string
    preparationNs*: int64
    candidate*: CandidateWorkspace
    publish: bool
    editor*: WorkEditor
    strategy*: EditStrategy
    agent*: Agent

  TrialExercise* = proc(trial: ComparisonTrial): JsonNode {.closure.}
  TrialOracle* = proc(workspace: string): bool {.closure.}

proc checkedGit(root: string, args: openArray[string]): string =
  let run = runGit(root, args)
  if run.launchFailed or run.timedOut or run.exitCode != 0:
    raise newException(IOError, "Comparison checkout failed: " & run.output)
  run.output.strip()

proc newComparison*(repo, objective: string, modifiableFiles: seq[string],
    provider: ProviderFactory = nil, commands: seq[ApprovedCommandSpec] = @[],
    maxSteps = 8, maxSends = 8, maxPosts = 8, maxToolCalls = 16): Comparison =
  if objective.strip.len == 0 or min(min(maxSteps, maxSends), min(maxPosts, maxToolCalls)) < 1:
    raise newException(ValueError, "A comparison requires an objective and positive limits")
  let source = absolutePath(repo)
  Comparison(repo: source, base: checkedGit(source, ["rev-parse", "--verify", "HEAD^{commit}"]),
    objective: objective, files: modifiableFiles, commands: commands, provider: provider,
    steps: maxSteps, sends: maxSends, posts: maxPosts, toolCalls: maxToolCalls)

proc prepareTrial*(comparison: Comparison, strategy: EditStrategy, parent: string,
    limits = defaultWorkToolLimits(), candidateWorkspace = false, publishVerified = false,
    controlPolicy: Option[ControlPolicy] = none(ControlPolicy)): ComparisonTrial =
  let started = getMonoTime()
  createDir(parent)
  let directory = createTempDir("trial-", "", absolutePath(parent))
  let workspace = directory / "workspace"
  var candidate: CandidateWorkspace
  if publishVerified and not candidateWorkspace:
    raise newException(ValueError, "Publication requires a candidate workspace")
  if candidateWorkspace:
    let target = if publishVerified: "refs/nimagent/candidates/" & directory.lastPathPart else: ""
    candidate = prepareCandidate(comparison.repo, comparison.base, workspace, comparison.files,
      publishRef = target, requiredChecks = @["comparison oracle"])
  else:
    discard checkedGit(directory, ["clone", "--quiet", "--local", "--no-hardlinks",
      "--no-checkout", "--", comparison.repo, workspace])
    discard checkedGit(workspace, ["checkout", "--quiet", "--detach", comparison.base])
  let storage = newFileStorageBackend(directory / "storage", directory.lastPathPart)
  try:
    let session = newSession(storage = storage)
    var config = defaultConfig()
    if controlPolicy.isSome: config.control=controlPolicy
    config.enableTracing = false
    config.workspaceRoot = workspace
    config.maxSteps = comparison.steps
    config.maxProviderSends = comparison.sends
    config.maxProviderPosts = comparison.posts
    storage.toolCallBudget = newProviderSendRegistry(comparison.toolCalls)
    let provider = if comparison.provider == nil: nil else: comparison.provider()
    if comparison.provider != nil and provider == nil:
      raise newException(ValueError, "Provider factory returned nil")
    let editor = newWorkEditor(strategy)
    let agent = newAgent(provider, offline = provider == nil, session = session, storage = storage,
      config = config, tools = newWorkTools(workspace, session, comparison.files,
        commands = comparison.commands, stateDir = directory / "work-state",
        limits = limits, editor = editor))
    agent.allowedRuntimeConfigs = {}
    agent.ensureProviderSendRegistry()
    result = ComparisonTrial(editor: editor, preparationNs:(getMonoTime()-started).inNanoseconds, candidate: candidate, publish: publishVerified, workspace: workspace, directory: directory, agent: agent,
      baseCommit: comparison.base, objective: comparison.objective, strategy: strategy)
  except:
    storage.close()
    raise

proc close*(trial: ComparisonTrial) = trial.agent.storage.close()

proc runTrial*(trial: ComparisonTrial, verify: TrialOracle, exercise: TrialExercise = nil): JsonNode =
  ## Measures execution only. Oracle runs after measurement and reads the workspace.
  ## A caller may substitute a deterministic exercise for the normal agent run.
  ## Publication requires complete provider usage and a completed SDK run, or a
  ## local exercise with no provider activity. A withheld publication leaves
  ## the independent file verdict intact and reports publicationSkipReason.
  if verify == nil: raise newException(ValueError, "An independent verifier is required")
  let agent = trial.agent
  let firstEvent = agent.journal.events.len
  let sends = agent.session.providerSends.reservedCount
  let posts = agent.session.providerPosts.reservedCount
  let registeredSchemaBytes = ($agent.tools.getToolsSchema()).len
  let start = getMonoTime()
  let cpu = cpuTime()
  when defined(nimAllocStats):
    let firstAlloc = getAllocStats()
  var execution: JsonNode
  if exercise != nil:
    execution = exercise(trial)
  else:
    let progress = agent.runTowardGoalSync(trial.objective)
    execution = %*{"goalId":progress.goalId, "attainment": $progress.attainment}
    if progress.hasRun:
      execution["runStatus"] = %($progress.run.status)
      execution["runCode"] = %progress.run.code
  when defined(nimAllocStats):
    let allocations = %(getAllocStats() - firstAlloc)
  else:
    let allocations = newJNull()
  let cpuSeconds = cpuTime() - cpu
  let elapsedNs = (getMonoTime() - start).inNanoseconds
  var counts = newJObject()
  var proposalBytes, editRequests, readRequests: int
  var promptEstimates = newJArray()
  var contentBytes = newJArray()
  var paths = initHashSet[string]()
  var redactedReads = false
  var repeatReadRequests, editResultBytes, projectedEditBytes: int
  var schemaBytesByInference = newJArray()
  var reportedCalls, reportedTokens: int
  for idx in firstEvent ..< agent.journal.events.len:
    let event = agent.journal.events[idx]
    let key = $event.kind
    counts[key] = %(counts{key}.getInt + 1)
    if event.kind == jekInferenceStarted:
      let bytes = event.attributes{"messageContentBytes"}
      contentBytes.add(if bytes == nil: newJNull() else: bytes)
      let estimate = event.attributes{"estimatedPromptTokens"}
      promptEstimates.add(if estimate == nil: newJNull() else: estimate)
      let size = event.attributes{"schemaBytes"}
      schemaBytesByInference.add(if size == nil: newJNull() else: size)
    if event.kind == jekInferenceCompleted and event.usage.hasCounter(ucTotal):
      inc reportedCalls
      reportedTokens += event.usage.totalTokens
    if event.kind == jekToolRequested and event.attributes{"toolName"}.getStr == WorkEditToolName:
      inc editRequests
      proposalBytes += event.attributes{"argumentBytes"}.getInt(event.attributes{"arguments"}.getStr.len)
    if event.kind == jekToolRequested and event.attributes{"toolName"}.getStr == WorkReadToolName:
      inc readRequests
      if not event.attributes.hasKey("arguments"): redactedReads = true
      try:
        let path = parseJson(event.attributes{"arguments"}.getStr){"path"}.getStr
        if path.len > 0 and paths.containsOrIncl(path): inc repeatReadRequests
      except ValueError: discard
    if event.kind == jekToolCompleted and event.attributes{"toolName"}.getStr == WorkEditToolName:
      editResultBytes += event.attributes{"rawResultBytes"}.getInt
      projectedEditBytes += event.attributes{"projectedResultBytes"}.getInt
  let sendCount = agent.session.providerSends.reservedCount - sends
  let postCount = agent.session.providerPosts.reservedCount - posts
  let noProviderActivity = sendCount == 0 and postCount == 0 and schemaBytesByInference.len == 0
  let completeUsage = reportedCalls > 0 and reportedCalls == sendCount and
    reportedCalls == schemaBytesByInference.len and postCount <= reportedCalls
  let cost = if noProviderActivity and agent.provider == nil: %0 else: newJNull()
  let verifyStart = getMonoTime()
  var verifyNs: int64
  var publicationNs = newJNull()
  var verified: bool
  var candidateResult = newJNull()
  if trial.candidate == nil:
    verified = verify(trial.workspace)
    verifyNs = (getMonoTime()-verifyStart).inNanoseconds
  else:
    let proof = trial.candidate.verifyCandidate(agent.journal,"comparison oracle",verify)
    verifyNs = (getMonoTime()-verifyStart).inNanoseconds
    verified = proof.passed
    candidateResult = %*{"revision":proof.revision,"verificationEvent":proof.eventId,
      "reason":proof.reason,"publication":newJNull()}
    if verified and trial.publish:
      let withheld =
        if agent.journal.indeterminateActions.len > 0: "unresolved_action"
        elif exercise == nil and execution{"runStatus"}.getStr != $rsCompleted: "run_interrupted"
        elif not noProviderActivity and not completeUsage: "usage_unknown"
        elif exercise != nil and not noProviderActivity: "unverified_exercise_completion"
        else: ""
      if withheld.len > 0:
        candidateResult["publicationSkipReason"] = %withheld
      else:
        let publicationStart = getMonoTime()
        let publication = trial.candidate.publishCandidate(agent.journal, proof)
        publicationNs = %(getMonoTime()-publicationStart).inNanoseconds
        candidateResult["publication"] = %*{"published":publication.published,
          "commit":publication.commit,"actionId":publication.actionId,
          "reason":publication.reason,"reconciliationRequired":publication.reconciliationRequired}
  result = %*{"base":trial.baseCommit, "strategy": $trial.editor.activeStrategy, "objective":trial.objective,
    "session":agent.session.sessionId, "events":counts, "execution":execution,
    "candidate":candidateResult,"verified":verified,"readRequests":readRequests,"editRequests":editRequests,
    "messageContentBytesByInference":contentBytes,"repeatReadRequests":(if redactedReads: newJNull() else: %repeatReadRequests),
    "rawEditResultBytes":editResultBytes,"projectedEditResultBytes":projectedEditBytes,
    "preparationNs":trial.preparationNs,"verificationNs":verifyNs,"publicationNs":publicationNs,
    "estimatedPromptTokensByInference":promptEstimates, "elapsedNs":elapsedNs, "processCpuSeconds":cpuSeconds,
    "allocations":allocations, "proposalBytes":proposalBytes, "providerSends":sendCount,
    "providerPosts":postCount,"providerCost":cost,"schemaBytes":registeredSchemaBytes,
    "schemaBytesByInference":schemaBytesByInference, "usageReportedCalls":reportedCalls,
    "reportedTokenDelta":(if completeUsage: %reportedTokens else: newJNull()),
    "provider": (if agent.provider == nil: "offline" else: agent.provider.providerKind()),
    "model": (if agent.provider == nil: "" else: agent.provider.resolvedModel())}

proc compare*(comparison: Comparison, strategies: openArray[EditStrategy],
    parent: string, verify: TrialOracle, exercise: TrialExercise = nil): JsonNode =
  ## Independent durable trials with the same pinned source, resources and factory.
  result = newJArray()
  for strategy in strategies:
    let trial = comparison.prepareTrial(strategy, parent)
    try: result.add(trial.runTrial(verify, exercise))
    finally: trial.close()

proc compareTrialMissionTraces*(before, after: JsonNode): TraceComparisonReport {.inline.} =
  ## Lab consumes `mission_trace/compare` primitives (no local JSON diff).
  compareMissionTracesJson(before, after)

proc trialJournalDiagnostic*(trial: ComparisonTrial,
    mode: DiagnosticExportMode = demMetadata): JsonNode =
  ## Projects the trial agent journal with the canonical diagnostic schema.
  if trial == nil or trial.agent == nil or trial.agent.journal == nil:
    return newJArray()
  journalEventsToDiagnosticArray(trial.agent.journal.events, mode)
