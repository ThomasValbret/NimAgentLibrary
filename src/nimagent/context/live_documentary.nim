## Opt-in attachment; no ambient ingestion or new role constructor.
import ../core/runtime
import ../messages
import ../providers/base
import ./[documentary_ingestion, documentary_catalogue, evidence, store_contract,
  task_assembler, prepared_sources, catalogue_forecast_binding, catalogue_forecast]

export documentary_ingestion, documentary_catalogue

proc attachLiveDocumentary*(agent: Agent, view: LiveDocumentaryStore,
    id = "live-documentary", maxCandidates = 8, maxAdmissionTokens = 4096,
    ledger: EvidenceLedger = nil, catalogue = false,
    catalogueOptions = DocumentaryCatalogueOptions(),
    forecast: proc(active: Agent): seq[ReferenceForecastHint] {.closure.} = nil,
    catalogueRanking = CatalogueRanking(), automaticRetrieval = true) =
  agent.requireModuleIdle()
  if view == nil or maxCandidates <= 0 or maxAdmissionTokens <= 0:
    raise newException(ValueError, "Live corpus requires positive admission bounds")
  let catalogueId = id & "-catalogue"
  if catalogue:
    catalogueOptions.validate()
    if catalogueId in agent.contributorIds():
      raise newException(ValueError, "Duplicate catalogue contributor")
    if agent.provider != nil and not agent.provider.supportsTools():
      raise newException(ValueError, "Document catalogue requires a tool-capable provider")
  let navigation = if catalogue: newDocumentaryCatalogue(view) else: nil
  agent.attachContributor(ContextContributor(id: id, permanent: catalogue,
    refreshEvidence: proc(a: Agent, activeLedger: EvidenceLedger) =
      view.refresh(if activeLedger != nil: activeLedger else: ledger, a.session),
    collect: proc(a: Agent): FragmentContribution =
      result = FragmentContribution(store: view, allowedScopes: @[view.corpusScope()],
        maxTokens: maxAdmissionTokens, preparation: (if view.complete: "ready" else: "partial"))
      # Keep refresh, read recall and the bound catalogue. Do not select new
      # full passages before the model makes an explicit navigation decision.
      if not automaticRetrieval or a.localPreference("documents.pauseRecall") == "true": return
      var query = ""
      for i in countdown(a.session.entries.high, 0):
        let m = a.session.entries[i].message
        if m.role == Role.User:
          query = m.content
          break
      for hit in view.searchCandidates(ContextSearchQuery(lexicalTerms: query,
          limit: maxCandidates), result.allowedScopes):
        # Search uses zero recommended lines to mean the whole fragment.
        # Ranked assembler candidates require a concrete positive range.
        let start = max(1, hit.recommendedStartLine)
        let available = hit.meta.range.totalLines - start + 1
        if available <= 0: continue
        let count = if hit.recommendedLineCount > 0:
          min(available, hit.recommendedLineCount)
        else: available
        result.candidates.add(RankedFragmentCandidate(sourceUri: hit.meta.sourceUri,
          rank: result.candidates.len + 1,
          pin: PinnedFragmentRequest(fragmentId: hit.meta.fragmentId, revision: hit.meta.revision,
            startLine: start, maxLines: count,
            reason: "live-documentary")))
      if forecast != nil: result.candidates.applyReferenceForecast(forecast(a))))

  if catalogue:
    let refs = navigation.catalogueReferences()
    let owner = agent.session
    var cache: PreparedSources
    proc active(a: Agent): bool =
      a == agent and a.session == owner and id in a.contributorIds() and
        catalogueId in a.contributorIds()
    agent.attachContributor(ContextContributor(id: catalogueId, permanent: true,
      collect: proc(a: Agent): FragmentContribution =
        FragmentContribution(catalogue: true, prepareCatalogue: proc(): FragmentContribution =
          if not active(a): return FragmentContribution(catalogue: true)
          # Check current authorized source bytes again at projection, not
          # before a possible asynchronous compaction. Scope-only ingestion
          # refuses any subject-labelled additions to this aggregate.
          let query = currentCatalogueQuery(a, mode=catalogueRanking.mode)
          if catalogueRanking.catalogueSuppressed(query):
            return FragmentContribution(catalogue: true, catalogueSuppressedStage: $query.cycleStage,
              preparation: "stage_suppressed")
          let report = navigation.generateDocumentaryCatalogue(@[view.corpusScope()],
            @["*"], catalogueOptions, query, catalogueRanking,
            (if a.provider != nil: a.provider.resolvedModel() else: ""))
          cache.prepareCatalogueSource(view.corpusScope(),
            PreparedSource(uri: "document-catalogue:" & id, text: report.markdown), report.rows))
    ))
    proc liveScopes(): seq[string] =
      if active(agent): return refs.catalogueScopes()
    proc forbiddenSubjects(): seq[string] = @["*"]
    proc handles(id: string): bool = refs.handlesCatalogueReference(id)
    agent.tools.registerContextPaginationTool(refs.catalogueReader(), liveScopes,
      forbiddenSubjects, handlesFragment = handles)
