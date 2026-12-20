## Declarative composition of the existing live documentary store and catalogue.
## Sources are read-only; state is an explicit host-owned directory. No model
## calls, implicit OCR, network, or workspace grants at construction.
import std/[os, strutils, times]
import ../core/runtime
import ../controls/declarations
import ../memory/editable
import ../tools/registry
import ../providers/base
import ../utils/digest
import ./[live_documentary, catalogue_forecast, store_contract]
export catalogue_forecast, live_documentary

proc attachDocumentary(agent: Agent, view: LiveDocumentaryStore, catalogue: bool,
    ranking: CatalogueRanking) =
  agent.requireModuleIdle()
  if view == nil or agent.tools.hasTool(ContextPaginationToolName):
    raise newException(ValueError, "Documentary module needs a dedicated context reader")
  if catalogue and agent.provider != nil and not agent.provider.supportsTools():
    raise newException(ValueError, "Document catalogue requires a tool-capable provider")
  agent.tools = agent.tools.forkToolRegistry()
  let owner = agent.session
  proc scopes(): seq[string] =
    if agent.session == owner and "live-documentary" in agent.contributorIds():
      @[view.corpusScope()]
    else: @[]
  agent.tools.registerContextPaginationTool(view, scopes)
  agent.attachLiveDocumentary(view, catalogue = catalogue, catalogueRanking = ranking)

proc documentaryModule*(view: LiveDocumentaryStore, catalogue = true,
    catalogueRanking = CatalogueRanking()): ControlModule =
  ## Advanced host-owned view. The host manages its lifecycle.
  operatorModule(proc(): ModuleInstance =
    result.attach = proc(agent: Agent) =
      agent.attachDocumentary(view, catalogue, catalogueRanking))

proc documentaryModule*(root, stateDir: string, catalogue = true,
    catalogueRanking = CatalogueRanking(), maxFiles = DefaultMaxFiles,
    maxSourceBytes = 1_048_576, clock: DocumentaryClockProc = nil): ControlModule =
  ## Standard text corpus composition. Explicit paths are authority boundaries;
  ## stateDir must be separate from the source corpus. Fresh view per agent.
  if root.strip().len == 0 or stateDir.strip().len == 0 or
      maxFiles <= 0 or maxSourceBytes <= 0:
    raise newException(ValueError, "Explicit corpus/state directories and positive bounds required")
  operatorModule(proc(): ModuleInstance =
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
        agent.attachDocumentary(view, catalogue, catalogueRanking)
      except:
        view.close()
        raise)
