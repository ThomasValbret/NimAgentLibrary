## Opt-in attachment; no ambient ingestion or new role constructor.
import ../core/runtime
import ../messages
import ./[documentary_ingestion, evidence, store_contract, task_assembler]

export documentary_ingestion

proc attachLiveDocumentary*(agent: Agent, view: LiveDocumentaryStore,
    id = "live-documentary", maxCandidates = 8, maxAdmissionTokens = 4096,
    ledger: EvidenceLedger = nil) =
  agent.requireModuleIdle()
  if view == nil or maxCandidates <= 0 or maxAdmissionTokens <= 0:
    raise newException(ValueError, "Live corpus requires positive admission bounds")
  agent.attachContributor(ContextContributor(id: id,
    refreshEvidence: proc(a: Agent, activeLedger: EvidenceLedger) =
      view.refresh(if activeLedger != nil: activeLedger else: ledger, a.session),
    collect: proc(a: Agent): FragmentContribution =
      result = FragmentContribution(store: view, allowedScopes: @[view.corpusScope()],
        maxTokens: maxAdmissionTokens, preparation: (if view.complete: "ready" else: "partial"))
      var query = ""
      for i in countdown(a.session.entries.high, 0):
        let m = a.session.entries[i].message
        if m.role == Role.User:
          query = m.content
          break
      for hit in view.searchCandidates(ContextSearchQuery(lexicalTerms: query,
          limit: maxCandidates), result.allowedScopes):
        result.candidates.add(RankedFragmentCandidate(sourceUri: hit.meta.sourceUri,
          rank: result.candidates.len + 1,
          pin: PinnedFragmentRequest(fragmentId: hit.meta.fragmentId, revision: hit.meta.revision,
            startLine: max(1, hit.recommendedStartLine), maxLines: hit.recommendedLineCount,
            reason: "live-documentary")))))
