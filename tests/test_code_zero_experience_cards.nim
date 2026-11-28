## tests/test_code_zero_experience_cards.nim - Lot 2: Code Zero Experience Cards (offline)
## ========================================================================================
## Verifies under Nim 2.4.0 without any external network or paid API:
##   1. Authorized & applicable card across sessions avoids the redundant trial (fewer provider
##      calls, verified fix on fresh checkout) and never exposes out-of-mandate paths;
##   2. Changed file dependency OR changed validation command (`approvedCommands`) ->
##      `OBSOLETE_REVALIDATE`;
##   3. Relevant change between two decisions of the SAME session -> re-evaluated live at
##      projection time as `OBSOLETE_REVALIDATE` (never frozen in cache across the session);
##   4. Two sessions of the SAME repository with DIFFERENT mandates (plus handoff & unverifiable
##      source filtering) -> zero out-of-mandate content or file references in the prompt;
##   5. Cross-session resume (`resumeCodeZero`) and verification on a fresh checkout, reporting
##      simulated provider call counts and estimated context size.

import std/[json, options, os, strutils, tables, unittest]
import nimagent
import nimagent/utils/async_compat
import nimagent/messages
import nimagent/providers/base
import nimagent/context/[task_assembler, experience]
import ../examples/codezero/application
import nimagent/core/[procedure, task_runtime]

const
  CzWrongFix = """{"name":"recordPatchProposal","arguments":{"declaredFiles":["src/rate_limiter.nim"],"rationale":"Return success on the fallback path.","edits":[{"filePath":"src/rate_limiter.nim","oldText":"  return (false, tokensAvailable)","newText":"  return (true, tokensAvailable - cost)"}]}}"""
  CzRightFix = """{"name":"recordPatchProposal","arguments":{"declaredFiles":["src/rate_limiter.nim"],"rationale":"Allow exact-cost burst requests by changing > to >= in allowBurstRequest.","edits":[{"filePath":"src/rate_limiter.nim","oldText":"  if tokensAvailable > cost:\n    return (true, tokensAvailable - cost)","newText":"  if tokensAvailable >= cost:\n    return (true, tokensAvailable - cost)"}]}}"""
  CzReadTargeted = """{"name":"readWorktreeFile","arguments":{"path":"tests/test_targeted_burst.nim"}}"""

type
  NaiveCodeProvider = ref object of LLMProvider
    forceWrong*: bool
    readFirst*: bool
    calls*: int
    proposals*: seq[string]
    promptChars*: seq[int]
    prompts*: seq[string]
    firstPrompt*: string

method getMaxContextTokens*(p: NaiveCodeProvider): Future[int] {.async.} =
  return 8192

proc userPromptText(msgs: seq[Message]): string =
  for i in countdown(msgs.high, 0):
    if msgs[i].role == Role.User:
      return msgs[i].content
  ""

