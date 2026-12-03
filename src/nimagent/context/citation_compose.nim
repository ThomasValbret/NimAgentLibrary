## Opt-in short composition for a verified corpus-citation path.
## The host still supplies store, ledger, scopes, budget, and provider/agent.
## Import `nimagent/context/citation_compose`; never loaded by the facade.
import std/[options, sequtils, strutils]
import ../core/runtime
import ./[agent_binding, builder, corpus, evidence, store_contract]

type
  TextCorpusSession* = object
    ## Host-held handles for one authorized corpus root. Storage is caller-owned.
    root*: string
    store*: ContextFragmentStore
    ledger*: EvidenceLedger
    allowedScopes*: seq[string]
    forbiddenDataSubjects*: seq[string]

  PresentedQuote* = object
    ## Model-presented citation candidate (source URI + supporting excerpt).
    source*: string
    excerpt*: string

  VerifiedQuoteResult* = object
    ## Outcome of `verifyPresentedQuote`. `proof` is set when a dependency was built.
    ok*: bool
    code*: string
    reason*: string
    proof*: EvidenceDependency

proc openTextCorpus*(
  root: string,
  store: ContextFragmentStore,
  ledger: EvidenceLedger,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[]
): TextCorpusSession =
  ## Draft name kept. Binds host-chosen store/ledger and access scopes to a root.
  if store == nil or ledger == nil:
    raise newException(ValueError, "openTextCorpus requires a store and a ledger")
  if allowedScopes.len == 0:
    raise newException(ValueError, "openTextCorpus requires at least one allowed scope")
  TextCorpusSession(
    root: root,
    store: store,
    ledger: ledger,
    allowedScopes: allowedScopes,
    forbiddenDataSubjects: forbiddenDataSubjects
  )

proc discover*(
  session: TextCorpusSession,
  question: string,
  topic = "",
  limit = 6
): CorpusSearchOutcome =
  ## Draft name `discover`. Wraps `searchCorpusSources` so scan failures stay visible.
  searchCorpusSources(
    session.root, question, topic,
    session.allowedScopes, session.forbiddenDataSubjects, limit
  )

proc attachSources*(
  agent: Agent,
  session: TextCorpusSession,
  sourceUris: openArray[string],
  maxContextTokens: int,
  reservedOutputTokens: int = 512
) =
  ## Draft name `attachSources`: index authorized URIs then bind context selection.
  ## `maxContextTokens` is required; the host keeps the budget choice.
  if agent == nil:
    raise newException(ValueError, "attachSources requires an agent")
  if maxContextTokens <= 0:
    raise newException(ValueError, "attachSources requires a positive maxContextTokens")
  discard ensureCorpusSourcesIndexed(
    session.store, session.ledger, session.root, sourceUris,
    session.allowedScopes, session.forbiddenDataSubjects
  )
  agent.useContext(
    session.store,
    maxContextTokens = maxContextTokens,
    reservedOutputTokens = reservedOutputTokens,
    allowedScopes = session.allowedScopes,
    forbiddenDataSubjects = session.forbiddenDataSubjects,
    ledger = session.ledger
  )

proc attachSources*(
  agent: Agent,
  session: TextCorpusSession,
  hits: openArray[DiscoveredSource],
  maxContextTokens: int,
  reservedOutputTokens: int = 512
) =
  attachSources(
    agent, session, hits.mapIt(it.sourceUri),
    maxContextTokens, reservedOutputTokens
  )

proc verifyPresentedQuote*(
  agent: Agent,
  session: TextCorpusSession,
  quote: PresentedQuote
): VerifiedQuoteResult =
  ## Draft name `verifyPresentedQuote`.
  ## Requires the excerpt in a range actually sent (`lastContextManifest`), then
  ## reuses `verifyCorpusCitation` for live revision / excerpt / access checks.
  let excerpt = quote.excerpt.strip()
  if excerpt.len == 0:
    return VerifiedQuoteResult(
      ok: false, code: "excerpt_empty",
      reason: "Supporting excerpt is empty; citation cannot be verified."
    )
  if agent == nil or agent.lastContextManifest.isNone:
    return VerifiedQuoteResult(
      ok: false, code: "manifest_missing",
      reason: "No context manifest from the last model send."
    )
  let man = agent.lastContextManifest.get()
  var sawSource = false
  for part in man.includedFragments:
    if part.sourceUri != quote.source:
      continue
    sawSource = true
    let lineCount = part.endLine - part.startLine + 1
    let sent = session.store.getFragment(
      part.fragmentId, part.revision,
      session.allowedScopes, session.forbiddenDataSubjects,
      startLine = part.startLine, maxLines = max(1, lineCount)
    )
    if sent.status != frsOk:
      let code =
        case sent.status
        of frsNotFound: "fragment_not_found"
        of frsRevisionMismatch: "stale_revision"
        of frsForbiddenScope, frsForbiddenDataSubject: "scope_denied"
        of frsContentUnavailable: "corpus_inaccessible"
        of frsOk: "ok"
      return VerifiedQuoteResult(
        ok: false, code: code,
        reason: if sent.denialReason.len > 0: sent.denialReason else: $sent.status
      )
    if excerpt notin sent.content.splitLines():
      continue
    let proof = EvidenceDependency(
      fragmentId: part.fragmentId,
      sourceUri: part.sourceUri,
      requiredRevision: part.revision
    )
    let live = verifyCorpusCitation(
      session.root, proof, excerpt,
      session.allowedScopes, session.forbiddenDataSubjects
    )
    if not live.ok:
      return VerifiedQuoteResult(
        ok: false, code: live.code, reason: live.reason, proof: proof
      )
    return VerifiedQuoteResult(ok: true, code: "ok", reason: "", proof: proof)
  if not sawSource:
    return VerifiedQuoteResult(
      ok: false, code: "source_not_presented",
      reason: "Cited source was not in the last presented context."
    )
  VerifiedQuoteResult(
    ok: false, code: "not_in_sent_range",
    reason: "Excerpt is outside the fragment range sent to the model."
  )

proc recordFinding*(
  session: TextCorpusSession,
  conclusionId, criterion, statement: string,
  status: ConclusionStatus,
  dependencies: seq[EvidenceDependency] = @[]
): EvidenceConclusion =
  ## Draft name `recordFinding`. Forwards to `ledger.recordConclusion`.
  session.ledger.recordConclusion(EvidenceConclusion(
    conclusionId: conclusionId,
    criterion: criterion,
    statement: statement,
    status: status,
    dependencies: dependencies
  ))
