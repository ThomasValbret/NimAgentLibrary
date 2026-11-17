## Small public helpers for the existing decision-context assembler.
## No runtime, vector database, file watcher or additional fragment store is introduced.

import std/[json, strutils]
import ../providers/base
import ../memory/session
import ./[evidence, store_contract, task_assembler]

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
  ledger: EvidenceLedger = nil
): DecisionContextRequest =
  ## Select current, authorized evidence with the existing targeted-passage policy.
  ## The returned request is live: prepareContext re-reads the store on every call.
  ## maxContextTokens includes the output reserve; counts are estimates as described
  ## by estimateMessageTokens/provider.countTokens, not exact provider billing tokens.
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
  modelName: string = ""
): DecisionContextOutcome =
  ## Prepare one snapshot with the shared assembler and persist its ordinary manifest.
  ## A later source update affects the next preparation, never a previous snapshot.
  ## Clone JSON schema references so editing the caller's schema cannot rewrite an
  ## already prepared request. The assembler creates fresh messages/manifest refs.
  result = assembleDecisionContext(
    req = request, session = session, provider = provider,
    fullToolsSchema = toolsSchema, runId = runId, step = step,
    policyId = policyId, inferenceActionId = inferenceActionId, modelName = modelName
  )
  if result.toolsSchema != nil:
    result.toolsSchema = result.toolsSchema.copy()
