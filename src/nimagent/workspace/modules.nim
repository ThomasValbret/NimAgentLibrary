## Opt-in project search and Git editing grants for the standard facade.
import std/[os, strutils]
import ../agent
import ./scopes
import ../discovery
import ../retrieval
import ../tools/work_tools
import ../context/[prepared_sources, task_assembler, catalogue_forecast_binding, catalogue_forecast]
import ../providers/base
import ../controls/declarations
import ../roles/profiles
export work_tools, profiles, discovery, catalogue_forecast

proc recipeRoot(root: string): string =
  if root.strip().len == 0:
    raise newException(ValueError, "Choose an explicit project directory")
  result = expandFilename(root)
  if not dirExists(result) or result == $DirSep or result.parentDir == result:
    raise newException(ValueError, "Choose a project directory, not the filesystem root")

proc attachWorkspace(agent: Agent, root: string, limits: PreparationLimits,
    admit: proc(root, relative: string, operation: FileOperation): bool {.closure.},
    catalogueRanking: CatalogueRanking, symbolRegistry: SymbolAdapterRegistry,
    catalogueEditAnchors: bool) =
  let canonical = recipeRoot(root)
  let scopes = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: canonical, operations: {discover, FileOperation.readFile})],
    admit: admit))
  agent.requireModuleIdle()
  if agent.provider != nil and not agent.provider.supportsTools():
    raise newException(ValueError, "Workspace discovery requires a tool-capable provider")
  let active = agent
  scopes.bindSession(active.session)
  var scopeTools = scopes.scopeTools()
  for tool in scopeTools.mitems:
    if tool.name == "scopeDiscover":
      tool.description.add(". For project inventory with relative paths, prefer searchDiscovery(mode=glob, query=*); never guess an absolute root.")
    elif tool.name == "scopeReadFile":
      tool.description.add(". For catalogue references use read_context_fragment; for relative files use declared workRead or searchDiscovery to locate a verified reference.")
  active.tools.registerAll(scopeTools)
  let index = newDiscoveryIndex(scopes, canonical, registry=symbolRegistry)
  let catalogue = newDiscoveryCatalogue(index)
  discard active.installDiscovery(index, limits, liveRefresh = true, eventRefresh = true, catalogue = catalogue)
  discard index.prepare("recipe-initial", limits)
  active.installRetrieval(newPassageRetriever(active, index), admitPassages = true,
    maxAdmissionTokens = 4096)
  # Reuse prepared source admission: report is untrusted data, not instructions.
  # Recompute from live authorized discovery references.
  var cache: PreparedSources
  active.attachContributor(ContextContributor(id: "recipe-architecture",
    collect: proc(a: Agent): FragmentContribution =
      FragmentContribution(catalogue: true, prepareCatalogue: proc(): FragmentContribution =
        if not catalogue.boundTo(a.session): return FragmentContribution(catalogue: true)
        # Recheck source authority at the final projection, after any compaction.
        let query = currentCatalogueQuery(a, (if catalogueRanking.mode.progressiveRanking: canonical else: ""), catalogueRanking.mode)
        if catalogueRanking.catalogueSuppressed(query):
          return FragmentContribution(catalogue: true, catalogueSuppressedStage: $query.cycleStage,
            preparation: "stage_suppressed")
        let report = generateArchitectureReport(index, ArchitectureReportOptions(addressable: true,
          workNavigation: a.tools.hasTool("workRead"), verificationCommand: a.tools.hasTool("workCommand"),
          editAnchors: catalogueEditAnchors), catalogue,
          query, catalogueRanking,
          (if a.provider != nil: a.provider.resolvedModel() else: ""))
        cache.prepareCatalogueSource("workspace-architecture",
          PreparedSource(uri: "workspace-architecture.md", text: report.markdown), report.rows))))

proc projectSearchModule*(root: string, limits = PreparationLimits(),
    admit: proc(root, relative: string, operation: FileOperation): bool {.closure.} = nil,
    catalogueRanking = CatalogueRanking(),
    symbolRegistry = defaultLanguageRegistry(), catalogueEditAnchors = false): ControlModule =
  ## An independent read/discover grant over an explicit directory. Does not
  ## inherit or expand Git editing rights; supply a narrower admission policy
  ## when needed. No writes, shell, automatic embeddings or instruction loading.
  operatorModule(cmkWorkspace, proc(): ModuleInstance =
    result.attach = proc(agent: Agent) =
      agent.attachWorkspace(root, limits, admit, catalogueRanking, symbolRegistry, catalogueEditAnchors))

proc projectEditModule*(root: string, modifiableFiles: seq[string],
    strategy = esExact, commands: seq[ApprovedCommandSpec] = @[],
    readableFiles: seq[string] = @[], readablePrefixes: seq[string] = @["."],
    presentation = epStandard, limits = defaultWorkToolLimits()): ControlModule =
  ## Independent Git work mandate, never granted by the role's name.
  if modifiableFiles.len == 0:
    raise newException(ValueError, "Declare the exact files the agent may edit")
  operatorModule(cmkWork, proc(): ModuleInstance =
    result.attach = proc(agent: Agent) =
      discard agent.bindWorkTools(recipeRoot(root), modifiableFiles, strategy,
        commands = commands, readableFiles = readableFiles, readablePrefixes = readablePrefixes,
        presentation = presentation, limits = limits))

proc workspaceModule*(root: string, limits = PreparationLimits(),
    admit: proc(root, relative: string, operation: FileOperation): bool {.closure.} = nil,
    catalogueRanking = CatalogueRanking(),
    symbolRegistry = defaultLanguageRegistry(), catalogueEditAnchors = false): ControlModule =
  ## Compatibility spelling of projectSearchModule.
  projectSearchModule(root, limits, admit, catalogueRanking, symbolRegistry, catalogueEditAnchors)

proc workModule*(root: string, modifiableFiles: seq[string],
    strategy = esExact, commands: seq[ApprovedCommandSpec] = @[],
    readableFiles: seq[string] = @[], readablePrefixes: seq[string] = @["."],
    presentation = epStandard, limits = defaultWorkToolLimits()): ControlModule =
  ## Compatibility spelling of projectEditModule.
  projectEditModule(root, modifiableFiles, strategy, commands, readableFiles, readablePrefixes,
    presentation, limits)
