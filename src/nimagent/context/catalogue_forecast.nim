## Bounded, opt-in recommendation of already authorized catalogue sources.
## No new reads, provider calls, permissions, pins, or model-visible instructions.
import std/[algorithm, bitops, json, sets, strutils, tables, unicode]
import ../validation/strict_json

const
  CatalogueForecastSchema* = "nimagent.catalogue-forecast/1"
  MaxForecastRules* = 4096
  MaxForecastSources* = 8192
  MaxQueryBytes = 4096
  MaxTerms = 64
  MaxReadPages* = 16

type
  CataloguePhase* = enum
    cpInitial = "initial", cpAfterSearch = "after_search",
    cpAfterRead = "after_read", cpAfterBoth = "after_read_search"
  CatalogueCycleStage* = enum
    ccsUnobserved = "unobserved", ccsExplore = "explore",
    ccsSearch = "after_search", ccsRead = "after_read",
    ccsEdit = "after_edit", ccsCommand = "after_command",
    ccsRecovery = "recovery"
  CatalogueRankingMode* = enum
    crmStable = "stable", crmLexical = "lexical", crmLearned = "learned",
    crmReactive = "reactive", crmProgressive = "progressive", crmCycle = "cycle",
    crmObjective = "objective", crmObjectiveAdaptive = "objective_adaptive",
    crmRelational = "relational", crmCoverage = "coverage",
    crmHandoff = "handoff", crmActionSilent = "action_silent",
    crmSearchGated = "search_gated", crmRecoveryOnly = "recovery_only",
    crmSearchHandoff = "search_handoff"
  CatalogueObjectiveOrigin* = enum
    cooNone = "none", cooRead = "read", cooSearch = "search",
    cooStrategy = "strategy"
  CatalogueResourceKind* = enum
    crkSource = "source", crkVerification = "verification"
  CatalogueEdition = tuple[fragmentId, revision, sourceUri: string]
  ReadPage = tuple[edition: CatalogueEdition, first,last,total: int]
  CatalogueQuery* = object
    terms, missionTerms, objectiveTerms: HashSet[string]
    # Run-local, deterministic positions for at most 64 distinct terms.
    # Neither tokens nor masks leave the ranker.
    missionBits, objectiveBits: Table[string,uint64]
    objectiveEditions: seq[CatalogueEdition]
    objectiveOrigin*: CatalogueObjectiveOrigin
    searchHits: Table[CatalogueEdition, int]
    readEdition: CatalogueEdition
    readPages: seq[ReadPage]
    phase*: CataloguePhase
    cycleStage*: CatalogueCycleStage
    searchOnlyDecisions*: range[0..3] ## Consecutive completed search batches, 3 means three or more.
    available*: bool
  CatalogueSourceFeatures* = object
    kind*: string
    phase*: CataloguePhase
    cycleStage*: CatalogueCycleStage
    overlap*, queryTerms*, baselineRank*: int
    missionOverlap*, missionTermCount*, searchRank*: int
    recentlyRead*, fullyRead*: bool
    objectiveOrigin*: CatalogueObjectiveOrigin
    objectiveOverlap*, objectiveTermCount*, inventoryObjectiveOverlap*: int
    objectiveFocused*: bool
    resourceKind*: CatalogueResourceKind
    signatureRelations*, verificationRelations*: int ## Bounded one-hop advisory counts.
    # Extra evidence from the same authorized bounded inventory, independent
    # of the compact display-prefix features used in earlier experiments.
    inventoryOverlap*, inventoryMissionOverlap*: int
    inventoryAvailable*, available*: bool
    coverageAvailable: bool
    missionMask, objectiveMask: uint64
  ForecastKey = tuple[kind: string, phase: CataloguePhase, overlap, rankBucket: int]
  ForecastRule = tuple[observations, probabilityBp: int]
  CatalogueForecastPolicy* = ref object
    profileId, model: string
    rules: Table[ForecastKey, ForecastRule]
  CatalogueRanking* = object
    mode*: CatalogueRankingMode
    policy*: CatalogueForecastPolicy
    silentStages*: set[CatalogueCycleStage] ## Optional runtime presence mask; recovery/unknown always visible.
  CatalogueOrder* = object
    indices*: seq[int]
    mode*: CatalogueRankingMode

