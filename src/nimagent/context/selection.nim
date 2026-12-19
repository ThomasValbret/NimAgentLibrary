## Small public helpers for the existing decision-context assembler.
## No runtime, vector database, file watcher or additional fragment store is introduced.

import std/[json, strutils]
import ../providers/base
import ../memory/session
import ./[compaction, evidence, store_contract, task_assembler]

type
  LocalCalibratedExcerpt* = object
    ## Host-supplied excerpt for a local, bounded sub-task. Id is a store URI, not a fetch instruction.
    id*: string
    text*: string

proc putContextSource*(
  store: ContextFragmentStore,
  sourceUri, content: string,
  scope: string = "context",
  fragmentId: string = "",
  dataSubject: string = "",
  ledger: EvidenceLedger = nil,
  session: Session = nil
): EvidenceFragmentMeta =
  ## Register a new immutable content revision in the shared fragment store.
  ## Call again after reading a changed source; old versions remain addressable.
  ## A source is data, not an instruction to fetch a URL or read a filesystem path.
  if store == nil:
    raise newException(ValueError, "putContextSource requires a context fragment store")
  let source = sourceUri.strip()
  let id = if fragmentId.strip().len > 0: fragmentId.strip() else: "source:" & source
  store.putFragment(
    fragmentId = id, sourceUri = source, revision = computeContentSha256(content),
    scope = scope, content = content, sourceKind = eskDocument,
    dataSubject = dataSubject, ledger = ledger, session = session
  )

proc contextRequest*(
  store: ContextFragmentStore,
  query: string,
  maxContextTokens: int,
  reservedOutputTokens: int = 512,
  allowedScopes: seq[string] = @["context"],
  forbiddenDataSubjects: seq[string] = @[],
  ledger: EvidenceLedger = nil,
  facets: seq[string] = @[]
): DecisionContextRequest =
  ## Select current, authorized evidence with the existing targeted-passage policy.
  ## The returned request is live: prepareContext re-reads the store on every call.
  ## maxContextTokens includes the output reserve; counts are estimates via
  ## TokenEstimator / estimateMessageTokens / provider.countTokens, not billing tokens.
  if store == nil:
    raise newException(ValueError, "contextRequest requires a context fragment store")
  if maxContextTokens <= 0:
    raise newException(ValueError, "maxContextTokens must be positive")
  if reservedOutputTokens <= 0 or reservedOutputTokens >= maxContextTokens:
    raise newException(ValueError, "reservedOutputTokens must be positive and smaller than maxContextTokens")
  DecisionContextRequest(
    purpose: "answer_with_relevant_evidence",
    mode: dcmVerify,
    continuity: TaskContinuitySlice(goal: query),
    store: store,
    ledger: ledger,
    searchQuery: ContextSearchQuery(lexicalTerms: query),
    queryFacets: validateQueryFacets(facets),
    allowedScopes: allowedScopes,
    forbiddenDataSubjects: forbiddenDataSubjects,
    selectionPolicy: cspTargetedPassages,
    maxContextTokens: maxContextTokens,
    reservedOutputTokens: reservedOutputTokens
  )

proc prepareContext*(
  request: DecisionContextRequest,
  session: Session = nil,
  provider: LLMProvider = nil,
  toolsSchema: JsonNode = nil,
  runId: string = "",
  step: int = 1,
  policyId: string = "",
  inferenceActionId: string = "",
  modelName: string = "",
  budgetCfg: ContextBudgetConfig = defaultContextBudgetConfig()
): DecisionContextOutcome =
  ## Prepare one snapshot with the shared assembler and persist its ordinary manifest.
  ## A later source update affects the next preparation, never a previous snapshot.
  ## Clone JSON schema references so editing the caller's schema cannot rewrite an
  ## already prepared request. The assembler creates fresh messages/manifest refs.
  result = assembleDecisionContext(
    req = request, session = session, provider = provider,
    fullToolsSchema = toolsSchema, budgetCfg = budgetCfg, runId = runId, step = step,
    policyId = policyId, inferenceActionId = inferenceActionId, modelName = modelName
  )
  if result.toolsSchema != nil:
    result.toolsSchema = result.toolsSchema.copy()

proc localCalibratedContextRequest*(
  excerpts: openArray[LocalCalibratedExcerpt],
  task: string,
  maxContextTokens: int,
  constraints: openArray[string] = [],
  options: openArray[string] = [],
  outputFormat: string = "",
  reservedOutputTokens: int = 256,
  ledger: EvidenceLedger = nil
): DecisionContextRequest =
  ## Dedicated store/request for a local-model sub-task with only the needed excerpts.
  ## Admitted uses: micro-patch on an extract, contextual ranking, intermediate objection
  ## in a reflection loop, or a simple choice without a deterministic rule. Final synthesis
  ## of a full journey stays with that journey's intended provider/model. This helper never
  ## selects a provider and never falls back from an unavailable API.
  if excerpts.len == 0:
    raise newException(ValueError, "localCalibratedContextRequest requires at least one excerpt")
  let goal = task.strip()
  if goal.len == 0:
    raise newException(ValueError, "localCalibratedContextRequest requires a non-empty task")
  let store = newAutonomousContextStore()
  for excerpt in excerpts:
    let id = excerpt.id.strip()
    if id.len == 0 or excerpt.text.len == 0:
      raise newException(ValueError, "local calibrated excerpts require non-empty id and text")
    discard store.putContextSource(id, excerpt.text, scope = "local_calibrated", ledger = ledger)
  var query = goal
  if constraints.len > 0:
    query.add("\nConstraints:")
    for item in constraints:
      let line = item.strip()
      if line.len > 0: query.add("\n- " & line)
  if options.len > 0:
    query.add("\nOptions:")
    for item in options:
      let line = item.strip()
      if line.len > 0: query.add("\n- " & line)
  let format = outputFormat.strip()
  if format.len > 0:
    query.add("\nOutput format: " & format)
  contextRequest(
    store, query, maxContextTokens, reservedOutputTokens,
    allowedScopes = @["local_calibrated"], ledger = ledger
  )
