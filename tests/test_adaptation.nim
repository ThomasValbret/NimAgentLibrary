import std/[json, unittest, strutils, asyncdispatch, os, tempfiles]
import nimagent
import nimagent/adaptation/editing

type Scripted = ref object of LLMProvider
  script: seq[Message]
  index: int
  schemas: seq[JsonNode]

method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  p.schemas.add(toolsSchema)
  inc p.index
  doAssert p.index <= p.script.len
  return p.script[p.index-1]

proc call(name, args: string): Message =
  assistantMsg("", @[ToolCall(name: name, id: "id", arguments: args)])

proc setup(script: seq[Message], effect: proc(): string {.closure.}): (Agent, Scripted) =
  let provider = Scripted(script: script, options: defaultGenerationOptions())
  var cfg = defaultConfig()
  cfg.enableTracing = false
  let agent = newAgent("fixture", provider, config = cfg)
  for name in ["observe", "hidden"]:
    agent.tools.register Tool(name: name, schema: %*{"type":"object"},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} = return effect())
  return (agent, provider)

let task = TaskProfile(domain: "lookup", relevantTools: @["observe"], requiredAction: "observe")
let reactive = AdaptivePolicy(mode: pmReactive)

suite "Evidence-guided behavior":
  test "profile round trip, conflicting and unknown capabilities":
    var p = ModelProfile(identity: ModelIdentity(provider: "fixture", endpoint: "east", model: "m",
      snapshot: "v1", protocol: "native", configuration: "c1"))
    check p.capability("contextTokens") == ""
    p.facts.add CapabilityFact(name: "contextTokens", value: "256", source: csDeclared)
    check p.capability("contextTokens", csTested) == ""
    p.facts.add CapabilityFact(name: "contextTokens", value: "1024", source: csTested)
    check decodeProfile(encodeProfile(p)) == p
    var other = p
    other.identity.configuration = "c2"
    check other.identity.identityKey != p.identity.identityKey
    p.facts.add CapabilityFact(name: "contextTokens", value: "512", source: csTested)
    check p.capability("contextTokens") == ""
    expect ValueError: discard decodeProfile(%*{"version":2})
  test "observed task conditions and explicit controls":
    var t = observeEditTask("a\na\nü")
    t.describeTarget("ααβ","β")
    check TaskFact(name: "targetPosition", value: "end", source: tsObserved) in t.facts
    let repeat = TaskFact(name: "repeatedLines", value: "true", source: tsObserved)
    check repeat in t.facts
    let m = ModelProfile(identity: ModelIdentity(provider:"x",endpoint:"a",model:"m",protocol:"p",snapshot:"s"))
    let q = Qualification(identityKey: m.identity.identityKey, domain: "editing", technique:"patch",
      evidenceId:"development/set1", conditions: @[repeat])
    var policy = AdaptivePolicy(mode: pmModelTask, qualifications: @[q])
    template choose(): Selection = selectBehavior(policy,m,t,["exact","patch"],"exact")
    check choose().technique == "exact"
    policy.allowExperimental = true
    check choose().technique == "patch"
    policy.mode = pmModel
    check choose().technique == "exact"
    policy.overrideTechnique = "absent"
    expect ValueError: discard choose()
  test "missing action has one reminder then suspends; other tools stay hidden":
    let (agent, p) = setup(@[assistantMsg("text"),assistantMsg("text")], proc(): string = "ok")
    agent.configureBehavior(reactive,task)
    let run = agent.runSync("Use observe")
    check run.code == "required_action_unobserved"
    check p.index == 2
    check p.schemas[0].len == 1
    check p.schemas[0][0]["function"]["name"].getStr == "observe"
  test "ordinary conversation does not request another inference":
    let (agent,p) = setup(@[assistantMsg("done")], proc(): string = "unused")
    agent.configureBehavior(reactive, TaskProfile(domain: "chat"))
    check agent.runSync("Hello").status == rsCompleted
    check p.index == 1
  test "hidden but registered tool is denied before effect":
    var calls = 0
    let (agent,p) = setup(@[call("hidden","{}")], proc(): string = (inc calls; "ok"))
    agent.configureBehavior(reactive,task)
    check agent.runSync("Observe").status == rsSuspended
    check calls == 0
    check p.index == 1
  test "equivalent rejected proposals stop early and expose only a digest in policy events":
    let source = "privateFixtureText"
    let a = call("observe","{\"a\":1, \"b\":2}")
    let b = call("observe","{\"b\":2, \"a\":1}")
    let (agent,p) = setup(@[a,b,a], proc(): string = source)
    agent.configureBehavior(reactive,task,classify = proc(output: string): ObservationKind = obFormatRefusal)
    check agent.runSync("lookup").code == "stagnation"
    check p.index == 3
    for event in agent.journal.events:
      if event.kind == jekPolicyDecision: check source notin $event.attributes
  test "successful requested action permits a final response without attesting the business result":
    let (agent,p) = setup(@[assistantMsg("text"),call("observe","{}"),assistantMsg("report")],
      proc(): string = "result")
    agent.configureBehavior(reactive,task)
    check agent.runSync("Observe").text == "report"
    check p.index == 3
  test "truncation never enters correction":
    let (agent,p) = setup(@[Message(role: Role.Assistant, finishReason:"length")], proc(): string = "unused")
    agent.configureBehavior(reactive,task)
    check agent.runSync("Observe").code == "output_truncated"
    check p.index == 1

  test "restoration requires explicit binding and retains provider usage evidence":
    let root = createTempDir("behavior-restore-", "")
    defer: removeDir(root)
    let store = newFileStorageBackend(root, "session")
    let first = newAgent(Scripted(script: @[assistantMsg("done")], options: defaultGenerationOptions()), storage=store)
    first.configureBehavior(reactive, TaskProfile(domain: "chat"))
    discard first.journal.emitEvent(jekInferenceCompleted, runId="previous",
      usage=TokenUsage(isReported:true,totalTokens:12,cacheTokens:5))
    store.close()
    let secondStore = newFileStorageBackend(root, "session")
    defer: secondStore.close()
    let provider = Scripted(script: @[assistantMsg("done")], options: defaultGenerationOptions())
    let second = newAgent(provider, storage=secondStore)
    check second.runSync("hello").code == "behavior_reattach_required"
    check provider.index == 0
    let projected = second.experience("previous","source","task")
    check projected["events"][0]["tokens"].getInt == 12
    check projected["events"][0]["cacheTokens"].getInt == 5
    second.configureBehavior(reactive,TaskProfile(domain:"chat"))
    check second.runSync("hello").status == rsCompleted
    for kind in [jekToolRequested,jekToolStarted]:
      discard second.journal.emitEvent(kind, runId="unknown", actionId="effect",
        attributes= %*{"toolName":"observe","toolCallId":"x","arguments":"{}"})
    expect ValueError: second.disableBehavior()

  test "adapter identity drift and required context mismatch fail before inference":
    let (agent,p) = setup(@[], proc(): string = "never")
    let model = profileOf(p)
    var mismatch = model
    mismatch.identity.endpoint = "other"
    expect ValueError: discard agent.configureBehavior(reactive, task, mismatch)
    agent.configureBehavior(reactive,task)
    agent.contextRequestFactory = proc(a: Agent): DecisionContextRequest =
      DecisionContextRequest(relevantToolNames: @["hidden"])
    try: check agent.runSync("lookup").status != rsCompleted
    except ValueError: discard
    check p.index == 0

  test "policy cannot silently enter a different protocol or lose its contract on a legacy entry":
    let (agent,p) = setup(@[], proc(): string = "never")
    agent.configureBehavior(reactive, task)
    check (waitFor agent.runDirectResult("lookup")).code == "incompatible_behavior_mode"
    check p.index == 0
    # Plan-and-execute now shares adaptation after planning (complete turns).
    let (planAgent, planProv) = setup(
      @[assistantMsg("1. use observe"), call("observe", "{}"), assistantMsg("done")],
      proc(): string = "seen")
    planAgent.configureBehavior(reactive, task)
    let planned = waitFor planAgent.runPlanAndExecuteResult("lookup")
    check planned.code != "incompatible_behavior_mode"
    check planProv.index >= 1
    agent.behavior = nil # Equivalent to an unattached callback after restart.
    check (waitFor agent.runReActLoopResult("lookup",@[],false,nil)).code == "behavior_reattach_required"
    check p.index == 0

  test "idle selection can use a recorded refusal; its scope is the specified run":
    let a = call("observe","{}")
    let (agent,p) = setup(@[a,a,a], proc(): string = "refusal")
    agent.configureBehavior(reactive,task,classify = proc(output: string): ObservationKind = obFormatRefusal)
    let stopped = agent.runSync("lookup")
    check stopped.code == "stagnation"
    let updated = agent.observedTask(task, stopped.runId)
    check TaskFact(name:"repeatedRefusal", value:"true", source:tsObserved) in updated.facts
    expect ValueError: discard agent.observedTask(task, "other")
    check p.index == 3

