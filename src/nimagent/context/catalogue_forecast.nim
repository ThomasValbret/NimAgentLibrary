## Bounded, opt-in recommendation of already authorized catalogue sources.
## No new reads, provider calls, permissions, pins, or model-visible instructions.
import std/[algorithm, json, sets, strutils, tables, unicode]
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
    crmReactive = "reactive", crmProgressive = "progressive", crmCycle = "cycle"
  CatalogueEdition = tuple[fragmentId, revision, sourceUri: string]
  ReadPage = tuple[edition: CatalogueEdition, first,last,total: int]
  CatalogueQuery* = object
    terms, missionTerms: HashSet[string]
    searchHits: Table[CatalogueEdition, int]
    readEdition: CatalogueEdition
    readPages: seq[ReadPage]
    phase*: CataloguePhase
    cycleStage*: CatalogueCycleStage
    available*: bool
  CatalogueSourceFeatures* = object
    kind*: string
    phase*: CataloguePhase
    cycleStage*: CatalogueCycleStage
    overlap*, queryTerms*, baselineRank*: int
    missionOverlap*, missionTermCount*, searchRank*: int
    recentlyRead*, fullyRead*: bool
    # Extra evidence from the same authorized bounded inventory, independent
    # of the compact display-prefix features used in earlier experiments.
    inventoryOverlap*, inventoryMissionOverlap*: int
    inventoryAvailable*, available*: bool
  ForecastKey = tuple[kind: string, phase: CataloguePhase, overlap, rankBucket: int]
  ForecastRule = tuple[observations, probabilityBp: int]
  CatalogueForecastPolicy* = ref object
    profileId, model: string
    rules: Table[ForecastKey, ForecastRule]
  CatalogueRanking* = object
    mode*: CatalogueRankingMode
    policy*: CatalogueForecastPolicy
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

proc progressiveRanking*(mode: CatalogueRankingMode): bool =
  mode in {crmProgressive, crmCycle}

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

proc catalogueQuery*(text: string, phase = cpInitial): CatalogueQuery =
  result.terms = terms(text)
  result.missionTerms = result.terms
  result.phase = phase
  result.available = result.terms.len > 0

proc setCatalogueMission*(query: var CatalogueQuery, text: string) =
  let mission = terms(text)
  if mission.len > 0: query.missionTerms = mission

proc validEdition(key: CatalogueEdition): bool =
  key.fragmentId.len in 1..4096 and key.revision.len in 1..256 and
    key.sourceUri.len in 1..4096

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
    totalLines = 0): CatalogueSourceFeatures =
  ## Baseline overlap stays independent of reactive feedback and policy order.
  result = CatalogueSourceFeatures(kind:kind, phase:query.phase, cycleStage:query.cycleStage,
    queryTerms:query.terms.len, baselineRank:baselineRank, available:query.available,
    missionTermCount:query.missionTerms.len)
  if not query.available: return
  for token in terms(visibleTerms):
    if token in query.terms: inc result.overlap
    if token in query.missionTerms: inc result.missionOverlap
  result.overlap = min(4,result.overlap)
  result.missionOverlap = min(4,result.missionOverlap)
  let key = (fragmentId, revision, sourceUri)
  if validEdition(key):
    result.searchRank = query.searchHits.getOrDefault(key)
    result.recentlyRead = key == query.readEdition
    result.fullyRead = query.rangeCovered(fragmentId,revision,sourceUri,1,totalLines,totalLines)

proc addCatalogueInventory*(query: CatalogueQuery, features: var CatalogueSourceFeatures,
    pieces: openArray[string]) =
  ## The bounded inventory (e.g. all admitted symbol names or sparse vector
  ## terms) is host-local. Deduplicate matches across pieces without building
  ## one enormous concatenated string that hides later terms at its byte cap.
  ## Counts saturate just like the original prefix features.
  if not query.available or not features.available or pieces.len notin 1..8193: return
  var hits, missionHits: HashSet[string]
  let queryCeiling = min(4,query.terms.len)
  let missionCeiling = min(4,query.missionTerms.len)
  for piece in pieces:
    for token in terms(piece):
      if hits.len < queryCeiling and token in query.terms: hits.incl(token)
      if missionHits.len < missionCeiling and token in query.missionTerms: missionHits.incl(token)
    if hits.len >= queryCeiling and missionHits.len >= missionCeiling: break
  features.inventoryOverlap = hits.len
  features.inventoryMissionOverlap = missionHits.len
  features.inventoryAvailable = true

proc catalogueMissionTerm*(query: CatalogueQuery, term: string): bool =
  ## Used on normalized, host-extracted sparse vocabulary terms only.
  if not query.available: return false
  if query.missionTerms.len > 0: term in query.missionTerms
  else: term in query.terms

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
  if mode == crmCycle:
    result["cycle_stage"] = %($f.cycleStage)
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
      (features.len == 1 and ranking.mode notin {crmReactive,crmProgressive,crmCycle}): return
  var scores: seq[int]
  for f in features:
    if not f.available or f.kind notin ["code","document"] or
        f.baselineRank < 1 or f.overlap notin 0..4: return
    if ranking.mode == crmLexical:
      scores.add(f.overlap)
    elif ranking.mode in {crmReactive,crmProgressive,crmCycle}:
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
      scores.add(4 * relevance + hit + coverage)
    else:
      if ranking.policy == nil or activeModel != ranking.policy.model or
          not ranking.policy.rules.hasKey(f.featureKey): return
      scores.add(ranking.policy.rules[f.featureKey].probabilityBp)
  result.indices.sort(proc(a,b:int):int =
    let order = cmp(scores[b],scores[a])
    if order != 0: order else: cmp(a,b))
  result.mode = ranking.mode
