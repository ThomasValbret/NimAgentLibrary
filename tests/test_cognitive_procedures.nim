import std/[json, options, os, unittest]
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
