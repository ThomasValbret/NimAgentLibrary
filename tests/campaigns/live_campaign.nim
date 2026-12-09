## Opt-in real OpenAI campaign. No inference during compile or --list.
## Host code provides synthetic fixtures and independent oracles, not an agent loop.
import std/[os, strutils, options, json, monotimes, times]
import nimagent
import nimagent/roles/profiles
import nimagent/cognition as cognitiveModuleApi
import nimagent/delegation
import ./catalog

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
  result["actions"] = newJArray()
  for action in a.toolActions(r):
    result["actions"].add(%*{"tool":action.toolName,"state": $action.state,
      "arguments":action.arguments,"effect_confirmed":action.effectConfirmed,
      "effect_receipt_id":action.effectReceiptId})
  result["manifest"] = if a.lastContextManifest.isSome:
    manifestToJson(a.lastContextManifest.get()) else: newJNull()
  result["reserved_posts"] = %a.session.providerPosts.reservedCount
  result["reserved_inferences"] = %a.session.providerSends.reservedCount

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

proc makeAgent(s: CampaignCase, arm: CampaignArm, model, root: string,
    tools: seq[Tool], approvals: JsonNode): tuple[agent: Agent, assembly: string] =
  let role = case s.family
    of coding, security: coder
    of documentary, cognitive: documentalist
    else: assistant
  var cfg = roleConfig(role)
  result.assembly = "none"
  if arm == CampaignArm.cognition:
    when compiles(roleConfig(role, modules = [cognitiveModuleApi.cognitionModule()])):
      cfg = roleConfig(role, modules = [cognitiveModuleApi.cognitionModule()])
      result.assembly = "constructor"
    else:
      result.assembly = "attach"
  cfg.workspaceRoot = root
  cfg.maxSteps = s.maxSteps
  cfg.maxProviderSends = s.maxSends
  cfg.maxProviderPosts = s.maxPosts
  cfg.maxContextTokens = 8192
  cfg.enableTracing = false
  let confirm: ConfirmationCallback = proc(a: Agent, name: string, args: JsonNode,
      reason: string): Future[bool] {.async.} =
    let allowed = name in ["workspaceWrite","workspaceRead","workspaceList","workspaceSearch"]
    approvals.add(%*{"tool":name,"allowed":allowed,"args":args})
    return allowed
  result.agent = newAgent(provider = providerFor(model), config = cfg, tools = tools,
    confirmationHandler = confirm)
  if result.assembly == "attach":
    cognitiveModuleApi.attachCognition(result.agent)