proc terms(text: string): HashSet[string] =
  ## Unicode words, split snake_case and camelCase; cap complete tokens.
  ## Do not persist the query or token values outside this transient computation.
  var word = ""
  var tooLong = false
  var previousLower = false
  var consumed = 0
  template finish() =
    if not tooLong and word.runeLen >= 3 and result.len < MaxTerms:
      result.incl(word)
    word.setLen(0)
    tooLong = false
  for r in text.runes:
    consumed += r.toUTF8.len
    if consumed > MaxQueryBytes: break
    if r.isAlpha:
      if previousLower and r.isUpper: finish()
      if not tooLong:
        word.add(r.toLower.toUTF8)
        if word.len > 64: tooLong = true
      previousLower = r.isLower
    else:
      finish()
      previousLower = false
    if result.len >= MaxTerms: break
  if consumed <= MaxQueryBytes: finish()

const AdaptiveObjectiveModes* = {crmObjectiveAdaptive, crmRelational, crmCoverage,
  crmHandoff, crmActionSilent, crmSearchGated, crmRecoveryOnly, crmSearchHandoff}

proc objectiveRanking*(mode: CatalogueRankingMode): bool =
  mode == crmObjective or mode in AdaptiveObjectiveModes

proc progressiveRanking*(mode: CatalogueRankingMode): bool =
  mode in {crmProgressive, crmCycle} or mode.objectiveRanking

proc feedbackRanking*(mode: CatalogueRankingMode): bool =
  mode == crmReactive or mode.progressiveRanking

proc adaptiveProjection*(mode: CatalogueRankingMode): bool =
  mode == crmCycle or mode in AdaptiveObjectiveModes

const SuppressibleCatalogueStages* = {ccsExplore, ccsSearch, ccsRead, ccsEdit, ccsCommand}
const ActionSilentStages* = {ccsRead, ccsEdit, ccsCommand}
const SearchGatedStages* = ActionSilentStages + {ccsExplore}

proc catalogueSuppressed*(ranking: CatalogueRanking, query: CatalogueQuery): bool =
  ## Presence is independent of ranking, budget, position, and authority.
  ## Unobserved and recovery stages always fail open to navigation.
  let mask = ranking.silentStages +
    (case ranking.mode
     of crmActionSilent: ActionSilentStages
     of crmSearchGated: SearchGatedStages
     of crmRecoveryOnly: SuppressibleCatalogueStages
     of crmSearchHandoff:
       # Show a single short handoff per search streak. A host mask still wins.
       if query.searchOnlyDecisions == 2: SuppressibleCatalogueStages - {ccsSearch}
       else: SuppressibleCatalogueStages
     else: {})
  query.available and query.cycleStage in (mask * SuppressibleCatalogueStages)

proc cycleProjectionLimits*(stage: CatalogueCycleStage): tuple[sources, details: int] =
  ## Limits for the displayed subset, NOT the authorized ranking inventory.
  ## Unknown stage preserves the caller's full ceiling. A refused attempt
  ## widens the view again, without granting or retrying any action.
  case stage
  of ccsUnobserved: (high(int), high(int))
  of ccsExplore, ccsRecovery: (16, 6)
  of ccsSearch: (8, 4)
  of ccsRead: (6, 3)
  of ccsEdit, ccsCommand: (4, 2)

proc catalogueProjectionLimits*(mode: CatalogueRankingMode,
    stage: CatalogueCycleStage): tuple[sources, details: int] =
  if mode == crmCycle: return cycleProjectionLimits(stage)
  # Objective-only is an ablation: unchanged progressive ceilings. Adaptive
  # keeps room for other outstanding targets after an edit or command.
  if mode in AdaptiveObjectiveModes:
    case stage
    of ccsRead: return (8, 4)
    of ccsEdit, ccsCommand: return (12, 4)
    else: return cycleProjectionLimits(stage)
  cycleProjectionLimits(ccsUnobserved)

