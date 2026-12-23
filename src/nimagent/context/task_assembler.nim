## nimagent - Decision-Specific Context Assembler (5-Step Pipeline)
## =================================================================
## Projects a bounded, auditable LLM inference request (`seq[Message]` + filtered
## `toolsSchema` + extended `ContextManifest`) for a single immediate task decision:
##
##   1. Reserve indispensables (goal, mandate/constraints, continuity state, blocking
##      errors, relevant tool schemas, and `reservedOutputTokens`); fail/suspend with
##      explicit `"indispensable_context_exceeds_budget"` if indispensables alone overflow.
##   2. Search relevant candidates (open contradictions, pinned refs, exact/lexical hits,
##      focused error windows on oversized logs, line-range slices, pagination pointers).
##   3. Enforce read/data scope & revision freshness BEFORE attaching content; isolate all
##      external file/log/tool payloads inside escaped `<untrusted_data>` envelopes that
##      can never alter mandate, permissions, tools, or budgets.
##   4. Project under budget with mode-aware sizing (`explore`, `propose`, `verify`,
##      `synthesize`), range deduplication, and by-reference omission pointers.
##   5. Emit extended `ContextManifest` + safe journal attributes (no raw prompts/secrets).

{.warning[LockLevel]: off.}

import std/[algorithm, json, monotimes, options, sets, strutils, tables, times]
import ../messages
import ../core/config
import ../providers/base
import ../tools/registry
import ../storage/backend
import ../memory/session
import ./compaction
import ./evidence
import ./store_contract
import ./builder
import ./catalogue_observations
export catalogue_observations
import ./passages
import ./relations
import ../cognition/catalog

export passages
export relations, catalog

const
  IndispensableBudgetExceededCode* = "indispensable_context_exceeds_budget"

