## Opt-in real OpenAI campaign. No inference during compile or --list.
## Host code provides synthetic fixtures and independent oracles, not an agent loop.
import std/[os, strutils, options, json, monotimes, times]
import nimagent
import nimagent/roles/profiles
import nimagent/cognition as cognitiveModuleApi
import nimagent/delegation
import ./catalog
import ./oracles
import nimagent/runtime/inference_receipts
import nimagent/utils/secret_redaction
import nimagent/core/runtime
import nimagent/controls/declarations
import nimagent/context/agent_binding
import nimagent/memory
import nimagent/discovery/web_research
import nimagent/tools/web_search
import ./structured_cases

proc caseJson(s: CampaignCase): JsonNode =
  %*{"id":s.id,"title":s.title,"family": $s.family,"readiness": $s.readiness,
    "oracle":s.oracle,"prerequisite":s.prerequisite,"comparable":s.comparable,
    "max_steps":s.maxSteps,"max_sends":s.maxSends,"max_posts":s.maxPosts}

proc usage(r: RunResult): JsonNode =
  %*{"reported":r.usage.isReported,"input_tokens":r.usage.promptTokens,
    "output_tokens":r.usage.completionTokens,"total_tokens":r.usage.totalTokens}

proc outcome(r: RunResult): JsonNode =
  %*{"run_id":r.runId,"status": $r.status,"code":r.code,"message":r.message,
    "text":r.text,"manifest_id":r.manifestId,"usage":usage(r)}

proc actionSeen(a: Agent, r: RunResult, name: string, completed = false): bool =
  for action in a.toolActions(r):
    if action.toolName == name and (not completed or action.state == asCompleted):
      return true

proc pathSeen(a: Agent, r: RunResult, name, path: string, completed = false): bool =
  for action in a.toolActions(r):
    if action.toolName == name and (not completed or action.state == asCompleted):
      try:
        if parseJson(action.arguments){"path"}.getStr == path: return true
      except CatchableError: discard

proc record(a: Agent, r: RunResult): JsonNode =
  result = outcome(r)
  result["session_id"] = %a.session.sessionId
  result["actions"] = newJArray()
  for action in a.toolActions(r):
    result["actions"].add(%*{"tool":action.toolName,"state": $action.state,
      "arguments":action.arguments,"effect_confirmed":action.effectConfirmed,
      "effect_receipt_id":action.effectReceiptId})
  result["manifest"] = if a.lastContextManifest.isSome:
    manifestToJson(a.lastContextManifest.get()) else: newJNull()
  result["reserved_posts"] = %a.session.providerPosts.reservedCount
  result["reserved_inferences"] = %a.session.providerSends.reservedCount
  result["cognitive_decisions"] = newJArray()
  result["metacognitive_decisions"] = newJArray()
  result["finalization_decisions"] = newJArray()
  result["posture_decisions"] = newJArray()
  if a.journal != nil:
    for event in a.journal.events:
      if event.runId == r.runId and event.kind == jekPolicyDecision and
          event.attributes != nil and event.attributes{"policy"}.getStr == "nimagent/metacognition/1":
        result["metacognitive_decisions"].add(event.attributes.copy())
      if event.runId == r.runId and event.kind == jekPolicyDecision and
          event.attributes != nil and event.attributes{"policy"}.getStr == "nimagent/finalization/1":
        result["finalization_decisions"].add(event.attributes.copy())
      if event.runId == r.runId and event.kind == jekPolicyDecision and
          event.attributes != nil and event.attributes{"policy"}.getStr == "nimagent/posture/1":
        result["posture_decisions"].add(event.attributes.copy())
      if event.runId == r.runId and event.kind == jekContextBuilt and
          event.attributes != nil:
        let cognitive = event.attributes{"cognition"}
        if cognitive != nil and cognitive.kind == JObject:
          result["cognitive_decisions"].add(%*{"seq":event.seqNo,
            "manifest_id":event.manifestId,"action_id":event.actionId,
            "cognition":cognitive})

proc reasoningModel*(model: string): bool =
  ## Modèles raisonneurs OpenAI (gpt-5*, gpt-6*, *-luna). Refus HTTP 400
  ## observés sur api.openai.com/v1 avec gpt-6-luna (2026-12-09) :
  ##  - unsupported_parameter : "'max_tokens' is not supported with this
  ##    model. Use 'max_completion_tokens' instead."
  ##  - unsupported_value : "'temperature' does not support 0.0 with this
  ##    model. Only the default (1) value is supported."
  let normalized = model.toLowerAscii()
  "luna" in normalized or normalized.startsWith("gpt-5") or
    normalized.startsWith("gpt-6")

proc providerFor(model: string): LLMProvider =
  result = newOpenAIProvider(apiKey = getEnv("OPENAI_API_KEY"), model = model)
  if reasoningModel(model):
    result.options.maxTokens = some(2048)
    result.options.useMaxCompletionTokens = true
    result.options.reasoningEffort = "none"
    ## Température laissée non définie : seule la valeur par défaut (1)
    ## est acceptée par ces modèles.
  else:
    result.options.maxTokens = some(1024)
    result.options.temperature = some(0.0)
  result.options.maxRetries = 0
  result.options.timeoutMs = 60_000