proc catalogueProjectionLimits*(mode: CatalogueRankingMode,
    query: CatalogueQuery, features: openArray[CatalogueSourceFeatures]): tuple[sources, details: int] =
  ## The handoff arm changes only the visible working set. A read without
  ## an exact-edition objective retains the adaptive view. Recovery and
  ## unknown stages retain the original ceilings.
  if mode == crmSearchHandoff and query.available and query.cycleStage == ccsSearch:
    # One declaration per file or up to four terms per document.
    return (3, if features.len > 0 and features[0].kind == "document": 4 else: 1)
  if mode == crmHandoff and query.available:
    case query.cycleStage
    of ccsRead:
      if query.objectiveOrigin == cooRead:
        for f in features:
          if f.available and f.objectiveFocused: return (3, 1)
    of ccsEdit, ccsCommand: return (4, 1)
    else: discard
  catalogueProjectionLimits(mode,query.cycleStage)

proc termBits(tokens: HashSet[string]): Table[string,uint64] =
  var ordered: seq[string]
  for token in tokens: ordered.add(token)
  ordered.sort()
  for i,token in ordered:
    result[token] = 1'u64 shl i

proc catalogueQuery*(text: string, phase = cpInitial): CatalogueQuery =
  result.terms = terms(text)
  result.missionTerms = result.terms
  result.missionBits = termBits(result.missionTerms)
  result.phase = phase
  result.available = result.terms.len > 0

proc setCatalogueMission*(query: var CatalogueQuery, text: string) =
  let mission = terms(text)
  if mission.len > 0:
    query.missionTerms = mission
    query.missionBits = termBits(mission)

proc validEdition(key: CatalogueEdition): bool =
  key.fragmentId.len in 1..4096 and key.revision.len in 1..256 and
    key.sourceUri.len in 1..4096

proc setCatalogueObjective*(query: var CatalogueQuery, text: string,
    origin: CatalogueObjectiveOrigin) =
  ## Only a transient advisory query, never a new task or authorization.
  if origin == cooNone or text.len notin 1..MaxQueryBytes: return
  let local = terms(text)
  if local.len == 0: return
  if origin > query.objectiveOrigin:
    query.objectiveTerms = local
    query.objectiveOrigin = origin
  elif origin == query.objectiveOrigin:
    # Deterministic bounded union when a model asks several searches at once.
    var ordered: seq[string]
    for term in local: ordered.add(term)
    ordered.sort()
    for term in ordered:
      if query.objectiveTerms.len >= MaxTerms: break
      query.objectiveTerms.incl(term)
  query.objectiveBits = termBits(query.objectiveTerms)

proc noteCatalogueObjectiveEdition*(query: var CatalogueQuery,
    fragmentId, revision, sourceUri: string) =
  let key = (fragmentId,revision,sourceUri)
  if validEdition(key) and key notin query.objectiveEditions and
      query.objectiveEditions.len < MaxReadPages:
    query.objectiveEditions.add(key)
    if query.objectiveOrigin == cooNone: query.objectiveOrigin = cooRead

proc catalogueResourceKind*(path: string): CatalogueResourceKind =
  ## Conservative conventions, not a claim that the file contains or runs tests.
  for part in path.toLowerAscii.split('/'):
    if part in ["test","tests","spec","specs","__tests__"] or
        part.startsWith("test_") or part.startsWith("test-") or
        part.contains("_test.") or part.contains(".test.") or
        part.endsWith(".spec.nim") or part.endsWith(".spec.ts"):
      return crkVerification
  crkSource

proc objectiveBoost*(f: CatalogueSourceFeatures): int =
  8 * max(f.objectiveOverlap, f.inventoryObjectiveOverlap) +
    12 * ord(f.objectiveFocused)

proc verificationBoost*(f: CatalogueSourceFeatures): int =
  if f.resourceKind == crkVerification and f.cycleStage in {ccsEdit,ccsCommand}:
    8
  else: 0

proc relationBoost*(f: CatalogueSourceFeatures): int =
  6 * f.signatureRelations + (if f.cycleStage in {ccsEdit,ccsCommand}: 10 else: 4) *
    f.verificationRelations

proc noteCatalogueSearchHit*(query: var CatalogueQuery, fragmentId, revision,
    sourceUri: string, rank: int) =
  let key = (fragmentId, revision, sourceUri)
  if validEdition(key) and rank in 1..8 and query.searchHits.len < 8 and
      not query.searchHits.hasKey(key):
    query.searchHits[key] = rank

