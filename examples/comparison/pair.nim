## Internal consumer used by campaign.py. Real credentials can only arrive on stdin.
import std/[os, json, options, strutils, tables]
import nimagent
import smoke_provider
import nimagent/lab/[comparison, agent_models]
import nimagent/adaptation/editing
import nimagent/workspace/[fingerprint, verification, types]

when isMainModule:
  if paramCount() == 1 and paramStr(1) == "--budget-contract":
    echo "rolling-v1"
    quit(0)
  if paramCount() != 4 or paramStr(1) notin ["prepare", "run","smoke"]:
    quit("Use campaign.py prepare or run", 64)
  let live = paramStr(1) == "run"
  let smoke = paramStr(1) == "smoke"
  let cfg = parseFile(paramStr(2))
  let pair = absolutePath(paramStr(3))
  let verifier = absolutePath(paramStr(4))
  let preflight = runSubprocessArgv("python3", [verifier.parentDir / "campaign.py",
    (if live: "validate" else: "validate-prepare"), paramStr(2), getAppFilename()], timeoutMs = 10000)
  if preflight.launchFailed or preflight.timedOut or preflight.exitCode != 0:
    quit("Campaign configuration refused", 64)
  let job = parseFile(pair / "job.json")
  let seed = pair / "seed"
  if live or smoke:
    let receipt = parseFile(pair.parentDir / "manifest.json")
    if receipt{"oraclePreflight"}.getStr != "PASS" or receipt{"mode"}.getStr != paramStr(1) or
        receipt{"oracleSha256"}.getStr != sha256Hex(readFile(verifier)) or
        receipt{"gatewaySha256"}.getStr != sha256Hex(readFile(getAppFilename().parentDir / "nimagent-confine")):
      quit("Missing or mismatched oracle preflight",64)
  let secret = if live: stdin.readLine().strip else: ""
  if live and secret.len == 0: quit("Missing authorized credential", 64)
  let model = cfg["model"].getStr
  var activeArm = -1
  let settingsFile = absolutePath(paramStr(2))
  let factory: ProviderFactory = proc(): LLMProvider =
    if smoke: return SmokeProvider(regress: job{"regressionControl"}.getBool, options: defaultGenerationOptions())
    let provider = newOpenAIProvider(apiKey = secret, model = model,
      baseUrl = cfg["baseUrl"].getStr, lockProvider = true, lockModel = true)
    provider.standardServiceTier = true
    provider.options.maxTokens = some(cfg["maxCompletionTokens"].getInt)
    provider.options.useMaxCompletionTokens = true
    provider.options.timeoutMs = cfg["requestSeconds"].getInt * 1000
    provider.options.maxRetries = 0
    if live and cfg{"reservationMode"}.getStr == "rolling":
      provider.chatAccounting = proc(id: string, request, response: JsonNode) =
        if request{"model"}.getStr != model or request{"service_tier"}.getStr != "default" or
            request{"max_completion_tokens"}.getInt != cfg["maxCompletionTokens"].getInt:
          raise newException(ValueError, "Request outside the reserved tariff")
        var entry = %*{"id":id,"trial":pair.lastPathPart & "/" & $activeArm,"phase":"reserve"}
        if response != nil:
          entry["phase"] = %"settle"
          entry["model"] = %response{"model"}.getStr
          entry["tier"] = %response{"service_tier"}.getStr
          entry["responseId"] = %response{"id"}.getStr
          entry["usage"] = if response{"usage"} == nil: newJNull() else: response["usage"]
        let op = runSubprocessArgv("python3", [verifier.parentDir / "rolling_budget.py", settingsFile],
          stdinData = $entry, timeoutMs = 5000)
        if op.launchFailed or op.timedOut or op.exitCode != 0:
          raise newException(ValueError, "Campaign budget refused reservation or settlement")
    return provider
  var files: seq[string]
  for node in job["files"]: files.add(node.getStr)
  let order = if job["hashlineFirst"].getBool: [1,0] else: [0,1]
  proc verifierArguments(arm: int): seq[string] =
    result = @[verifier,"--gateway",getAppFilename().parentDir / "nimagent-confine",
      "--receipts",pair / ("verifier-" & $arm)]
  var trials: array[2,ComparisonTrial]
  # Pin both object stores before the first trial can publish any Git object.
  for arm in 0..1:
    let oracleArgs = verifierArguments(arm)
    var commands: seq[ApprovedCommandSpec]
    if job["publicCheck"].getBool:
      commands.add(approvedCommand("check", "python3", oracleArgs, timeoutMs = 80_000))
    let plan = newComparison(seed, job["objective"].getStr, files, provider = factory,
      commands = commands, maxSteps = cfg["maxSteps"].getInt, maxSends = cfg["maxInferencesPerTrial"].getInt,
      maxPosts = cfg["maxPostsPerTrial"].getInt, maxToolCalls = cfg["maxToolCalls"].getInt)
    let variant = cfg["variants"][arm]
    let strategy = parseEnum[EditStrategy]("es" & variant["strategy"].getStr)
    var limits = defaultWorkToolLimits()
    limits.enrichedFeedback = variant["enriched"].getBool
    let architecture=variant{"architecture"}.getStr
    let controls=if architecture.len==0: none(ControlPolicy)
      else: some(modelControlPolicy(parseEnum[AgentModel](architecture)))
    trials[arm] = plan.prepareTrial(strategy, pair, limits,
      candidateWorkspace = cfg["profile"].getStr == "integrated", publishVerified = cfg["publishVerified"].getBool,
      controlPolicy=controls)
    if architecture.len>0:
      discard inspectAgentModel(trials[arm].agent,parseEnum[AgentModel](architecture))
    let mode = parseEnum[PolicyMode](variant{"behavior"}.getStr("pmFixed"))
    if mode != pmFixed:
      let policy = AdaptivePolicy(mode: mode, overrideTechnique: variant["strategy"].getStr.toLowerAscii)
      let profile = profileOf(trials[arm].agent.provider, protocol = cfg["protocol"].getStr, snapshot = model)
      var task = TaskProfile(domain: "editing", facts: @[TaskFact(name:"modifiableFiles",
        value: $files.len, source:tsDeclared)])
      if files.len > 0:
        task.requiredAction = WorkEditToolName
        trials[arm].agent.configureEditing(trials[arm].editor, policy, task, profile)
      else:
        # Observation-only task; never prompt a model to produce an edit.
        trials[arm].agent.configureBehavior(AdaptivePolicy(mode: mode),task,profile)
  for arm in order:
    activeArm = arm
    let oracleArgs = verifierArguments(arm)
    let trial = trials[arm]
    let strategy = trial.strategy
    try:
      doAssert trial.baseCommit == job["base"].getStr
      let allowed = cfg["maxPostsPerTrial"].getInt
      let checks = pair / "checks.json"
      var stopReason = ""
      var testCode, finalPublicCode = -1
      var finalPublicOperation, hiddenOperation: string
      let mandate = WorkspaceMandate(repoPath: trial.workspace, worktreePath: trial.workspace,
        baseCommit: trial.baseCommit, modifiableFiles: files)
      proc revision(root = trial.workspace): string =
        var source = mandate
        source.worktreePath = root
        source.repoPath = root
        let snap = computeWorktreeSnapshot(source)
        if snap.status in {wasCleanAtBase, wasAuthorizedModified}: snap.sourceFingerprint else: ""
      let initial = revision()
      var sequence = RevisionChecks(initial: initial, current: initial)
      if job["publicCheck"].getBool:
        trial.agent.hooks.afterToolCall = proc(agent: Agent, name, output: string): Future[void] {.async.} =
          if name in [WorkEditToolName, WorkCommandToolName]:
            let value = parseJson(output)
            if name == WorkEditToolName: sequence.recordEdit(value)
            elif value{"commandId"}.getStr == "check":
              sequence.recordCheck(value)
              if value{"exitCode"}.getInt(-1) notin [0,1] or
                  value{"status"}.getStr notin ["ok","failed"]:
                stopReason = "oracle_unavailable"
                agent.runCancellation.requestCancellation()
      trial.agent.runCancellation = newRunCancellation()
      trial.agent.hooks.afterInference = proc(agent: Agent, message: Message): Future[void] {.async.} =
        if live and not message.usage.isReported:
          stopReason = "usage_unknown"
        elif message.finishReason in ["length", "max_tokens"]:
          stopReason = "truncated"
        if stopReason.len > 0: agent.runCancellation.requestCancellation()
      var row = %*{"strategy": $strategy, "arm":arm, "behavior":cfg["variants"][arm]{"behavior"}.getStr("pmFixed"),"profile":cfg["profile"],"enriched":cfg["variants"][arm]["enriched"], "workspace":trial.workspace, "base":trial.baseCommit,
        "session":trial.agent.session.sessionId,"simulation":smoke, "model":(if smoke: "scripted-development" else: model), "protocol":(if smoke: "scripted" else: "chat_completions"),
        "initialSchema":trial.agent.tools.getToolsSchema(), "maxPosts":allowed,
        "maxInferences":trial.agent.config.maxProviderSends, "sends":0, "status":"prepared"}
      let architecture=cfg["variants"][arm]{"architecture"}.getStr
      if architecture.len>0:
        row["effectiveArchitecture"]=inspectAgentModel(trial.agent,parseEnum[AgentModel](architecture))
      if live or smoke:
        proc verify(workspace: string): bool =
          if stopReason.len > 0 or not fileExists(checks): return false
          let before = revision(workspace)
          if before.len == 0: return false
          if job["publicCheck"].getBool:
            let publicRun = runSubprocessArgv("python3", oracleArgs, workingDir = workspace,
              timeoutMs = 80_000, separateOutput = true, maxOutputBytes = 4096)
            finalPublicCode = publicRun.exitCode
            if not publicRun.launchFailed and not publicRun.timedOut and publicRun.stdout.len > 0:
              finalPublicOperation = parseJson(publicRun.stdout){"operationId"}.getStr
            if finalPublicCode notin [0,1] or publicRun.launchFailed or publicRun.timedOut:
              stopReason = "oracle_unavailable"
              return false
          let observed = runSubprocessArgv("python3", oracleArgs & @["--checks", checks],
            workingDir = workspace, timeoutMs = 80_000, separateOutput = true, maxOutputBytes = 4096)
          testCode = observed.exitCode
          if not observed.launchFailed and not observed.timedOut and observed.stdout.len > 0:
            hiddenOperation = parseJson(observed.stdout){"operationId"}.getStr
          if observed.launchFailed or observed.timedOut or testCode notin [0,1]:
            stopReason = "oracle_unavailable"
            return false
          testCode == 0 and revision(workspace) == before and
            (not job["publicCheck"].getBool or (sequence.verifiedRevision(before) and finalPublicCode == 0))
        let measured = trial.runTrial(verify)
        row["result"] = measured
        if architecture.len>0:
          row["effectiveArchitectureAfter"]=inspectAgentModel(trial.agent,parseEnum[AgentModel](architecture))
          var usageByPolicy=newJObject()
          for event in trial.agent.journal.events:
            if event.kind==jekPolicyDecision:
              let name=event.attributes{"policy"}.getStr
              if name.len>0: usageByPolicy[name]= %(usageByPolicy{name}.getInt+1)
          row["policyEvents"]=usageByPolicy
          var computeCalls=0
          for _,action in trial.agent.journal.actions:
            if action.toolName=="cognitiveCompute" and action.state==asCompleted: inc computeCalls
          row["completedCognitiveComputations"]= %computeCalls
        row["sends"] = measured["providerSends"]
        var promptTokens, completionTokens: int64
        if measured["reportedTokenDelta"].kind != JNull:
          for event in trial.agent.journal.events:
            if event.kind == jekInferenceCompleted:
              promptTokens += event.usage.promptTokens
              completionTokens += event.usage.completionTokens
          row["knownUsage"] = %*{"promptTokens":promptTokens, "completionTokens":completionTokens}
        else:
          row["knownUsage"] = newJNull()
        if job["publicCheck"].getBool:
          row["publicCheck"] = %*{"finalOperation":finalPublicOperation,"finalExit":(if finalPublicCode < 0: newJNull() else: %finalPublicCode),"initialRevision":initial,"redRevision":sequence.red,"edited":sequence.edited,"greenRevision":sequence.green,"finalRevision":revision()}
        row["oracleOperation"] = %hiddenOperation
        row["oracleExit"] = if testCode < 0: newJNull() else: %testCode
        if testCode < 0 or not fileExists(checks) or stopReason == "oracle_unavailable":
          measured["verified"] = newJNull()
        if live and measured["reportedTokenDelta"].kind == JNull and stopReason.len == 0:
          stopReason = "usage_unknown"
        if measured["execution"]{"runStatus"}.getStr != $rsCompleted and stopReason.len == 0:
          stopReason = "run_interrupted"
        let publication = measured{"candidate","publication"}
        if publication != nil and publication.kind == JObject and not publication{"published"}.getBool:
          stopReason = if publication{"reconciliationRequired"}.getBool:
            "publication_requires_reconciliation" else: "publication_refused"
        row["status"] = %(if stopReason.len > 0: stopReason else: "finished")
      let label = if cfg["variants"][0]["strategy"] == cfg["variants"][1]["strategy"]:
        "arm-" & $arm else: $strategy
      writeFile(pair / (label & ".json"), row.pretty)
      if stopReason.len > 0: quit("Campaign stopped: " & stopReason, 3)
    finally:
      trial.close()