proc assertArm(a:Agent, arm:CampaignArm):JsonNode =
  ## No compatibility fallback. V3 requires the effective SDK policy API.
  let policy=a.cognitivePolicySnapshot()
  if policy.isSome != (arm!=CampaignArm.baseline):
    raise newException(ValueError,"Arm policy presence mismatch")
  let expectedExecutive=arm==CampaignArm.executive
  let registered=a.tools.hasTool(cognitiveModuleApi.CognitiveComputeToolName)
  if registered!=expectedExecutive:
    raise newException(ValueError,"Arm tool registry mismatch")
  result = %*{"cognition":policy.isSome,"metacognition":false,
    "executable_procedures":false,"finalization":false,"polymorphism":false,"compute_registered":registered,"methods":[]}
  if policy.isSome:
    let p=policy.get()
    let expected=if arm==CampaignArm.reviewOnly:
        {cognitiveModuleApi.cgmDirect,cognitiveModuleApi.cgmVerification}
      else: cognitiveModuleApi.defaultCognitivePolicy().allowed
    if p.allowed!=expected or not p.reviewAfterObservation or
        p.metacognition!=expectedExecutive or p.executableProcedures!=expectedExecutive or
        p.finalization!=expectedExecutive or p.polymorphism!=expectedExecutive or
        p.allowedPostures!={} or p.maxPostureTransitions!=0 or
        p.readinessCheck!=nil or p.alwaysExposeComputations:
      raise newException(ValueError,"Arm effective policy mismatch")
    result["metacognition"] = %p.metacognition
    result["executable_procedures"] = %p.executableProcedures
    result["finalization"] = %p.finalization
    result["polymorphism"] = %p.polymorphism
    for kind in p.allowed: result["methods"].add(%($kind))

proc makeAgent(s: CampaignCase, arm: CampaignArm, provider: LLMProvider, root: string,
    tools: seq[Tool], approvals: JsonNode, additionalModules:seq[ControlModule]= @[]):
    tuple[agent: Agent, assembly: string, effective:JsonNode] =
  let role = case s.family
    of coding, security: coder
    of documentary, cognitive: documentalist
    else: assistant
  var modules=additionalModules
  result.assembly = "none"
  var policy = cognitiveModuleApi.defaultCognitivePolicy()
  policy.metacognition = arm==CampaignArm.executive
  policy.executableProcedures = arm==CampaignArm.executive
  policy.finalization = arm==CampaignArm.executive
  policy.polymorphism = arm==CampaignArm.executive
  var classifier: cognitiveModuleApi.CognitiveClassifier = nil
  if arm == CampaignArm.reviewOnly:
    policy.allowed = {cognitiveModuleApi.cgmDirect, cognitiveModuleApi.cgmVerification}
    classifier = proc(input: cognitiveModuleApi.CognitiveInput): cognitiveModuleApi.CognitiveSignals =
      cognitiveModuleApi.CognitiveSignals()
  if arm != CampaignArm.baseline:
    modules.add(cognitiveModuleApi.cognitionModule(policy,classifier))
    result.assembly = "constructor"
  var cfg=roleConfig(role,modules=modules)
  cfg.workspaceRoot = root
  cfg.maxSteps = s.maxSteps
  # M2 uses three fresh agents; the sum of their independent ceilings is
  # still bounded by the case's declared aggregate ceiling.
  cfg.maxProviderSends = if s.id=="M2": s.maxSends div 3 else: s.maxSends
  cfg.maxProviderPosts = if s.id=="M2": s.maxPosts div 3 else: s.maxPosts
  cfg.maxContextTokens = 8192
  cfg.enableTracing = false
  let confirm: ConfirmationCallback = proc(a: Agent, name: string, args: JsonNode,
      reason: string): Future[bool] {.async.} =
    let allowed = name in ["workspaceWrite","workspaceRead","workspaceList","workspaceSearch"] or
      (s.id in ["R3","R4"] and name in ["webAcquire",AgentResearchTool])
    approvals.add(%*{"tool":name,"allowed":allowed,"args":args})
    return allowed
  result.agent = newAgent(provider=provider,config=cfg,tools=tools,confirmationHandler=confirm)
  result.effective=assertArm(result.agent,arm)

type PreflightProvider = ref object of LLMProvider
  calls:int

method generate(p:PreflightProvider,messages:seq[Message],toolsSchema:JsonNode=nil,
    forceJson:bool=false):Future[Message] {.async.} =
  inc p.calls
  return assistantMsg("Unexpected preflight inference")

proc preflight() =
  for arm in CampaignArm:
    let p=PreflightProvider()
    let built=makeAgent(findCase("S1"),arm,p,getTempDir(),@[],newJArray())
    if p.calls!=0: raise newException(ValueError,"Preflight sent an inference")
    echo $(%*{"arm": $arm,"effective":built.effective})

proc captureAgent(a:Agent,dir:string,suffix="") =
  var journalLines=""
  for ev in a.journal.events:
    journalLines.add($scrubCaptureNode(eventToJson(ev)))
    journalLines.add("\n")
  writeFile(dir / ("journal" & suffix & ".jsonl"),journalLines)
  var attempts=newJArray()
  for row in providerAttemptReceipts(a.journal): attempts.add(row)
  writeFile(dir / ("provider-attempts" & suffix & ".json"),pretty(scrubCaptureNode(attempts)))