proc noteCatalogueRead*(query: var CatalogueQuery, fragmentId, revision, sourceUri: string) =
  let key = (fragmentId, revision, sourceUri)
  if validEdition(key): query.readEdition = key

proc noteCataloguePage*(query: var CatalogueQuery, fragmentId, revision,
    sourceUri: string, first,last,total: int) =
  ## Only the caller's validated completed pager receipts are candidates.
  ## Bounded to the newest pages of the open run; never assume coverage across
  ## editions, different locations, gaps, or inconsistent line counts.
  let edition = (fragmentId,revision,sourceUri)
  if validEdition(edition) and 1 <= first and first <= last and last <= total and
      total <= 1_000_000_000 and query.readPages.len < MaxReadPages:
    let page = (edition,first,last,total)
    if page notin query.readPages: query.readPages.add(page)

proc objectiveReadMatchesSearch*(query: CatalogueQuery): bool =
  ## Carry a search intent into a read decision only when the exact current
  ## edition was in the latest observed hit set. Not an invented subgoal.
  if query.objectiveOrigin != cooRead: return false
  for edition in query.objectiveEditions:
    if query.searchHits.hasKey(edition): return true

proc rangeCovered*(query: CatalogueQuery, fragmentId,revision,sourceUri: string,
    first,last,total: int): bool =
  let edition = (fragmentId,revision,sourceUri)
  if not validEdition(edition) or first < 1 or first > last or last > total or
      total > 1_000_000_000: return false
  var cursor = first
  # Each pass extends an overlapping or contiguous prefix. No line-by-line
  # allocation or loops proportional to document size.
  for _ in 0..<query.readPages.len:
    var reached = cursor - 1
    for page in query.readPages:
      if page.edition == edition and page.total == total and
          page.first <= cursor and page.last >= cursor:
        reached = max(reached,page.last)
    if reached >= last: return true
    if reached < cursor: return false
    cursor = reached+1

proc sourceFeatures*(query: CatalogueQuery, kind, visibleTerms: string,
    baselineRank: int, fragmentId = "", revision = "", sourceUri = "",
    totalLines = 0, withCoverage = false): CatalogueSourceFeatures =
  ## Baseline overlap stays independent of reactive feedback and policy order.
  result = CatalogueSourceFeatures(kind:kind, phase:query.phase, cycleStage:query.cycleStage,
    queryTerms:query.terms.len, baselineRank:baselineRank, available:query.available,
    missionTermCount:query.missionTerms.len,
    objectiveOrigin:query.objectiveOrigin, objectiveTermCount:query.objectiveTerms.len)
  if not query.available: return
  result.coverageAvailable = withCoverage
  for token in terms(visibleTerms):
    if withCoverage:
      result.missionMask = result.missionMask or query.missionBits.getOrDefault(token)
      result.objectiveMask = result.objectiveMask or query.objectiveBits.getOrDefault(token)
    if token in query.terms: inc result.overlap
    if token in query.missionTerms: inc result.missionOverlap
    if token in query.objectiveTerms: inc result.objectiveOverlap
  result.overlap = min(4,result.overlap)
  result.missionOverlap = min(4,result.missionOverlap)
  result.objectiveOverlap = min(4,result.objectiveOverlap)
  let key = (fragmentId, revision, sourceUri)
  if validEdition(key):
    result.searchRank = query.searchHits.getOrDefault(key)
    result.recentlyRead = key == query.readEdition
    result.objectiveFocused = key in query.objectiveEditions
    result.fullyRead = query.rangeCovered(fragmentId,revision,sourceUri,1,totalLines,totalLines)

