## Opt-in recipes; the core façade does not import POSIX workspace modules.
## Every recipe assembles the existing runtime; none creates a new agent loop.
import std/[os, strutils]
import ./agent
import ./workspace/scopes
import ./discovery
import ./retrieval
import ./tools/work_tools
import ./context/[prepared_sources, task_assembler]
export work_tools

proc recipeRoot(root: string): string =
  if root.strip().len == 0:
    raise newException(ValueError, "Choose an explicit project directory")
  result = expandFilename(root)
  if not dirExists(result) or result == $DirSep or result.parentDir == result:
    raise newException(ValueError, "Choose a project directory, not the filesystem root")

proc projectRecipe(root: string, provider: LLMProvider, offline: bool,
    config: AgentConfig, name: string, limits: PreparationLimits,
    admit: proc(root, relative: string, operation: FileOperation): bool {.closure.}): Agent =
  let canonical = recipeRoot(root)
  let scopes = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: canonical, operations: {discover, FileOperation.readFile})],
    admit: admit))
  if offline:
    result = newOfflineAssistant(config = config, name = name)
  else:
    if provider == nil or not provider.supportsTools():
      raise newException(ValueError, "Project assistant requires a tool-capable provider")
    result = newAssistant(provider, config = config, name = name)
  let active = result
  scopes.bindSession(active.session)
  active.tools.registerAll(scopes.scopeTools())
  let index = newDiscoveryIndex(scopes, canonical)
  discard active.installDiscovery(index, limits)
  discard index.prepare("recipe-initial", limits)
  active.installRetrieval(newPassageRetriever(active, index), admitPassages = true,
    maxAdmissionTokens = 4096)
  # Reuse prepared source admission: report is untrusted data, not instructions.
  # Recompute from live authorized discovery references.
  var cache: PreparedSources
  var lastRun = active.session.runGeneration
  active.attachContributor(ContextContributor(id: "recipe-architecture",
    collect: proc(a: Agent): FragmentContribution =
      if a.session.runGeneration != lastRun:
        discard index.prepare("recipe-turn", limits)
        lastRun = a.session.runGeneration
      let report = generateArchitectureReport(index)
      let coverage = if report.truncated: "\n\nPartial inventory." else: ""
      cache.prepareSources("workspace-architecture",
        @[PreparedSource(uri: "workspace-architecture.md", text: report.markdown & coverage)])))

proc newProjectAssistant*(root: string, provider: LLMProvider,
    config = assistantConfig(), name = "project-assistant",
    limits = PreparationLimits(),
    admit: proc(root, relative: string, operation: FileOperation): bool {.closure.} = nil): Agent =
  ## Linux, explicit read-only root. Initial discovery is local and bounded.
  ## Lexical retrieval and an automatic architecture contribution; no embeddings,
  ## network discovery, shell, writes or implicit project instructions.
  projectRecipe(root, provider, false, config, name, limits, admit)

proc newOfflineProjectAssistant*(root: string, config = assistantConfig(),
    name = "offline-project", limits = PreparationLimits(),
    admit: proc(root, relative: string, operation: FileOperation): bool {.closure.} = nil): Agent =
  projectRecipe(root, nil, true, config, name, limits, admit)

proc newCoderAssistant*(root: string, provider: LLMProvider,
    modifiableFiles: seq[string], strategy = esExact,
    commands: seq[ApprovedCommandSpec] = @[], config = assistantConfig(),
    name = "coder-assistant", readableFiles: seq[string] = @[],
    readablePrefixes: seq[string] = @["."],
    confirmationHandler: ConfirmationCallback = nil): Agent =
  ## Linux/Git mandate. No arbitrary shell, no implicit writable tree.
  if modifiableFiles.len == 0:
    raise newException(ValueError, "Declare the exact files the coder may edit")
  if provider == nil or not provider.supportsTools():
    raise newException(ValueError, "Coder requires a tool-capable provider")
  let canonical = recipeRoot(root)
  result = newAssistant(provider, config = config, name = name,
    confirmationHandler = confirmationHandler)
  discard result.bindWorkTools(canonical, modifiableFiles, strategy,
    commands = commands, readableFiles = readableFiles, readablePrefixes = readablePrefixes)