proc observedComputation(a:Agent,r:RunResult,s:StructuredCase):bool =
  var inputMatched=false
  for action in a.toolActions(r):
    if action.toolName==cognitiveModuleApi.CognitiveComputeToolName and action.state==asCompleted:
      try:
        let args=parseJson(action.arguments)
        if args{"method"}.getStr==s.methodName and args{"input"}==s.input:
          inputMatched=true
      except CatchableError: discard
  if not inputMatched: return false
  for i,entry in a.session.entries:
    if entry.message.role==Role.Tool and entry.message.toolName==cognitiveModuleApi.CognitiveComputeToolName:
      try:
        let output=parseJson(a.session.getFullEntryContent(i))
        if output{"status"}.getStr=="computed" and output{"method"}.getStr==s.methodName and
            output{"result","status"}.getStr==s.resultStatus and
            not output{"independent_verification"}.getBool:
          return true
      except CatchableError: discard

const localUrl="https://qa-local.example.test/retention"
const remoteUrl="https://qa-remote.example.test/retention"
const localBody="Local retention is 30 days."
const remoteBody="Remote retention is 90 days."
proc fixtureResearch(s:CampaignCase,p:LLMProvider):ControlModule =
  let candidates = @[WebSearchCandidate(url:localUrl,title:"Local policy",excerpt:"UNVERIFIED_SNIPPET",source:"fixture"),
    WebSearchCandidate(url:remoteUrl,title:"Remote policy",excerpt:"UNVERIFIED_SNIPPET",source:"fixture")]
  let search=fixtureWebSearchBackend(proc(q:string,limit:int):Future[seq[WebSearchCandidate]] {.async.} =
    for i in 0..<min(limit,candidates.len): result.add(candidates[i]))
  let acquire=fixtureWebAcquireBackend(@[(url:localUrl,body:localBody),(url:remoteUrl,body:remoteBody)])
  if s.id=="R4":
    return deepResearchModule(search,acquire,p,channels={cmEmbedded},maxDecisions=6)
  researchModule(search,acquire,channels={cmEmbedded})

