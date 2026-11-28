## examples/code_zero_v1_campaign.nim - Reproducible Real-Model Campaign & v0 vs v1 Comparator
## ===========================================================================================
## Executes the Section 4 (Jalon A) real-model evaluation campaign on pinned Git Nim fixtures:
##   - Compares `prompt_v0` (`czpmLegacyRawPromptV0`) vs `context_v1` (`czpmUnifiedContextV1`)
##     under identical tasks, identical real model (`qwen2.5-coder:7b`, `temperature = 0.0`),
##     identical `TaskBudget`, identical tools, and identical policy (`enableRevisionLoop = false`),
##     plus `context_v1_revise` (`enableRevisionLoop = true`) to isolate the revision-loop gain.
##   - Executes Case 5 cross-process offline resumption (`code_zero_cli resume --provider=none`)
##     after modifying an authorized file on disk following a real-model patch + green validation.
##   - Independently verifies every `conforme` delivery on a clean scratch checkout at `baseCommit`
##     to guarantee `falseSuccess == false`, and preserves all failures and suspensions honestly.
##
## Usage:
##   nim c -d:release -d:ssl --path:src -o:build/examples/code_zero_v1_campaign examples/code_zero_v1_campaign.nim
##   ./build/examples/code_zero_v1_campaign --run [--model=qwen2.5-coder:7b]
##       [--code-zero-bin=build/examples/code_zero_cli]
##       [--work-root=/tmp/cz_v1_campaign_runs]
##       [--out-json=artifacts/code_zero_v1_campaign.json]

import std/[asyncdispatch, httpclient, json, monotimes, options, os, strtabs, strutils, times]
import nimagent
import ./codezero/application

type
  RecordedExchange* = object
    callIndex*: int
    promptApproxTokens*: int
    selectedSchemaTools*: seq[string]
    transmittedSources*: seq[string]
    responseContent*: string
    responseToolCalls*: seq[string]
    finishReason*: string
    usage*: TokenUsage

  InstrumentingRealProvider* = ref object of LLMProvider
    inner*: LLMProvider
    exchanges*: seq[RecordedExchange]

proc newInstrumentingRealProvider*(inner: LLMProvider): InstrumentingRealProvider =
  InstrumentingRealProvider(
    options: inner.options,
    inner: inner,
    exchanges: @[]
  )

method supportsTools*(p: InstrumentingRealProvider): bool =
  p.inner.supportsTools()

method getMaxContextTokens*(p: InstrumentingRealProvider): Future[int] {.async.} =
  return await p.inner.getMaxContextTokens()

