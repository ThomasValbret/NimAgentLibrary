## Opt-in Git-backed trials. Agent execution, budgets and event storage belong
## to the ordinary SDK. Workspaces and durable receipts remain with the host.
import std/[json, os, strutils, tempfiles, times, monotimes]
import ../nimagent
import ./worktools
import ./workspace/fingerprint
import ./utils/provider_send_registry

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

proc prepareTrial*(comparison: Comparison, strategy: EditStrategy, parent: string): ComparisonTrial =
  createDir(parent)
  let directory = createTempDir("trial-", "", absolutePath(parent))
  let workspace = directory / "workspace"
  discard checkedGit(directory, ["clone", "--quiet", "--local", "--no-hardlinks",
    "--no-checkout", "--", comparison.repo, workspace])
  discard checkedGit(workspace, ["checkout", "--quiet", "--detach", comparison.base])
  let storage = newFileStorageBackend(directory / "storage", directory.lastPathPart)
  try:
    let session = newSession(storage = storage)
    var config = defaultConfig()
    config.enableTracing = false
    config.workspaceRoot = workspace
    config.maxSteps = comparison.steps
    config.maxProviderSends = comparison.sends
    config.maxProviderPosts = comparison.posts
    storage.toolCallBudget = newProviderSendRegistry(comparison.toolCalls)
    let provider = if comparison.provider == nil: nil else: comparison.provider()
    if comparison.provider != nil and provider == nil:
      raise newException(ValueError, "Provider factory returned nil")
    let agent = newAgent(provider, offline = provider == nil, session = session, storage = storage,
      config = config, tools = newWorkTools(workspace, session, comparison.files,
        commands = comparison.commands, stateDir = directory / "work-state",
        editor = newWorkEditor(strategy)))
    agent.allowedRuntimeConfigs = {}
    agent.ensureProviderSendRegistry()
    result = ComparisonTrial(workspace: workspace, directory: directory, agent: agent,
      baseCommit: comparison.base, objective: comparison.objective, strategy: strategy)
  except:
    storage.close()
    raise

proc close*(trial: ComparisonTrial) = trial.agent.storage.close()

proc runTrial*(trial: ComparisonTrial, verify: TrialOracle, exercise: TrialExercise = nil): JsonNode =
  ## Measures execution only. Oracle runs after measurement and reads the workspace.
  ## A caller may substitute a deterministic exercise for the normal agent run.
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
  var proposalBytes = 0
  var schemaBytesByInference = newJArray()
  var reportedCalls, reportedTokens: int
  for idx in firstEvent ..< agent.journal.events.len:
    let event = agent.journal.events[idx]
    let key = $event.kind
    counts[key] = %(counts{key}.getInt + 1)
    if event.kind == jekInferenceStarted:
      let size = event.attributes{"schemaBytes"}
      schemaBytesByInference.add(if size == nil: newJNull() else: size)
    if event.kind == jekInferenceCompleted and event.usage.isReported:
      inc reportedCalls
      reportedTokens += event.usage.totalTokens
    if event.kind == jekToolRequested and event.attributes{"toolName"}.getStr == WorkEditToolName:
      proposalBytes += event.attributes{"arguments"}.getStr.len
  let sendCount = agent.session.providerSends.reservedCount - sends
  let postCount = agent.session.providerPosts.reservedCount - posts
  let cost = if sendCount == 0 and postCount == 0 and agent.provider == nil: %0 else: newJNull()
  result = %*{"base":trial.baseCommit, "strategy": $trial.strategy, "objective":trial.objective,
    "session":agent.session.sessionId, "events":counts, "execution":execution,
    "verified":verify(trial.workspace), "elapsedNs":elapsedNs, "processCpuSeconds":cpuSeconds,
    "allocations":allocations, "proposalBytes":proposalBytes, "providerSends":sendCount,
    "providerPosts":postCount,"providerCost":cost,"schemaBytes":registeredSchemaBytes,
    "schemaBytesByInference":schemaBytesByInference, "usageReportedCalls":reportedCalls,
    "reportedTokenDelta":(if reportedCalls > 0 and reportedCalls == sendCount and reportedCalls == schemaBytesByInference.len: %reportedTokens else: newJNull()),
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
