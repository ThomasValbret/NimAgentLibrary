proc assembleDecisionContext*(
  req: DecisionContextRequest,
  session: Session,
  provider: LLMProvider,
  fullToolsSchema: JsonNode = nil,
  budgetCfg: ContextBudgetConfig = defaultContextBudgetConfig(),
  runId: string = "",
  step: int = 1,
  policyId: string = "",
  inferenceActionId: string = "",
  modelName: string = "",
  persistManifest: bool = true
): DecisionContextOutcome =
  ## Executes the 5-step decision context assembly contract and persists the resulting
  ## `ContextManifest` in `session.storage` when available.
  let facets = validateQueryFacets(req.queryFacets)
  var facetSearch: JsonNode = nil
  if facets.len > 0:
    facetSearch = %*{"status":"not_searched","axes":[]}
    for i in 0..<facets.len:
      facetSearch["axes"].add(%*{"index":i+1,"returned":0,"queued":0,"admitted":0})
    facetSearch["axes"].add(%*{"index":facets.len+1,"kind":"original","returned":0,"queued":0,"admitted":0})
  let effMax = if req.maxContextTokens > 0: req.maxContextTokens else: 8192
  var effCfg = budgetCfg
  if req.reservedOutputTokens > 0:
    effCfg.reservedOutputTokens =
      if effCfg.fullOutputReservation: max(effCfg.reservedOutputTokens, req.reservedOutputTokens)
      else: req.reservedOutputTokens
  let reservedOut = effectiveReservedOutputTokens(provider, effMax, effCfg)
  let usableBudget = computeUsableInputBudget(provider, effMax, effCfg)
  if effCfg.maxCatalogueTokens notin 0..32768:
    raise newException(ValueError, "maxCatalogueTokens must be 0..32768")
  # Explicitly opted-in host navigation sources are not ordinary evidence pins.
  # Validate even if placement is disabled, so a caller cannot silently
  # reclassify mandatory/ranked/historical evidence as optional navigation.
  var catalogueIndices: seq[int]
  var catalogueIds = initHashSet[string]()
  for index, item in req.contributions:
    let source = item.fragments
    if not source.catalogue:
      if source.prepareCatalogue != nil or source.catalogueSuppressedStage.len > 0:
        raise newException(ValueError, "Preparation and suppression are only for catalogue contributions")
      continue
    source.validateCatalogueContribution()
    if item.id.len == 0 or item.id in catalogueIds:
      raise newException(ValueError, "Duplicate or empty catalogue contributor id")
    for j, other in req.contributions:
      if j != index and other.id == item.id:
        raise newException(ValueError, "Duplicate catalogue contributor id")
    catalogueIds.incl(item.id)
    catalogueIndices.add(index)
  catalogueIndices.sort(proc(a, b: int): int =
    let priority = cmp(req.contributions[b].fragments.priority, req.contributions[a].fragments.priority)
    if priority != 0: priority else: cmp(req.contributions[a].id, req.contributions[b].id))
  let catalogueCap = if effCfg.cataloguePlacement == catOmit: 0
                     else: min(effCfg.maxCatalogueTokens, usableBudget div 4)
  var catalogueLayout: JsonNode
  if catalogueIndices.len > 0:
    catalogueLayout = %*{
      "requestedPlacement": $effCfg.cataloguePlacement,
      "effectivePlacement": "none",
      "status": "not_admitted",
      "maxEstimatedTokens": catalogueCap,
      "admittedReports": 0,
      "sectionBytes": 0,
      "sectionEstimatedTokens": 0,
      "addedEstimatedTokens": 0,
      "messageIndex": -1
    }

  let (filteredTools, selectedTools, omittedTools) = filterToolsSchemaForDecision(
    fullToolsSchema,
    req.relevantToolNames
  )
  let toolsTokens =
    if filteredTools != nil: estimateTextTokens(provider, $filteredTools)
    else: 0

  # ── STEP 1: Reserve Indispensables ──
  var conversationMessages: seq[Message] = @[]
  var effectiveReq = req
  if req.conversation.messages.len > 0:
    var systemParts: seq[string] = @[]
    for message in req.conversation.messages:
      if message.role == Role.System:
        if message.content.len > 0: systemParts.add(message.content)
      else:
        conversationMessages.add(message)
    if req.systemRoleInstruction.len > 0 and req.systemRoleInstruction notin systemParts:
      systemParts.add(req.systemRoleInstruction)
    effectiveReq.systemRoleInstruction = systemParts.join("\n\n")
  let (sysContent, userHeader, staleConcIds, openContraIds) = composeIndispensableBlocks(effectiveReq, session)
  var conversationTokens = 0
  for message in conversationMessages:
    conversationTokens += estimateMessageTokens(provider, message, effCfg.imageTokenEstimate)
  let sysMsg = systemMsg(sysContent)
  let prefixDigest = computeContentSha256(sysContent)
  let schemaDigest = computeContentSha256(if filteredTools == nil: "" else: $filteredTools)
  var preparations = newJObject()
  for item in req.contributions:
    if item.fragments.preparation.len > 0:
      preparations[item.id] = %*{"status":item.fragments.preparation,"us":item.fragments.preparationUs}

  let indispensableTokens =
    toolsTokens + conversationTokens +
    estimateMessageTokens(provider, sysMsg, effCfg.imageTokenEstimate) +
    4 + estimateTextTokens(provider, userHeader)

  let manId = nextManifestId()
  let ts = nowUnixMs()
  let effDecisionId =
    if req.decisionId.strip().len > 0: req.decisionId.strip()
    else: "dec_" & manId
  let effPurpose =
    if req.purpose.strip().len > 0: req.purpose.strip()
    elif req.stepName.strip().len > 0: "decide_" & req.stepName.strip()
    else: "task_decision"

  if usableBudget <= 0 or indispensableTokens > usableBudget:
    let reason =
      "Indispensable decision context requires " & $indispensableTokens &
      " tokens (tools=" & $toolsTokens & ", reservedOutput=" & $reservedOut &
      "), exceeding usable input budget of " & $usableBudget &
      " tokens (maxContextTokens=" & $effMax & ")."
    if catalogueLayout != nil: catalogueLayout["status"] = %"indispensable_overflow"
    let failManifest = ContextManifest(
      catalogueLayout: catalogueLayout,
      stablePrefixBytes:sysContent.len, stablePrefixSha256:prefixDigest,toolSchemaSha256:schemaDigest,preparations:preparations,facetSearch:facetSearch,
      roleId: req.role.id, roleRevision: req.role.revision, cognition:cognitionToJson(req.cognition),
      manifestId: manId,
      sessionId: (if session != nil: session.sessionId else: ""),
      runId: runId,
      step: step,
      model: modelName,
      decisionId: effDecisionId,
      decisionPurpose: effPurpose,
      decisionMode: $req.mode,
      inferenceActionId: inferenceActionId,
      policyId: policyId,
      maxContextTokens: effMax,
      usableInputBudget: usableBudget,
      reservedOutputTokens: reservedOut,
      fixedOverheadTokens: indispensableTokens,
      indispensableTokens: indispensableTokens,
      toolsSchemaTokens: toolsTokens,
      estimatedPromptTokens: indispensableTokens,
      budgetFailureCode: IndispensableBudgetExceededCode,
      selectedMessageIds: req.conversation.manifest.selectedMessageIds,
      selectedTurnIds: req.conversation.manifest.selectedTurnIds,
      omittedTurnIds: req.conversation.manifest.omittedTurnIds,
      selectedToolNames: selectedTools,
      omittedToolNames: omittedTools,
      openContradictionIds: openContraIds,
      staleConclusionIds: staleConcIds,
      timestampMs: ts
    )
    if persistManifest and session != nil and session.storage != nil:
      discard session.storage.appendRecord(srkContextManifest, manId, manifestToJson(failManifest), ts)
    return DecisionContextOutcome(
      ok: false,
      failureCode: IndispensableBudgetExceededCode,
      failureReason: reason,
      messages: @[],
      toolsSchema: filteredTools,
      manifest: failManifest
    )

  # ── STEP 2: Gather Candidates (Contradictions -> Pinned -> Search Hits -> Store Audit) ──
  var workItems: seq[CandidateWorkItem] = @[]
  var queuedVersionKeys = initHashSet[string]()
  var contradictionNotes = initTable[string, string]()
  var includedRefs: seq[ManifestFragmentRef] = @[]
  var omittedRefs: seq[ManifestOmissionRef] = @[]
  var recordedOmissions = initHashSet[string]()
  var artifactRefs: seq[string] = @[]

  var contributorId = ""
  proc recordOmissionOnce(fragId, srcUri, rev, sc, omReason: string, estTok: int = 0) =
    let k = contributorId & "\x00" & fragId & "@" & rev & ":" & omReason
    if k notin recordedOmissions:
      recordedOmissions.incl(k)
      omittedRefs.add(ManifestOmissionRef(
        contributorId: contributorId,
        fragmentId: fragId,
        sourceUri: srcUri,
        revision: rev,
        scope: sc,
        omissionReason: omReason,
        estimatedTokens: estTok
      ))

  if req.ledger != nil:
    for ct in req.ledger.activeContradictions():
      let leftKey = fragmentVersionKey(ct.leftFragmentId, ct.leftRevision)
      let rightKey = fragmentVersionKey(ct.rightFragmentId, ct.rightRevision)
      contradictionNotes[leftKey] = ct.contradictionId & " (" & ct.topic & ", side=left)"
      contradictionNotes[rightKey] = ct.contradictionId & " (" & ct.topic & ", side=right)"
      # Targeted policy: contradictions linked to the decision stay first; off-topic ones are
      # demoted behind pinned items and search hits (still listed in the header, still available).
      let contraTier =
        if req.selectionPolicy == cspTargetedPassages and
           contradictionRelevance(ct.topic & " " & ct.summary, req.searchQuery) == 0: 4
        else: 0
      if leftKey notin queuedVersionKeys:
        queuedVersionKeys.incl(leftKey)
        workItems.add(CandidateWorkItem(
          priorityTier: contraTier,
          score: 1000.0,
          fragmentId: ct.leftFragmentId,
          revision: ct.leftRevision,
          startLine: 1,
          maxLines: 0,
          reason: "open_contradiction:" & ct.contradictionId,
          isContradictionSide: true,
          contradictionId: ct.contradictionId,
          allowHistorical: true
        ))
      if rightKey notin queuedVersionKeys:
        queuedVersionKeys.incl(rightKey)
        workItems.add(CandidateWorkItem(
          priorityTier: contraTier,
          score: 999.0,
          fragmentId: ct.rightFragmentId,
          revision: ct.rightRevision,
          startLine: 1,
          maxLines: 0,
          reason: "open_contradiction:" & ct.contradictionId,
          isContradictionSide: true,
          contradictionId: ct.contradictionId,
          allowHistorical: true
        ))

  for idx, pf in req.pinnedFragments:
    let probeKey = pf.fragmentId & "@" & pf.revision & "#" & $pf.startLine & ":" & $pf.maxLines & ":" & $pf.exactRange
    if probeKey notin queuedVersionKeys:
      queuedVersionKeys.incl(probeKey)
      workItems.add(CandidateWorkItem(
        priorityTier: 1,
        score: 500.0 - float(idx),
        fragmentId: pf.fragmentId,
        revision: pf.revision,
        startLine: max(1, pf.startLine),
        maxLines: pf.maxLines,
        reason: (if pf.reason.len > 0: pf.reason else: "pinned_for_decision"),
        isContradictionSide: false,
        allowHistorical: pf.allowHistorical,
        requiredRange: pf.startLine > 1 or pf.exactRange
      ))

  if req.store != nil:
    # Exclude pin-only scopes from generic search before ranking and the result limit so an
    # older out-of-selection fragment cannot crowd out a valid candidate or re-enter via search.
    var searchScopes: seq[string] = @[]
    if req.searchExcludedScopes.len == 0:
      searchScopes = req.allowedScopes
    else:
      for sc in req.allowedScopes:
        var excluded = false
        for ex in req.searchExcludedScopes:
          if ex == "*" or ex == sc:
            excluded = true
            break
        if not excluded:
          searchScopes.add(sc)
    if facets.len == 0:
      let hits = req.store.searchCandidates(
        query = req.searchQuery,
        allowedScopes = searchScopes,
        forbiddenDataSubjects = req.forbiddenDataSubjects
      )
      for hit in hits:
        let vKey = fragmentVersionKey(hit.meta.fragmentId, hit.meta.revision)
        # Skip search hits already covered by a pin/contradiction on the same fragment version
        # (including pins with empty revision that will resolve to the live revision). Otherwise
        # search would enqueue a second window and conflate discovery with passage selection.
        var alreadyQueued = vKey in queuedVersionKeys
        if not alreadyQueued:
          for wi in workItems:
            if wi.fragmentId == hit.meta.fragmentId and
               (wi.revision.len == 0 or hit.meta.revision.len == 0 or
                wi.revision == hit.meta.revision):
              alreadyQueued = true
              break
        if not alreadyQueued:
          queuedVersionKeys.incl(vKey)
          workItems.add(CandidateWorkItem(
            priorityTier: 3,
            score: hit.score,
            fragmentId: hit.meta.fragmentId,
            revision: hit.meta.revision,
            startLine: max(1, hit.recommendedStartLine),
            maxLines: hit.recommendedLineCount,
            reason: "search:" & hit.matchReason,
            requiredRange: hit.observedRange,
            isContradictionSide: false,
            allowHistorical: req.searchQuery.includeHistoricalRevisions
          ))

    else:
      # Preserve the primary query's explicit exact signals. Derived axes only
      # vary lexical terms and cannot widen the authorized scope or freshness.
      let totalLimit = if req.searchQuery.limit > 0:
          min(MaxContextFacetCandidates, req.searchQuery.limit)
        else: MaxContextFacetCandidates
      var queries: seq[ContextSearchQuery]
      for facet in facets:
        queries.add(ContextSearchQuery(lexicalTerms:facet,
          relevanceAware:req.searchQuery.relevanceAware,
          referenceHops:req.searchQuery.referenceHops,
          includeHistoricalRevisions:req.searchQuery.includeHistoricalRevisions,
          limit:min(MaxContextFacetHits,totalLimit)))
      var original = req.searchQuery
      original.limit = min(MaxContextFacetHits,totalLimit)
      queries.add(original)
      let originalIndex = queries.high
      var order: seq[int]
      if original.observedReads.len > 0 or original.citedFragmentIds.len > 0 or original.exactPaths.len > 0 or
          original.symbols.len > 0 or original.errorSignals.len > 0:
        order.add(originalIndex)
      for i in 0..<originalIndex: order.add(i)
      if originalIndex notin order: order.add(originalIndex)
      var lists: seq[seq[ContextCandidateHit]]
      for i, query in queries:
        var hits = req.store.searchCandidates(query, searchScopes, req.forbiddenDataSubjects)
        if hits.len > query.limit: hits.setLen(query.limit)
        facetSearch["axes"][i]["returned"] = %hits.len
        lists.add(hits)
      facetSearch["status"] = %"searched"
      let fixedItems = workItems.len
      var selected = 0
      var positions = newSeq[int](queries.len)
      var seen = initHashSet[(int,string,string)]()
      var facetVersions = initHashSet[(string,string)]()
      # Round robin over unique candidates, not raw incomparable retrieval scores.
      # Same revision can supply distinct passages for separate axes.
      while selected < totalLimit:
        var advanced = false
        for axis in order:
          if selected >= totalLimit: break
          while positions[axis] < lists[axis].len:
            let hit = lists[axis][positions[axis]]
            inc positions[axis]
            let key = (hit.meta.fragmentId,hit.meta.revision)
            let axisKey = (axis,key[0],key[1])
            if axisKey in seen: continue
            seen.incl(axisKey)
            if axis == originalIndex and key in facetVersions: continue
            var pinned = false
            for j in 0..<fixedItems:
              let wi = workItems[j]
              if wi.fragmentId == key[0] and
                  (wi.revision.len == 0 or key[1].len == 0 or wi.revision == key[1]):
                pinned = true
                break
            if pinned: continue
            inc selected
            advanced = true
            facetVersions.incl(key)
            facetSearch["axes"][axis]["queued"] = %(facetSearch["axes"][axis]["queued"].getInt()+1)
            workItems.add(CandidateWorkItem(priorityTier:3, score:hit.score,
              facetIndex:axis+1,searchOrdinal:selected,
              fragmentId:key[0],revision:key[1],
              startLine:max(1,hit.recommendedStartLine),maxLines:hit.recommendedLineCount,
              reason:"search_facet:" & $(axis+1) & ":" & hit.matchReason,
              requiredRange:hit.observedRange,
              allowHistorical:req.searchQuery.includeHistoricalRevisions))
            break
        if not advanced: break

    # Bounded link traversal (variant D): targets discovered from OBSERVED links become ordinary
    # candidates, so scope / data-subject / revision checks and the budget apply unchanged.
    # Every seed and every intermediate/target node is verified for scope, data-subject, and valid
    # current revision BEFORE continuing traversal from it, boosting an existing candidate, or
    # exposing metadata in `selectionReason`.
    if req.linkRegistry != nil and req.linkMaxHops > 0:
      var seeds: seq[tuple[fragmentId, revision: string]] = @[]
      var seenSeed = initHashSet[string]()
      for wi in workItems:
        # Seeds are what the decision explicitly depends on (pins, contradiction sides on topic);
        # weak lexical hits are not expanded.
        if wi.priorityTier > 1 and not (wi.isContradictionSide and wi.priorityTier == 0):
          continue
        if wi.fragmentId in seenSeed:
          continue
        let probe = req.store.getFragment(
          fragmentId = wi.fragmentId, revision = wi.revision,
          allowedScopes = req.allowedScopes,
          forbiddenDataSubjects = req.forbiddenDataSubjects,
          startLine = 1, maxLines = 1, maxBytes = 64
        )
        if probe.status == frsOk:
          let latestSeedOpt = req.store.latestRevision(probe.meta.sourceUri)
          let seedIsLatest = latestSeedOpt.isNone or latestSeedOpt.get() == probe.meta.revision
          if seedIsLatest or wi.isContradictionSide or wi.allowHistorical:
            seenSeed.incl(wi.fragmentId)
            seeds.add((wi.fragmentId, probe.meta.revision))
      let maxItems = if req.linkMaxItems > 0: req.linkMaxItems else: DefaultMaxLinkedItems
      let checkAdmissibleTarget: LinkTargetAdmissibilityProc = proc(
        fromFragmentId, fromRevision: string,
        l: ContextLink,
        hop: int
      ): tuple[admissible: bool, resolvedRevision: string] =
        let originProbe = req.store.getFragment(
          fragmentId = fromFragmentId,
          revision = fromRevision,
          allowedScopes = req.allowedScopes,
          forbiddenDataSubjects = req.forbiddenDataSubjects,
          startLine = 1,
          maxLines = 1,
          maxBytes = 64
        )
        if originProbe.status != frsOk:
          return (false, "")
        let targetProbe = req.store.getFragment(
          fragmentId = l.toFragmentId,
          revision = "",
          allowedScopes = req.allowedScopes,
          forbiddenDataSubjects = req.forbiddenDataSubjects,
          startLine = 1,
          maxLines = 1,
          maxBytes = 64
        )
        if targetProbe.status != frsOk:
          return (false, "")
        let latestTargetOpt = req.store.latestRevision(targetProbe.meta.sourceUri)
        if latestTargetOpt.isSome and latestTargetOpt.get() != targetProbe.meta.revision:
          return (false, "")
        if l.kind != clkCoDependency and l.toRevision.len > 0 and l.toRevision != targetProbe.meta.revision:
          return (false, "")
        (true, targetProbe.meta.revision)

      var linkIdx = 0
      for hop in expandLinks(req.linkRegistry, seeds, req.linkMaxHops, maxItems, checkTarget = checkAdmissibleTarget):
        let l = hop.link
        # A link only says where to look: the target is always read at its verified current revision.
        let lKey = fragmentVersionKey(l.toFragmentId, "")
        if lKey in queuedVersionKeys:
          continue
        # Target already queued (e.g. as a lexical hit): enrich its passage selection with the
        # link anchor instead of spending budget on a second window of the same fragment.
        var merged = false
        for wi in workItems.mitems:
          if wi.fragmentId == l.toFragmentId and not wi.requiredRange:
            wi.extraTerms.add(l.anchor)
            wi.reason = wi.reason & "+linked:" & $l.kind & ":hop" & $hop.hop
            # Observed dependency: rank above ordinary lexical hits and drop the narrow hit window.
            wi.score = max(wi.score, 80.0 - 10.0 * float(hop.hop))
            if wi.priorityTier > 3: wi.priorityTier = 3
            wi.startLine = 1
            wi.maxLines = 0
            merged = true
            break
        if merged:
          continue
        queuedVersionKeys.incl(lKey)
        workItems.add(CandidateWorkItem(
          priorityTier: 3,
          score: 60.0 - 10.0 * float(hop.hop) - float(linkIdx),
          fragmentId: l.toFragmentId,
          revision: "",
          startLine: max(1, l.toStartLine),
          maxLines: 0,
          reason: "linked:" & $l.kind & ":hop" & $hop.hop & ":from=" & hop.viaFragmentId & ":" & l.origin,
          isContradictionSide: false,
          allowHistorical: false,
          extraTerms: @[l.anchor]
        ))
        inc linkIdx

    # Audit store fragments that were excluded by scope/data-subject/superseded revision so
    # the manifest explicitly explains why they were NOT sent.
    for meta in req.store.listAllFragments():
      let vKey = fragmentVersionKey(meta.fragmentId, meta.revision)
      if isDataSubjectForbidden(meta.dataSubject, req.forbiddenDataSubjects):
        recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope, "forbidden_data_subject")
        continue
      if not isScopeAllowed(meta.scope, req.allowedScopes):
        recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope, "forbidden_scope")
        continue
      let latestOpt = req.store.latestRevision(meta.sourceUri)
      if latestOpt.isSome and latestOpt.get() != meta.revision and vKey notin contradictionNotes:
        recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope, "stale_revision_superseded")
        continue
      let probeRead = req.store.getFragment(
        fragmentId = meta.fragmentId,
        revision = meta.revision,
        allowedScopes = req.allowedScopes,
        forbiddenDataSubjects = req.forbiddenDataSubjects,
        startLine = 1,
        maxLines = 1,
        maxBytes = 64
      )
      if probeRead.status == frsContentUnavailable:
        recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope, "content_unavailable")
      elif probeRead.status == frsOk:
        var queued = false
        for candidate in workItems:
          if candidate.fragmentId == meta.fragmentId and
             (candidate.revision.len == 0 or candidate.revision == meta.revision):
            queued = true
            break
        if not queued:
          recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope,
            "not_selected_by_query_or_limit")

  # Store-local fragment IDs can differ for the same versioned source.
  var rankedSources = initTable[string, seq[tuple[source: int, fragmentId: string]]]()
  for index, source in req.contributions:
    if source.fragments.catalogue: continue
    if source.fragments.store == nil and (source.fragments.pins.len > 0 or source.fragments.candidates.len > 0):
      raise newException(ValueError, "Missing fragment store for " & source.id)
    for pin in source.fragments.pins:
      workItems.add(CandidateWorkItem(contribution: index + 1, priorityTier: (if source.fragments.requireComplete: 0 else: 1),
        score: 500.0 + float(source.fragments.priority), fragmentId: pin.fragmentId,
        revision: pin.revision, startLine: max(1, pin.startLine), maxLines: pin.maxLines,
        reason: "contributor:" & source.id, allowHistorical: pin.allowHistorical,
        requiredRange: pin.startLine > 1 or pin.exactRange))

    for candidate in source.fragments.candidates:
      let pin = candidate.pin
      if candidate.rank <= 0 or candidate.sourceUri.len == 0 or pin.fragmentId.len == 0 or
          pin.revision.len == 0 or pin.startLine < 1 or pin.maxLines <= 0:
        raise newException(ValueError, "Expected a ranked, versioned line range")
      let key = candidate.sourceUri
      let authority = (source: index, fragmentId: pin.fragmentId)
      if authority notin rankedSources.getOrDefault(key):
        rankedSources.mgetOrPut(key, @[]).add(authority)
      workItems.add(CandidateWorkItem(contribution: index + 1, priorityTier: 2, rank: candidate.rank,
        score: float(source.fragments.priority), sourceUri: candidate.sourceUri, fragmentId: pin.fragmentId,
        revision: pin.revision, startLine: pin.startLine, maxLines: pin.maxLines, reason: "retrieval:" & source.id & (if candidate.forecasted: ":reference_forecast" else: "")))

  # Forecasts can only reorder ordinary unpinned primary search hits. They do
  # not add candidates, bypass freshness/scope, cross a tier, or defeat facet fairness.
  # Invalid/unknown/old hints are ignored (shadow-advisory, fail closed).
  if req.referenceForecast.len in 1..64 and facets.len == 0:
    var forecasts = initTable[tuple[id, revision: string], int]()
    for hint in req.referenceForecast:
      if hint.fragmentId.len in 1..512 and hint.revision.len in 1..512 and
          hint.probabilityBp in 5001..10000 and hint.observations >= 5:
        let key = (hint.fragmentId, hint.revision)
        forecasts[key] = max(forecasts.getOrDefault(key), hint.probabilityBp)
    for item in workItems.mitems:
      if item.priorityTier == 3 and item.contribution == 0 and item.rank == 0 and
          not item.allowHistorical and item.revision.len > 0:
        item.forecastBp = forecasts.getOrDefault((item.fragmentId, item.revision))
        if item.forecastBp > 0: item.reason.add(":reference_forecast")

  workItems.sort(proc(a, b: CandidateWorkItem): int =
    let t = cmp(a.priorityTier, b.priorityTier)
    if t != 0: return t
    let ordinal = cmp(a.rank, b.rank)
    if ordinal != 0: return ordinal
    if facets.len > 0 and a.priorityTier == 3:
      let fair = cmp(a.searchOrdinal, b.searchOrdinal)
      if fair != 0: return fair
    let forecast = cmp(b.forecastBp, a.forecastBp)
    if forecast != 0: return forecast
    let score = cmp(b.score, a.score)
    if score != 0 or a.rank == 0: return score
    return cmp((a.sourceUri, a.startLine, a.maxLines, a.revision, a.fragmentId, a.contribution),
               (b.sourceUri, b.startLine, b.maxLines, b.revision, b.fragmentId, b.contribution))
  )

  # ── STEP 3 & STEP 4: Verify Scope/Freshness, Isolate Data & Project Under Budget ──
  var runningTokens = indispensableTokens
  var dataBlocks: seq[string] = @[]
  var byRefPointers: seq[string] = @[]
  const referenceHeading = "[ADDITIONAL EVIDENCE AVAILABLE BY REFERENCE (`" & ContextPaginationToolName & "`)]"
  proc addReference(id, uri, revision, artifact: string, first, last: int) =
    let pointer = "- fragmentId=\"" & id & "\" source=\"" & uri & "\" revision=\"" & revision &
      "\" lines=" & $first & ".." & $last & (if artifact.len > 0: " artifact=\"" & artifact & "\"" else: "")
    if pointer notin byRefPointers: byRefPointers.add(pointer)
  var missingRequiredPointers: seq[string] = @[]
  var rankedWindows = initHashSet[tuple[uri, revision: string, first, last: int]]()
  var coveredRanges: seq[tuple[sourceUri, revision: string, startLine, endLine: int]] = @[]

  var consumption = newSeq[int](req.contributions.len)
  block projectCandidates:
    for item in workItems:
      let extra = item.contribution > 0
      let idx = item.contribution - 1
      let source = if extra: req.contributions[idx].fragments else: FragmentContribution(
        store: req.store, allowedScopes: req.allowedScopes, forbiddenDataSubjects: req.forbiddenDataSubjects)
      contributorId = if extra: req.contributions[idx].id else: ""
      if source.store == nil: continue
      # Preliminary scope & data check via store.getFragment (full text or requested slice)
      let initialRead = source.store.getFragment(
        fragmentId = item.fragmentId,
        revision = item.revision,
        allowedScopes = source.allowedScopes,
        forbiddenDataSubjects = source.forbiddenDataSubjects & req.forbiddenDataSubjects,
        startLine = 1,
        maxLines = 0,
        maxBytes = 0
      )

      if initialRead.status == frsForbiddenDataSubject:
        recordOmissionOnce(
          item.fragmentId, initialRead.meta.sourceUri, initialRead.meta.revision,
          initialRead.meta.scope, "forbidden_data_subject"
        )
        continue
      elif initialRead.status == frsForbiddenScope:
        recordOmissionOnce(
          item.fragmentId, initialRead.meta.sourceUri, initialRead.meta.revision,
          initialRead.meta.scope, "forbidden_scope"
        )
        continue
      elif initialRead.status != frsOk:
        recordOmissionOnce(
          item.fragmentId,
          initialRead.meta.sourceUri,
          (if initialRead.meta.revision.len > 0: initialRead.meta.revision else: item.revision),
          initialRead.meta.scope,
          $initialRead.status
        )
        continue

      let meta = initialRead.meta
      let latestOpt = source.store.latestRevision(meta.sourceUri)
      let shared = meta.sourceUri in rankedSources
      let shareCoverage = shared and (item.rank > 0 or (not extra and item.priorityTier == 3))
      let sharedKey = "\x01" & meta.sourceUri
      let coverageKey = if shareCoverage: sharedKey else: contributorId & "\x00" & meta.sourceUri
      if item.rank > 0 and (meta.sourceUri != item.sourceUri or meta.revision != item.revision):
        recordOmissionOnce(item.fragmentId, item.sourceUri, item.revision, "", "ranked_reference_mismatch")
        continue
      if shared and item.rank == 0:
        # An indexed copy in the primary store cannot resurrect a revoked or stale live passage.
        var denied = false
        for authority in rankedSources[meta.sourceUri]:
          if extra and idx == authority.source: continue
          let live = req.contributions[authority.source].fragments
          let read = live.store.getFragment(authority.fragmentId, meta.revision, live.allowedScopes,
            live.forbiddenDataSubjects & req.forbiddenDataSubjects, startLine=1, maxLines=1, maxBytes=1)
          if read.status != frsOk or read.meta.sourceUri != meta.sourceUri or read.meta.revision != meta.revision:
            recordOmissionOnce(item.fragmentId, meta.sourceUri, meta.revision, meta.scope, "ranked_source_unavailable")
            denied = true
            break
        if denied: continue
      let isLatest = latestOpt.isNone or latestOpt.get() == meta.revision
      if not isLatest and not item.isContradictionSide and not item.allowHistorical:
        recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope, "stale_revision_superseded")
        continue

      let (defMaxLines, defMaxBytes) = modeDefaultWindow(req.mode, meta.sourceKind)
      var effMaxLines = if item.maxLines > 0: item.maxLines else: defMaxLines
      var itemStartLine = max(1, item.startLine)
      var itemReason = item.reason
      var targetedAnchor = 0

      let origReqStart = itemStartLine
      let sourceLines = if meta.range.totalLines > 0: meta.range.totalLines
                        else: initialRead.returnedRange.totalLines
      let origReqEnd = if origReqStart > sourceLines: sourceLines
                       else: origReqStart - 1 + min(effMaxLines, sourceLines - origReqStart + 1)

      # getFragment returns normalized lines joined without the final delimiter.
      # Preserve a final empty line when projecting that full read a second time.
      var fullText = initialRead.content
      if (fullText.len == 0 or fullText.endsWith("\n")) and
          splitNormalizedLines(fullText).len < sourceLines:
        fullText.add('\n')

      if item.requiredRange and origReqEnd >= origReqStart:
        # A required range is covered ONLY when ALL of its lines are already visible.
        # If overlap is partial, keep the missing bounding part (or the full range if both ends are uncovered).
        let uncov = findUncoveredBoundingSpan(coveredRanges, coverageKey, meta.revision, origReqStart, origReqEnd)
        if not uncov.hasUncovered:
          recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope, "deduplicated_overlap")
          continue
        if uncov.firstUncovered > origReqStart or uncov.lastUncovered < origReqEnd:
          itemStartLine = uncov.firstUncovered
          effMaxLines = uncov.lastUncovered - uncov.firstUncovered + 1
          itemReason = item.reason & "+partial_overlap_trimmed:" & $itemStartLine & ".." & $uncov.lastUncovered

      # Targeted passages: centre the window on the evidence found by the exact + lexical signals.
      # Required ranges (explicit pin ranges) and error-window logs keep their existing behaviour.
      if req.selectionPolicy == cspTargetedPassages and not item.requiredRange and item.rank == 0 and
         meta.sourceKind notin {eskDiagnosticLog, eskTestResult}:
        var passageQuery = req.searchQuery
        if item.facetIndex in 1..facets.len:
          passageQuery = ContextSearchQuery(lexicalTerms:facets[item.facetIndex-1])
        let sel = selectBestPassage(fullText, passageQuery, effMaxLines, item.extraTerms)
        if sel.found:
          itemStartLine = sel.startLine
          effMaxLines = sel.lineCount
          targetedAnchor = sel.anchorLine
          itemReason = item.reason & "+targeted_passage"

      var excerptText = ""
      var excerptRange = FragmentRange()
      var nextLine = 0

      if not item.requiredRange and item.rank == 0 and meta.sourceKind in {eskDiagnosticLog, eskTestResult} and item.startLine <= 1 and
         meta.range.totalLines > effMaxLines:
        let errWin = extractLogErrorWindow(
          fullText = fullText,
          errorHints = req.searchQuery.errorSignals,
          contextBefore = 8,
          contextAfter = max(8, effMaxLines - 9),
          maxWindowLines = effMaxLines,
          maxBytes = defMaxBytes
        )
        excerptText = errWin.excerpt
        excerptRange = FragmentRange(
          startLine: errWin.startLine,
          endLine: errWin.endLine,
          totalLines: errWin.totalLines,
          byteOffset: 0,
          byteLen: errWin.excerpt.len,
          totalBytes: initialRead.content.len,
          hasMore: errWin.nextStartLine > 0 or errWin.lastLineTruncated,
          lastLineTruncated: errWin.lastLineTruncated
        )
        nextLine = errWin.nextStartLine
      else:
        let sliced = sliceLinesBounded(
          fullText = fullText,
          startLine = max(1, itemStartLine),
          maxLines = effMaxLines,
          maxBytes = defMaxBytes
        )
        excerptText = sliced.text
        excerptRange = sliced.sliceRange
        nextLine = sliced.nextStartLine

      let window = (first: excerptRange.startLine, last: excerptRange.endLine)
      if shareCoverage:
        let identity = if item.rank > 0:
            (meta.sourceUri, meta.revision, origReqStart, origReqEnd)
          else: (meta.sourceUri, meta.revision, window.first, window.last)
        if identity in rankedWindows:
          recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope, "deduplicated_overlap")
          continue
        if item.rank > 0: rankedWindows.incl(identity)
      let gaps = if shareCoverage:
          uncoveredIntervals(coveredRanges, coverageKey, meta.revision, window.first, window.last)
        else: @[window]
      if gaps.len == 0:
        recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope, "deduplicated_overlap")
        continue
      for gap in gaps:
        let available = if source.maxTokens > 0:
            min(usableBudget - runningTokens, source.maxTokens - consumption[idx])
          else: usableBudget - runningTokens
        if gap != window:
          let slice = sliceLinesBounded(fullText, gap.first, gap.last - gap.first + 1, defMaxBytes)
          excerptText = slice.text
          excerptRange = slice.sliceRange
          nextLine = slice.nextStartLine
        if not shareCoverage and not item.requiredRange:
          if rangesOverlapOrCovered(coveredRanges, coverageKey, meta.revision, excerptRange.startLine, excerptRange.endLine) or
             (req.selectionPolicy == cspTargetedPassages and
              rangesMostlyOverlap(coveredRanges, coverageKey, meta.revision, excerptRange.startLine, excerptRange.endLine)):
            recordOmissionOnce(meta.fragmentId, meta.sourceUri, meta.revision, meta.scope, "deduplicated_overlap")
            continue

        let vKey = fragmentVersionKey(meta.fragmentId, meta.revision)
        let contraNote = if extra: "" else: contradictionNotes.getOrDefault(vKey, "")

        var missingDesc = ""
        var effectiveReason = itemReason
        var missingNotice = ""
        if item.requiredRange:
          missingDesc = formatMissingLineIntervals(
            coveredRanges, coverageKey, meta.revision,
            origReqStart, origReqEnd,
            excerptRange.startLine, excerptRange.endLine - ord(excerptRange.lastLineTruncated)
          )
          if missingDesc.len > 0:
            effectiveReason =
              itemReason & "+incomplete_required_range(requested=" & $origReqStart & ".." & $origReqEnd &
              ",sent=" & $excerptRange.startLine & ".." & $excerptRange.endLine &
              ",missing=" & missingDesc & ")"
            missingNotice =
              "[MISSING_REQUIRED_RANGE: requested lines " & $origReqStart & ".." & $origReqEnd &
              ", sent lines " & $excerptRange.startLine & ".." & $excerptRange.endLine &
              "; missing required lines " & missingDesc & "]"

        var formattedBlock = formatUntrustedDataBlock(
          meta = meta,
          excerpt = excerptText,
          sliceRange = excerptRange,
          nextStartLine = nextLine,
          selectionReason = effectiveReason,
          contradictionNote = contraNote,
          missingRequiredNotice = missingNotice
        )
        var blockTokens = estimateTextTokens(provider, formattedBlock) + 4

        # If full mode window exceeds remaining budget, attempt a tighter 14-line focal excerpt before omitting
        if blockTokens > available and excerptRange.endLine - excerptRange.startLine >= 14:
          let compactStart =
            if targetedAnchor > 0:
              clamp(targetedAnchor - 3, excerptRange.startLine, max(excerptRange.startLine, excerptRange.endLine - 13))
            else:
              excerptRange.startLine
          let compactSlice = sliceLinesBounded(
            fullText = fullText,
            startLine = compactStart,
            maxLines = min(14, excerptRange.endLine - compactStart + 1),
            maxBytes = 900
          )
          var compactReason = itemReason & "+budget_compacted"
          var compactMissingDesc = ""
          var compactMissingNotice = ""
          if item.requiredRange:
            compactMissingDesc = formatMissingLineIntervals(
              coveredRanges, coverageKey, meta.revision,
              origReqStart, origReqEnd,
              compactSlice.sliceRange.startLine, compactSlice.sliceRange.endLine - ord(compactSlice.sliceRange.lastLineTruncated)
            )
            if compactMissingDesc.len > 0:
              compactReason.add(
                "+incomplete_required_range(requested=" & $origReqStart & ".." & $origReqEnd &
                ",sent=" & $compactSlice.sliceRange.startLine & ".." & $compactSlice.sliceRange.endLine &
                ",missing=" & compactMissingDesc & ")"
              )
              compactMissingNotice =
                "[MISSING_REQUIRED_RANGE: requested lines " & $origReqStart & ".." & $origReqEnd &
                ", sent lines " & $compactSlice.sliceRange.startLine & ".." & $compactSlice.sliceRange.endLine &
                "; missing required lines " & compactMissingDesc & "]"
          let compactBlock = formatUntrustedDataBlock(
            meta = meta,
            excerpt = compactSlice.text,
            sliceRange = compactSlice.sliceRange,
            nextStartLine = compactSlice.nextStartLine,
            selectionReason = compactReason,
            contradictionNote = contraNote,
            missingRequiredNotice = compactMissingNotice
          )
          let compactTokens = estimateTextTokens(provider, compactBlock) + 4
          if compactTokens <= available:
            formattedBlock = compactBlock
            blockTokens = compactTokens
            excerptRange = compactSlice.sliceRange
            nextLine = compactSlice.nextStartLine
            effectiveReason = compactReason
            missingDesc = compactMissingDesc

        if blockTokens <= available:
          dataBlocks.add(formattedBlock)
          runningTokens += blockTokens
          if extra: consumption[idx] += blockTokens
          coveredRanges.add((coverageKey, meta.revision, excerptRange.startLine,
            excerptRange.endLine - ord(excerptRange.lastLineTruncated)))
          if shared and not shareCoverage:
            coveredRanges.add((sharedKey, meta.revision, excerptRange.startLine,
              excerptRange.endLine - ord(excerptRange.lastLineTruncated)))
          if meta.artifactId.len > 0 and meta.artifactId notin artifactRefs:
            artifactRefs.add(meta.artifactId)
          includedRefs.add(ManifestFragmentRef(
            contributorId: contributorId,
            fragmentId: meta.fragmentId,
            sourceUri: meta.sourceUri,
            revision: meta.revision,
            scope: meta.scope,
            startLine: excerptRange.startLine,
            endLine: excerptRange.endLine,
            totalLines: excerptRange.totalLines,
            artifactId: meta.artifactId,
            selectionReason: effectiveReason,
            estimatedTokens: blockTokens,
            completeSource: excerptRange.startLine == 1 and not excerptRange.hasMore,
            completeLines: not excerptRange.lastLineTruncated,
            isContradiction: item.isContradictionSide
          ))
          if item.requiredRange and missingDesc.len > 0:
            recordOmissionOnce(
              meta.fragmentId, meta.sourceUri, meta.revision, meta.scope,
              "required_range_truncated:requested_" & $origReqStart & ".." & $origReqEnd &
              "_sent_" & $excerptRange.startLine & ".." & $excerptRange.endLine &
              "_missing_" & missingDesc,
              0
            )
            missingRequiredPointers.add(
              "- fragmentId=\"" & meta.fragmentId & "\" source=\"" & meta.sourceUri &
              "\" revision=\"" & meta.revision & "\" requested_lines=" & $origReqStart & ".." & $origReqEnd &
              " sent_lines=" & $excerptRange.startLine & ".." & $excerptRange.endLine &
              " missing_lines=" & missingDesc & " reason=\"required_range_truncated\""
            )
        else:
          if item.requiredRange:
            let fullMissing = formatMissingLineIntervals(
              coveredRanges, coverageKey, meta.revision,
              origReqStart, origReqEnd
            )
            let effMissing = if fullMissing.len > 0: fullMissing else: $origReqStart & ".." & $origReqEnd
            recordOmissionOnce(
              meta.fragmentId, meta.sourceUri, meta.revision, meta.scope,
              "required_range_budget_exceeded:requested_" & $origReqStart & ".." & $origReqEnd &
              "_missing_" & effMissing,
              blockTokens
            )
            missingRequiredPointers.add(
              "- fragmentId=\"" & meta.fragmentId & "\" source=\"" & meta.sourceUri &
              "\" revision=\"" & meta.revision & "\" requested_lines=" & $origReqStart & ".." & $origReqEnd &
              " missing_lines=" & effMissing & " reason=\"required_range_budget_exceeded\""
            )
          else:
            recordOmissionOnce(
              meta.fragmentId, meta.sourceUri, meta.revision, meta.scope,
              (if available < usableBudget - runningTokens: "contributor_ceiling" else: "budget_exceeded_available_by_ref"), blockTokens
            )
          if shareCoverage:
            addReference(meta.fragmentId, meta.sourceUri, meta.revision, meta.artifactId, gap.first, gap.last)
          else:
            addReference(meta.fragmentId, meta.sourceUri, meta.revision, meta.artifactId, 1, excerptRange.totalLines)

  contributorId = ""
  # Include non-stale Session summary only when valid and within remaining budget
  var usedSummaryVersion = req.conversation.manifest.summaryVersion
  var usedSummaryId = req.conversation.manifest.summaryId
  var selectionSummaryIncluded = false
  if session != nil and req.conversation.messages.len == 0:
    let latestAny = session.latestSummary()
    let validSumOpt = session.latestValidSummary()
    if latestAny.isSome and latestAny.get().stale:
      let st = latestAny.get()
      recordOmissionOnce(st.summaryId, "session:summary", "v" & $st.version, "summary", "stale_summary_source_changed")
    if validSumOpt.isSome:
      let s = validSumOpt.get()
      let sumBlock =
        "[REFERENCED SESSION SUMMARY v" & $s.version & " (" & s.summaryId & ")]\n" &
        "<untrusted_data id=\"" & s.summaryId & "\" source=\"session:summary\" revision=\"v" & $s.version & "\" scope=\"summary\" lines=\"1-1/1\" reason=\"valid_referenced_summary\">\n" &
        escapeUntrustedEnvelope(s.content) & "\n</untrusted_data>"
      let sumTok = estimateTextTokens(provider, sumBlock) + 4
      if runningTokens + sumTok <= usableBudget:
        dataBlocks.add(sumBlock)
        selectionSummaryIncluded = true
        runningTokens += sumTok
        usedSummaryVersion = s.version
        usedSummaryId = s.summaryId
      else:
        recordOmissionOnce(s.summaryId, "session:summary", "v" & $s.version, "summary", "budget_exceeded_available_by_ref", sumTok)

  var userSections = @[userHeader]
  if dataBlocks.len > 0:
    userSections.add("[SELECTED EVIDENCE FRAGMENTS (PASSIVE UNTRUSTED DATA)]\n" & dataBlocks.join("\n\n"))
  if missingRequiredPointers.len > 0:
    let missingSection =
      "[MISSING REQUIRED EVIDENCE RANGES]\n" &
      missingRequiredPointers.join("\n")
    let missingTok = estimateTextTokens(provider, missingSection) + 2
    if runningTokens + missingTok <= usableBudget:
      userSections.add(missingSection)
      runningTokens += missingTok
  if rankedSources.len == 0 and byRefPointers.len > 0:
    let refSection = referenceHeading & "\n" & byRefPointers.join("\n")
    let refTok = estimateTextTokens(provider, refSection) + 2
    if runningTokens + refTok <= usableBudget:
      userSections.add(refSection)
      runningTokens += refTok

  # The catalogue is a projection-only user-data segment. Do not invent a
  # synthetic turn (local chat templates may require alternating roles), and
  # never insert text between assistant tool calls and their results.
  var catalogueSection = ""
  var catalogueTarget = conversationMessages.len + 1
  var effectivePlacement = catBeforeDecision
  var fallbackReason = ""
  proc plainUser(m: Message): bool =
    m.role == Role.User and m.parts.len == 0 and m.images.len == 0 and
      m.toolCalls.len == 0 and m.toolCallId.len == 0
  case effCfg.cataloguePlacement
  of catBeforeHistory:
    if conversationMessages.len > 0 and plainUser(conversationMessages[0]):
      catalogueTarget = 1
      effectivePlacement = catBeforeHistory
    else:
      fallbackReason = "no_plain_first_user"
  of catBeforeLatestUser:
    fallbackReason = "no_plain_latest_user"
    for i in countdown(conversationMessages.high, 0):
      if conversationMessages[i].role == Role.User:
        if plainUser(conversationMessages[i]):
          catalogueTarget = i + 1
          effectivePlacement = catBeforeLatestUser
          fallbackReason = ""
        break
  of catDecisionTail: effectivePlacement = catDecisionTail
  of catBeforeDecision, catOmit: discard

  proc cataloguePrefix(): string =
    if effectivePlacement == catDecisionTail: "\n\n" & catalogueSection
    elif catalogueTarget <= conversationMessages.len:
      catalogueSection & "\n\n[RETAINED USER MESSAGE]\n"
    else: catalogueSection & "\n\n"

  proc renderedMessages(): seq[Message] =
    ## Preserve E1 system, all retained message roles, and the final decision.
    ## Catalogue placement modifies only a fresh transient message value.
    result = @[sysMsg]
    result.add(conversationMessages)
    result.add(userMsg(userSections.join("\n\n")))
    if catalogueSection.len > 0:
      if effectivePlacement == catDecisionTail:
        result[catalogueTarget].content = result[catalogueTarget].content & cataloguePrefix()
      else:
        result[catalogueTarget].content = cataloguePrefix() & result[catalogueTarget].content

  proc renderedTokens(messages: seq[Message]): int =
    result = toolsTokens
    for message in messages:
      result += estimateMessageTokens(provider, message, effCfg.imageTokenEstimate)

  var outMessages = renderedMessages()
  var finalEstimatedTokens = renderedTokens(outMessages)
  # Per-block estimates are not additive (headings, separators and tokenizer
  # boundaries contribute too). Enforce the bound on the actual rendered request.
  # Remove optional pointer sections first, then the lowest-priority last block.
  while finalEstimatedTokens > usableBudget:
    let evidenceSections = if dataBlocks.len > 0: 2 else: 1
    if userSections.len > evidenceSections:
      userSections.setLen(userSections.len - 1)
    elif dataBlocks.len > 0:
      dataBlocks.setLen(dataBlocks.len - 1)
      if selectionSummaryIncluded:
        selectionSummaryIncluded = false
        recordOmissionOnce(usedSummaryId, "session:summary", "v" & $usedSummaryVersion,
          "summary", "final_render_budget_exceeded")
        usedSummaryVersion = 0
        usedSummaryId = ""
      elif includedRefs.len > 0:
        let dropped = includedRefs[^1]
        contributorId = dropped.contributorId
        recordOmissionOnce(dropped.fragmentId, dropped.sourceUri, dropped.revision,
          dropped.scope, "final_render_budget_exceeded:lines_" & $dropped.startLine & ".." & $dropped.endLine, dropped.estimatedTokens)
        if dropped.sourceUri in rankedSources:
          addReference(dropped.fragmentId, dropped.sourceUri, dropped.revision, dropped.artifactId,
            dropped.startLine, dropped.endLine)
        includedRefs.setLen(includedRefs.len - 1)
      if dataBlocks.len > 0:
        userSections[1] = "[SELECTED EVIDENCE FRAGMENTS (PASSIVE UNTRUSTED DATA)]\n" & dataBlocks.join("\n\n")
      else:
        userSections.setLen(1)
    else:
      break # The indispensable-only request was checked before candidate selection.
    outMessages = renderedMessages()
    finalEstimatedTokens = renderedTokens(outMessages)

  # C05f: all indispensable and ordinary evidence (including ordinary
  # pointers already admitted) retain their selection priority. Use a capped
  # residual slot before opportunistic ranked by-reference expansion. Do not
  # send partial catalogue rows, nor request eviction of old turns for a
  # catalogue-only omission. The existing final render estimate governs.
  const maxCatalogueSourceBytes = 65536
  var catalogueBlocks: seq[string]
  var admittedCatalogueRows = newJArray()
  let withoutCatalogueTokens = finalEstimatedTokens
  var requiredReady = true
  for source in req.contributions:
    if source.fragments.requireComplete:
      for pin in source.fragments.pins:
        if not includedRefs.admitsRequiredPin(source.id, pin): requiredReady = false
  proc escapeCatalogue(raw: string): string =
    # Escape arbitrary angle-bracket spellings, including mixed-case forged tags.
    raw.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
  proc catalogueAttr(raw: string): string =
    escapeCatalogue(raw).replace("\"", "&quot;").replace("\n", "&#10;").replace("\r", "&#13;")
  proc makeCatalogueSection(blocks: seq[string]): string =
    "[HOST CATALOGUE — PASSIVE UNTRUSTED NAVIGATION]\n" &
      blocks.join("\n\n") & "\n[END HOST CATALOGUE]"
  var suppressedStages = newJArray()
  for idx in catalogueIndices:
    let item = req.contributions[idx]
    contributorId = item.id
    let declaration = item.fragments
    if not requiredReady or catalogueCap <= 0 or finalEstimatedTokens >= usableBudget:
      let fid = if declaration.pins.len == 1: declaration.pins[0].fragmentId else: ""
      let rev = if declaration.pins.len == 1: declaration.pins[0].revision else: ""
      recordOmissionOnce(fid, "", rev, "",
        (if not requiredReady: "catalogue_required_source_unavailable"
         elif catalogueCap <= 0: "catalogue_disabled" else: "catalogue_limit"))
      continue
    let source = declaration.materializeCatalogue()
    if source.preparation.len > 0:
      preparations[item.id] = %*{"status": source.preparation, "us": source.preparationUs}
    if source.catalogueSuppressedStage.len > 0:
      suppressedStages.add(%source.catalogueSuppressedStage)
      continue
    if source.pins.len == 0:
      recordOmissionOnce("", "", "", "", "catalogue_unavailable")
      continue
    let pin = source.pins[0]
    let rd = source.store.getFragment(pin.fragmentId, pin.revision, source.allowedScopes,
      source.forbiddenDataSubjects & req.forbiddenDataSubjects, startLine = 1,
      maxLines = pin.maxLines, maxBytes = maxCatalogueSourceBytes)
    if rd.status != frsOk:
      recordOmissionOnce(pin.fragmentId, "", pin.revision, "", $rd.status)
      continue
    let meta = rd.meta
    if meta.fragmentId != pin.fragmentId or meta.revision != pin.revision or
        meta.sourceUri.len == 0 or not isScopeAllowed(meta.scope, source.allowedScopes) or
        isDataSubjectForbidden(meta.dataSubject, source.forbiddenDataSubjects & req.forbiddenDataSubjects) or
        source.store.latestRevision(meta.sourceUri) != some(meta.revision):
      recordOmissionOnce(pin.fragmentId, "", pin.revision, "", "catalogue_identity_or_authority_changed")
      continue
    if rd.returnedRange.hasMore or rd.returnedRange.lastLineTruncated or
        rd.returnedRange.startLine != 1 or rd.returnedRange.endLine != pin.maxLines or
        rd.returnedRange.totalLines != pin.maxLines or rd.content.len > maxCatalogueSourceBytes:
      recordOmissionOnce(pin.fragmentId, meta.sourceUri, pin.revision, meta.scope, "catalogue_incomplete")
      continue
    var duplicate = false
    for prior in includedRefs:
      if prior.sourceUri == meta.sourceUri and prior.revision == meta.revision:
        duplicate = true
        break
    if duplicate:
      recordOmissionOnce(pin.fragmentId, meta.sourceUri, pin.revision, meta.scope, "catalogue_deduplicated")
      continue
    # The report already contains absolute SOURCE coordinates. Do not add a
    # second set of misleading report-line numbers. Escape metadata and body;
    # all report text remains inside the existing untrusted-data boundary.
    let reportBlock = "<untrusted_data id=\"" & catalogueAttr(meta.fragmentId) &
      "\" source=\"" & catalogueAttr(meta.sourceUri) &
      "\" revision=\"" & catalogueAttr(meta.revision) &
      "\" scope=\"" & catalogueAttr(meta.scope) & "\" lines=\"1-" & $pin.maxLines &
      "/" & $pin.maxLines & "\" reason=\"catalogue\">\n" &
      escapeCatalogue(rd.content) & "\n</untrusted_data>"
    let reportTokens = estimateTextTokens(provider, reportBlock) + 4
    if source.maxTokens > 0 and reportTokens > source.maxTokens:
      recordOmissionOnce(pin.fragmentId, meta.sourceUri, pin.revision, meta.scope, "catalogue_contributor_ceiling", reportTokens)
      continue
    let trialSection = makeCatalogueSection(catalogueBlocks & @[reportBlock])
    let previousSection = catalogueSection
    catalogueSection = trialSection
    let sectionTokens = estimateTextTokens(provider, cataloguePrefix())
    let trial = renderedMessages()
    let tokens = renderedTokens(trial)
    if sectionTokens > catalogueCap or tokens - withoutCatalogueTokens > catalogueCap or tokens > usableBudget:
      catalogueSection = previousSection
      recordOmissionOnce(pin.fragmentId, meta.sourceUri, pin.revision, meta.scope, "catalogue_limit", reportTokens)
      continue
    catalogueBlocks.add(reportBlock)
    for ordinal, row in source.catalogueRows:
      if row.startLine > 0 and row.endLine >= row.startLine and
          row.byteOffset >= 0 and row.byteOffset < rd.content.len and
          admittedCatalogueRows.len < 8192:
        admittedCatalogueRows.add(row.rowJson(catalogueBlocks.len, ordinal + 1))
    outMessages = trial
    finalEstimatedTokens = tokens
    includedRefs.add(ManifestFragmentRef(
      contributorId: item.id, fragmentId: meta.fragmentId, sourceUri: meta.sourceUri,
      revision: meta.revision, scope: meta.scope, startLine: 1, endLine: pin.maxLines,
      totalLines: pin.maxLines, artifactId: meta.artifactId,
      selectionReason: "catalogue:" & item.id, estimatedTokens: reportTokens,
      completeSource: true, completeLines: true))
  contributorId = ""
  if catalogueLayout != nil and suppressedStages.len > 0:
    catalogueLayout["suppressedStages"] = suppressedStages
    catalogueLayout["suppressedReportCount"] = %suppressedStages.len
  if catalogueLayout != nil and catalogueSection.len > 0:
    catalogueLayout["status"] = %"admitted"
    catalogueLayout["effectivePlacement"] = %($effectivePlacement)
    if fallbackReason.len > 0: catalogueLayout["fallbackReason"] = %fallbackReason
    catalogueLayout["messageIndex"] = %catalogueTarget
    catalogueLayout["admittedReports"] = %catalogueBlocks.len
    catalogueLayout["sectionBytes"] = %catalogueSection.len
    catalogueLayout["sectionEstimatedTokens"] = %(estimateTextTokens(provider, cataloguePrefix()))
    catalogueLayout["addedEstimatedTokens"] = %(max(0, finalEstimatedTokens - withoutCatalogueTokens))
    catalogueLayout["sectionSha256"] = %(computeContentSha256(catalogueSection))
  elif catalogueLayout != nil and catalogueCap <= 0:
    catalogueLayout["status"] = %"disabled"
  elif catalogueLayout != nil and suppressedStages.len == catalogueIndices.len:
    catalogueLayout["status"] = %"stage_suppressed"

  # Add available-by-reference pointers in selection order against the actual rendered
  # window. One long list must never hide a shorter pointer that would have fit.
  if rankedSources.len > 0 and byRefPointers.len > 0:
    var references = referenceHeading
    userSections.add(references)
    for pointer in byRefPointers:
      userSections[^1] = references & "\n" & pointer
      let trial = renderedMessages()
      let tokens = renderedTokens(trial)
      if tokens <= usableBudget:
        references = userSections[^1]
        outMessages = trial
        finalEstimatedTokens = tokens
  # Hash the SDK message prefix through the catalogue, including the tool-schema
  # digest. Exclude usage/stop/served-provider metadata not sent as chat content.
  # No raw prefix or images are persisted in the receipt. This is not a cache hit.
  if catalogueLayout != nil and catalogueSection.len > 0:
    var hashes = newJArray()
    var prefixTokens = toolsTokens
    proc addPrefixMessage(message: Message) =
      let encoded = messageToJson(message)
      for key in ["usage", "finishReason", "servedProvider"]:
        if encoded.hasKey(key): encoded.delete(key)
      hashes.add(%(computeContentSha256($encoded)))
      prefixTokens += estimateMessageTokens(provider, message, effCfg.imageTokenEstimate)
    for i in 0..<catalogueTarget: addPrefixMessage(outMessages[i])
    var uptoCatalogue = outMessages[catalogueTarget]
    if effectivePlacement != catDecisionTail:
      uptoCatalogue.content = cataloguePrefix()
    addPrefixMessage(uptoCatalogue)
    catalogueLayout["sdkPrefixSha256"] = %(computeContentSha256($(%*{
      "messages": hashes, "toolSchemaSha256": schemaDigest})))
    catalogueLayout["sdkPrefixEstimatedTokens"] = %prefixTokens

  # Artifact references describe the retained snapshot, not previously admitted blocks.
  artifactRefs = @[]
  for artifactId in req.conversation.manifest.artifactRefs:
    if artifactId notin artifactRefs: artifactRefs.add(artifactId)
  for included in includedRefs:
    if included.artifactId.len > 0 and included.artifactId notin artifactRefs:
      artifactRefs.add(included.artifactId)

  var failureCode = if finalEstimatedTokens > usableBudget: IndispensableBudgetExceededCode else: ""
  for source in req.contributions:
    if source.fragments.requireComplete:
      for pin in source.fragments.pins:
        if not includedRefs.admitsRequiredPin(source.id, pin):
          failureCode = "required_contribution_unavailable"
          contributorId = source.id
          recordOmissionOnce(pin.fragmentId, "", pin.revision, "", failureCode)

  if facetSearch != nil:
    # Count only ranges that survive final rendering, not discovery or proposed admission.
    for i in 0..<facetSearch["axes"].len:
      let prefix = "search_facet:" & $(i+1) & ":"
      var count = 0
      for included in includedRefs:
        if included.selectionReason.startsWith(prefix): inc count
      facetSearch["axes"][i]["admitted"] = %count

  if failureCode.len > 0 and catalogueLayout != nil:
    catalogueLayout["status"] = %"not_sent"
  let manifest = ContextManifest(
    catalogueRows: (if catalogueLayout == nil: nil elif failureCode.len == 0: admittedCatalogueRows else: newJArray()),
    catalogueLayout: catalogueLayout,
    stablePrefixBytes:sysContent.len, stablePrefixSha256:prefixDigest,toolSchemaSha256:schemaDigest,preparations:preparations,facetSearch:facetSearch,
      roleId: req.role.id, roleRevision: req.role.revision, cognition:cognitionToJson(req.cognition),
    manifestId: manId,
    sessionId: (if session != nil: session.sessionId else: ""),
    runId: runId,
    step: step,
    model: modelName,
    decisionId: effDecisionId,
    decisionPurpose: effPurpose,
    decisionMode: $req.mode,
    inferenceActionId: inferenceActionId,
    policyId: policyId,
    maxContextTokens: effMax,
    usableInputBudget: usableBudget,
    reservedOutputTokens: reservedOut,
    fixedOverheadTokens: indispensableTokens,
    indispensableTokens: indispensableTokens,
    toolsSchemaTokens: toolsTokens,
    estimatedPromptTokens: finalEstimatedTokens,
    budgetFailureCode: failureCode,
    selectedMessageIds: req.conversation.manifest.selectedMessageIds,
    selectedTurnIds: req.conversation.manifest.selectedTurnIds,
    omittedTurnIds: req.conversation.manifest.omittedTurnIds,
    includedFragments: includedRefs,
    omittedFragments: omittedRefs,
    selectedToolNames: selectedTools,
    omittedToolNames: omittedTools,
    openContradictionIds: openContraIds,
    staleConclusionIds: staleConcIds,
    summaryVersion: usedSummaryVersion,
    summaryId: usedSummaryId,
    artifactRefs: artifactRefs,
    ragSourceIds: req.conversation.manifest.ragSourceIds,
    skillNames: req.conversation.manifest.skillNames,
    compactionTriggered: req.conversation.manifest.compactionTriggered,
    compactionFallbackUsed: req.conversation.manifest.compactionFallbackUsed,
    timestampMs: ts
  )

  if persistManifest and session != nil and session.storage != nil:
    discard session.storage.appendRecord(srkContextManifest, manId, manifestToJson(manifest), ts)

  return DecisionContextOutcome(
    ok: manifest.budgetFailureCode.len == 0,
    failureCode: manifest.budgetFailureCode,
    failureReason: (if failureCode == "required_contribution_unavailable": "Required source was not fully admitted."
                    elif failureCode.len > 0: "Rendered indispensable context exceeds budget." else: ""),
    messages: (if manifest.budgetFailureCode.len > 0: @[] else: outMessages),
    toolsSchema: filteredTools,
    manifest: manifest
  )

