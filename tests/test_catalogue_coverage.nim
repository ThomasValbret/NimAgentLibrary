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
