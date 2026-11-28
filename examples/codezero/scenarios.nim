## nimagent - Context Lab: Code Zero scenarios (reuse an experience across sessions)
## ==============================================================================
## Real `runCodeZero` runs (real worktrees, real compiler/tests, simulated provider):
##   session 1  a patch attempt fails the tests; the runtime records ONE flat experience card
##              derived from the verified red trial (never from a hypothesis);
##   session 2  same repository, NEW session / worktree / run directory, symptom worded differently.
## Variants for session 2: A = no experience (current SDK), C = flat cards (`experienceDir`).
## The simulated agent is deterministic and decides ONLY from what is visible in the real request:
## it repeats the naive fix unless the request shows (a) an APPLICABLE card documenting that very
## trial, or (b) an in-session rejected-patch history. Success is checked independently by
## re-applying the delivered diff on a fresh checkout of the base commit.

import std/[json, os, strutils]
import nimagent/utils/async_compat
import nimagent/messages
import nimagent/providers/base
import ./application
import nimagent/core/task_runtime
import nimagent/lab/context_lab

const
  CzWrongFix = """{"name":"recordPatchProposal","arguments":{"declaredFiles":["src/rate_limiter.nim"],"rationale":"Return success on the fallback path.","edits":[{"filePath":"src/rate_limiter.nim","oldText":"  return (false, tokensAvailable)","newText":"  return (true, tokensAvailable - cost)"}]}}"""
  CzRightFix = """{"name":"recordPatchProposal","arguments":{"declaredFiles":["src/rate_limiter.nim"],"rationale":"Allow exact-cost burst requests by changing > to >= in allowBurstRequest.","edits":[{"filePath":"src/rate_limiter.nim","oldText":"  if tokensAvailable > cost:\n    return (true, tokensAvailable - cost)","newText":"  if tokensAvailable >= cost:\n    return (true, tokensAvailable - cost)"}]}}"""

type
  NaiveCodeProvider* = ref object of LLMProvider
    forceWrong*: bool
    calls*: int
    proposals*: seq[string]       ## "wrong" | "right"
    promptChars*: seq[int]        ## per call: chars of all messages (-> estimated tokens)
    envelopeChars*: seq[int]
    firstPrompt*: string

method getMaxContextTokens*(p: NaiveCodeProvider): Future[int] {.async.} =
  return 8192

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
  p.promptChars.add(all.len + (if toolsSchema != nil: ($toolsSchema).len else: 0))
  p.envelopeChars.add(envelopeTokenEstimate(user) * 4)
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

type SessionTwoKind* = enum
  s2Applicable = "applicable"          ## same base commit: card must be APPLICABLE
  s2ObsoleteSource = "obsolete_source" ## a file the verdict depends on changed (new base commit)

proc sessionTwo(
  s1: CodeZeroCampaignCaseSetup,
  root: string,
  tag: string,
  kind: SessionTwoKind,
  withExperience: bool,
  experienceDir: string,
  budget: LabBudget
): LabRow =
  var cfg = s1.taskConfig
  let rootS2 = root / ("s2_" & tag)
  createDir(rootS2)
  cfg.sessionId = "cz_exp_s2_" & tag
  cfg.mandate.worktreePath = rootS2 / "worktree"
  cfg.mandate.buildRootPath = rootS2 / "build"
  cfg.mandate.runDir = rootS2 / "run"
  createDir(cfg.mandate.buildRootPath)
  createDir(cfg.mandate.runDir)
  cfg.mandate.approvedCommands = rederiveCommands(
    s1.taskConfig.mandate.approvedCommands, s1.buildRootPath, cfg.mandate.buildRootPath)
  cfg.diagnosticJsonlPath = cfg.mandate.runDir / "logs" / "journal.jsonl"
  cfg.maxPatchAttempts = 2
  cfg.maxContextTokens = budgetTokens(budget)
  cfg.experienceDir = if withExperience: experienceDir else: ""
  # The symptom is formulated differently from session 1.
  cfg.mandate.goal = "A burst request whose cost equals the tokens currently available is refused although it should be accepted."
  var baseCommit = s1.baseCommit
  var stalePresented = 0
  if kind == s2ObsoleteSource:
    let f = s1.repoPath / "src" / "rate_limiter.nim"
    writeFile(f, "# touched between sessions\n" & readFile(f))
    baseCommit = runDeterministicGitCommit(s1.repoPath, @["src/rate_limiter.nim"], "touch rate_limiter between sessions")
    cfg.mandate.baseCommit = baseCommit
  let prov = NaiveCodeProvider(options: defaultGenerationOptions())
  let agent = newCodeZeroAgent(cfg, provider = prov)
  let outcome = waitFor runCodeZero(agent, cfg)
  let st = outcome.taskResult.state
  var verified = false
  if outcome.taskResult.status == tosCompleted and outcome.deliveryReport.isSome:
    verified = freshCloneVerified(
      s1.repoPath, baseCommit, cfg.mandate.runDir, rootS2 / "independent_clone",
      cfg.mandate, outcome.deliveryReport.get())
  closeCodeZeroAgent(agent)

  var row = LabRow(
    scenario: "codezero_cross_session_" & $kind,
    variant: if withExperience: $lvC else: $lvA,
    budget: $budget, usableBudgetTokens: budgetTokens(budget) - 768
  )
  var totalChars = 0
  var envChars = 0
  for c in prov.promptChars: totalChars += c
  for c in prov.envelopeChars: envChars += c
  var maxChars = 0
  for c in prov.promptChars:
    if c > maxChars: maxChars = c
  row.estimatedPromptTokens = maxChars div 4      # largest single request (budget-relevant)
  row.envelopeTokens = (if prov.envelopeChars.len > 0: prov.envelopeChars[^1] div 4 else: 0)
  var wrong = 0
  for p in prov.proposals:
    if p == "wrong": inc wrong
  row.redundantTrials = wrong    # the naive fix is already documented as failed by session 1
  row.verdictOk = verified
  row.verdict = (if verified: "verified_fix" else: $outcome.taskResult.status)
  let cardApplicable = "[EXPERIENCE CARD STATUS: APPLICABLE" in prov.firstPrompt
  let cardObsolete = "[EXPERIENCE CARD STATUS: OBSOLETE_REVALIDATE" in prov.firstPrompt
  row.proofVisible = cardApplicable or cardObsolete
  if kind == s2ObsoleteSource and cardApplicable:
    stalePresented = 1        # a card whose conditions no longer hold shown as applicable
  row.stalePresentedAsCurrent = stalePresented
  row.blocks = parseVisibleBlocks(prov.firstPrompt).len
  row.explicitInsufficiency = cardObsolete
  row.note = "calls=" & $prov.calls & " proposals=" & prov.proposals.join(",") &
    " cardShown=" & (if cardApplicable: "APPLICABLE" elif cardObsolete: "OBSOLETE_REVALIDATE" else: "none") &
    " attempts=" & $st.budget.inferenceAttempts & " totalEstTokensAllCalls=" & $(totalChars div 4)
  row.readCalls = prov.calls
  row

