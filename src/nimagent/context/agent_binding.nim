## Generic-agent binding kept separate from the lightweight context namespace.
## The main façade already imports the runtime; importing nimagent/context alone
## should not load all selected provider adapters just to prepare a context.
import ../core/runtime
import ../memory/session
import ../messages
import ./[selection, evidence, store_contract, task_assembler]

proc useContext*(
  agent: Agent,
  store: ContextFragmentStore,
  maxContextTokens: int,
  reservedOutputTokens: int = 512,
  allowedScopes: seq[string] = @["context"],
  forbiddenDataSubjects: seq[string] = @[],
  ledger: EvidenceLedger = nil
) =
  ## Bind live selection to the ordinary runResult/runSync inference boundary.
  ## This replaces no run/tool loop: the shared runtime calls this factory before
  ## each inference, preserving its own history, budgets, journal and dispatch.
  if agent == nil:
    raise newException(ValueError, "useContext requires an agent")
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
    if active.session != nil:
      for i in countdown(active.session.entries.high, 0):
        let message = active.session.entries[i].projectedMessage()
        if message.role == Role.User:
          query = active.session.getFullEntryContent(i)
          break
    contextRequest(store, query, maxContextTokens, reservedOutputTokens,
      scopes, subjects, ledger)
