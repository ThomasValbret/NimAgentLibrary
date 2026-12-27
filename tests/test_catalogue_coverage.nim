import nimagent/tools/result_observation
import std/[json, strutils, unittest]
import nimagent/context/catalogue_forecast

suite "bounded coverage ranking":
  test "keeps distinct mission targets in the first two sources":
    let q = catalogueQuery("calibrate turbine")
    var candidates: seq[CatalogueSourceFeatures]
    for i, words in ["calibrate", "calibrate", "turbine", "ordinary"]:
      candidates.add(sourceFeatures(q,"code",words,i+1,withCoverage=true))
    let baseline = rankCatalogueSources(candidates,CatalogueRanking(mode:crmObjectiveAdaptive))
    check baseline.indices == @[0,1,2,3]
    let order = rankCatalogueSources(candidates,CatalogueRanking(mode:crmCoverage))
    check order.mode == crmCoverage
    check order.indices[0..1] == @[2,0]
    check order.indices == @[2,0,1,3]
    check rankCatalogueSources(candidates,CatalogueRanking(mode:crmCoverage)).indices == order.indices

  test "full sparse inventory covers beyond the original saturated overlap":
    var q = catalogueQuery("alpha bravo charlie delta echo foxtrot golf hotel")
    q.setCatalogueObjective("signal target",cooSearch)
    var f = sourceFeatures(q,"document","alpha bravo charlie delta",1,withCoverage=true)
    q.addCatalogueInventory(f,["alpha bravo charlie delta","echo foxtrot golf hotel","signal target"])
    check f.inventoryMissionOverlap == 4
    let report = featureJson(f,crmCoverage)
    check report["coverage_mission_terms"].getInt == 8
    check report["coverage_objective_terms"].getInt == 2
    check "alpha" notin $report
    check "signal" notin $report
    check not featureJson(f,crmObjectiveAdaptive).hasKey("coverage_mission_terms")

  test "objective novelty can expose a distinct less frequent resource":
    var q = catalogueQuery("repair system")
    q.setCatalogueObjective("alpha beta",cooStrategy)
    var candidates: seq[CatalogueSourceFeatures]
    for i, words in ["repair alpha","repair alpha","repair beta","unrelated"]:
      candidates.add(sourceFeatures(q,"code",words,i+1,withCoverage=true))
    let order = rankCatalogueSources(candidates,CatalogueRanking(mode:crmCoverage))
    check order.mode == crmCoverage
    check order.indices[0..1] == @[2,0]

  test "no coverage evidence falls back without inventing features":
    let q = catalogueQuery("repair system")
    let f = sourceFeatures(q,"code","system",1)
    let g = sourceFeatures(q,"code","repair",2,withCoverage=true)
    let order = rankCatalogueSources([f,g],CatalogueRanking(mode:crmCoverage))
    check order.mode == crmStable
    check order.indices == @[0,1]

  test "projection limits and mode remain opt-in":
    for stage in CatalogueCycleStage:
      check catalogueProjectionLimits(crmCoverage,stage) ==
        catalogueProjectionLimits(crmObjectiveAdaptive,stage)
    check CatalogueRanking().mode == crmStable