proc addCatalogueInventory*(query: CatalogueQuery, features: var CatalogueSourceFeatures,
    pieces: openArray[string]) =
  ## The bounded inventory (e.g. all admitted symbol names or sparse vector
  ## terms) is host-local. Deduplicate matches across pieces without building
  ## one enormous concatenated string that hides later terms at its byte cap.
  ## Counts saturate just like the original prefix features.
  if not query.available or not features.available or pieces.len notin 1..8193: return
  var hits, missionHits, objectiveHits: HashSet[string]
  let queryCeiling = min(4,query.terms.len)
  let missionCeiling = min(4,query.missionTerms.len)
  let objectiveCeiling = min(4,query.objectiveTerms.len)
  for piece in pieces:
    for token in terms(piece):
      if features.coverageAvailable:
        features.missionMask = features.missionMask or query.missionBits.getOrDefault(token)
        features.objectiveMask = features.objectiveMask or query.objectiveBits.getOrDefault(token)
      if hits.len < queryCeiling and token in query.terms: hits.incl(token)
      if missionHits.len < missionCeiling and token in query.missionTerms: missionHits.incl(token)
      if objectiveHits.len < objectiveCeiling and token in query.objectiveTerms:
        objectiveHits.incl(token)
    if hits.len >= queryCeiling and missionHits.len >= missionCeiling and
        objectiveHits.len >= objectiveCeiling and (not features.coverageAvailable or
          (countSetBits(features.missionMask) == query.missionTerms.len and
           countSetBits(features.objectiveMask) == query.objectiveTerms.len)): break
  features.inventoryOverlap = hits.len
  features.inventoryMissionOverlap = missionHits.len
  features.inventoryObjectiveOverlap = objectiveHits.len
  features.inventoryAvailable = true

proc catalogueMissionTerm*(query: CatalogueQuery, term: string): bool =
  ## Used on normalized, host-extracted sparse vocabulary terms only.
  if not query.available: return false
  if query.missionTerms.len > 0: term in query.missionTerms
  else: term in query.terms

proc catalogueObjectiveTerm*(query: CatalogueQuery, term: string): bool =
  query.available and term in query.objectiveTerms

proc rankBucket*(baselineRank: int): int =
  min(12,max(0,baselineRank-1))

proc featureKey(f: CatalogueSourceFeatures): ForecastKey =
  (f.kind, f.phase, f.overlap, rankBucket(f.baselineRank))

proc featureJson*(f: CatalogueSourceFeatures, mode: CatalogueRankingMode): JsonNode =
  if not f.available: return newJNull()
  result = %*{"kind":f.kind,"phase": $f.phase,"overlap":f.overlap,
    "query_terms":f.queryTerms,"baseline_rank":f.baselineRank,"mode": $mode,
    "mission_overlap":f.missionOverlap,"mission_terms":f.missionTermCount,
    "search_rank":f.searchRank,"recently_read":f.recentlyRead,"fully_read":f.fullyRead}
  if mode == crmCycle or mode.objectiveRanking:
    result["cycle_stage"] = %($f.cycleStage)
  if mode.objectiveRanking:
    result["objective_origin"] = %($f.objectiveOrigin)
    result["objective_terms"] = %f.objectiveTermCount
    result["objective_overlap"] = %f.objectiveOverlap
    result["objective_focused"] = %f.objectiveFocused
    result["resource_kind"] = %($f.resourceKind)
    if f.inventoryAvailable:
      result["inventory_objective_overlap"] = %f.inventoryObjectiveOverlap
  if mode == crmCoverage and f.coverageAvailable:
    result["coverage_mission_terms"] = %countSetBits(f.missionMask)
    result["coverage_objective_terms"] = %countSetBits(f.objectiveMask)
  if mode == crmRelational and f.kind == "code":
    result["signature_relations"] = %f.signatureRelations
    result["verification_relations"] = %f.verificationRelations
  if f.inventoryAvailable:
    result["inventory_overlap"] = %f.inventoryOverlap
    result["inventory_mission_overlap"] = %f.inventoryMissionOverlap