proc runCodeZeroCrossSession*(baseDir: string): seq[LabRow] =
  for budget in [lbNormal, lbTight]:
    let root = baseDir / ("cz_" & $budget)
    createDir(root)
    let expDir = root / "experience"
    # Session 1: the naive fix fails the tests; the runtime records the card.
    var s1 = createCodeZeroCampaignCase(
      rootDir = root / "s1", kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
      enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 1,
      sessionId = "cz_exp_s1"
    )
    s1.taskConfig.experienceDir = expDir
    s1.taskConfig.maxContextTokens = budgetTokens(budget)
    let prov1 = NaiveCodeProvider(options: defaultGenerationOptions(), forceWrong: true)
    let a1 = newCodeZeroAgent(s1.taskConfig, provider = prov1)
    let out1 = waitFor runCodeZero(a1, s1.taskConfig)
    closeCodeZeroAgent(a1)
    discard out1
    # Session 2 (same repository, new session/worktree/run dir, other wording).
    result.add(sessionTwo(s1, root, "A", s2Applicable, false, expDir, budget))
    result.add(sessionTwo(s1, root, "C", s2Applicable, true, expDir, budget))
    # A file the verdict depends on changes between sessions (new base commit).
    result.add(sessionTwo(s1, root, "Cobs", s2ObsoleteSource, true, expDir, budget))

proc runCodeZeroForeignRepo*(baseDir: string): seq[LabRow] =
  ## Control: cards of ANOTHER repository must never appear in this repository's context.
  let root = baseDir / "cz_foreign"
  createDir(root)
  let expDir = root / "experience"
  var s1 = createCodeZeroCampaignCase(
    rootDir = root / "s1", kind = czcDirectDiagnostic, promptMode = czpmUnifiedContextV1,
    enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 1,
    sessionId = "cz_exp_f1")
  s1.taskConfig.experienceDir = expDir
  let p1 = NaiveCodeProvider(options: defaultGenerationOptions(), forceWrong: true)
  let a1 = newCodeZeroAgent(s1.taskConfig, provider = p1)
  discard waitFor runCodeZero(a1, s1.taskConfig)
  closeCodeZeroAgent(a1)
  var other = createCodeZeroCampaignCase(
    rootDir = root / "other", kind = czcMultiFileExplore, promptMode = czpmUnifiedContextV1,
    enableInvestigationLoop = true, enableRevisionLoop = true, maxPatchAttempts = 1,
    sessionId = "cz_exp_f2")
  other.taskConfig.experienceDir = expDir
  let p2 = NaiveCodeProvider(options: defaultGenerationOptions(), forceWrong: true)
  let a2 = newCodeZeroAgent(other.taskConfig, provider = p2)
  discard waitFor runCodeZero(a2, other.taskConfig)
  closeCodeZeroAgent(a2)
  var row = LabRow(scenario: "codezero_foreign_repo_control", variant: $lvC, budget: $lbNormal)
  row.leaks = (if "EXPERIENCE CARD" in p2.firstPrompt: 1 else: 0)
  row.verdictOk = row.leaks == 0
  row.verdict = "no_foreign_card_visible"
  row.note = "calls=" & $p2.calls
  @[row]