suite "Corrective policy":
  test "structured tool diagnoses and independent business verdict":
    for sample in [("stale_revision",ofState,ccRefresh),("invalid_anchor",ofContract,ccRead),
        ("missing_trailing_newline",ofContract,ccFixFormat),("ambiguous_edit",ofContract,ccClarify),
        ("worktree_locked",ofState,ccStop),("mandate_denied",ofSecurity,ccStop)]:
      let d = diagnoseWorkTool("workEdit", $(%*{"status":"invalid_edit","code":sample[0]}))
      check (d.family,d.correction) == (sample[1],sample[2])
      check d.effect == efNone
    let noop = diagnoseWorkTool("workEdit", """{"status":"ok","applied":false}""")
    check noop.correction == ccVerify and noop.effect == efNone
    check verificationDiagnosis(false,true).correction == ccRevise
    check verificationDiagnosis(false,true,true).code == "partial_result"
    check verificationDiagnosis(false,false).code == "unverifiable"
    check verificationDiagnosis(true,true).correction == ccComplete
    let corrupt = diagnoseWorkTool("workEdit","""{"status":"ok"}""")
    check decideCorrection(corrupt, CorrectionContext()).action == ccReconcile
    check decideCorrection(corrupt, CorrectionContext()).suspend
    check executionDiagnosis(RunCodeIndispensableBudget).correction == ccReportLimit
    check executionDiagnosis("timeout").effect == efUnknown

  test "an unchanged read cannot erase failures, fresh evidence can":
    for fresh in [false,true]:
      var calls = 0
      let (agent,p) = setup(@[call("observe","{}"),call("observe","{}"),call("observe","{}"),
        call("observe","{}"),call("observe","{}"), assistantMsg("done")],proc(): string =
          inc calls
          case calls
          of 1: "page-1"
          of 4: (if fresh: "page-2" else: "page-1")
          else: "ambiguous")
      agent.configureBehavior(reactive,task, diagnose=proc(tool,output:string): Diagnosis =
        lookupObservation(output == "ambiguous",output))
      let run = agent.runSync("look up")
      if fresh:
        check run.status == rsCompleted and p.index == 6
      else:
        check run.code == "stagnation" and p.index == 5
      var hints = 0
      for e in agent.journal.events:
        if e.attributes{"code"}.getStr == "ambiguous_target" and e.attributes{"feedbackBytes"}.getInt > 0:
          inc hints
      check hints == (if fresh: 2 else: 1)

  test "a sibling read cannot override a genuine dispatch denial":
    let batch = assistantMsg("", @[ToolCall(id:"a",name:"hidden",arguments:"{}"),
      ToolCall(id:"b",name:"observe",arguments:"{}")])
    var executed = 0
    let (agent,p) = setup(@[batch],proc():string = (inc executed; "ok"))
    agent.configureBehavior(reactive,task)
    check agent.runSync("read").code == "tool_forbidden"
    check executed == 1 and p.index == 1

  test "new proposal alone is not progress, exhausted allowance precludes repair":
    let d = observation(ofContract,"missing_argument",efNone,ccFixFormat,osDispatch)
    check not decideCorrection(d,CorrectionContext(identicalRefusals:1)).suspend
    check decideCorrection(d,CorrectionContext(failuresWithoutProgress:5)).action == ccSuggestSwitch
    check decideCorrection(d,CorrectionContext(remainingTools:0)).action == ccReportLimit
    check decideCorrection(d,CorrectionContext(remainingSends:0)).reason == RunCodeProviderSendExhausted

  test "unknown typed effect remains pending in the common journal before a sibling can run":
    var calls = 0
    let batch = assistantMsg("", @[ToolCall(id:"a",name:"observe",arguments:"{}"),
      ToolCall(id:"b",name:"observe",arguments:"{}")])
    let (agent,provider) = setup(@[batch],proc(): string = (inc calls; "uninterpretable"))
    agent.config.parallelToolCalls = true
    agent.configureBehavior(reactive,task,diagnose=proc(tool,output:string): Diagnosis =
      observation(ofState,"outcome_unknown",efUnknown,ccReconcile))
    check agent.runSync("inspect").code == "tool_outcome_unknown"
    check calls == 1 and provider.index == 1
    let pending = agent.journal.indeterminateActions()
    check pending.len == 1
    check agent.runSync("again").code == "tool_outcome_unknown"
    expect ValueError: agent.disableBehavior()
    check provider.index == 1
    agent.journal.markActionReconciled(pending[0].actionId, "host verified the effect")
    agent.disableBehavior()