proc loadCatalogueForecast*(raw, expectedProfile, expectedModel: string): CatalogueForecastPolicy =
  ## The host explicitly selects the verified training profile (including its
  ## model edition, harness fingerprint, placement and corpus family).
  ## No wildcard transfer or automatic cross-harness activation.
  if raw.len notin 1..1048576 or expectedProfile.len != 64 or
      not expectedProfile.allCharsInSet(HexDigits) or expectedModel.len notin 1..256:
    raise newException(ValueError,"Invalid catalogue forecast identity or size")
  let node = parseStrictObject(raw)
  if node{"schema"}.getStr != CatalogueForecastSchema or
      node{"profile_id"}.getStr != expectedProfile or node{"model"}.getStr != expectedModel or
      node{"rules"} == nil or node["rules"].kind != JArray or
      node["rules"].len notin 1..MaxForecastRules:
    raise newException(ValueError,"Catalogue forecast identity or schema mismatch")
  # This is a conservative held-out promotion gate, not a signature or proof
  # of provenance. The trusted host must verify the observation artifact.
  let qualification = node{"qualification"}
  if qualification == nil or qualification.kind != JObject:
    raise newException(ValueError,"Missing held-out catalogue qualification")
  for name in ["observed_choices","predicted_choices","learned_top1_correct",
               "lexical_top1_correct","stable_top1_correct","folds_with_predictions"]:
    if qualification{name} == nil or qualification[name].kind != JInt:
      raise newException(ValueError,"Invalid held-out catalogue qualification")
  let observed = qualification["observed_choices"].getInt
  let predicted = qualification["predicted_choices"].getInt
  let learned = qualification["learned_top1_correct"].getInt
  let lexical = qualification["lexical_top1_correct"].getInt
  let stable = qualification["stable_top1_correct"].getInt
  if observed notin 10..1000000000 or predicted notin 10..observed or
      int64(predicted)*5 < int64(observed)*4 or learned notin 0..predicted or lexical notin 0..predicted or
      stable notin 0..predicted or learned <= lexical or learned <= stable or
      qualification["folds_with_predictions"].getInt notin 3..5:
    raise newException(ValueError,"Forecast does not outperform both held-out baselines")
  result = CatalogueForecastPolicy(profileId:expectedProfile,model:expectedModel)
  for row in node["rules"]:
    let kind = row{"kind"}.getStr
    if kind notin ["code","document"]:
      raise newException(ValueError,"Invalid catalogue source kind")
    let phase = parseEnum[CataloguePhase](row{"phase"}.getStr)
    for name in ["overlap","rank_bucket","observations","probability_bp"]:
      if row{name} == nil or row[name].kind != JInt:
        raise newException(ValueError,"Invalid catalogue forecast rule")
    let overlap = row["overlap"].getInt
    let bucket = row["rank_bucket"].getInt
    let count = row["observations"].getInt
    let probability = row["probability_bp"].getInt
    let key: ForecastKey = (kind,phase,overlap,bucket)
    if overlap notin 0..4 or bucket notin 0..12 or count < 5 or
        count > 1000000000 or probability notin 0..10000 or result.rules.hasKey(key):
      raise newException(ValueError,"Invalid or duplicate catalogue forecast rule")
    result.rules[key] = (count,probability)

proc diversifyCoverage(features: openArray[CatalogueSourceFeatures],
    scores: openArray[int], indices: var seq[int], limit: int) =
  ## Greedy bounded coverage of distinct mission and local-objective terms.
  ## Candidate frequency is computed ONLY over the already-authorized candidate inventory.
  ## Repeated terms receive no novelty bonus after a selected row covers them.
  ## Two rarity bands add weight to uncommon terms. Cap the extra score so
  ## a lexically unrelated row cannot dominate strongly grounded relevance.
  var missionFreq, objectiveFreq: array[64,int]
  for f in features:
    for bit in 0..<64:
      let mask = 1'u64 shl bit
      if (f.missionMask and mask) != 0: inc missionFreq[bit]
      if (f.objectiveMask and mask) != 0: inc objectiveFreq[bit]
  var missionRare, missionVeryRare, objectiveRare, objectiveVeryRare: uint64
  for bit in 0..<64:
    let mask = 1'u64 shl bit
    if missionFreq[bit]*2 <= features.len: missionRare = missionRare or mask
    if missionFreq[bit]*4 <= features.len: missionVeryRare = missionVeryRare or mask
    if objectiveFreq[bit]*2 <= features.len: objectiveRare = objectiveRare or mask
    if objectiveFreq[bit]*4 <= features.len: objectiveVeryRare = objectiveVeryRare or mask
  proc weighted(mask, rare, veryRare: uint64): int =
    countSetBits(mask) + countSetBits(mask and rare) + countSetBits(mask and veryRare)
  var coveredMission, coveredObjective: uint64
  var selected = newSeq[bool](features.len)
  var ordered: seq[int]
  for _ in 0..<min(min(limit,16),indices.len):
    var best = -1
    var bestScore = low(int)
    for i in indices:
      if selected[i]: continue
      let freshMission = features[i].missionMask and not coveredMission
      let freshObjective = features[i].objectiveMask and not coveredObjective
      let bonus = min(16, 2*weighted(freshMission,missionRare,missionVeryRare) +
        3*weighted(freshObjective,objectiveRare,objectiveVeryRare))
      let score = scores[i] + bonus
      # Traverse in the original scored order, retaining ties deterministically.
      if score > bestScore:
        best = i
        bestScore = score
    if best < 0: break
    selected[best] = true
    ordered.add(best)
    coveredMission = coveredMission or features[best].missionMask
    coveredObjective = coveredObjective or features[best].objectiveMask
  for i in indices:
    if not selected[i]: ordered.add(i)
  indices = ordered