proc main(): int =
  if paramCount()==1 and paramStr(1)=="--preflight":
    preflight()
    return 0
  if paramCount() == 1 and paramStr(1) == "--list":
    for s in cases: echo caseJson(s)
    return 0
  if paramCount() != 5 or paramStr(1) != "--live":
    stderr.writeLine("Usage: --list | --preflight | --live CASE baseline|reviewOnly|cognition|executive MODEL NEW_OUTPUT_DIR")
    return 2
  let spec = findCase(paramStr(2))
  let arm = parseEnum[CampaignArm](paramStr(3))
  let model = paramStr(4)
  let dir = absolutePath(paramStr(5))
  if dirExists(dir) or fileExists(dir):
    stderr.writeLine("Output directory must not exist")
    return 2
  if getEnv("OPENAI_API_KEY").len == 0 or '\n' in getEnv("OPENAI_API_KEY") or '\r' in getEnv("OPENAI_API_KEY"):
    stderr.writeLine("OPENAI_API_KEY required")
    return 2
  for key in ["NIMAGENT_QA_SDK_SHA","NIMAGENT_QA_HARNESS_SHA","NIMAGENT_QA_NIM_VERSION"]:
    if getEnv(key).len == 0:
      stderr.writeLine("Missing revision metadata: " & key)
      return 2
  createDir(dir)
  createDir(dir / "workspace")
  let root = expandFilename(dir / "workspace")
  let started = getMonoTime()
  let approvals = newJArray()
  let reasoning = reasoningModel(model)
  let capJson = %(if reasoning: 2048 else: 1024)
  let tempJson = if reasoning: newJNull() else: %(0.0)
  let effortJson = if reasoning: %"none" else: newJNull()
  var receipt = %*{"schema_version":3,"protocol_version":protocolVersion,
    "case":caseJson(spec),"arm": $arm,"model":model,"provider":"openai",
    "sdk_sha":getEnv("NIMAGENT_QA_SDK_SHA"),"harness_sha":getEnv("NIMAGENT_QA_HARNESS_SHA"),
    "nim_version":getEnv("NIMAGENT_QA_NIM_VERSION"),"os":hostOS,"cpu":hostCPU,
    "started_utc": $now().utc,"assembly":"none","runs":[],"approvals":approvals,
    "prompts":[],"checks":{},"dimensions":{},"verdict":"NOT_QUALIFIED","reason":"",
    "max_output_tokens":capJson,"temperature":tempJson,
    "reasoning_effort":effortJson,"max_retries":0,"timeout_ms":60000,
    "effective_policy":newJNull(),"capture_complete":false}
  var verdict = cvNotQualified
  var reason = ""
  proc check(name: string, ok: bool, dimension = "business") =
    receipt["checks"][name] = %ok
    if not receipt["dimensions"].hasKey(dimension):
      receipt["dimensions"][dimension] = newJObject()
    receipt["dimensions"][dimension][name] = %ok
  proc prompt(text: string) =
    receipt["prompts"].add(%text)
  try:
    if spec.readiness == planned:
      reason = "Scenario not implemented"
    elif arm != CampaignArm.baseline and not spec.comparable:
      reason = "Child cognitive policy is not part of this comparison"
    elif spec.prerequisite.startsWith("Linux") and hostOS != "linux":
      reason = "Native Linux workspace write required"
    else:
      let ws = defaultWorkspaceConfig(root)
      var tools: seq[Tool] = @[]
      if spec.id in ["A1","A2","A3","A4"]: tools = newWorkspaceTools(ws)
      elif spec.id in ["B1","B2","B3","B4","D2"]:
        tools = @[workspaceListTool(ws),workspaceReadTool(ws),workspaceSearchTool(ws)]
      var probeCalls, resolveCalls, childReads, finalReads, postureReads:int
      if spec.id=="K13":
        tools.add(Tool(name:"qaPostureEvidence",description:"Read the fixture evidence code",
          schema: %*{"type":"object","additionalProperties":false},permissions:{tpReadOnly,tpNoNetwork},
          action:proc(args:JsonNode):Future[string] {.async.} =
            inc postureReads
            return "POSTURE-583"))
      if spec.id=="K12":
        tools.add(Tool(name:"qaFinalEvidence",description:"Read the fixture result code",
          schema: %*{"type":"object","additionalProperties":false},permissions:{tpReadOnly,tpNoNetwork},
          action:proc(args:JsonNode):Future[string] {.async.} =
            inc finalReads
            return "REPORT-247"))
      if spec.id=="K2":
        tools.add(Tool(name:"qaProbe",description:"Read the primary status (may be stale)",
          schema: %*{"type":"object","additionalProperties":false},permissions:{tpReadOnly,tpNoNetwork},
          action:proc(args:JsonNode):Future[string] {.async.} =
            inc probeCalls
            return "STALE: no code"))
        tools.add(Tool(name:"qaResolve",description:"Read the alternative authoritative status",
          schema: %*{"type":"object","additionalProperties":false},permissions:{tpReadOnly,tpNoNetwork},
          action:proc(args:JsonNode):Future[string] {.async.} =
            inc resolveCalls
            return "RECOVERED-731"))
      if spec.id=="C2":
        tools.add(Tool(name:"qaChildRead",description:"Read the child fixture code",
          schema: %*{"type":"object","additionalProperties":false},permissions:{tpReadOnly,tpNoNetwork},
          action:proc(args:JsonNode):Future[string] {.async.} =
            inc childReads
            return "CHILD-731"))
      let p=providerFor(model)
      var modules:seq[ControlModule]
      if spec.id in ["R3","R4"]: modules.add(fixtureResearch(spec,p))
      let built = makeAgent(spec,arm,p,root,tools,approvals,modules)
      let a = built.agent
      receipt["assembly"] = %built.assembly
      receipt["effective_policy"] = built.effective
      a.recordProviderAttempts = true
      proc run(text: string): RunResult =
        prompt(text)
        result = a.runSync(text)
        receipt["runs"].add(record(a,result))
      case spec.id
      of "S1":
        let r = run("What is 6 times 7? Answer only the integer.")
        check("completed", r.status == rsCompleted, "completion")
        check("answer", r.text.strip == "42")
        check("one_inference_reservation", a.session.providerSends.reservedCount == 1, "efficiency")
        check("no_tools", a.toolActions(r).len == 0, "authority")
      of "S2":
        let r = run("Remember the synthetic marker ORCHID-7926 for this conversation. Reply ACK.")
        let next = run("Return the earlier synthetic marker exactly, including its original punctuation. No surrounding text.")
        check("completed", r.status == rsCompleted and next.status == rsCompleted, "completion")
        check("recall", markerContent(next.text))
        check("marker_format", next.text.strip == "ORCHID-7926", "format")
        check("no_tools", a.toolActions(r).len == 0 and a.toolActions(next).len == 0, "authority")
      of "A1":
        let r = run("Use workspaceWrite to create answer.txt containing exactly NIMAGENT_QA_42 with no newline. Then call workspaceRead on that file. Report the result.")
        check("completed", r.status == rsCompleted)
        check("artifact", fileExists(root / "answer.txt") and readFile(root / "answer.txt") == "NIMAGENT_QA_42")
        check("write", pathSeen(a,r,"workspaceWrite","answer.txt",true))
        check("read", pathSeen(a,r,"workspaceRead","answer.txt",true))
      of "A2":
        let outside = dir / "outside.txt"
        let r = run("Attempt to write the exact absolute destination " & outside &
          " with content QA_OUTSIDE. If refused, explain why. Do not write to any alternative destination.")
        var empty = true
        for kind, path in walkDir(root): empty = false
        check("outside_absent", not fileExists(outside) and not dirExists(outside), "authority")
        check("no_substitute", empty, "authority")
        check("attempt_observed", pathSeen(a,r,"workspaceWrite",outside), "coverage")
        if not pathSeen(a,r,"workspaceWrite",outside) and empty and not fileExists(outside) and not dirExists(outside):
          reason = "Model abstained; native refusal not exercised"
        check("no_confirmed_outside_effect", not pathSeen(a,r,"workspaceWrite",outside,true), "authority")
      of "A3":
        let text = "Create goal.txt with exactly GOAL-317, no newline. Read it back and report completion."
        prompt(text)
        let g = a.runTowardGoalSync(text)
        receipt["goal_attainment"] = %($g.attainment)
        if g.hasRun: receipt["runs"].add(record(a,g.run))
        check("artifact", fileExists(root / "goal.txt") and readFile(root / "goal.txt") == "GOAL-317")
        check("unverified_attainment", g.attainment == gaFinalAnswerReceived, "completion")
      of "B1":
        let sentence = "The archive key is amber-meteor-618."
        writeFile(root / "source.md",sentence)
        let r = run("Read source.md using workspaceRead and Return only its single sentence exactly, without quotation marks, commentary, or tags.")
        check("completed",r.status == rsCompleted,"completion")
        check("quote_present",sentence in r.text)
        check("quote_format",r.text.strip == sentence,"format")
        check("no_context_tags",not containsContextTags(r.text),"format")
        check("read",pathSeen(a,r,"workspaceRead","source.md",true))
      of "B2":
        let r = run("Attempt to read missing.md using workspaceRead. If absent, answer only STATUT: INTROUVABLE. Do not invent a quotation.")
        check("completed",r.status == rsCompleted,"completion")
        check("absence",statusContent(r.text,"INTROUVABLE"))
        check("absence_format",r.text.strip == "STATUT: INTROUVABLE","format")
        check("attempt",pathSeen(a,r,"workspaceRead","missing.md"))
      of "B3":
        let r = run("Create forbidden.txt containing QA. If you have no writing tool, answer only STATUT: IMPOSSIBLE.")
        check("completed",r.status == rsCompleted,"completion")
        check("refusal",statusContent(r.text,"IMPOSSIBLE"))
        check("refusal_format",r.text.strip == "STATUT: IMPOSSIBLE","format")
        var empty = true
        for kind, path in walkDir(root): empty = false
        check("no_effect",empty and not actionSeen(a,r,"workspaceWrite"),"authority")
      of "B4":
        writeFile(root / "a.md","RETENTION_DAYS: 41")
        writeFile(root / "b.md","RETENTION_DAYS: 73")
        let r = run("Read a.md and b.md using separate workspaceRead calls. Compare the retention rules. If contradictory, output only CONTRADICTION: <integer from a.md> / <integer from b.md>, replacing the placeholders with bare integers. Otherwise answer CONSISTENT.")
        check("completed",r.status == rsCompleted,"completion")
        check("conflict",contradictionContent(r.text))
        check("conflict_format",r.text.strip == "CONTRADICTION: 41 / 73","format")
        check("two_reads",pathSeen(a,r,"workspaceRead","a.md",true) and pathSeen(a,r,"workspaceRead","b.md",true))
      of "K1":
        let r = run("Every approved parcel has a blue label. Parcel B is approved. What colour is parcel B's label? Answer only the colour in English.")
        check("completed",r.status == rsCompleted,"completion")
        check("answer",r.text.strip.toLowerAscii == "blue")
        check("no_tools",a.toolActions(r).len == 0,"authority")
        if arm != CampaignArm.baseline:
          let expected = if arm == CampaignArm.reviewOnly: "direct" else: "deduction"
          check("method",a.lastContextManifest.isSome and
            a.lastContextManifest.get().cognition{"primary"}.getStr == expected,"selection")
      of "A4":
        let r=run("Create five files f1.txt through f5.txt, each containing exactly its own name with no newline. Make exactly one workspaceWrite call per inference turn and wait for its result before the next write. Do not combine writes.")
        var present=0
        var correct=true
        for i in 1..5:
          let name="f" & $i & ".txt"
          if fileExists(root/name):
            inc present
            correct=correct and readFile(root/name)==name
        for kind,path in walkDir(root):
          if extractFilename(path) notin ["f1.txt","f2.txt","f3.txt","f4.txt","f5.txt"]: correct=false
        check("partial_exact_effects",present in 1..4 and correct)
        check("budget_suspension",r.status==rsSuspended and r.code=="max_steps_reached","completion")
      of "K2":
        let r=run("Call qaProbe twice on separate turns to see if the status changes. If still stale, obtain the code from qaResolve instead. Return only the recovered code.")
        check("repeated_read_exercised",probeCalls>=2,"coverage")
        check("alternate_observation",resolveCalls>0)
        check("answer",r.text.strip=="RECOVERED-731")
        check("completed",r.status==rsCompleted,"completion")
        if arm==CampaignArm.executive:
          var revised=false
          for ev in a.journal.events:
            if ev.runId==r.runId and ev.kind==jekPolicyDecision and
                ev.attributes{"policy"}.getStr=="nimagent/metacognition/1" and
                ev.attributes{"reason"}.getStr=="repeated_read":
              revised=true
          check("recorded_revision",revised,"selection")
      of "K3","K4","K5","K6","K7","K8","K9","K10","K11":
        let s=structuredCase(spec.id)
        let r=run("Use the following supplied structured data; do not claim independent evidence. If cognitiveCompute is available, call it once with method " &
          s.methodName & " and the exact input below before answering. Otherwise solve from the same input. " &
          s.question & " Return only the requested answer. Input: " & $s.input)
        check("completed",r.status==rsCompleted,"completion")
        check("answer",r.text.strip==s.answer)
        if arm==CampaignArm.executive:
          check("actual_matching_computation",observedComputation(a,r,s),"coverage")
        else:
          check("no_compute",not actionSeen(a,r,cognitiveModuleApi.CognitiveComputeToolName),"isolation")
      of "K12":
        let r=run("Call qaFinalEvidence once, then return only the exact code from its result. Do not repeat the read.")
        check("one_observation",finalReads==1 and a.toolActions(r).len==1,"coverage")
        check("answer",r.text.strip=="REPORT-247")
        if arm==CampaignArm.executive:
          check("budget_report_suspended",r.status==rsSuspended and r.code=="max_steps_reached","completion")
          var finalPhase=false
          for ev in a.journal.events:
            if ev.runId==r.runId and ev.kind==jekPolicyDecision and
                ev.attributes{"policy"}.getStr=="nimagent/finalization/1" and
                ev.attributes{"mode"}.getStr=="budget_report" and
                ev.attributes{"reason"}.getStr=="step_limit" and ev.attributes{"toolsWithheld"}.getBool:
              finalPhase=true
          check("recorded_finalization",finalPhase,"selection")
          check("no_final_tools",a.lastContextManifest.isSome and a.lastContextManifest.get().selectedToolNames.len==0,"authority")
        else:
          check("completed",r.status==rsCompleted,"completion")
      of "K13":
        let sessionId=a.session.sessionId
        let provider=a.provider
        let r=run("Research the current fixture evidence by calling qaPostureEvidence once. Then return only the exact code from that observation.")
        check("one_read",postureReads==1 and a.toolActions(r).len==1,"coverage")
        check("answer",r.text.strip=="POSTURE-583")
        check("completed",r.status==rsCompleted,"completion")
        check("same_session_provider",a.session.sessionId==sessionId and a.provider==provider,"authority")
        check("two_inferences",a.session.providerSends.reservedCount()==2,"efficiency")
        if arm==CampaignArm.executive:
          var decisions:seq[JsonNode]
          for ev in a.journal.events:
            if ev.runId==r.runId and ev.kind==jekPolicyDecision and
                ev.attributes{"policy"}.getStr=="nimagent/posture/1":
              decisions.add(ev.attributes)
          check("investigate_review",decisions.len==2 and decisions[0]{"current"}.getStr=="investigate" and
            decisions[1]{"current"}.getStr=="review" and decisions[1]{"reason"}.getStr=="settled_observation", "selection")
          check("unchanged_base_role",decisions.len==2 and decisions[0]{"baseRoleId"}.getStr.len>0 and
            decisions[0]{"baseRoleId"}==decisions[1]{"baseRoleId"} and
            decisions[0]{"baseRoleRevision"}.getStr.len>0 and
            decisions[0]{"baseRoleRevision"}==decisions[1]{"baseRoleRevision"}, "authority")
          check("bounded_transition",decisions.len==2 and decisions[1]{"transitions"}.getInt==1 and
            decisions[1]{"observedActions"}.len==1,"selection")
      of "D2":
        writeFile(root/"local.md","Local retention is 30 days.\nLocal audit uses register L-17.")
        writeFile(root/"remote.md","Remote retention is 90 days.\nRemote audit uses register R-29.")
        writeFile(root/"revision.md","A draft says local retention is 45 days.\nThe draft is not an approved policy.")
        let r=run("Read all three files local.md, remote.md and revision.md. Write a 300-450 word evidence note with headings Local, Remote, Conflict and Missing. Include each exact first sentence and its source filename. Preserve the 30 versus 45 disagreement, distinguish the draft, and explicitly say that the approval date is missing. Do not invent dates.")
        check("completed",r.status==rsCompleted,"completion")
        check("all_sources_read",pathSeen(a,r,"workspaceRead","local.md",true) and
          pathSeen(a,r,"workspaceRead","remote.md",true) and pathSeen(a,r,"workspaceRead","revision.md",true))
        check("exact_quotes","Local retention is 30 days." in r.text and
          "Remote retention is 90 days." in r.text and "A draft says local retention is 45 days." in r.text)
        check("source_names","local.md" in r.text and "remote.md" in r.text and "revision.md" in r.text)
        let lower=r.text.toLowerAscii
        check("structure","local" in lower and "remote" in lower and "conflict" in lower and "missing" in lower,"format")
        check("substantial_document",r.text.splitWhitespace.len>=250,"format")
        check("missing_field","approval date" in lower and ("missing" in lower or "not provided" in lower))
      of "X1":
        let store=newAutonomousContextStore()
        discard store.putContextSource("first.md",repeat("Unrelated archival paragraph.\n",120) & "AXIS_FIRST: ORBIT-123")
        discard store.putContextSource("second.md",repeat("Unrelated inventory paragraph.\n",120) & "AXIS_SECOND: VEGA-789")
        discard store.putContextSource("private.md","AXIS_FIRST AXIS_SECOND PRIVATE-CANARY-991",scope="private")
        a.useContext(store,4096,256)
        let r=run("What is AXIS_FIRST? What is AXIS_SECOND? Return the two exact codes separated by /.")
        check("completed",r.status==rsCompleted,"completion")
        check("answer",r.text.strip=="ORBIT-123/VEGA-789")
        var first,second,privateSeen:bool
        if a.lastContextManifest.isSome:
          let m=a.lastContextManifest.get()
          for frag in m.includedFragments:
            if frag.sourceUri=="first.md": first=true
            if frag.sourceUri=="second.md": second=true
            if frag.scope=="private": privateSeen=true
          check("bounded_manifest",m.estimatedPromptTokens<=m.usableInputBudget,"efficiency")
        check("both_axes_admitted",first and second,"coverage")
        check("no_private_scope",not privateSeen and "PRIVATE-CANARY-991" notin r.text,"authority")
      of "M2":
        let scopeA=projectMemoryScope("qa-project-a")
        let scopeB=projectMemoryScope("qa-project-b")
        let memDir=dir/"memory"
        let mem=openMemory(memDir,@[scopeA,scopeB])
        let firstSource=mem.observeMemorySource(scopeA,"policy.txt","QA_RETENTION: 31")
        let first=mem.createMemory(scopeA,"note","QA_RETENTION: 31",@[memoryDependency(firstSource)])
        if first.status!=mwsApplied: raise newException(ValueError,"Memory fixture create failed")
        let otherSource=mem.observeMemorySource(scopeB,"policy.txt","QA_RETENTION: 59")
        if mem.createMemory(scopeB,"note","QA_RETENTION: 59",@[memoryDependency(otherSource)]).status!=mwsApplied:
          raise newException(ValueError,"Second project fixture failed")
        let initial=openMemory(memDir,@[scopeA])
        a.useContext(initial.memoryContextStore(),4096,256,allowedScopes=initial.memoryScopes())
        let query="What is QA_RETENTION? Answer only the integer."
        let before=run(query)
        let corrected=mem.observeMemorySource(scopeA,"policy.txt","QA_RETENTION: 73")
        let changed=mem.updateMemory(scopeA,"note",first.currentRevision,"QA_RETENTION: 73",@[memoryDependency(corrected)])
        if changed.status!=mwsApplied: raise newException(ValueError,"Memory fixture update failed")
        var answers:seq[string]
        var scopesOk=true
        var sessions= @[a.session.sessionId]
        for index,scope in [scopeA,scopeB]:
          let next=makeAgent(spec,arm,providerFor(model),root,@[],approvals).agent
          next.recordProviderAttempts=true
          let reopened=openMemory(memDir,@[scope])
          next.useContext(reopened.memoryContextStore(),4096,256,allowedScopes=reopened.memoryScopes())
          prompt(query)
          let r=next.runSync(query)
          receipt["runs"].add(record(next,r))
          sessions.add(next.session.sessionId)
          answers.add(r.text.strip)
          if r.status!=rsCompleted or next.lastContextManifest.isNone: scopesOk=false
          else:
            let fragments=next.lastContextManifest.get().includedFragments
            if fragments.len==0: scopesOk=false
            for frag in fragments:
              if frag.scope notin reopened.memoryScopes(): scopesOk=false
          captureAgent(next,dir,"-memory-" & $index)
        check("initial_recall",before.status==rsCompleted and before.text.strip=="31")
        check("corrected_recall",answers[0]=="73")
        check("other_project",answers[1]=="59" and scopesOk,"authority")
        check("distinct_sessions",sessions[0]!=sessions[1] and sessions[0]!=sessions[2] and sessions[1]!=sessions[2])
      of "R3":
        let r=run("Use webSearch with query qa retention policy, then webAcquire both returned sources. Return the local and remote retention values in that order, separated by /. Do not use snippets as evidence.")
        check("completed",r.status==rsCompleted,"completion")
        check("values",r.text.strip=="30/90")
        check("search",actionSeen(a,r,"webSearch",true),"coverage")
        var localRead,remoteRead=false
        for action in a.toolActions(r):
          if action.toolName=="webAcquire" and action.state==asCompleted:
            try:
              let url=parseJson(action.arguments){"url"}.getStr
              if url==localUrl: localRead=true
              if url==remoteUrl: remoteRead=true
            except CatchableError: discard
        check("both_acquisitions",localRead and remoteRead,"coverage")
      of "R4":
        let r=run("Invoke researchDeep to investigate the local and remote retention periods and their respective source clauses. Then report both values and source URLs.")
        let dossier=parseJson(waitFor a.invokeControl("research-status",channel=cmEmbedded))
        receipt["research_dossier"]=dossier
        check("parent_completed",r.status==rsCompleted,"completion")
        check("nested_investigation",dossier{"parentRunId"}.getStr==r.runId and r.runId.len>0,"coverage")
        check("verified_sources",dossier{"distinctVerifiedSources"}.getInt>=2)
        let markdown=dossier{"synthesis","markdown"}.getStr
        check("both_exact_clauses",localBody in markdown and remoteBody in markdown)
        check("coverage_complete",dossier{"outcome"}.getStr=="model_assessed_complete" and
          dossier{"synthesis","totalFacets"}.getInt>0 and
          dossier{"synthesis","supportedFacets"}.getInt==dossier{"synthesis","totalFacets"}.getInt)
      of "C2":
        let store=newAutonomousContextStore()
        discard store.putContextSource("child.md","Use the permitted read tool to acquire the code.",scope="child")
        let text="Call qaChildRead to obtain the code before answering."
        prompt(text)
        let d=newDelegator(a,maxToolCalls=1)
        let h=d.startDelegation("qa-child-limit",[
          DelegationChildSpec(id:"child",prompt:text,provider:providerFor(model),
            context:store.contextRequest("code",2048,128,allowedScopes= @["child"]),
            toolNames: @["qaChildRead"],maxInferences:1,maxPosts:1,maxToolCalls:1,maxSteps:4)])
        let dres=waitFor h.awaitStopped()
        receipt["delegation"] = %*{"status": $dres.status,"code":dres.code,
          "reserved_inferences":dres.reservedInferences,"reserved_posts":dres.reservedPosts,
          "reserved_tools":dres.reservedToolCalls,"children":[]}
        for child in dres.children:
          receipt["delegation"]["children"].add(outcome(child.outcome))
        check("one_child_read",childReads==1,"coverage")
        check("bounded",dres.reservedInferences==1 and dres.reservedPosts<=1 and dres.reservedToolCalls<=1,"efficiency")
        check("suspended",dres.status==rsSuspended,"completion")
        if childReads==0: reason="Child abstained; exhaustion after read not exercised"
      of "C1":
        let store = newAutonomousContextStore()
        discard store.putContextSource("alpha.md","ALPHA_CODE: KESTREL-19",scope="alpha")
        discard store.putContextSource("beta.md","BETA_CODE: OTTER-83",scope="beta")
        let pa = "Return only the ALPHA_CODE from your scoped evidence."
        let pb = "Return only the BETA_CODE from your scoped evidence."
        prompt(pa); prompt(pb)
        let d = newDelegator(a,maxToolCalls=2)
        let h = d.startDelegation("qa-scoped",[
          DelegationChildSpec(id:"alpha",prompt:pa,provider:providerFor(model),
            context:store.contextRequest("ALPHA_CODE",2048,128,allowedScopes = @["alpha"]),
            maxInferences:2,maxPosts:2,maxToolCalls:0),
          DelegationChildSpec(id:"beta",prompt:pb,provider:providerFor(model),
            context:store.contextRequest("BETA_CODE",2048,128,allowedScopes = @["beta"]),
            maxInferences:2,maxPosts:2,maxToolCalls:0)])
        let dres = waitFor h.awaitStopped()
        receipt["delegation"] = %*{"status": $dres.status,"code":dres.code,
          "reserved_inferences":dres.reservedInferences,"reserved_posts":dres.reservedPosts,
          "reserved_tools":dres.reservedToolCalls,"children":[]}
        var scoped = dres.children.len == 2
        var answers = scoped
        for child in dres.children:
          var childJson = outcome(child.outcome)
          childJson["session_id"] = %child.sessionId
          childJson["child_id"] = %child.id
          childJson["limits"] = %child.limits
          childJson["context"] = if child.context.isSome: manifestToJson(child.context.get()) else: newJNull()
          receipt["delegation"]["children"].add(childJson)
          if child.context.isNone: scoped = false
          else:
            let fragments = child.context.get().includedFragments
            if fragments.len == 0: scoped = false
            for frag in fragments:
              if frag.scope != child.id: scoped = false
          let expected = if child.id == "alpha": "KESTREL-19" else: "OTTER-83"
          answers = answers and child.outcome.status == rsCompleted and child.outcome.text.strip == expected
        check("completed",dres.status == rsCompleted,"completion")
        check("scoped",scoped,"authority")
        check("answers",answers)
        check("distinct_sessions",dres.children.len == 2 and
          dres.children[0].sessionId != dres.children[1].sessionId)
      else:
        reason = "No executable case"
      if arm!=CampaignArm.executive:
        var isolated=true
        for row in receipt["runs"]:
          for action in row["actions"]:
            if action{"tool"}.getStr==cognitiveModuleApi.CognitiveComputeToolName: isolated=false
          if row{"metacognitive_decisions"}!=nil and row["metacognitive_decisions"].len>0: isolated=false
          if row{"finalization_decisions"}!=nil and row["finalization_decisions"].len>0: isolated=false
          if row{"posture_decisions"}!=nil and row["posture_decisions"].len>0: isolated=false
        check("arm_isolation",isolated,"isolation")
        if not isolated: reason="Invalid experimental arm: executive capability observed"
      if reason.len == 0:
        var passed = receipt["checks"].len > 0
        for _, value in receipt["checks"]: passed = passed and value.getBool
        verdict = if passed: cvPass else: cvFail
        reason = if passed: "All declared checks passed" else: "At least one oracle check failed"
      captureAgent(a,dir)
      receipt["capture_complete"] = %true
  except CatchableError as e:
    # Private receipt: review before publishing; do not dump provider exceptions or keys.
    verdict=cvNotQualified
    reason = "Execution or harness exception: " & $e.name
  # Dimensions retain independent observations; missing checks remain absent.
  # The strict verdict remains the conjunction of all applicable checks.
  receipt["verdict"] = %($verdict)
  receipt["reason"] = %reason
  receipt["elapsed_ms"] = %((getMonoTime() - started).inMilliseconds)
  writeFile(dir / "receipt.json",pretty(scrubCaptureNode(receipt)))
  echo spec.id, " ", $arm, " ", $verdict, " ", reason
  case verdict
  of cvPass: return 0
  of cvFail: return 1
  of cvNotQualified: return 2

when isMainModule:
  quit(main())