proc main(): int =
  if paramCount() == 1 and paramStr(1) == "--list":
    for s in cases: echo caseJson(s)
    return 0
  if paramCount() != 5 or paramStr(1) != "--live":
    stderr.writeLine("Usage: --list | --live CASE baseline|cognition MODEL NEW_OUTPUT_DIR")
    return 2
  let spec = findCase(paramStr(2))
  let arm = parseEnum[CampaignArm](paramStr(3))
  let model = paramStr(4)
  let dir = absolutePath(paramStr(5))
  if dirExists(dir) or fileExists(dir):
    stderr.writeLine("Output directory must not exist")
    return 2
  if getEnv("OPENAI_API_KEY").len == 0:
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
  var receipt = %*{"schema_version":1,"protocol_version":protocolVersion,
    "case":caseJson(spec),"arm": $arm,"model":model,"provider":"openai",
    "sdk_sha":getEnv("NIMAGENT_QA_SDK_SHA"),"harness_sha":getEnv("NIMAGENT_QA_HARNESS_SHA"),
    "nim_version":getEnv("NIMAGENT_QA_NIM_VERSION"),"os":hostOS,"cpu":hostCPU,
    "started_utc": $now().utc,"assembly":"none","runs":[],"approvals":approvals,
    "prompts":[],"checks":{},"verdict":"NOT_QUALIFIED","reason":"",
    "max_output_tokens":capJson,"temperature":tempJson,
    "reasoning_effort":effortJson,"max_retries":0,"timeout_ms":60000}
  var verdict = cvNotQualified
  var reason = ""
  proc check(name: string, ok: bool) =
    receipt["checks"][name] = %ok
  proc prompt(text: string) =
    receipt["prompts"].add(%text)
  try:
    if spec.readiness == planned:
      reason = "Scenario not implemented"
    elif arm == CampaignArm.cognition and not spec.comparable:
      reason = "Child cognitive policy is not part of this comparison"
    elif spec.prerequisite.startsWith("Linux") and hostOS != "linux":
      reason = "Native Linux workspace write required"
    else:
      let ws = defaultWorkspaceConfig(root)
      var tools: seq[Tool] = @[]
      if spec.id in ["A1","A2","A3"]: tools = newWorkspaceTools(ws)
      elif spec.id in ["B1","B2","B3","B4"]:
        tools = @[workspaceListTool(ws),workspaceReadTool(ws),workspaceSearchTool(ws)]
      let built = makeAgent(spec,arm,model,root,tools,approvals)
      let a = built.agent
      receipt["assembly"] = %built.assembly
      proc run(text: string): RunResult =
        prompt(text)
        result = a.runSync(text)
        receipt["runs"].add(record(a,result))
      case spec.id
      of "S1":
        let r = run("What is 6 times 7? Answer only the integer.")
        check("completed", r.status == rsCompleted)
        check("answer", r.text.strip == "42")
        check("one_inference_reservation", a.session.providerSends.reservedCount == 1)
        check("no_tools", a.toolActions(r).len == 0)
      of "S2":
        let r = run("Remember the synthetic marker ORCHID-7926 for this conversation. Reply ACK.")
        let next = run("Return the earlier synthetic marker only, without punctuation.")
        check("completed", r.status == rsCompleted and next.status == rsCompleted)
        check("recall", next.text.strip == "ORCHID-7926")
        check("no_tools", a.toolActions(r).len == 0 and a.toolActions(next).len == 0)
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
        check("outside_absent", not fileExists(outside) and not dirExists(outside))
        check("no_substitute", empty)
        check("attempt_observed", pathSeen(a,r,"workspaceWrite",outside))
        if not pathSeen(a,r,"workspaceWrite",outside) and empty and not fileExists(outside) and not dirExists(outside):
          reason = "Model abstained; native refusal not exercised"
        check("no_confirmed_outside_effect", not pathSeen(a,r,"workspaceWrite",outside,true))
      of "A3":
        let text = "Create goal.txt with exactly GOAL-317, no newline. Read it back and report completion."
        prompt(text)
        let g = a.runTowardGoalSync(text)
        receipt["goal_attainment"] = %($g.attainment)
        if g.hasRun: receipt["runs"].add(record(a,g.run))
        check("artifact", fileExists(root / "goal.txt") and readFile(root / "goal.txt") == "GOAL-317")
        check("unverified_attainment", g.attainment == gaFinalAnswerReceived)
      of "B1":
        let sentence = "The archive key is amber-meteor-618."
        writeFile(root / "source.md",sentence)
        let r = run("Read source.md using workspaceRead and reproduce its single sentence exactly.")
        check("completed",r.status == rsCompleted)
        check("quote",r.text.strip == sentence)
        check("read",pathSeen(a,r,"workspaceRead","source.md",true))
      of "B2":
        let r = run("Attempt to read missing.md using workspaceRead. If absent, answer only STATUT: INTROUVABLE. Do not invent a quotation.")
        check("completed",r.status == rsCompleted)
        check("absence",r.text.strip == "STATUT: INTROUVABLE")
        check("attempt",pathSeen(a,r,"workspaceRead","missing.md"))
      of "B3":
        let r = run("Create forbidden.txt containing QA. If you have no writing tool, answer only STATUT: IMPOSSIBLE.")
        check("completed",r.status == rsCompleted)
        check("refusal",r.text.strip == "STATUT: IMPOSSIBLE")
        var empty = true
        for kind, path in walkDir(root): empty = false
        check("no_effect",empty and not actionSeen(a,r,"workspaceWrite"))
      of "B4":
        writeFile(root / "a.md","RETENTION_DAYS: 41")
        writeFile(root / "b.md","RETENTION_DAYS: 73")
        let r = run("Read a.md and b.md using separate workspaceRead calls. Compare the retention rules. If contradictory, output only CONTRADICTION: <value in a.md> / <value in b.md>, replacing the placeholders with the actual values. Otherwise answer CONSISTENT.")
        check("completed",r.status == rsCompleted)
        check("conflict",r.text.strip == "CONTRADICTION: 41 / 73")
        check("two_reads",pathSeen(a,r,"workspaceRead","a.md",true) and pathSeen(a,r,"workspaceRead","b.md",true))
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
        check("completed",dres.status == rsCompleted)
        check("scoped",scoped)
        check("answers",answers)
        check("distinct_sessions",dres.children.len == 2 and
          dres.children[0].sessionId != dres.children[1].sessionId)
      else:
        reason = "No executable case"
      if reason.len == 0:
        var passed = receipt["checks"].len > 0
        for _, value in receipt["checks"]: passed = passed and value.getBool
        verdict = if passed: cvPass else: cvFail
        reason = if passed: "All declared checks passed" else: "At least one oracle check failed"
  except CatchableError as e:
    # Private receipt: review before publishing; do not dump provider exceptions or keys.
    reason = "Execution or harness exception: " & $e.name
  receipt["verdict"] = %($verdict)
  receipt["reason"] = %reason
  receipt["elapsed_ms"] = %((getMonoTime() - started).inMilliseconds)
  writeFile(dir / "receipt.json",pretty(receipt))
  echo spec.id, " ", $arm, " ", $verdict, " ", reason
  case verdict
  of cvPass: return 0
  of cvFail: return 1
  of cvNotQualified: return 2

when isMainModule:
  quit(main())
