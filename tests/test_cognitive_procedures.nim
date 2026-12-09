import std/[json, options, os, strutils, unittest]
import nimagent
import nimagent/cognition

proc cognitiveAgent(policy = defaultCognitivePolicy()): Agent =
  newAgent(offline = true, config = buildConfig(interfaceEnabled = false,
    workspaceTools = false, modules = [cognitionModule(policy)]))

suite "Executable cognitive procedures using the existing task engine":
  test "deduction derives a transitive conclusion with ordered witnesses and zero model calls":
    let spec = deductionProcedure(["approved"], [
      DeductionRule(id:"r2",premises: @["labelled"],conclusion:"blue"),
      DeductionRule(id:"r1",premises: @["approved"],conclusion:"labelled")], "blue")
    let agent = cognitiveAgent()
    let executed = waitFor agent.runCognitiveProcedure(spec)
    check executed.status == tosCompleted
    check executed.businessStatus == bcsPassed
    check executed.state.verifiedSteps == @["bind_inputs","evaluate","audit"]
    check executed.state.budget.inferenceAttempts == 0
    check executed.state.budget.toolCallsUsed == 0
    let answer = cognitiveResult(spec,executed)
    check answer["status"].getStr == "entailed"
    check answer["derivations"].len == 2
    check answer["derivations"][0]["rule"].getStr == "r1"
    check answer["derivations"][1]["rule"].getStr == "r2"

  test "missing premise and cyclic rules are not negative proof":
    let spec = deductionProcedure(["known"], [
      DeductionRule(id:"r1",premises: @["a"],conclusion:"b"),
      DeductionRule(id:"r2",premises: @["b"],conclusion:"a")], "a")
    let executed = waitFor cognitiveAgent().runCognitiveProcedure(spec)
    check executed.status == tosCompleted and executed.businessStatus == bcsNotApplicable
    check cognitiveResult(spec,executed)["status"].getStr == "not_entailed"

  test "decomposition orders independent work and rejects cycles as business success":
    let spec = decompositionProcedure([
      DependencyItem(id:"test",requires: @["build"]),
      DependencyItem(id:"docs",requires: @["plan"]),
      DependencyItem(id:"build",requires: @["plan"]),
      DependencyItem(id:"plan")])
    let executed = waitFor cognitiveAgent().runCognitiveProcedure(spec)
    let answer = cognitiveResult(spec,executed)
    check answer["waves"] == %* [["plan"],["docs","build"],["test"]]
    check executed.businessStatus == bcsPassed
    let cycle = decompositionProcedure([DependencyItem(id:"a",requires: @["b"]),
      DependencyItem(id:"b",requires: @["a"]),DependencyItem(id:"independent")])
    let blocked = waitFor cognitiveAgent().runCognitiveProcedure(cycle)
    check blocked.status == tosCompleted and blocked.businessStatus == bcsFailed
    check cognitiveResult(cycle,blocked)["blocked"] == %* ["a","b"]

  test "abduction keeps ambiguity and does not invent a probability or confirmed cause":
    let observations = [CognitiveObservation(id:"symptom",value:"yes",evidenceRef:"fixture:1")]
    let hypotheses = [
      CognitiveHypothesis(id:"a",predictions: @[CognitivePrediction(observationId:"symptom",value:"yes")]),
      CognitiveHypothesis(id:"b",predictions: @[CognitivePrediction(observationId:"symptom",value:"yes"),
        CognitivePrediction(observationId:"future",value:"yes")]),
      CognitiveHypothesis(id:"c",predictions: @[CognitivePrediction(observationId:"symptom",value:"no")])]
    let spec = abductionProcedure(observations,hypotheses)
    let executed = waitFor cognitiveAgent().runCognitiveProcedure(spec)
    let answer = cognitiveResult(spec,executed)
    check executed.status == tosCompleted and executed.businessStatus == bcsNotApplicable
    check answer["status"].getStr == "ambiguous"
    check answer["leading"] == %* ["a","b"]
    check answer["assessments"][1]["unobserved"] == %* ["future"]
    check answer["assessments"][2]["contradicted"] == %* ["symptom"]

  test "verification distinguishes evidence match, contradiction and unavailable":
    let cases = [
      (CognitiveCriterion(id:"x",expected:"42",observed:"42",evidenceRef:"receipt:1",available:true),"supported",bcsPassed),
      (CognitiveCriterion(id:"x",expected:"42",observed:"43",evidenceRef:"receipt:2",available:true),"contradicted",bcsFailed),
      (CognitiveCriterion(id:"x",expected:"42"),"unverified",bcsNotApplicable)]
    for item in cases:
      let spec = verificationProcedure([item[0]])
      let executed = waitFor cognitiveAgent().runCognitiveProcedure(spec)
      check executed.status == tosCompleted and executed.businessStatus == item[2]
      check cognitiveResult(spec,executed)["status"].getStr == item[1]

  test "controlled stop retains verified stages and refuses changed input or forged result":
    let agent = cognitiveAgent()
    let spec = deductionProcedure(["a"], [DeductionRule(id:"r",premises: @["a"],conclusion:"b")],"b")
    let stopped = waitFor agent.runCognitiveProcedure(spec,stopAfterStep = "evaluate")
    check stopped.status == tosSuspended
    check stopped.state.budget.stepsUsed == 2
    check cognitiveResult(spec,stopped).kind == JNull
    let different = deductionProcedure(["a"], [DeductionRule(id:"r",premises: @["a"],conclusion:"b")],"c")
    expect ValueError: discard waitFor agent.runCognitiveProcedure(different,state = stopped.state)
    let saved = stopped.state.observations["cognitive_result"].copy()
    stopped.state.observations["cognitive_result"]["status"] = %"forged"
    expect ValueError: discard waitFor agent.runCognitiveProcedure(spec,state = stopped.state)
    stopped.state.observations["cognitive_result"] = saved
    let resumed = waitFor agent.runCognitiveProcedure(spec,state = stopped.state)
    check resumed.status == tosCompleted
    check resumed.state.budget.stepsUsed == 3
    check resumed.state.verifiedSteps == @["bind_inputs","evaluate","audit"]

  test "finite ceiling and method policy cannot be bypassed by the cognitive entry point":
    let spec = verificationProcedure([CognitiveCriterion(id:"x",expected:"42")])
    let plain = newAgent(offline = true, config = defaultConfig(), tools = newSeq[Tool]())
    expect ValueError: discard waitFor plain.runCognitiveProcedure(spec)
    let restricted = cognitiveAgent(CognitivePolicy(allowed:{cgmDirect}))
    expect ValueError: discard waitFor restricted.runCognitiveProcedure(spec)
    let agent = cognitiveAgent()
    let capped = waitFor agent.runCognitiveProcedure(spec,maxSteps = 1)
    check capped.status == tosFailed
    check capped.state.budget.stepsUsed == 1
    check cognitiveResult(spec,capped).kind == JNull
    expect ValueError: discard waitFor agent.runCognitiveProcedure(spec,maxSteps = 5)
    expect ValueError:
      discard decompositionProcedure([DependencyItem(id:"a",requires: @["missing"])])
    expect ValueError:
      discard verificationProcedure([CognitiveCriterion(id:"x",expected:"42",evidenceRef:"fake")])
    expect ValueError:
      discard deductionProcedure(["a","a"],newSeq[DeductionRule](),"a")


  test "durable session checkpoint reopens the same bound procedure":
    let root = getTempDir() / ("nimagent-cognitive-" & $getCurrentProcessId())
    createDir(root)
    defer: removeDir(root)
    let spec = deductionProcedure(["a"], [DeductionRule(id:"r",premises: @["a"],conclusion:"b")],"b")
    let cfg = buildConfig(interfaceEnabled = false, workspaceTools = false,
      modules = [cognitionModule()])
    let firstStore = newFileStorageBackend(root / "state", "cognitive-resume")
    let first = newAgent(offline = true, config = cfg, storage = firstStore)
    let stopped = waitFor first.runCognitiveProcedure(spec,stopAfterStep = "evaluate")
    require stopped.status == tosSuspended
    firstStore.close()
    let secondStore = newFileStorageBackend(root / "state", "cognitive-resume")
    defer: secondStore.close()
    let second = newAgent(offline = true, config = cfg, storage = secondStore)
    let recovered = second.recoverTaskState(cognitiveProcedureDefinition(spec),root)
    require recovered.isSome
    check recovered.get.budget.stepsUsed == 2
    let completed = waitFor second.runCognitiveProcedure(spec,state = recovered.get)
    check completed.status == tosCompleted
    check completed.state.taskId == stopped.state.taskId
    check completed.state.budget.stepsUsed == 3
    check cognitiveResult(spec,completed)["status"].getStr == "entailed"


  test "induction separates missing cases and counterexamples from observed prevalence":
    let spec = inductionProcedure([
      InductionCase(id:"a",group:"g",value:some(true),evidenceRef:"fixture:1"),
      InductionCase(id:"b",group:"g",value:some(false),evidenceRef:"fixture:2"),
      InductionCase(id:"c",group:"g",value:some(true),evidenceRef:"fixture:3"),
      InductionCase(id:"d",group:"g"),
      InductionCase(id:"e",group:"h",value:some(true),evidenceRef:"fixture:4")])
    let execution = waitFor cognitiveAgent().runCognitiveProcedure(spec)
    require execution.status == tosCompleted
    let answer = cognitiveResult(spec,execution)
    check answer["groups"][0]["pattern"].getStr == "positive_majority"
    check answer["groups"][0]["observed"].getInt == 3
    check answer["groups"][0]["negative"] == %* ["b"]
    check answer["groups"][0]["unknown"] == %* ["d"]
    check answer["groups"][1]["pattern"].getStr == "insufficient"
    check execution.businessStatus == bcsNotApplicable
    check execution.state.budget.inferenceAttempts == 0

  test "analogy preserves critical disanalogies and missing target features":
    let spec = analogyProcedure("source","target",[
      AnalogyFeature(id:"match",sourceValue:"yes",targetValue:"yes",targetKnown:true,evidenceRef:"fixture:1"),
      AnalogyFeature(id:"different",sourceValue:"yes",targetValue:"no",targetKnown:true,critical:true,evidenceRef:"fixture:2"),
      AnalogyFeature(id:"unknown",sourceValue:"yes",critical:true)])
    let execution = waitFor cognitiveAgent().runCognitiveProcedure(spec)
    require execution.status == tosCompleted
    let answer = cognitiveResult(spec,execution)
    check answer["status"].getStr == "critical_gap"
    check answer["critical_blockers"] == %* ["different","unknown"]
    check answer["matches"] == %* ["match"]
    expect ValueError:
      discard analogyProcedure("a","b",[AnalogyFeature(id:"x",sourceValue:"yes",targetValue:"no")])

  test "exploration computes a Pareto frontier, excludes violated constraints and flags incomplete alternatives":
    let criteria = [ExplorationCriterion(id:"quality",minimum:2),ExplorationCriterion(id:"speed",minimum:2)]
    proc candidate(id: string, quality, speed: int): ExplorationOption =
      ExplorationOption(id:id,scores: @[
        ExplorationScore(criterionId:"quality",value:quality,evidenceRef:"fixture:q"),
        ExplorationScore(criterionId:"speed",value:speed,evidenceRef:"fixture:s")])
    let spec = explorationProcedure(criteria,[candidate("a",5,3),candidate("b",3,5),
      candidate("dominated",2,2),candidate("infeasible",9,1),ExplorationOption(id:"missing")])
    let execution = waitFor cognitiveAgent().runCognitiveProcedure(spec)
    require execution.status == tosCompleted
    let answer = cognitiveResult(spec,execution)
    check answer["status"].getStr == "incomplete"
    check answer["frontier"] == %* ["a","b"]
    check answer["dominated"][0]["id"].getStr == "dominated"
    check answer["assessments"][3]["violations"] == %* ["speed"]
    check answer["incomplete"] == %* ["missing"]
    let complete = explorationProcedure(criteria,[candidate("a",5,3),candidate("b",3,5)])
    let other = waitFor cognitiveAgent().runCognitiveProcedure(complete)
    check cognitiveResult(complete,other)["status"].getStr == "tradeoff"

  test "critique records defects and unknowns but never executes proposed repairs":
    let spec = critiqueProcedure([
      CritiqueFinding(criterion:CognitiveCriterion(id:"bad",expected:"42",observed:"43",
        available:true,evidenceRef:"fixture:1"),repair:"Change the observed value after investigation"),
      CritiqueFinding(criterion:CognitiveCriterion(id:"unknown",expected:"42")),
      CritiqueFinding(criterion:CognitiveCriterion(id:"good",expected:"42",observed:"42",
        available:true,evidenceRef:"fixture:2"))])
    let execution = waitFor cognitiveAgent().runCognitiveProcedure(spec)
    require execution.status == tosCompleted
    let answer = cognitiveResult(spec,execution)
    check answer["status"].getStr == "defects_found"
    check answer["defects"][0]["id"].getStr == "bad"
    check answer["unknown"][0]["id"].getStr == "unknown"
    check answer["passed"] == %* ["good"]
    check not answer["repairs_applied"].getBool
    check execution.state.budget.toolCallsUsed == 0

  test "synthesis retains provenance, differing values and unanswered topics":
    let spec = synthesisProcedure(["retention","missing"],[
      SynthesisFinding(id:"a",topic:"retention",value:"41",evidenceRef:"source:1"),
      SynthesisFinding(id:"b",topic:"retention",value:"73",evidenceRef:"source:2"),
      SynthesisFinding(id:"c",topic:"retention",value:"41",evidenceRef:"source:1")])
    let execution = waitFor cognitiveAgent().runCognitiveProcedure(spec)
    require execution.status == tosCompleted
    let answer = cognitiveResult(spec,execution)
    check answer["status"].getStr == "partial"
    check answer["disagreements"] == %* ["retention"]
    check answer["gaps"] == %* ["missing"]
    check answer["topics"][0]["alternatives"][0]["finding_ids"] == %* ["a","c"]
    check answer["topics"][0]["alternatives"][0]["evidence_refs"] == %* ["source:1"]
    check answer["topics"][0]["alternatives"][1]["value"].getStr == "73"
    expect ValueError:
      discard synthesisProcedure(["known"],[SynthesisFinding(id:"x",topic:"other",value:"yes",evidenceRef:"s")])

  test "structured method inventory is explicit and new methods obey the same policy and resume contract":
    check card(executableCognitiveMethods()) == 9
    check cgmDirect notin executableCognitiveMethods()
    check cgmResearch notin executableCognitiveMethods()
    let spec = synthesisProcedure(["x"],[SynthesisFinding(id:"a",topic:"x",value:"yes",evidenceRef:"s")])
    let restricted = cognitiveAgent(CognitivePolicy(allowed:{cgmDirect,cgmVerification}))
    expect ValueError: discard waitFor restricted.runCognitiveProcedure(spec)
    let agent = cognitiveAgent()
    let stopped = waitFor agent.runCognitiveProcedure(spec,stopAfterStep = "evaluate")
    require stopped.status == tosSuspended
    let resumed = waitFor agent.runCognitiveProcedure(spec,state = stopped.state)
    check resumed.status == tosCompleted
    check resumed.state.budget.stepsUsed == 3
    check cognitiveResult(spec,resumed)["status"].getStr == "assembled"


