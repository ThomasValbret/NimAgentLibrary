## Declarative composition of the existing live documentary store and catalogue.
## Sources are read-only; state is an explicit host-owned directory. No model
## calls, implicit OCR, network, or workspace grants at construction.
import std/[os, strutils, times, json, asyncdispatch]
import ../core/runtime
import ../controls/declarations
import ../memory/editable
import ../tools/registry
import ../providers/base
import ../utils/digest
import ./[live_documentary, catalogue_forecast, store_contract]
export catalogue_forecast, live_documentary

proc attachDocumentary(agent: Agent, view: LiveDocumentaryStore, catalogue: bool,
    ranking: CatalogueRanking, automaticRetrieval: bool, searchName = RetrievalToolName) =
  agent.requireModuleIdle()
  if view == nil or agent.tools.hasTool(ContextPaginationToolName):
    raise newException(ValueError, "Documentary module needs a dedicated context reader")
  if not automaticRetrieval and agent.tools.hasTool(searchName):
    raise newException(ValueError, "Documentary navigation requires a free passage search tool")
  if (catalogue or not automaticRetrieval) and agent.provider != nil and not agent.provider.supportsTools():
    raise newException(ValueError, "Document catalogue requires a tool-capable provider")
  agent.tools = agent.tools.forkToolRegistry()
  let owner = agent.session
  proc scopes(): seq[string] =
    if agent.session == owner and "live-documentary" in agent.contributorIds():
      @[view.corpusScope()]
    else: @[]
  agent.tools.registerContextPaginationTool(view, scopes)
  agent.attachLiveDocumentary(view, catalogue = catalogue, catalogueRanking = ranking,
    automaticRetrieval = automaticRetrieval)
  if not automaticRetrieval:
    # Same scoped store, search contract and pager, no second index or network.
    # Return locators only, not a second implicit admission of source contents.
    proc authorize(args: JsonNode): string =
      if scopes().len == 0: return "Documentary navigation unavailable"
      let q = args{"query"}.getStr
      if q.strip.len == 0 or q.len > 512: return "Expected a bounded nonempty query"
    proc search(args: JsonNode): Future[string] {.async.} =
      if authorize(args).len > 0: return $(%*{"status":"unavailable","hits":[]})
      var hits = newJArray()
      let matches = view.searchCandidates(ContextSearchQuery(
        lexicalTerms: args["query"].getStr, relevanceAware: true, limit: 8),
        scopes(), @["*"])
      for hit in matches:
        let meta = hit.meta
        hits.add(%*{"fragmentId":meta.fragmentId,"revision":meta.revision,
          "sourceUri":meta.sourceUri,"freshness":"current",
          "startLine":max(1, hit.recommendedStartLine),
          "totalLines":meta.range.totalLines})
      return $(%*{"status":"ok","effectiveMode":"lexical",
        "corpusComplete":view.complete,"hits":hits})
    agent.tools.register(Tool(name:searchName, owner:"documentary",
      securityLevel:secStandard, permissions:{tpSafe,tpNoNetwork,tpReadOnly,tpWorkspaceOnly},
      authorizeArgs:authorize, action:search,
      description:"Find up to eight current documents in the authorized corpus. Search by meaningful words. Returns exact references and recommended absolute lines, not passage text. Use read_context_fragment with fragmentId, revision and startLine to inspect the actual source. An empty result is not proof of absence.",
      schema: %*{"type":"object","properties":{"query":{"type":"string","minLength":1,"maxLength":512}},
        "required":["query"],"additionalProperties":false}))

proc documentaryModule*(view: LiveDocumentaryStore, catalogue = true,
    catalogueRanking = CatalogueRanking(), automaticRetrieval = true): ControlModule =
  ## Advanced host-owned view. The host manages its lifecycle.
  operatorModule(cmkDocumentary, proc(): ModuleInstance =
    result.attach = proc(agent: Agent) =
      agent.attachDocumentary(view, catalogue, catalogueRanking, automaticRetrieval))

proc documentaryModule*(root, stateDir: string, catalogue = true,
    catalogueRanking = CatalogueRanking(), maxFiles = DefaultMaxFiles,
    maxSourceBytes = 1_048_576, clock: DocumentaryClockProc = nil,
    automaticRetrieval = true, separateSearch = false): ControlModule =
  ## Standard text corpus composition. Explicit paths are authority boundaries;
  ## stateDir must be separate from the source corpus. Fresh view per agent.
  if root.strip().len == 0 or stateDir.strip().len == 0 or
      maxFiles <= 0 or maxSourceBytes <= 0:
    raise newException(ValueError, "Explicit corpus/state directories and positive bounds required")
  operatorModule(cmkDocumentary, proc(): ModuleInstance =
    result.attach = proc(agent: Agent) =
      let corpus = expandFilename(root)
      if not dirExists(corpus) or corpus.parentDir == corpus:
        raise newException(ValueError, "Choose an explicit corpus directory")
      let state = absolutePath(stateDir).normalizedPath()
      # Canonicalize the existing parent even when the state leaf is absent.
      # Never index generated state as a source or accept a symlink state leaf.
      if symlinkExists(state) or fileExists(state) or not dirExists(state.parentDir):
        raise newException(ValueError, "Documentary state requires an existing parent and non-symlink leaf")
      let canonicalState = if dirExists(state): expandFilename(state)
        else: expandFilename(state.parentDir) / state.lastPathPart
      proc within(path, root: string): bool =
        let relative = relativePath(path, root)
        path == root or (not relative.isAbsolute and relative != ".." and
          not relative.startsWith(".." & DirSep))
      if within(canonicalState, corpus) or within(corpus, canonicalState):
        raise newException(ValueError, "Documentary state must be outside the corpus")
      let scope = projectMemoryScope("documentary-" & sha256Hex(corpus)[0..23])
      let memory = openMemory(canonicalState, @[scope])
      let sourceClock = if clock != nil: clock
        else: (proc(): int64 = int64(epochTime() * 1000))
      let ingestion = openDocumentaryIngestion(corpus, canonicalState, memory, scope,
        sourceClock, maxFiles = maxFiles, maxSourceBytes = maxSourceBytes)
      let view = newLiveDocumentaryStore(ingestion, maxEntries = maxFiles)
      try:
        agent.attachDocumentary(view, catalogue, catalogueRanking, automaticRetrieval,
          if separateSearch: "searchDocuments" else: RetrievalToolName)
      except:
        view.close()
        raise)