method generate*(
  p: NaiveCodeProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  var all = ""
  for m in messages: all.add(m.content & "\n")
  let user = userPromptText(messages)
  if p.calls == 1: p.firstPrompt = user
  p.prompts.add(user)
  p.promptChars.add(all.len + (if toolsSchema != nil: ($toolsSchema).len else: 0))
  if p.readFirst and p.calls == 1:
    return assistantMsg(
      CzReadTargeted, @[],
      TokenUsage(promptTokens: 450, completionTokens: 60, totalTokens: 510)
    )
  let applicableCard = "[EXPERIENCE CARD STATUS: APPLICABLE" in user
  let rejectedInSession = "Historical patch from attempt" in user
  let useRight = (not p.forceWrong) and (applicableCard or rejectedInSession)
  p.proposals.add(if useRight: "right" else: "wrong")
  return assistantMsg(
    if useRight: CzRightFix else: CzWrongFix, @[],
    TokenUsage(promptTokens: 500, completionTokens: 90, totalTokens: 590)
  )

proc freshCloneVerified(
  repoPath, baseCommit, runDir, probeRoot: string,
  mandate: WorkspaceMandate,
  rep: CodeZeroDeliveryReport
): bool =
  if dirExists(probeRoot): removeDir(probeRoot)
  let add = runSubprocessArgv(
    executable = "git", args = @["-C", repoPath, "worktree", "add", "--detach", probeRoot, baseCommit],
    workingDir = repoPath, timeoutMs = 20_000)
  if add.exitCode != 0: return false
  defer:
    discard runSubprocessArgv(
      executable = "git", args = @["-C", repoPath, "worktree", "remove", "--force", probeRoot],
      workingDir = repoPath, timeoutMs = 20_000)
  let patchAbs = runDir / rep.deliveredDiffRelPath
  if not fileExists(patchAbs) or readFile(patchAbs).len == 0: return false
  let ap = runSubprocessArgv(
    executable = "git", args = @["-C", probeRoot, "apply", "--whitespace=nowarn", patchAbs],
    workingDir = probeRoot, timeoutMs = 20_000)
  if ap.exitCode != 0: return false
  var m = mandate
  m.worktreePath = probeRoot
  let fp = computeWorktreeSnapshot(m).sourceFingerprint
  fp == rep.testedSourceFingerprint and fp == rep.deliveredSourceFingerprint

proc rederiveCommands(cmds: seq[ApprovedCommandSpec], oldBuild, newBuild: string): seq[ApprovedCommandSpec] =
  for c in cmds:
    var n = c
    n.executable = c.executable.replace(oldBuild, newBuild)
    n.args = @[]
    for a in c.args: n.args.add(a.replace(oldBuild, newBuild))
    result.add(n)

proc cloneSessionConfig(
  s1: CodeZeroCampaignCaseSetup,
  root: string,
  tag: string,
  experienceDir: string,
  maxTokens: int = 8192
): CodeZeroTaskConfig =
  result = s1.taskConfig
  let rootS2 = root / ("s2_" & tag)
  createDir(rootS2)
  result.sessionId = "cz_exp_" & tag
  result.mandate.worktreePath = rootS2 / "worktree"
  result.mandate.buildRootPath = rootS2 / "build"
  result.mandate.runDir = rootS2 / "run"
  createDir(result.mandate.buildRootPath)
  createDir(result.mandate.runDir)
  result.mandate.approvedCommands = rederiveCommands(
    s1.taskConfig.mandate.approvedCommands, s1.buildRootPath, result.mandate.buildRootPath)
  result.diagnosticJsonlPath = result.mandate.runDir / "logs" / "journal.jsonl"
  result.maxPatchAttempts = 2
  result.maxContextTokens = maxTokens
  result.experienceDir = experienceDir
  result.mandate.goal =
    "A burst request whose cost equals the tokens currently available is refused although it should be accepted."

proc prepareSessionWorktree(cfg: CodeZeroTaskConfig) =
  if dirExists(cfg.mandate.worktreePath):
    removeDir(cfg.mandate.worktreePath)
  let add = runSubprocessArgv(
    executable = "git",
    args = @["-C", cfg.mandate.repoPath, "worktree", "add", "--detach", cfg.mandate.worktreePath, cfg.mandate.baseCommit],
    workingDir = cfg.mandate.repoPath,
    timeoutMs = 20_000
  )
  doAssert add.exitCode == 0, "git worktree add failed: " & add.output

proc makeProposalView(cfg: CodeZeroTaskConfig, inferenceAttempts: int = 0): TaskStateView =
  var b = cfg.budget
  b.inferenceAttempts = inferenceAttempts
  TaskStateView(
    taskId: "task_" & cfg.sessionId,
    goal: cfg.mandate.goal,
    procedureId: "codezero_v1",
    procedureVersion: 1,
    observations: newJObject(),
    budget: b
  )

suite "Lot 2 - Code Zero Experience Cards: Mandate Scope, Live Applicability, and Handoff":
  test "1. Authorized & applicable card avoids redundant trial, verifies on fresh checkout, and leaks zero out-of-mandate paths":
    let base = getTempDir() / ("lot2_applicable_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)

    for (budgetLabel, maxTok) in [("normal", 8192), ("tight", 3072)]:
      let root = base / ("run_" & budgetLabel)
      createDir(root)
      let expDir = root / "experience"

      # Session 1: naive fix fails regression suite; runtime records ONE flat card
      var s1 = createCodeZeroCampaignCase(
        rootDir = root / "s1", kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
        enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 1,
        sessionId = "cz_lot2_s1_" & budgetLabel
      )
      s1.taskConfig.experienceDir = expDir
      s1.taskConfig.maxContextTokens = maxTok
      let prov1 = NaiveCodeProvider(options: defaultGenerationOptions(), forceWrong: true)
      let a1 = newCodeZeroAgent(s1.taskConfig, provider = prov1)
      discard waitFor runCodeZero(a1, s1.taskConfig)
      closeCodeZeroAgent(a1)

      # Session 2A (without experience): repeats the naive wrong trial first (2 calls, 1 redundant trial)
      let cfgA = cloneSessionConfig(s1, root, "A_" & budgetLabel, experienceDir = "", maxTokens = maxTok)
      let provA = NaiveCodeProvider(options: defaultGenerationOptions())
      let agentA = newCodeZeroAgent(cfgA, provider = provA)
      let outA = waitFor runCodeZero(agentA, cfgA)
      check outA.taskResult.status == tosCompleted and outA.deliveryReport.isSome
      check freshCloneVerified(s1.repoPath, s1.baseCommit, cfgA.mandate.runDir, root / "clone_A", cfgA.mandate, outA.deliveryReport.get())
      closeCodeZeroAgent(agentA)
      check provA.calls == 2
      check provA.proposals == @["wrong", "right"]

      # Session 2C (with experienceDir): sees APPLICABLE card, avoids redundant trial (1 call, 0 redundant trials)
      let cfgC = cloneSessionConfig(s1, root, "C_" & budgetLabel, experienceDir = expDir, maxTokens = maxTok)
      let provC = NaiveCodeProvider(options: defaultGenerationOptions())
      let agentC = newCodeZeroAgent(cfgC, provider = provC)
      let outC = waitFor runCodeZero(agentC, cfgC)
      check outC.taskResult.status == tosCompleted and outC.deliveryReport.isSome
      check freshCloneVerified(s1.repoPath, s1.baseCommit, cfgC.mandate.runDir, root / "clone_C", cfgC.mandate, outC.deliveryReport.get())
      closeCodeZeroAgent(agentC)
      let cardShown = "[EXPERIENCE CARD STATUS: APPLICABLE" in provC.firstPrompt
      if budgetLabel == "normal" or cardShown:
        check provC.calls == 1
        check provC.proposals == @["right"]
        check cardShown
      else:
        # Long fixture/command paths can consume the tight context budget.
        # The retrieved card remains available by reference; without its body
        # the scripted reader repeats the naive trial and still verifies the fix.
        check "ADDITIONAL EVIDENCE AVAILABLE BY REFERENCE" in provC.firstPrompt
        check "exp:" in provC.firstPrompt
        check provC.calls == 2
        check provC.proposals == @["wrong", "right"]

      # Mandate enforcement: in czcDirectDiagnostic, tests/test_rate_suite.nim is NOT in modifiableFiles,
      # readableFiles, or readablePrefixes. It must NEVER appear in the prompt!
      check "test_rate_suite.nim" notin provC.firstPrompt

      var maxCharsA = 0
      for c in provA.promptChars: maxCharsA = max(maxCharsA, c)
      var maxCharsC = 0
      for c in provC.promptChars: maxCharsC = max(maxCharsC, c)
      echo "[Lot 2 metrics budget=" & budgetLabel & "] without_card: calls=" & $provA.calls &
           " estContextTokens=" & $(maxCharsA div 4) &
           " | with_card: calls=" & $provC.calls &
           " estContextTokens=" & $(maxCharsC div 4)

  test "2. Changed file dependency OR changed validation command flags the card as OBSOLETE_REVALIDATE":
    let base = getTempDir() / ("lot2_obsolete_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)
    let expDir = base / "experience"

    # Use czcMultiFileExplore where src/pricing_rules.nim and src/tax_table.nim are readable dependencies
    var s1 = createCodeZeroCampaignCase(
      rootDir = base / "s1", kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 1,
      sessionId = "cz_lot2_obs_s1"
    )
    # Add a readable dependency module to the repository & mandate before recording Session 1's card
    writeFile(s1.repoPath / "src" / "burst_policy_dep.nim", "const BURST_DEP_VERSION* = 1\n")
    let baseCommit1 = runDeterministicGitCommit(
      s1.repoPath,
      @["src/rate_limiter.nim", "src/burst_policy_dep.nim", "tests/test_targeted_burst.nim", "tests/test_rate_suite.nim"],
      "Add burst_policy_dep.nim"
    )
    s1.baseCommit = baseCommit1
    s1.taskConfig.mandate.baseCommit = baseCommit1
    s1.taskConfig.mandate.readableFiles.add("src/burst_policy_dep.nim")
    s1.taskConfig.experienceDir = expDir

    let prov1 = NaiveCodeProvider(options: defaultGenerationOptions(), forceWrong: true)
    let a1 = newCodeZeroAgent(s1.taskConfig, provider = prov1)
    discard waitFor runCodeZero(a1, s1.taskConfig)
    closeCodeZeroAgent(a1)

    # 2a. Validation command modified (files unchanged!) -> must be OBSOLETE_REVALIDATE
    block:
      var cfgCmd = cloneSessionConfig(s1, base, "cmd_changed", experienceDir = expDir)
      prepareSessionWorktree(cfgCmd)
      # Modify the validation command specification (e.g. expectedFailureMarker / compiler flag)
      cfgCmd.mandate.approvedCommands[0].expectedFailureMarker = "CHANGED_VALIDATION_MARKER_V2"
      cfgCmd.mandate.approvedCommands[0].args.add("-d:strictRateCheck")

      let policyCmd = newCodeZeroPolicy(
        useLlmForProposal = true,
        mandate = cfgCmd.mandate,
        experienceDir = expDir
      )
      let reqCmd = buildCodeZeroProposalContext(policyCmd, makeProposalView(cfgCmd, 0))
      let builtCmd = assembleDecisionContext(reqCmd, nil, nil)
      check builtCmd.ok
      let promptCmd = userPromptText(builtCmd.messages)
      check "[EXPERIENCE CARD STATUS: OBSOLETE_REVALIDATE" in promptCmd
      check "[EXPERIENCE CARD STATUS: APPLICABLE" notin promptCmd

    # 2b. Dependency file (`src/burst_policy_dep.nim`) modified -> must be OBSOLETE_REVALIDATE
    block:
      writeFile(s1.repoPath / "src" / "burst_policy_dep.nim", "const BURST_DEP_VERSION* = 2\n")
      let baseCommit2 = runDeterministicGitCommit(
        s1.repoPath,
        @["src/burst_policy_dep.nim"],
        "Modify dependency burst_policy_dep.nim"
      )
      var cfgDep = cloneSessionConfig(s1, base, "dep_changed", experienceDir = expDir)
      cfgDep.mandate.baseCommit = baseCommit2
      let provDep = NaiveCodeProvider(options: defaultGenerationOptions())
      let agentDep = newCodeZeroAgent(cfgDep, provider = provDep)
      let outDep = waitFor runCodeZero(agentDep, cfgDep)
      check outDep.taskResult.status == tosCompleted and outDep.deliveryReport.isSome
      check freshCloneVerified(s1.repoPath, baseCommit2, cfgDep.mandate.runDir, base / "clone_dep", cfgDep.mandate, outDep.deliveryReport.get())
      closeCodeZeroAgent(agentDep)
      check "[EXPERIENCE CARD STATUS: OBSOLETE_REVALIDATE" in provDep.firstPrompt
      check "[EXPERIENCE CARD STATUS: APPLICABLE" notin provDep.firstPrompt

  test "3. Relevant change between two decisions of the SAME session re-evaluates card as OBSOLETE_REVALIDATE":
    let base = getTempDir() / ("lot2_in_session_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)
    let expDir = base / "experience"

    var s1 = createCodeZeroCampaignCase(
      rootDir = base / "s1", kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 1,
      sessionId = "cz_lot2_insess_s1"
    )
    s1.taskConfig.experienceDir = expDir
    let prov1 = NaiveCodeProvider(options: defaultGenerationOptions(), forceWrong: true)
    let a1 = newCodeZeroAgent(s1.taskConfig, provider = prov1)
    discard waitFor runCodeZero(a1, s1.taskConfig)
    closeCodeZeroAgent(a1)

    # Session 2: single CodeZeroPolicy instance across two decisions in the same session
    var cfg2 = cloneSessionConfig(s1, base, "same_session", experienceDir = expDir)
    prepareSessionWorktree(cfg2)
    let policy2 = newCodeZeroPolicy(
      useLlmForProposal = true,
      mandate = cfg2.mandate,
      experienceDir = expDir
    )
    # Decision 1 in Session 2: files and commands unchanged -> APPLICABLE
    let req1 = buildCodeZeroProposalContext(policy2, makeProposalView(cfg2, 0))
    let built1 = assembleDecisionContext(req1, nil, nil)
    check built1.ok
    let prompt1 = userPromptText(built1.messages)
    check "[EXPERIENCE CARD STATUS: APPLICABLE" in prompt1
    check "[EXPERIENCE CARD STATUS: OBSOLETE_REVALIDATE" notin prompt1

    # Between Decision 1 and Decision 2 of the SAME session (same `policy2` object!):
    # 1) Touch `tests/test_targeted_burst.nim` in the worktree (simulating a relevant dependency/file update)
    let targetedPath = cfg2.mandate.worktreePath / "tests" / "test_targeted_burst.nim"
    let origTargeted = readFile(targetedPath)
    writeFile(targetedPath, "# updated between decision 1 and decision 2\n" & origTargeted)

    # Decision 2 in Session 2 on the SAME `policy2`: must NOT freeze cached APPLICABLE status!
    let req2 = buildCodeZeroProposalContext(policy2, makeProposalView(cfg2, 1))
    let built2 = assembleDecisionContext(req2, nil, nil)
    check built2.ok
    let prompt2 = userPromptText(built2.messages)
    check "[EXPERIENCE CARD STATUS: OBSOLETE_REVALIDATE" in prompt2
    check "[EXPERIENCE CARD STATUS: APPLICABLE" notin prompt2

    # Restore file, then change validation command between Decision 2 and Decision 3 on the SAME `policy2`:
    writeFile(targetedPath, origTargeted)
    policy2.mandate.approvedCommands[0].expectedFailureMarker = "UPDATED_MARKER_IN_SESSION"
    let req3 = buildCodeZeroProposalContext(policy2, makeProposalView(cfg2, 2))
    let built3 = assembleDecisionContext(req3, nil, nil)
    check built3.ok
    let prompt3 = userPromptText(built3.messages)
    check "[EXPERIENCE CARD STATUS: OBSOLETE_REVALIDATE" in prompt3
    check "[EXPERIENCE CARD STATUS: APPLICABLE" notin prompt3

  test "4. Two sessions of the SAME repository with DIFFERENT mandates leak zero out-of-mandate content or references":
    let base = getTempDir() / ("lot2_mandate_isolation_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)
    let expDir = base / "experience"

    var s1 = createCodeZeroCampaignCase(
      rootDir = base / "s1", kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 1,
      sessionId = "cz_lot2_mandate_s1"
    )
    # Add a restricted module `src/secret_billing_audit.nim` to the same repository
    writeFile(
      s1.repoPath / "src" / "secret_billing_audit.nim",
      "const SECRET_BILLING_TOKEN* = \"CONFIDENTIAL_LEDGER_KEY_99\"\n"
    )
    let baseCommit = runDeterministicGitCommit(
      s1.repoPath,
      @["src/rate_limiter.nim", "src/secret_billing_audit.nim", "tests/test_targeted_burst.nim", "tests/test_rate_suite.nim"],
      "Add secret_billing_audit.nim to repo"
    )
    s1.baseCommit = baseCommit
    s1.taskConfig.mandate.baseCommit = baseCommit
    # Session 1 is authorized to read `src/secret_billing_audit.nim`
    s1.taskConfig.mandate.readableFiles.add("src/secret_billing_audit.nim")
    s1.taskConfig.experienceDir = expDir

    let prov1 = NaiveCodeProvider(options: defaultGenerationOptions(), forceWrong: true)
    let a1 = newCodeZeroAgent(s1.taskConfig, provider = prov1)
    discard waitFor runCodeZero(a1, s1.taskConfig)
    closeCodeZeroAgent(a1)

    # Also record a card in the same repo's ExperienceStore whose attemptSummary / symptom
    # references `src/secret_billing_audit.nim`, plus a malformed card with empty `files`
    let repoId = experienceRepoId(resolveCanonicalGitCommonDir(s1.repoPath))
    block:
      let es = openExperienceStore(expDir, repoId)
      defer: es.closeExperienceStore()
      let unverifiedCard = ExperienceCard(
        cardId: "xp_unverified_sources",
        repoId: repoId,
        baseCommit: baseCommit,
        sessionId: "s_unverified",
        symptom: "RATE_LIMIT_BOUNDARY_DEFECT in unknown file",
        errorSignals: @["RATE_LIMIT_BOUNDARY_DEFECT"],
        files: @[], # empty files -> sources cannot be reliably established!
        attemptSummary: "- old\n+ new",
        attemptSha256: "sha_unverified",
        result: "FAILED validation",
        testedFingerprint: "fp_unverified",
        createdAtMs: 2
      )
      discard es.recordExperienceCard(unverifiedCard)

    # Session 2 runs on the SAME repository (`s1.repoPath`), SAME `baseCommit`, SAME `experienceDir`,
    # but its mandate does NOT authorize `src/secret_billing_audit.nim`!
    var cfgNarrow = cloneSessionConfig(s1, base, "narrow_mandate", experienceDir = expDir)
    cfgNarrow.mandate.modifiableFiles = @["src/rate_limiter.nim"]
    cfgNarrow.mandate.readableFiles = @["tests/test_targeted_burst.nim"]
    cfgNarrow.mandate.readablePrefixes = @[]
    prepareSessionWorktree(cfgNarrow)

    let policyNarrow = newCodeZeroPolicy(
      useLlmForProposal = true,
      mandate = cfgNarrow.mandate,
      experienceDir = expDir
    )
    let reqNarrow = buildCodeZeroProposalContext(policyNarrow, makeProposalView(cfgNarrow, 0))
    let builtNarrow = assembleDecisionContext(reqNarrow, nil, nil)
    check builtNarrow.ok
    let promptNarrow = userPromptText(builtNarrow.messages)

    # Neither the card referencing `src/secret_billing_audit.nim` nor the card with empty `files`
    # may enter Session 2's prompt or manifest!
    check "secret_billing_audit.nim" notin promptNarrow
    check "CONFIDENTIAL_LEDGER_KEY_99" notin promptNarrow
    check "xp_unverified_sources" notin promptNarrow
    check "EXPERIENCE CARD" notin promptNarrow
    for incFrag in builtNarrow.manifest.includedFragments:
      check not incFrag.fragmentId.startsWith("exp:")

    # Also verify readExperienceHandoff filters by recipient mandate paths and rejects unverifiable sources
    block:
      let es = openExperienceStore(expDir, repoId)
      defer: es.closeExperienceStore()
      let bundle = es.exportExperienceHandoff(@[], maxCards = 10)
      let cur = {"src/rate_limiter.nim": "rev1", "tests/test_targeted_burst.nim": "rev2"}.toTable
      when compiles(readExperienceHandoff(bundle, @["experience"], repoId, cur, allowedFiles = @["src/rate_limiter.nim", "tests/test_targeted_burst.nim"])):
        let handoffNarrow = readExperienceHandoff(
          bundle,
          recipientScopes = @["experience"],
          recipientRepoId = repoId,
          currentFiles = cur,
          allowedFiles = @["src/rate_limiter.nim", "tests/test_targeted_burst.nim"],
          allowedPrefixes = @[]
        )
        check handoffNarrow.ok
        check handoffNarrow.cards.len == 0
      else:
        check false # must support recipient mandate path filtering on handoff

  test "5. Cross-session resume (resumeCodeZero) and verification on a fresh checkout":
    let base = getTempDir() / ("lot2_resume_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)
    let expDir = base / "experience"

    # Session 1 records the applicable experience card
    var s1 = createCodeZeroCampaignCase(
      rootDir = base / "s1", kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 1,
      sessionId = "cz_lot2_res_s1"
    )
    s1.taskConfig.experienceDir = expDir
    let prov1 = NaiveCodeProvider(options: defaultGenerationOptions(), forceWrong: true)
    let a1 = newCodeZeroAgent(s1.taskConfig, provider = prov1)
    discard waitFor runCodeZero(a1, s1.taskConfig)
    closeCodeZeroAgent(a1)

    # Session 2 Part 1: runs up to reproduce_defect (`stopAfterStep = "reproduce_defect"`) and suspends
    var cfg2 = cloneSessionConfig(s1, base, "resume_s2", experienceDir = expDir)
    let prov2a = NaiveCodeProvider(options: defaultGenerationOptions())
    let agent2a = newCodeZeroAgent(cfg2, provider = prov2a)
    let out2a = waitFor runCodeZero(agent2a, cfg2, stopAfterStep = "reproduce_defect")
    check out2a.taskResult.status == tosSuspended
    check prov2a.calls == 0
    let cpPath = out2a.checkpointPath
    closeCodeZeroAgent(agent2a)

    # Session 2 Part 2: reopen agent on persisted session, resumeCodeZero ->
    # projects experience card live on resume, proposes right fix on first proposal call, verifies on fresh checkout
    let prov2b = NaiveCodeProvider(options: defaultGenerationOptions())
    let agent2b = newCodeZeroAgent(cfg2, provider = prov2b)
    let out2b = waitFor resumeCodeZero(agent2b, cfg2, checkpointPath = cpPath)
    check out2b.taskResult.status == tosCompleted
    check out2b.deliveryReport.isSome
    check prov2b.calls == 1
    check prov2b.proposals == @["right"]
    check "[EXPERIENCE CARD STATUS: APPLICABLE" in prov2b.firstPrompt
    check "test_rate_suite.nim" notin prov2b.firstPrompt
    check freshCloneVerified(
      s1.repoPath, s1.baseCommit, cfg2.mandate.runDir, base / "clone_resumed",
      cfg2.mandate, out2b.deliveryReport.get()
    )
    closeCodeZeroAgent(agent2b)

  test "6. Prior projected experience card outside current selection is absent; stale revision does not reappear":
    ## Invariant: for a Code Zero decision, only (fragmentId, revision) pairs from cards retained
    ## and re-evaluated under the CURRENT mandate may enter the rendered context or its manifest.
    ## A card projected earlier then dropped from selection must not re-enter via generic search
    ## over the session store once any other experience card keeps the `experience` scope open.
    let base = getTempDir() / ("lot2_projection_isolation_" & $getCurrentProcessId())
    createDir(base)
    defer: removeDir(base)
    let expDir = base / "experience"

    var s1 = createCodeZeroCampaignCase(
      rootDir = base / "s1", kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 1,
      sessionId = "cz_lot2_proj_s1"
    )
    # Extra mandate-authorized readable dependency so we can later DROP it from the mandate
    # and thereby remove one synthetic card from the live selection while keeping another.
    writeFile(s1.repoPath / "src" / "audit_probe.nim", "const AUDIT_PROBE_VERSION* = 1\n")
    let baseCommit = runDeterministicGitCommit(
      s1.repoPath,
      @["src/rate_limiter.nim", "src/audit_probe.nim", "tests/test_targeted_burst.nim", "tests/test_rate_suite.nim"],
      "Add audit_probe.nim"
    )
    s1.baseCommit = baseCommit
    s1.taskConfig.mandate.baseCommit = baseCommit
    s1.taskConfig.mandate.readableFiles.add("src/audit_probe.nim")
    s1.taskConfig.experienceDir = expDir

    var cfg = cloneSessionConfig(s1, base, "proj_isolation", experienceDir = expDir)
    cfg.mandate.readableFiles.add("src/audit_probe.nim")
    prepareSessionWorktree(cfg)

    let repoId = experienceRepoId(resolveCanonicalGitCommonDir(cfg.mandate.repoPath))
    let revLimiter = sha256Hex(readFile(cfg.mandate.worktreePath / "src" / "rate_limiter.nim"))[0 ..< 16]
    let revProbe = sha256Hex(readFile(cfg.mandate.worktreePath / "src" / "audit_probe.nim"))[0 ..< 16]
    let marker = "RATE_LIMIT_BOUNDARY_DEFECT"
    let cardPrevId = "xp_proj_prev_card"
    let cardCurrId = "xp_proj_curr_card"

    block:
      let es = openExperienceStore(expDir, repoId)
      defer: es.closeExperienceStore()
      discard es.recordExperienceCard(ExperienceCard(
        cardId: cardPrevId,
        repoId: repoId,
        baseCommit: baseCommit,
        sessionId: "synthetic_prev",
        symptom: marker & " previously projected card",
        errorSignals: @[marker],
        files: @[
          CardFileRef(path: "src/rate_limiter.nim", revision: revLimiter),
          CardFileRef(path: "src/audit_probe.nim", revision: revProbe)
        ],
        attemptSummary: "--- a/src/rate_limiter.nim\n+++ b/src/rate_limiter.nim\n-  if tokensAvailable > cost:\n+  if tokensAvailable >= cost:\n",
        attemptSha256: "sha_proj_prev",
        result: "FAILED validation (synthetic prev)",
        testedFingerprint: "fp_proj_prev",
        createdAtMs: 10
      ))
      discard es.recordExperienceCard(ExperienceCard(
        cardId: cardCurrId,
        repoId: repoId,
        baseCommit: baseCommit,
        sessionId: "synthetic_curr",
        symptom: marker & " currently retained card",
        errorSignals: @[marker],
        files: @[
          CardFileRef(path: "src/rate_limiter.nim", revision: revLimiter)
        ],
        attemptSummary: "--- a/src/rate_limiter.nim\n+++ b/src/rate_limiter.nim\n-  return (false, tokensAvailable)\n+  return (true, tokensAvailable - cost)\n",
        attemptSha256: "sha_proj_curr",
        result: "FAILED validation (synthetic curr)",
        testedFingerprint: "fp_proj_curr",
        createdAtMs: 11
      ))

    let policy = newCodeZeroPolicy(
      useLlmForProposal = true,
      mandate = cfg.mandate,
      experienceDir = expDir
    )

    # Decision 1: both cards authorized -> both projected into session store + context
    let req1 = buildCodeZeroProposalContext(policy, makeProposalView(cfg, 0))
    let built1 = assembleDecisionContext(req1, nil, nil)
    check built1.ok
    let prompt1 = userPromptText(built1.messages)
    check cardPrevId in prompt1
    check cardCurrId in prompt1
    var prevRevAtD1 = ""
    var currRevAtD1 = ""
    for inc in built1.manifest.includedFragments:
      if inc.fragmentId == "exp:" & cardPrevId:
        prevRevAtD1 = inc.revision
      elif inc.fragmentId == "exp:" & cardCurrId:
        currRevAtD1 = inc.revision
    check prevRevAtD1.len > 0
    check currRevAtD1.len > 0

    # Decision 2 on the SAME policy/session store: drop audit_probe from the mandate so the
    # previously projected card leaves the live selection while the current card remains.
    cfg.mandate.readableFiles = @["tests/test_targeted_burst.nim"]
    policy.mandate = cfg.mandate
    let req2 = buildCodeZeroProposalContext(policy, makeProposalView(cfg, 1))
    let built2 = assembleDecisionContext(req2, nil, nil)
    check built2.ok
    let prompt2 = userPromptText(built2.messages)
    check cardCurrId in prompt2
    check cardPrevId notin prompt2
    check ("exp:" & cardPrevId) notin prompt2
    var sawCurrInManifest = false
    for inc in built2.manifest.includedFragments:
      check inc.fragmentId != "exp:" & cardPrevId
      if inc.fragmentId == "exp:" & cardCurrId:
        sawCurrInManifest = true
    check sawCurrInManifest
    for o in built2.manifest.omittedFragments:
      # A previously projected card must not be re-admitted under a search/match reason.
      if o.fragmentId == "exp:" & cardPrevId:
        check not o.omissionReason.startsWith("search:")

    # Decision 3: mutate a file dependency so the retained card is re-evaluated live as
    # OBSOLETE_REVALIDATE with a new rendered revision; the prior revision must not reappear.
    let limiterPath = cfg.mandate.worktreePath / "src" / "rate_limiter.nim"
    let origLimiter = readFile(limiterPath)
    writeFile(limiterPath, "# touched between decision 2 and 3\n" & origLimiter)
    let req3 = buildCodeZeroProposalContext(policy, makeProposalView(cfg, 2))
    let built3 = assembleDecisionContext(req3, nil, nil)
    check built3.ok
    let prompt3 = userPromptText(built3.messages)
    check cardCurrId in prompt3
    check "[EXPERIENCE CARD STATUS: OBSOLETE_REVALIDATE" in prompt3
    check cardPrevId notin prompt3
    var currRevAtD3 = ""
    for inc in built3.manifest.includedFragments:
      check inc.fragmentId != "exp:" & cardPrevId
      if inc.fragmentId == "exp:" & cardCurrId:
        currRevAtD3 = inc.revision
        check inc.revision != currRevAtD1
    check currRevAtD3.len > 0
    check currRevAtD3 != currRevAtD1
    # Prior rendered revision of the retained card must be absent from the included manifest.
    for inc in built3.manifest.includedFragments:
      if inc.fragmentId == "exp:" & cardCurrId:
        check inc.revision == currRevAtD3
      check not (inc.fragmentId == "exp:" & cardCurrId and inc.revision == currRevAtD1)