type
  DecisionContextMode* = enum
    dcmExplore = "explore"
    dcmPropose = "propose"
    dcmVerify = "verify"
    dcmSynthesize = "synthesize"

  PinnedFragmentRequest* = object
    fragmentId*: string
    revision*: string
    startLine*: int
    maxLines*: int
    reason*: string
    allowHistorical*: bool
    exactRange*: bool ## true: `startLine`/`maxLines` are a REQUIRED range, never re-windowed by `cspTargetedPassages`

  RankedFragmentCandidate* = object
    sourceUri*: string
    pin*: PinnedFragmentRequest
    rank*: int  ## One-based ordinal returned by an explicit search.
    forecasted*: bool ## Host marked a bounded advisory reorder before admission.

  FragmentContribution* = object
    catalogueSuppressedStage*: string ## Host-only closed-vocabulary reason for an entirely absent report.
    catalogueRows*: seq[CatalogueNavigationRow] ## Trusted host metadata; never rendered.
    catalogue*: bool ## Host-declared optional navigation report, one exact current whole-source pin.
    prepareCatalogue*: proc(): FragmentContribution {.closure.}
      ## Optional late preparation of this report, after ordinary evidence admission.
      ## Host only: bounded synchronous preparation, never a provider/tool call.
    preparation*:string
    preparationUs*:int64
    store*: ContextFragmentStore
    allowedScopes*, forbiddenDataSubjects*: seq[string]
    pins*: seq[PinnedFragmentRequest]
    candidates*: seq[RankedFragmentCandidate]
    requireComplete*: bool ## Each pin must be admitted in full before inference.
    maxTokens*: int ## Optional shared ceiling for pins and ranked candidates from this contributor.
    priority*: int ## Higher values are examined first within the pinned tier.

  RoleInstructions* = object
    id*, revision*, fixed*, preference*: string

  ReferenceForecastHint* = object
    ## Trusted host advisory signal, possibly prepared during the preceding cycle.
    ## Exact fragment revision only; never a request to read or pin new content.
    fragmentId*, revision*: string
    probabilityBp*, observations*: int

  DecisionContextRequest* = object
    contributions*: seq[tuple[id: string, fragments: FragmentContribution]]
    role*: RoleInstructions
    cognition*: CognitivePlan ## Host-selected advisory method; no authority.
    decisionId*: string
    purpose*: string
    mode*: DecisionContextMode
    stepName*: string
    systemRoleInstruction*: string
    ## Optional D2 briefing text (`renderMissionBriefing`). Folded into the
    ## invariant system prefix for cache-aware layout (E1); empty = omitted.
    missionBriefing*: string
    decisionDirective*: string
    continuity*: TaskContinuitySlice
    allowedScopes*: seq[string]
    ## Scopes omitted from generic `searchCandidates` only (applied before ranking/limit).
    ## Pinned fragment reads and contradiction sides still use `allowedScopes` unchanged.
    ## Empty (default) preserves prior SDK behaviour: search uses the full `allowedScopes` set.
    searchExcludedScopes*: seq[string]
    forbiddenDataSubjects*: seq[string]
    relevantToolNames*: seq[string]
    pinnedFragments*: seq[PinnedFragmentRequest]
    searchQuery*: ContextSearchQuery
    referenceForecast*: seq[ReferenceForecastHint] ## Optional bounded rerank of ordinary primary search hits.
    queryFacets*: seq[string] ## Optional bounded independent lexical recall axes; never instructions.
    maxContextTokens*: int
    reservedOutputTokens*: int
    store*: ContextFragmentStore
    ledger*: EvidenceLedger
    conversation*: BuiltContext ## Optional retained dialogue, counted before source selection.
    selectionPolicy*: ContextSelectionPolicy ## Default `cspHeadWindow` (legacy); `cspTargetedPassages` centres windows on the evidence
    linkRegistry*: LinkRegistry              ## Observed relations (nil = none); links say where to look, never what is true
    linkMaxHops*: int                        ## 0 (default) = no traversal; clamped to `MaxLinkHops` (2)
    linkMaxItems*: int                       ## Bound on linked targets (default `DefaultMaxLinkedItems`)

  DecisionContextOutcome* = object
    ok*: bool
    failureCode*: string
    failureReason*: string
    messages*: seq[Message]
    toolsSchema*: JsonNode
    manifest*: ContextManifest

  CandidateWorkItem = object
    contribution: int ## One-based; zero uses the primary store.
    priorityTier: int
    rank: int
    facetIndex: int ## One-based recall axis, zero for legacy search and links.
    forecastBp: int ## Nonzero only for eligible ordinary exact revision hits.
    searchOrdinal: int ## Round-robin order, independent of ranked external authority.
    sourceUri: string
    score: float
    fragmentId: string
    revision: string
    startLine: int
    maxLines: int
    reason: string
    isContradictionSide: bool
    contradictionId: string
    allowHistorical: bool
    requiredRange: bool ## Pin with an explicit range: preserved verbatim, never re-windowed
    extraTerms: seq[string] ## Additional lexical hints for passage selection


const
  MaxContextQueryFacets* = 6
  MaxContextFacetBytes* = 2048
  MaxContextFacetHits = 8
  MaxContextFacetCandidates = 32

proc forecastProbability*(hints: openArray[ReferenceForecastHint],
    fragmentId, revision: string): int =
  ## Exact edition matching, bounded support and no cross-source expansion.
  if hints.len notin 1..64 or fragmentId.len notin 1..512 or revision.len notin 1..512:
    return 0
  for hint in hints:
    if hint.fragmentId == fragmentId and hint.revision == revision and
        hint.probabilityBp in 5001..10000 and hint.observations >= 5:
      result = max(result, hint.probabilityBp)

