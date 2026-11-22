## Internal consumer used by campaign.py. Real credentials can only arrive on stdin.
import std/[os, json, options, strutils]
import nimagent
import nimagent/[comparison, worktools]
import nimagent/workspace/[fingerprint, verification, types]

when isMainModule:
  if paramCount() != 4 or paramStr(1) notin ["prepare", "run"]:
    quit("Use campaign.py prepare or run", 64)
  let live = paramStr(1) == "run"
  let cfg = parseFile(paramStr(2))
  let pair = absolutePath(paramStr(3))
  let verifier = absolutePath(paramStr(4))
  let preflight = runSubprocessArgv("python3", [verifier.parentDir / "campaign.py",
    "validate", paramStr(2), getAppFilename()], timeoutMs = 10000)
  if preflight.launchFailed or preflight.timedOut or preflight.exitCode != 0:
    quit("Campaign configuration refused", 64)
  let job = parseFile(pair / "job.json")
  let seed = pair / "seed"
  let secret = if live: stdin.readLine().strip else: ""
  if live and secret.len == 0: quit("Missing authorized credential", 64)
  let model = cfg["model"].getStr
  let factory: ProviderFactory = proc(): LLMProvider =
    let provider = newOpenAIProvider(apiKey = secret, model = model,
      baseUrl = cfg["baseUrl"].getStr, lockProvider = true, lockModel = true)
    provider.standardServiceTier = true
    provider.options.maxTokens = some(cfg["maxCompletionTokens"].getInt)
    provider.options.useMaxCompletionTokens = true
    provider.options.timeoutMs = cfg["requestSeconds"].getInt * 1000
    provider.options.maxRetries = 0
    return provider
  var files: seq[string]
  for node in job["files"]: files.add(node.getStr)
  var commands: seq[ApprovedCommandSpec]
  if job["publicCheck"].getBool:
    commands.add(approvedCommand("check", "python3", @[verifier], timeoutMs = 45_000))
  let plan = newComparison(seed, job["objective"].getStr, files, provider = factory,
    commands = commands, maxSteps = cfg["maxSteps"].getInt, maxSends = cfg["maxInferencesPerTrial"].getInt,
    maxPosts = cfg["maxPostsPerTrial"].getInt, maxToolCalls = cfg["maxToolCalls"].getInt)
  let order = if job["hashlineFirst"].getBool: [esHashline, esPatch] else: [esPatch, esHashline]
  for strategy in order:
    let trial = plan.prepareTrial(strategy, pair)
    try:
      doAssert trial.baseCommit == job["base"].getStr
      let allowed = cfg["maxPostsPerTrial"].getInt
      let checks = pair / "checks.json"
      var stopReason = ""
      var testCode = -1
      let mandate = WorkspaceMandate(repoPath: trial.workspace, worktreePath: trial.workspace,
        baseCommit: trial.baseCommit, modifiableFiles: files)
      proc revision(): string =
        let snap = computeWorktreeSnapshot(mandate)
        if snap.status in {wasCleanAtBase, wasAuthorizedModified}: snap.sourceFingerprint else: ""
      let initial = revision()
      var sequence = RevisionChecks(initial: initial, current: initial)
      if job["publicCheck"].getBool:
        trial.agent.hooks.afterToolCall = proc(agent: Agent, name, output: string): Future[void] {.async.} =
          if name in [WorkEditToolName, WorkCommandToolName]:
            let value = parseJson(output)
            if name == WorkEditToolName: sequence.recordEdit(value)
            elif value{"commandId"}.getStr == "check": sequence.recordCheck(value)
      trial.agent.runCancellation = newRunCancellation()
      trial.agent.hooks.afterInference = proc(agent: Agent, message: Message): Future[void] {.async.} =
        if not message.usage.isReported:
          stopReason = "usage_unknown"
        elif message.finishReason in ["length", "max_tokens"]:
          stopReason = "truncated"
        if stopReason.len > 0: agent.runCancellation.requestCancellation()
      var row = %*{"strategy": $strategy, "workspace":trial.workspace, "base":trial.baseCommit,
        "session":trial.agent.session.sessionId, "model":model, "protocol":"chat_completions",
        "initialSchema":trial.agent.tools.getToolsSchema(), "maxPosts":allowed,
        "maxInferences":trial.agent.config.maxProviderSends, "sends":0, "status":"prepared"}
      if live:
        proc verify(workspace: string): bool =
          if not fileExists(checks): return false
          let before = revision()
          if before.len == 0: return false
          if job["publicCheck"].getBool:
            if not sequence.verifiedRevision(before): return false
            let publicRun = runSubprocessArgv("python3", [verifier], workingDir = workspace,
              timeoutMs = 45_000, maxOutputBytes = 4096)
            if publicRun.exitCode != 0 or publicRun.launchFailed or publicRun.timedOut:
              if publicRun.exitCode != 1: stopReason = "oracle_unavailable"
              return false
          let observed = runSubprocessArgv("python3", [verifier, "--checks", checks],
            workingDir = workspace, timeoutMs = 45_000, maxOutputBytes = 4096)
          testCode = observed.exitCode
          if observed.launchFailed or observed.timedOut or testCode notin [0,1]:
            stopReason = "oracle_unavailable"
            return false
          testCode == 0 and revision() == before
        let measured = trial.runTrial(verify)
        row["result"] = measured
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
          row["publicCheck"] = %*{"initialRevision":initial,"redRevision":sequence.red,"edited":sequence.edited,"greenRevision":sequence.green,"finalRevision":revision()}
        row["oracleExit"] = if testCode < 0: newJNull() else: %testCode
        if not fileExists(checks) or stopReason == "oracle_unavailable":
          measured["verified"] = newJNull()
        if measured["reportedTokenDelta"].kind == JNull and stopReason.len == 0:
          stopReason = "usage_unknown"
        if measured["execution"]{"runStatus"}.getStr != $rsCompleted and stopReason.len == 0:
          stopReason = "run_interrupted"
        row["status"] = %(if stopReason.len > 0: stopReason else: "finished")
      writeFile(pair / ($strategy & ".json"), row.pretty)
      if stopReason.len > 0: quit("Campaign stopped: " & stopReason, 3)
    finally:
      trial.close()
