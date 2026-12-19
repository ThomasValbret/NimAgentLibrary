## Generic-agent binding kept separate from the lightweight context namespace.
## The main façade already imports the runtime; importing nimagent/context alone
## should not load all selected provider adapters just to prepare a context.
import ../core/runtime
import ../memory/session
import ../messages
import ./[selection, evidence, store_contract, task_assembler, read_recall]

proc replaceContext*(
  agent: Agent,
  store: ContextFragmentStore,
  maxContextTokens: int,
  reservedOutputTokens: int = 512,
  allowedScopes: seq[string] = @["context"],
  forbiddenDataSubjects: seq[string] = @[],
  ledger: EvidenceLedger = nil,
  decomposeQuestions = true,
  relevanceAware = true,
  referenceHops = 2,
  recallReads = true,
  forecast: proc(active: Agent): seq[ReferenceForecastHint] {.closure.} = nil
) =
  ## Replace the primary source factory, preserving all explicitly attached contributors.
  ## Bind live selection to the ordinary runResult/runSync inference boundary.
  ## This replaces no run/tool loop: the shared runtime calls this factory before
  ## each inference, preserving its own history, budgets, journal and dispatch.
  if agent == nil:
    raise newException(ValueError, "replaceContext requires an agent")
  agent.requireModuleIdle()
  # Validate before replacing any existing factory.
  discard contextRequest(store, "", maxContextTokens, reservedOutputTokens,
    allowedScopes, forbiddenDataSubjects, ledger)
  var scopes: seq[string] = @[]
  var subjects: seq[string] = @[]
  for scope in allowedScopes: scopes.add(scope)
  for subject in forbiddenDataSubjects: subjects.add(subject)
  agent.contextRequestFactory = proc(active: Agent): DecisionContextRequest =
    var query = ""
    var currentTurn = 0
    if active.session != nil:
      for i in countdown(active.session.entries.high, 0):
        let message = active.session.entries[i].projectedMessage()
        if message.role == Role.User:
          query = active.session.getFullEntryContent(i)
          currentTurn = active.session.entries[i].turnId
          break
    result = contextRequest(store, query, maxContextTokens, reservedOutputTokens,
      scopes, subjects, ledger,
      facets = (if decomposeQuestions: questionFacets(query) else: @[]))
    result.searchQuery.relevanceAware = relevanceAware
    result.searchQuery.referenceHops = referenceHops
    if forecast != nil: result.referenceForecast = forecast(active)
    if recallReads:
      result.searchQuery.observedReads = collectContextReads(active.session, active.journal,
        store, query, currentTurn, scopes, subjects, ledger, updateContinuity = true)

proc useContext*(agent: Agent, store: ContextFragmentStore, maxContextTokens: int,
                 reservedOutputTokens: int = 512, allowedScopes: seq[string] = @["context"],
                 forbiddenDataSubjects: seq[string] = @[], ledger: EvidenceLedger = nil,
                 decomposeQuestions = true, relevanceAware = true, referenceHops = 2,
                 recallReads = true,
                 forecast: proc(active: Agent): seq[ReferenceForecastHint] {.closure.} = nil) =
  ## Compatibility name for replacing the primary context selection.
  agent.replaceContext(store, maxContextTokens, reservedOutputTokens, allowedScopes,
    forbiddenDataSubjects, ledger, decomposeQuestions, relevanceAware, referenceHops, recallReads, forecast)

proc addContextSource*(agent: Agent, id: string, store: ContextFragmentStore,
                       pin: PinnedFragmentRequest, required = false,
                       allowedScopes: seq[string] = @["context"],
                       forbiddenDataSubjects: seq[string] = @[]) =
  ## Attach a live pin, including a versioned line range returned by discovery.
  if store == nil or pin.fragmentId.len == 0:
    raise newException(ValueError, "A context source needs a store and fragment ID")
  agent.attachContributor(ContextContributor(id: id,
    collect: proc(active: Agent): FragmentContribution =
      FragmentContribution(store: store, allowedScopes: allowedScopes,
        forbiddenDataSubjects: forbiddenDataSubjects, requireComplete: required,
        pins: @[pin])))

proc addContextSource*(agent: Agent, id: string, store: ContextFragmentStore,
                       fragmentId: string, revision = "", required = false,
                       allowedScopes: seq[string] = @["context"],
                       forbiddenDataSubjects: seq[string] = @[]) =
  ## Add one whole source. An empty revision follows its current edition.
  agent.addContextSource(id, store, PinnedFragmentRequest(fragmentId: fragmentId, revision: revision),
    required, allowedScopes, forbiddenDataSubjects)