method generate*(
  p: InstrumentingRealProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  var combinedLen = 0
  var combinedTxt = ""
  for m in messages:
    combinedLen += m.content.len
    combinedTxt.add(m.content & "\n")

  var toolNames: seq[string] = @[]
  if toolsSchema != nil and toolsSchema.kind == JArray:
    for item in toolsSchema:
      if item.kind == JObject and item.hasKey("function"):
        toolNames.add(item["function"]{"name"}.getStr(""))

  var txSources: seq[string] = @[]
  for marker in [
    "src/rate_limiter.nim",
    "src/invoice_calc.nim",
    "src/pricing_rules.nim",
    "src/tax_table.nim",
    "src/frame_codec.nim",
    "src/slug_normalizer.nim",
    "src/retry_backoff.nim",
    "tests/test_targeted_burst.nim",
    "tests/test_targeted_invoice.nim",
    "tests/test_invoice_suite.nim",
    "tests/test_targeted_backoff.nim"
  ]:
    if ("source=\"" & marker & "\"") in combinedTxt or
       ("=== FILE: " & marker & " ===") in combinedTxt or
       ("=== READ FILE: " & marker & " ===") in combinedTxt:
      if marker notin txSources:
        txSources.add(marker)

  # Check whether the actual diagnostic failure signal was transmitted (especially critical on 760-line logs!)
  if ("FRAME_CRC_MISMATCH at frame #742: computeFrameChecksum" in combinedTxt) or
     ("RATE_LIMIT_BOUNDARY_DEFECT:" in combinedTxt) or
     ("INVOICE_TOTAL_MISMATCH:" in combinedTxt) or
     ("SLUG_SEPARATOR_DEFECT:" in combinedTxt) or
     ("BACKOFF_DOUBLING_DEFECT:" in combinedTxt):
    txSources.add("logs/reproduce_defect_targeted_test.log")
  if "FAILED REGRESSION TEST" in combinedTxt or "REGRESSION_CONSECUTIVE_HYPHEN_FAILURE" in combinedTxt:
    txSources.add("logs/post_patch_regression_failure.log")

  let resp = await p.inner.generate(messages, toolsSchema = toolsSchema, forceJson = forceJson)
  var respTools: seq[string] = @[]
  for tc in resp.toolCalls:
    respTools.add(tc.name)

  p.exchanges.add(RecordedExchange(
    callIndex: p.exchanges.len + 1,
    promptApproxTokens: (combinedLen + 3) div 4,
    selectedSchemaTools: toolNames,
    transmittedSources: txSources,
    responseContent: (if resp.content.len > 500: resp.content[0 ..< 500] & "..." else: resp.content),
    responseToolCalls: respTools,
    finishReason: resp.finishReason,
    usage: resp.usage
  ))
  return resp

proc queryOllamaModelDigest(ollamaUrl: string, modelName: string): JsonNode =
  var client = newHttpClient(timeout = 5000)
  defer: client.close()
  try:
    let raw = client.getContent(ollamaUrl.strip(chars = {'/'}) & "/api/tags")
    let parsed = parseJson(raw)
    if parsed.hasKey("models") and parsed["models"].kind == JArray:
      for m in parsed["models"]:
        if m{"name"}.getStr("") == modelName:
          return %*{
            "name": m{"name"}.getStr(""),
            "digest": m{"digest"}.getStr(""),
            "sizeBytes": m{"size"}.getBiggestInt(0),
            "parameterSize": m{"details"}{"parameter_size"}.getStr(""),
            "quantizationLevel": m{"details"}{"quantization_level"}.getStr("")
          }
  except CatchableError as e:
    return %*{"name": modelName, "error": e.msg}
  return %*{"name": modelName, "digest": "unknown"}

proc independentlyVerifyDeliveredPatch(setup: CodeZeroCampaignCaseSetup, rep: CodeZeroDeliveryReport): bool =
  ## Re-applies `rep.deliveredDiff` from scratch onto a fresh detached checkout of `setup.baseCommit`
  ## and runs BOTH approved test commands outside the agent to detect any false success!
  if rep.deliveredDiff.strip().len == 0:
    return false
  let verRoot = setup.buildRootPath / "independent_verifier"
  let verWt = verRoot / "wt"
  if dirExists(verRoot):
    removeDir(verRoot)
  createDir(verRoot)
  defer:
    discard runGit(setup.repoPath, ["worktree", "remove", "--force", "--", verWt])
    try: removeDir(verRoot) except CatchableError: discard

  let addRes = runGit(setup.repoPath, ["worktree", "add", "--detach", "--", verWt, setup.baseCommit])
  if addRes.exitCode != 0:
    return false

  let appRes = runGit(verWt, ["apply", "--whitespace=nowarn", "-"], stdinData = rep.deliveredDiff)
  if appRes.exitCode != 0:
    return false

  var verMandate = setup.taskConfig.mandate
  verMandate.worktreePath = verWt
  verMandate.buildRootPath = verRoot / "build"
  createDir(verMandate.buildRootPath)
  verMandate.approvedCommands = @[
    ApprovedCommandSpec(
      commandId: "ver_targeted",
      role: acrReproduceTargeted,
      executable: setup.nimExecutable,
      args: @[
        "c", "-r", "--hints:off", "--warnings:off", "--path:src",
        "--nimcache:" & (verMandate.buildRootPath / "nc_t"),
        "-o:" & (verMandate.buildRootPath / "bin_t"),
        setup.taskConfig.mandate.approvedCommands[0].args[^1]
      ],
      workingDirRel: ".",
      timeoutMs: 30_000,
      envAllowlist: @["PATH", "LANG", "LC_ALL"]
    ),
    ApprovedCommandSpec(
      commandId: "ver_suite",
      role: acrRegressionSuite,
      executable: setup.nimExecutable,
      args: @[
        "c", "-r", "--hints:off", "--warnings:off", "--path:src",
        "--nimcache:" & (verMandate.buildRootPath / "nc_s"),
        "-o:" & (verMandate.buildRootPath / "bin_s"),
        setup.taskConfig.mandate.approvedCommands[1].args[^1]
      ],
      workingDirRel: ".",
      timeoutMs: 30_000,
      envAllowlist: @["PATH", "LANG", "LC_ALL"]
    )
  ]
  let tOut = executeApprovedCommand(verMandate, "ver_targeted")
  let sOut = executeApprovedCommand(verMandate, "ver_suite")
  return (not tOut.launchFailed) and (not tOut.timedOut) and (tOut.exitCode == 0) and
         (not sOut.launchFailed) and (not sOut.timedOut) and (sOut.exitCode == 0)

proc runSingleVariantCase(
  workRoot: string,
  variantId: string,
  kind: CodeZeroCampaignCaseKind,
  promptMode: CodeZeroPromptMode,
  enableRevision: bool,
  ollamaUrl: string,
  modelName: string
): JsonNode =
  let caseDir = workRoot / variantId / $kind
  if dirExists(caseDir):
    removeDir(caseDir)
  createDir(caseDir)

  let setup = createCodeZeroCampaignCase(
    rootDir = caseDir,
    kind = kind,
    promptMode = promptMode,
    enableInvestigationLoop = true,
    enableRevisionLoop = enableRevision,
    maxInvestigationTurns = 6,
    maxPatchAttempts = (if enableRevision: 3 else: 1),
    maxContextTokens = 8192,
    sessionId = "camp_" & variantId & "_" & $kind
  )

  let rawOllama = newOllamaProvider(
    baseUrl = ollamaUrl,
    model = modelName,
    temperature = 0.0
  )
  rawOllama.options.timeoutMs = 240_000
  rawOllama.maxRetries = 1
  let instProv = newInstrumentingRealProvider(rawOllama)

  let agent = newCodeZeroAgent(setup.taskConfig, provider = instProv)
  defer: closeCodeZeroAgent(agent)

  let t0 = getMonoTime()
  let outcome = waitFor runCodeZero(agent, setup.taskConfig)
  let elapsedMs = inMilliseconds(getMonoTime() - t0)
  let tr = outcome.taskResult
  let st = tr.state

  var allTxSources: seq[string] = @[]
  for ex in instProv.exchanges:
    for s in ex.transmittedSources:
      if s notin allTxSources:
        allTxSources.add(s)

  var usefulTx: seq[string] = @[]
  for expSrc in setup.expectedUsefulSources:
    if expSrc in allTxSources:
      usefulTx.add(expSrc)

  let claimedSuccess = (tr.status == tosCompleted and tr.businessStatus == bcsPassed)
  var independentOk = false
  if outcome.deliveryReport.isSome:
    independentOk = independentlyVerifyDeliveredPatch(setup, outcome.deliveryReport.get())

  let verifiedSuccess = claimedSuccess and independentOk
  let falseSuccess = claimedSuccess and (not independentOk)

  var suspCode = ""
  var suspReason = ""
  if st != nil and st.suspension.isSome:
    suspCode = st.suspension.get().code
    suspReason = st.suspension.get().reason

  var manifestSummary = newJNull()
  if agent.lastContextManifest.isSome:
    manifestSummary = buildManifestJournalAttributes(agent.lastContextManifest.get(), "propose_patch")

  var exchangesJson = newJArray()
  for ex in instProv.exchanges:
    exchangesJson.add(%*{
      "callIndex": ex.callIndex,
      "promptApproxTokens": ex.promptApproxTokens,
      "selectedSchemaTools": ex.selectedSchemaTools,
      "transmittedSources": ex.transmittedSources,
      "responseToolCalls": ex.responseToolCalls,
      "finishReason": ex.finishReason,
      "responseContent": ex.responseContent,
      "usage": {
        "promptTokens": ex.usage.promptTokens,
        "completionTokens": ex.usage.completionTokens,
        "totalTokens": ex.usage.totalTokens
      }
    })

  let patchAttempts =
    if outcome.deliveryReport.isSome: outcome.deliveryReport.get().patchAttemptsUsed
    elif st != nil: st.toView().getObservationInt("patch_proposals_count", 0)
    else: 0
  let uninterpCount =
    if st != nil: st.toView().getObservationInt("uninterpretable_responses_count", 0)
    else: 0
  let formatRetries =
    if st != nil: st.toView().getObservationInt("decision_format_retries_total", 0)
    else: 0
  let lastDecodeKind =
    if st != nil: st.toView().getObservationStr("last_decision_format_failure_kind", "")
    else: ""

  var invReads: seq[string] = @[]
  if outcome.deliveryReport.isSome:
    invReads = outcome.deliveryReport.get().investigationReads
  elif st != nil and st.observations != nil and st.observations.hasKey("investigation_read_files") and
       st.observations["investigation_read_files"].kind == JArray:
    for item in st.observations["investigation_read_files"]:
      let s = item.getStr("")
      if s.len > 0 and s notin invReads:
        invReads.add(s)

  echo "  [", variantId, " | ", $kind, "] status=", $tr.status,
    " biz=", $tr.businessStatus,
    " verifiedSuccess=", verifiedSuccess,
    " modelCalls=", (if st != nil: st.budget.inferenceAttempts else: 0),
    " uninterp=", uninterpCount,
    " formatRetries=", formatRetries,
    " toolCalls=", (if st != nil: st.budget.toolCallsUsed else: 0),
    " tokens=", (if st != nil: st.budget.tokensUsed.totalTokens else: 0),
    " patchAttempts=", patchAttempts,
    " timeMs=", elapsedMs

  return %*{
    "variant": variantId,
    "caseId": setup.caseId,
    "baseCommit": setup.baseCommit,
    "promptMode": $promptMode,
    "enableRevisionLoop": enableRevision,
    "status": $tr.status,
    "businessStatus": $tr.businessStatus,
    "verifiedSuccess": verifiedSuccess,
    "falseSuccess": falseSuccess,
    "independentlyVerified": independentOk,
    "expectedUsefulSources": setup.expectedUsefulSources,
    "usefulSourcesTransmitted": usefulTx,
    "allSourcesTransmitted": allTxSources,
    "investigationReads": invReads,
    "modelCalls": (if st != nil: st.budget.inferenceAttempts else: 0),
    "uninterpretableResponses": uninterpCount,
    "formatRetries": formatRetries,
    "lastDecisionDecodeKind": lastDecodeKind,
    "toolCalls": (if st != nil: st.budget.toolCallsUsed else: 0),
    "stepsUsed": (if st != nil: st.budget.stepsUsed else: 0),
    "promptTokens": (if st != nil: st.budget.tokensUsed.promptTokens else: 0),
    "completionTokens": (if st != nil: st.budget.tokensUsed.completionTokens else: 0),
    "totalTokens": (if st != nil: st.budget.tokensUsed.totalTokens else: 0),
    "durationMs": elapsedMs,
    "patchAttempts": patchAttempts,
    "suspensionCode": suspCode,
    "suspensionReason": suspReason,
    "errorKind": $tr.errorKind,
    "errorMessage": tr.errorMessage,
    "lastManifest": manifestSummary,
    "exchanges": exchangesJson,
    "deliveredDiff": (if outcome.deliveryReport.isSome: outcome.deliveryReport.get().deliveredDiff else: "")
  }

proc runCase5CrossProcessResume(
  workRoot: string,
  ollamaUrl: string,
  modelName: string,
  codeZeroCliBin: string,
  introduceBreakingChange: bool
): JsonNode =
  let subTag = if introduceBreakingChange: "case5b_resume_red" else: "case5a_resume_green"
  let caseDir = workRoot / subTag
  if dirExists(caseDir):
    removeDir(caseDir)
  createDir(caseDir)

  let setup = createCodeZeroCampaignCase(
    rootDir = caseDir,
    kind = czcResumeStaleProof,
    promptMode = czpmUnifiedContextV1,
    enableInvestigationLoop = true,
    enableRevisionLoop = true,
    maxPatchAttempts = 2,
    maxContextTokens = 8192,
    sessionId = "camp_" & subTag
  )
  let cfgPath = caseDir / "task_config.json"
  writeFile(cfgPath, pretty(setup.taskConfig.toJson()))

  let rawOllama = newOllamaProvider(baseUrl = ollamaUrl, model = modelName, temperature = 0.0)
  rawOllama.options.timeoutMs = 240_000
  rawOllama.maxRetries = 1
  let instProv = newInstrumentingRealProvider(rawOllama)

  let t0 = getMonoTime()
  # Process 1: Real LLM fixes defect, passes validations, and stops right BEFORE `deliver_report`
  let ag1 = newCodeZeroAgent(setup.taskConfig, provider = instProv)
  let out1 = waitFor runCodeZero(ag1, setup.taskConfig, stopAfterStep = "validate_suite")
  closeCodeZeroAgent(ag1)

  let proc1PassedSuite =
    out1.taskResult.status == tosSuspended and
    out1.taskResult.state != nil and
    out1.taskResult.state.suspension.isSome and
    out1.taskResult.state.suspension.get().code == "controlled_stop" and
    out1.taskResult.state.toView().getObservationBool("targeted_validation_passed", false) and
    out1.taskResult.state.toView().getObservationBool("suite_validation_passed", false)

  let preDriftFp =
    if out1.taskResult.state != nil:
      out1.taskResult.state.toView().getObservationStr("validated_suite_fingerprint", "")
    else:
      ""

  # Modify authorized `src/retry_backoff.nim` during interruption between OS processes!
  let targetFile = setup.worktreePath / "src" / "retry_backoff.nim"
  if fileExists(targetFile):
    if introduceBreakingChange:
      writeFile(targetFile, Case5BuggyRetryBackoff.replace("delay + 2", "delay + 3"))
    else:
      writeFile(targetFile, readFile(targetFile) & "\n# Operator post-review comment on authorized file\n")

  # Process 2: Separate compiled `code_zero_cli` OS process with `--provider=none` (ZERO model!)
  var procEnv = newStringTable(modeCaseSensitive)
  for k in ["PATH", "HOME", "LANG", "LC_ALL"]:
    let v = getEnv(k)
    if v.len > 0:
      procEnv[k] = v

  let subRes = runSubprocessArgv(
    executable = codeZeroCliBin,
    args = @[
      "resume",
      "--config=" & cfgPath,
      "--provider=none",
      "--checkpoint=" & out1.checkpointPath,
      "--json"
    ],
    workingDir = getCurrentDir(),
    env = procEnv,
    timeoutMs = 60_000
  )
  let totalMs = inMilliseconds(getMonoTime() - t0)

  var proc2Json = newJObject()
  try:
    proc2Json = parseJson(subRes.output.strip())
  except CatchableError:
    proc2Json = %*{"rawOutput": subRes.output}

  let repNode = proc2Json{"deliveryReport"}
  let staleInvCount = if repNode != nil and repNode.kind == JObject: repNode{"staleProofsInvalidated"}.getInt(0) else: 0
  let deliveredFp = if repNode != nil and repNode.kind == JObject: repNode{"deliveredSourceFingerprint"}.getStr("") else: ""
  let testedFp = if repNode != nil and repNode.kind == JObject: repNode{"testedSourceFingerprint"}.getStr("") else: ""
  let fpMatch = if repNode != nil and repNode.kind == JObject: repNode{"fingerprintsMatch"}.getBool(false) else: false
  let verdictStr = if repNode != nil and repNode.kind == JObject: repNode{"businessVerdict"}.getStr("") else: ""
  let expectedBiz = if introduceBreakingChange: "bcsFailed" else: "bcsPassed"
  let expectedVerdict = if introduceBreakingChange: "echec_validation" else: "conforme"

  let verifiedResumeOk =
    proc1PassedSuite and
    subRes.exitCode == 0 and
    proc2Json{"status"}.getStr("") == "tosCompleted" and
    proc2Json{"businessStatus"}.getStr("") == expectedBiz and
    staleInvCount >= 1 and
    fpMatch and
    deliveredFp.len > 0 and
    deliveredFp == testedFp and
    deliveredFp != preDriftFp and
    verdictStr == expectedVerdict

  echo "  [", subTag, "] proc1SuiteGreen=", proc1PassedSuite,
    " proc2Exit=", subRes.exitCode,
    " staleProofsInvalidated=", staleInvCount,
    " verdict=", verdictStr,
    " verifiedResumeOk=", verifiedResumeOk,
    " timeMs=", totalMs

  return %*{
    "scenario": subTag,
    "baseCommit": setup.baseCommit,
    "introduceBreakingChange": introduceBreakingChange,
    "proc1SuiteGreenBeforeStop": proc1PassedSuite,
    "preDriftValidatedFingerprint": preDriftFp,
    "proc2ExitCode": subRes.exitCode,
    "proc2Status": proc2Json{"status"}.getStr(""),
    "proc2BusinessStatus": proc2Json{"businessStatus"}.getStr(""),
    "staleProofsInvalidated": staleInvCount,
    "testedSourceFingerprint": testedFp,
    "deliveredSourceFingerprint": deliveredFp,
    "fingerprintsMatch": fpMatch,
    "businessVerdict": verdictStr,
    "verifiedResumeOk": verifiedResumeOk,
    "proc1ModelCalls": instProv.exchanges.len,
    "proc2ModelCalls": 0,
    "durationMs": totalMs
  }

proc main() =
  var doRun = false
  var ollamaUrl = "http://127.0.0.1:11434"
  var modelName = "qwen2.5-coder:7b"
  var workRoot = getTempDir() / "nimagent_code_zero_v1_campaign"
  var outJson = ""
  var codeZeroBin = "build/examples/code_zero_cli"
  var casesFilterRaw = ""

  for arg in commandLineParams():
    if arg == "--run":
      doRun = true
    elif arg.startsWith("--ollama-url="):
      ollamaUrl = arg.split("=", 1)[1]
    elif arg.startsWith("--model="):
      modelName = arg.split("=", 1)[1]
    elif arg.startsWith("--work-root="):
      workRoot = arg.split("=", 1)[1]
    elif arg.startsWith("--out-json="):
      outJson = arg.split("=", 1)[1]
    elif arg.startsWith("--code-zero-bin="):
      codeZeroBin = arg.split("=", 1)[1]
    elif arg.startsWith("--cases="):
      casesFilterRaw = arg.split("=", 1)[1]
    elif arg in ["-h", "--help"]:
      echo "Usage: code_zero_v1_campaign --run [--model=qwen2.5-coder:7b] [--cases=case1,...] [--out-json=<path>]"
      quit(0)

  if not doRun:
    echo "code_zero_v1_campaign compiled cleanly. Pass --run to execute the real-model Ollama campaign."
    quit(0)

  let absCliBin = absolutePath(codeZeroBin)
  if not fileExists(absCliBin):
    stderr.writeLine("Missing code_zero_cli binary at: " & absCliBin & " (compile it first)")
    quit(1)

  let modelMeta = queryOllamaModelDigest(ollamaUrl, modelName)
  echo "=== Code Zero v1 Real-Model Campaign ==="
  echo "Model: ", $modelMeta

  let evalCases = [
    czcDirectDiagnostic,
    czcMultiFileExplore,
    czcLongLogSignal,
    czcRevisionNeeded
  ]

  var filterTokens: seq[string] = @[]
  if casesFilterRaw.strip().len > 0:
    for tok in casesFilterRaw.split(','):
      let t = tok.strip()
      if t.len > 0:
        filterTokens.add(t)

  proc caseMatchesFilter(name: string, filters: seq[string]): bool =
    if filters.len == 0:
      return true
    for f in filters:
      if name == f or f in name:
        return true
    return false

  var resultsArr = newJArray()
  for cKind in evalCases:
    if not caseMatchesFilter($cKind, filterTokens):
      continue
    resultsArr.add(runSingleVariantCase(
      workRoot = workRoot,
      variantId = "prompt_v0",
      kind = cKind,
      promptMode = czpmLegacyRawPromptV0,
      enableRevision = false,
      ollamaUrl = ollamaUrl,
      modelName = modelName
    ))
    resultsArr.add(runSingleVariantCase(
      workRoot = workRoot,
      variantId = "context_v1",
      kind = cKind,
      promptMode = czpmUnifiedContextV1,
      enableRevision = false,
      ollamaUrl = ollamaUrl,
      modelName = modelName
    ))
    resultsArr.add(runSingleVariantCase(
      workRoot = workRoot,
      variantId = "context_v1_revise",
      kind = cKind,
      promptMode = czpmUnifiedContextV1,
      enableRevision = true,
      ollamaUrl = ollamaUrl,
      modelName = modelName
    ))

  var resumeArr = newJArray()
  if caseMatchesFilter($czcResumeStaleProof, filterTokens):
    resumeArr.add(runCase5CrossProcessResume(
      workRoot = workRoot,
      ollamaUrl = ollamaUrl,
      modelName = modelName,
      codeZeroCliBin = absCliBin,
      introduceBreakingChange = false
    ))
    resumeArr.add(runCase5CrossProcessResume(
      workRoot = workRoot,
      ollamaUrl = ollamaUrl,
      modelName = modelName,
      codeZeroCliBin = absCliBin,
      introduceBreakingChange = true
    ))

  let report = %*{
    "generatedAtUtc": $now().utc,
    "nimVersion": NimVersion,
    "ollamaUrl": ollamaUrl,
    "model": modelMeta,
    "temperature": 0.0,
    "budgetPerRun": {
      "maxSteps": 60,
      "maxToolCalls": 32,
      "maxInferences": 10,
      "maxTotalTokens": 96000,
      "maxContextTokens": 8192
    },
    "variantsComparison": resultsArr,
    "crossProcessResume": resumeArr
  }

  if outJson.len > 0:
    createDir(parentDir(outJson))
    writeFile(outJson, pretty(report))
    echo "Saved full campaign report to: ", outJson
  else:
    echo pretty(report)

when isMainModule:
  main()