suite "Model-callable cognitive computation adapter":
  test "all nine methods use the sealed host computation without independent truth claims":
    let examples = [
      (cgmDeduction, %*{"facts":["a"],"rules":[{"id":"r","premises":["a"],"conclusion":"b"}],"query":"b"}, "entailed"),
      (cgmDecomposition, %*{"items":[{"id":"a","requires":[]}]}, "ordered"),
      (cgmAbduction, %*{"observations":[{"id":"o","value":"yes","evidence_ref":"unverified"}],
        "hypotheses":[{"id":"h","predictions":[{"observation_id":"o","value":"yes"}]}]}, "leading_hypothesis"),
      (cgmInduction, %*{"cases":[{"id":"a","group":"g","value":true,"evidence_ref":"r"},
        {"id":"b","group":"g","value":newJNull(),"evidence_ref":""}],"min_observed":2}, "descriptive_only"),
      (cgmAnalogy, %*{"source_case":"a","target_case":"b","features":[
        {"id":"f","source":"yes","target":"","target_known":false,"critical":true,"evidence_ref":""}]}, "critical_gap"),
      (cgmExploration, %*{"criteria":[{"id":"q","minimum":1}],"options":[
        {"id":"a","scores":[{"criterion":"q","value":2,"evidence_ref":"r"}]}]}, "single_nondominated"),
      (cgmCritique, %*{"findings":[{"criterion":{"id":"a","expected":"x","observed":"y",
        "evidence_ref":"r","available":true},"repair":"inspect"}]}, "defects_found"),
      (cgmSynthesis, %*{"topics":["q"],"findings":[]}, "partial"),
      (cgmVerification, %*{"criteria":[{"id":"a","expected":"x","observed":"",
        "evidence_ref":"","available":false}]}, "unverified")]
    for item in examples:
      let spec = decodeCognitiveProcedure(item[0],item[1])
      let native = waitFor cognitiveAgent().runCognitiveProcedure(spec)
      require native.status == tosCompleted
      let reply = computeCognitiveCall(executableCognitiveMethods(),%*{"method": $item[0],"input":item[1]})
      check reply["status"].getStr == "computed"
      check reply["result"] == cognitiveResult(spec,native)
      check reply["result"]["status"].getStr == item[2]
      check reply["premise_trust"].getStr == "caller_supplied_unverified"
      check not reply["independent_verification"].getBool

  test "strict decoding rejects malformed, extra, forged and unauthorized inputs":
    let allowed = {cgmDeduction}
    for invalid in [
      %*{"method":"deduction","input":{"facts":[1],"rules":[],"query":"a"}},
      %*{"method":"deduction","input":{"facts":["a"],"rules":[],"query":"a","verified":true}},
      %*{"method":"deduction","input":{"facts":["a","a"],"rules":[],"query":"a"}},
      %*{"method":"deduction","input":{"facts":["a"],"rules":[{"id":"r","premises":[],"conclusion":"b"}],"query":"b"}},
      %*{"method":"research","input":{}},
      %*{"method":"deduction","input":newJNull()}]:
      check computeCognitiveCall(allowed,invalid)["status"].getStr == "invalid_input"
    check computeCognitiveCall(allowed,%*{"method":"verification","input":{"criteria":[]}})["status"].getStr == "denied"


  test "oversized and invalid nested values are rejected before evaluation":
    let oversized = repeat("x", MaxCognitiveAtomBytes + 1)
    let reply = computeCognitiveCall({cgmDeduction},
      %*{"method":"deduction","input":{"facts":[oversized],"rules":[],"query":"a"}})
    check reply["status"].getStr == "invalid_input"
    let fractional = computeCognitiveCall({cgmExploration},
      %*{"method":"exploration","input":{"criteria":[{"id":"q","minimum":1.0}],"options":[]}})
    check fractional["status"].getStr == "invalid_input"