suite "action handoff working set":
  test "rank remains identical to objective adaptive including verification":
    for stage in CatalogueCycleStage:
      var q = catalogueQuery("repair calibration")
      q.setCatalogueObjective("calibration",cooRead)
      q.noteCatalogueObjectiveEdition("fragment","rev","source")
      q.cycleStage = stage
      var candidates: seq[CatalogueSourceFeatures]
      for i, words in ["repair", "calibration", "other", "test calibration"]:
        var f = sourceFeatures(q,"code",words,i+1)
        if i == 3: f.resourceKind = crkVerification
        candidates.add(f)
      let baseline = rankCatalogueSources(candidates,CatalogueRanking(mode:crmObjectiveAdaptive))
      let handoff = rankCatalogueSources(candidates,CatalogueRanking(mode:crmHandoff))
      check handoff.mode == crmHandoff
      check handoff.indices == baseline.indices
      check featureJson(candidates[0],crmHandoff)["cycle_stage"].getStr == $stage
      check not featureJson(candidates[0],crmHandoff).hasKey("coverage_mission_terms")

  test "a bound read narrows visible details, recovery widens again":
    var q = catalogueQuery("repair calibration")
    q.cycleStage = ccsRead
    check catalogueProjectionLimits(crmHandoff,q,[]) == (8,4)
    q.setCatalogueObjective("calibration",cooRead)
    check catalogueProjectionLimits(crmHandoff,q,[]) == (8,4)
    q.noteCatalogueObjectiveEdition("fragment","rev","source")
    let stale = sourceFeatures(q,"code","calibration",1,"fragment","stale","source")
    let current = sourceFeatures(q,"code","calibration",1,"fragment","rev","source")
    check not stale.objectiveFocused
    check current.objectiveFocused
    check catalogueProjectionLimits(crmHandoff,q,[stale]) == (8,4)
    check catalogueProjectionLimits(crmHandoff,q,[current]) == (3,1)
    q.cycleStage = ccsEdit
    check catalogueProjectionLimits(crmHandoff,q,[]) == (4,1)
    q.cycleStage = ccsCommand
    check catalogueProjectionLimits(crmHandoff,q,[]) == (4,1)
    q.cycleStage = ccsRecovery
    check catalogueProjectionLimits(crmHandoff,q,[]) == (16,6)
    q.cycleStage = ccsExplore
    check catalogueProjectionLimits(crmHandoff,q,[]) == (16,6)
    q.cycleStage = ccsSearch
    check catalogueProjectionLimits(crmHandoff,q,[]) == (8,4)
    q.cycleStage = ccsUnobserved
    check catalogueProjectionLimits(crmHandoff,q,[]) == (high(int),high(int))
    check catalogueProjectionLimits(crmObjectiveAdaptive,q,[]) == (high(int),high(int))
    check CatalogueRanking().mode == crmStable

  test "unknown features retain the ordinary stable fallback":
    var q = catalogueQuery("")
    q.cycleStage = ccsRead
    check catalogueProjectionLimits(crmHandoff,q,[]) == (8,4)
    let f = sourceFeatures(q,"document","unrelated",1)
    check rankCatalogueSources([f],CatalogueRanking(mode:crmHandoff)).mode == crmStable

suite "stage-selective catalogue presence":
  test "opt-in mask is independent of rank and never hides unknown or recovery":
    var q = catalogueQuery("repair calibration")
    for stage in CatalogueCycleStage:
      q.cycleStage = stage
      check not catalogueSuppressed(CatalogueRanking(),q)
      check catalogueSuppressed(CatalogueRanking(mode:crmActionSilent),q) == (stage in ActionSilentStages)
      check catalogueSuppressed(CatalogueRanking(mode:crmCoverage,
        silentStages:{ccsSearch,ccsRead}),q) == (stage in {ccsSearch,ccsRead})
      check catalogueSuppressed(CatalogueRanking(mode:crmStable,
        silentStages:{ccsUnobserved,ccsRecovery}),q) == false
      let f = @[sourceFeatures(q,"code","calibration",1),sourceFeatures(q,"code","unrelated",2)]
      check rankCatalogueSources(f,CatalogueRanking(mode:crmActionSilent)).indices ==
        rankCatalogueSources(f,CatalogueRanking(mode:crmObjectiveAdaptive)).indices
      check catalogueProjectionLimits(crmActionSilent,q,f) == catalogueProjectionLimits(crmObjectiveAdaptive,q,f)
    q = catalogueQuery("")
    q.cycleStage = ccsRead
    check not catalogueSuppressed(CatalogueRanking(mode:crmActionSilent),q)