proc applyReferenceForecast*(candidates: var seq[RankedFragmentCandidate],
    hints: openArray[ReferenceForecastHint]) =
  ## One trusted contributor's existing candidate list only. Preserve the
  ## baseline order when there is no supported signal, and renumber ranks.
  if hints.len notin 1..64: return
  var ranked: seq[tuple[candidate:RankedFragmentCandidate, bp, original:int]]
  var anyHint = false
  for i, candidate in candidates:
    let pin = candidate.pin
    let bp = if pin.allowHistorical: 0 else: forecastProbability(hints,pin.fragmentId,pin.revision)
    anyHint = anyHint or bp > 0
    ranked.add((candidate,bp,i))
  if not anyHint: return
  ranked.sort(proc(a,b:tuple[candidate:RankedFragmentCandidate,bp,original:int]):int =
    let score = cmp(b.bp,a.bp)
    if score != 0: score else: cmp(a.original,b.original))
  for i, item in ranked:
    candidates[i] = item.candidate
    candidates[i].rank = i + 1
    candidates[i].forecasted = item.bp > 0

proc validateQueryFacets*(facets: openArray[string]): seq[string] =
  if facets.len > MaxContextQueryFacets:
    raise newException(ValueError, "Too many context recall axes")
  var seen = initHashSet[string]()
  for raw in facets:
    let facet = raw.strip()
    if facet.len == 0 or facet.len > MaxContextFacetBytes:
      raise newException(ValueError, "Invalid context recall axis")
    let key = facet.toLowerAscii()
    if key notin seen:
      seen.incl(key)
      result.add(facet)

proc questionFacets*(question: string): seq[string] =
  ## Conservative deterministic split: only multiple explicit questions.
  ## The original task is always retained; no semantic rewrite or model call.
  if question.count('?') < 2 or question.count('?') > MaxContextQueryFacets or
      question.len > MaxContextQueryFacets * MaxContextFacetBytes:
    return @[]
  let chunks = question.split('?')
  var axes: seq[string]
  for i in 0 ..< chunks.high:
    let axis = chunks[i].strip()
    if axis.len == 0 or axis.len > MaxContextFacetBytes: return @[]
    axes.add(axis)
  result = validateQueryFacets(axes)
  if result.len < 2: result = @[]

proc validateCatalogueContribution*(source: FragmentContribution, allowDeferred = true) =
  if not source.catalogue or source.requireComplete or source.candidates.len > 0 or
      source.pins.len > 1 or source.maxTokens < 0 or source.catalogueRows.len > 8192:
    raise newException(ValueError, "Invalid optional catalogue contributor")
  if source.catalogueSuppressedStage.len > 0:
    if source.catalogueSuppressedStage notin ["explore", "after_search", "after_read", "after_edit", "after_command"] or
        source.prepareCatalogue != nil or source.pins.len > 0 or source.store != nil or source.catalogueRows.len > 0:
      raise newException(ValueError, "Invalid stage-suppressed catalogue")
  if source.prepareCatalogue != nil:
    if not allowDeferred or source.pins.len > 0 or source.store != nil or source.catalogueRows.len > 0:
      raise newException(ValueError, "Catalogue preparation must return one materialized report")
  elif source.pins.len == 1:
    let pin = source.pins[0]
    if source.store == nil or pin.fragmentId.len == 0 or pin.revision.len == 0 or
        pin.allowHistorical or not pin.exactRange or pin.startLine != 1 or pin.maxLines <= 0:
      raise newException(ValueError, "Catalogue needs one exact current whole-source pin")

proc materializeCatalogue*(source: FragmentContribution): FragmentContribution =
  ## Trusted SDK hosts can inspect a deferred report without an inference.
  ## The runtime calls it once per actual projection, not before a compaction
  ## inference or while estimating the budget. The returned scope is explicit.
  source.validateCatalogueContribution()
  if source.prepareCatalogue == nil: return source
  let started = getMonoTime()
  result = source.prepareCatalogue()
  result.validateCatalogueContribution(allowDeferred = false)
  result.preparationUs = (getMonoTime() - started).inMicroseconds
  if result.preparation.len == 0:
    result.preparation = if result.pins.len > 0: "prepared" else: "unavailable"
  if source.maxTokens > 0:
    result.maxTokens = if result.maxTokens > 0: min(source.maxTokens, result.maxTokens)
                       else: source.maxTokens

include ./private/assembler_helpers
include ./private/assembler_pipeline
include ./private/assembler_journal