proc rankCatalogueSources*(features: openArray[CatalogueSourceFeatures],
    ranking = CatalogueRanking(), activeModel = ""): CatalogueOrder =
  ## Full support or stable fallback. A policy never broadens the candidate
  ## inventory; tie breaks and fallback preserve its original deterministic order.
  if features.len > MaxForecastSources:
    raise newException(ValueError,"Catalogue prediction exceeds candidate ceiling")
  result.mode = crmStable
  for i in 0..<features.len: result.indices.add(i)
  # Reactive also controls symbol order within a single source. Validate
  # its features even when there is no inter-file ordering decision.
  if ranking.mode == crmStable or features.len == 0 or
      (features.len == 1 and not ranking.mode.feedbackRanking): return
  var scores: seq[int]
  for f in features:
    if not f.available or f.kind notin ["code","document"] or
        f.baselineRank < 1 or f.overlap notin 0..4: return
    if ranking.mode == crmLexical:
      scores.add(f.overlap)
    elif ranking.mode.feedbackRanking:
      if ranking.mode == crmCoverage and not f.coverageAvailable: return
      if f.missionOverlap notin 0..4 or f.missionTermCount notin 0..64 or
          f.missionOverlap > f.missionTermCount or f.searchRank notin 0..8: return
      # Exact current-edition search hits can outrank a lexical guess. A read
      # only breaks near-ties; it is not evidence that the source is useful.
      let hit = if f.searchRank > 0: 12 + 9 - f.searchRank else: 0
      var relevance = if f.missionTermCount > 0: f.missionOverlap else: f.overlap
      if ranking.mode.progressiveRanking and f.inventoryAvailable:
        if f.inventoryOverlap notin 0..min(4,f.queryTerms) or
            f.inventoryMissionOverlap notin 0..min(4,f.missionTermCount):
          return
        relevance = max(relevance, (if f.missionTermCount > 0:
          f.inventoryMissionOverlap else: f.inventoryOverlap))
      # Progressive discounts only confirmed full-edition coverage. A
      # relevant, already read source can still outrank unrelated material.
      # Do not reward recency in this arm; it may encourage redundant reads.
      let coverage = if ranking.mode.progressiveRanking: -4*ord(f.fullyRead)
                     else: ord(f.recentlyRead)
      var local = 0
      if ranking.mode.objectiveRanking:
        if f.objectiveTermCount notin 0..64 or
            f.objectiveOverlap notin 0..min(4,f.objectiveTermCount) or
            f.inventoryObjectiveOverlap notin 0..min(4,f.objectiveTermCount): return
        local = objectiveBoost(f)
        if ranking.mode in AdaptiveObjectiveModes: local += verificationBoost(f)
        if ranking.mode == crmRelational:
          if f.signatureRelations notin 0..4 or f.verificationRelations notin 0..4 or
              (f.verificationRelations > 0 and f.resourceKind != crkVerification) or
              (f.kind != "code" and (f.signatureRelations > 0 or f.verificationRelations > 0)): return
          local += relationBoost(f)
      scores.add(4 * relevance + hit + coverage + local)
    else:
      if ranking.policy == nil or activeModel != ranking.policy.model or
          not ranking.policy.rules.hasKey(f.featureKey): return
      scores.add(ranking.policy.rules[f.featureKey].probabilityBp)
  result.indices.sort(proc(a,b:int):int =
    let order = cmp(scores[b],scores[a])
    if order != 0: order else: cmp(a,b))
  if ranking.mode == crmCoverage:
    diversifyCoverage(features,scores,result.indices,
      catalogueProjectionLimits(ranking.mode,features[0].cycleStage).sources)
  result.mode = ranking.mode