suite "search-gated catalogue and logical outcome receipts":
  test "search gate changes only initial exposure compared to action silence":
    var q = catalogueQuery("inspect calibration")
    for stage in CatalogueCycleStage:
      q.cycleStage = stage
      let ranking = CatalogueRanking(mode:crmSearchGated)
      check catalogueSuppressed(ranking,q) == (stage in SearchGatedStages)
      if stage != ccsExplore:
        check catalogueSuppressed(ranking,q) == catalogueSuppressed(CatalogueRanking(mode:crmActionSilent),q)
      let f = @[sourceFeatures(q,"code","calibration",1),sourceFeatures(q,"code","unrelated",2)]
      check rankCatalogueSources(f,ranking).indices ==
        rankCatalogueSources(f,CatalogueRanking(mode:crmObjectiveAdaptive)).indices
      check catalogueProjectionLimits(crmSearchGated,q,f) == catalogueProjectionLimits(crmObjectiveAdaptive,q,f)
    q = catalogueQuery("")
    q.cycleStage = ccsExplore
    check not catalogueSuppressed(CatalogueRanking(mode:crmSearchGated),q)

  test "recovery-only hides all settled non-recovery stages without changing ranking":
    var q = catalogueQuery("inspect calibration")
    for stage in CatalogueCycleStage:
      q.cycleStage = stage
      let ranking = CatalogueRanking(mode:crmRecoveryOnly)
      check catalogueSuppressed(ranking,q) == (stage in SuppressibleCatalogueStages)
      if stage != ccsSearch:
        check catalogueSuppressed(ranking,q) == catalogueSuppressed(CatalogueRanking(mode:crmSearchGated),q)
      for kind in ["code","document"]:
        let f = @[sourceFeatures(q,kind,"calibration",1),sourceFeatures(q,kind,"unrelated",2)]
        check rankCatalogueSources(f,ranking).indices ==
          rankCatalogueSources(f,CatalogueRanking(mode:crmObjectiveAdaptive)).indices
        check catalogueProjectionLimits(crmRecoveryOnly,q,f) == catalogueProjectionLimits(crmObjectiveAdaptive,q,f)
    q = catalogueQuery("")
    q.cycleStage = ccsSearch
    check not catalogueSuppressed(CatalogueRanking(mode:crmRecoveryOnly),q)

  test "search handoff is a single compact view with the ordinary recovery fallback":
    let ranking = CatalogueRanking(mode:crmSearchHandoff)
    var q = catalogueQuery("inspect calibration")
    for streak in 0..3:
      q.searchOnlyDecisions = streak
      for stage in CatalogueCycleStage:
        q.cycleStage = stage
        let show = stage == ccsSearch and streak == 2
        check ranking.catalogueSuppressed(q) == (stage in SuppressibleCatalogueStages and not show)
        for kind in ["code", "document"]:
          let f = @[sourceFeatures(q,kind,"unrelated",1),sourceFeatures(q,kind,"calibration",2)]
          let controls = CatalogueRanking(mode:crmRecoveryOnly)
          check rankCatalogueSources(f,ranking).indices == rankCatalogueSources(f,controls).indices
          if show:
            check catalogueProjectionLimits(ranking.mode,q,f) == (3, if kind == "code": 1 else: 4)
          elif stage != ccsSearch:
            check catalogueProjectionLimits(ranking.mode,q,f) == catalogueProjectionLimits(controls.mode,q,f)
    q.cycleStage = ccsSearch
    q.searchOnlyDecisions = 2
    check CatalogueRanking(mode:crmSearchHandoff,silentStages:{ccsSearch}).catalogueSuppressed(q)
    check not ranking.catalogueSuppressed(catalogueQuery(""))

  test "command completion is not logical success and nested text is ignored":
    check observeToolResult("workCommand", """{"status":"ok","exitCode":0,"stdout":"failed"}""") == troSucceeded
    check observeToolResult("workCommand", """{"status":"failed","exitCode":1,"stdout":"ok"}""") == troFailed
    check observeToolResult("workCommand", """{"status":"ok","exitCode":1}""") == troFailed
    check observeToolResult("workCommand", """{"status":"timed_out","exitCode":0}""") == troFailed
    check observeToolResult("workCommand", """{"status":"ok","exitCode":"0"}""") == troUnobserved
    check observeToolResult("workCommand", """{"status":"ok","status":"failed","exitCode":0}""") == troUnobserved
    check observeToolResult("workCommand", """{"stdout":{"status":"ok","exitCode":0}}""") == troUnobserved
    check observeToolResult("workEdit", """{"status":"stale_revision","applied":false}""") == troFailed
    check observeToolResult("workEdit", """{"status":"ok","applied":false}""") == troSucceeded
    check observeToolResult("read_context_fragment", """{"ok":false,"status":"frsNotFound"}""") == troFailed
    check observeToolResult("searchDiscovery", """{"hits":[]}""") == troSucceeded
    check observeToolResult("scopeReadFile", """{"status":"unknown"}""") == troUnobserved
    check observeToolResult("unknownTool", """{"status":"failed"}""") == troUnobserved
    check observeToolResult("workRead", repeat(" ",65537)) == troUnobserved
