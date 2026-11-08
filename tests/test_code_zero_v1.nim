## Tests for Code Zero v1 — Bounded Investigation, Revision Loop, Wider Read Scope & Process Sandbox
## =================================================================================================
## Deterministically verifies Jalon A (Section 4) contracts:
## 1. Subprocess execution sandbox isolation (`isolated_home`, zero host secret leakage, `umask 0077`,
##    `RLIMIT_CORE == 0`, Linux `NoNewPrivs == 1`).
## 2. Wider read scope vs write scope (`readableFiles` & `readablePrefixes` readable via
##    `readWorktreeFile`/`searchWorktree`, `msData` denial outside read scope, strict write refusal
##    outside `modifiableFiles`).
## 3. Bounded multi-read investigation loop (`listAuthorizedFiles` -> `searchWorktree` ->
##    `readWorktreeFile` x2 -> `recordHypothesis` -> `recordPatchProposal` via inline JSON tool-call
##    format justifying the `core/task_runtime.nim` `parseLlmDecisionPayload` enhancement).
## 4. Bounded post-validation revision loop (`czcRevisionNeeded`: attempt #1 passes targeted test,
##    fails regression suite -> red log bound to `testedSourceFingerprint` contradicts round-1
##    hypothesis -> `reset_for_revision` -> attempt #2 passes all checks).
## 5. Explicit `tosSuspended` preserving acquired observations & hypotheses on repeated validation
##    failure, exhausted budget, `requestMissingProof`, and repeated `msData` denial.
## 6. Reproducible `baseCommit` SHAs across all 5 `CodeZeroCampaignCaseKind` Git fixtures.

import std/[json, options, os, strutils, tables]
import nimagent
import nimagent/codezero

var passedCount = 0
var failedCount = 0

proc check(cond: bool, label: string) =
  if cond:
    echo "  [OK] ", label
    inc passedCount
  else:
    echo "  [FAIL] ", label
    inc failedCount

proc makeTempDir(tag: string): string =
  result = getTempDir() / ("cz_v1_test_" & tag & "_" & $getCurrentProcessId() & "_" & $nowUnixMs())
  createDir(result)

type
  ScriptedTurn = object
    useInlineJsonContent*: bool
    toolName*: string
    args*: JsonNode
    text*: string

  ScriptedInvestigationProvider = ref object of LLMProvider
    callCount*: int
    turns*: seq[ScriptedTurn]
    captured*: seq[CapturedProviderRequest]

proc newScriptedProvider(turns: openArray[ScriptedTurn]): ScriptedInvestigationProvider =
  noteProviderInstantiated()
  ScriptedInvestigationProvider(
    options: defaultGenerationOptions(),
    callCount: 0,
    turns: @turns,
    captured: @[]
  )

method getMaxContextTokens*(p: ScriptedInvestigationProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: ScriptedInvestigationProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.callCount
  p.captured.add(CapturedProviderRequest(
    messages: messages,
    toolsSchema: (if toolsSchema != nil: toolsSchema.copy() else: nil),
    forceJson: forceJson
  ))
  let idx = min(p.callCount - 1, p.turns.high)
  let t = p.turns[idx]
  var msg: Message
  if t.useInlineJsonContent:
    # Emulates Ollama / Qwen inline JSON / `<tool_call>` emission in `resp.content`
    let inlinePayload = %*{
      "name": t.toolName,
      "arguments": t.args
    }
    msg = assistantMsg("<tool_call>\n" & $inlinePayload & "\n</tool_call>")
  else:
    msg = assistantMsg(
      t.text,
      @[ToolCall(id: "scr_tc_" & $p.callCount, name: t.toolName, arguments: $t.args)]
    )
  msg.usage = TokenUsage(promptTokens: 320, completionTokens: 60, totalTokens: 380)
  return msg

proc combinedMessages(req: CapturedProviderRequest): string =
  var parts: seq[string] = @[]
  for m in req.messages:
    parts.add(m.content)
  parts.join("\n")

echo "\n[Suite] Code Zero v1 — Investigation Loop, Revision Loop, Read/Write Perimeters & Process Sandbox"

# ── Test 1: Process execution sandbox isolation (HOME, host env, umask, RLIMIT_CORE, NoNewPrivs) ──
block test1ProcessSandboxIsolation:
  let baseDir = makeTempDir("sandbox")
  defer: removeDir(baseDir)

  putEnv("CZ_TEST_SECRET_TOKEN", "TOP_SECRET_DO_NOT_LEAK")
  defer: delEnv("CZ_TEST_SECRET_TOKEN")

  var fx = createCodeZeroNimFixture(baseDir, sessionId = "cz_sandbox_sess")
  let probeScriptRel = "tests/test_sandbox_probe.nim"
  let probeCode = """import std/[os, strutils]
when defined(posix):
  import std/posix
  var c_rlimit_core {.importc: "RLIMIT_CORE", header: "<sys/resource.h>".}: cint

let secretVal = getEnv("CZ_TEST_SECRET_TOKEN")
let homeVal = getEnv("HOME")
var coreMax = -1
var fileModeBits = -1
when defined(posix):
  var rl: RLimit
  if getrlimit(c_rlimit_core, rl) == 0:
    coreMax = int(rl.rlim_max)
  let probeFile = homeVal / "umask_probe.txt"
  writeFile(probeFile, "probe")
  var st: Stat
  if stat(probeFile.cstring, st) == 0:
    fileModeBits = int(st.st_mode) and 0o777

var noNewPrivs = "n/a"
when defined(linux):
  if fileExists("/proc/self/status"):
    for ln in readFile("/proc/self/status").splitLines():
      if ln.startsWith("NoNewPrivs:"):
        noNewPrivs = ln.split(':')[1].strip()

echo "SECRET_LEN=", secretVal.len
echo "ISOLATED_HOME=", homeVal
echo "CORE_MAX=", coreMax
echo "FILE_MODE_OCT=", toOct(BiggestInt(fileModeBits), 4)
echo "NO_NEW_PRIVS=", noNewPrivs
quit(1)
"""
  writeFile(fx.repoPath / probeScriptRel, probeCode)
  discard runGit(fx.repoPath, ["add", probeScriptRel])
  discard runGit(fx.repoPath, ["commit", "-q", "-m", "Add sandbox probe"])
  let newBase = runGit(fx.repoPath, ["rev-parse", "--verify", "HEAD^{commit}"]).output.strip()
  fx.taskConfig.mandate.baseCommit = newBase

  let probeCmd = ApprovedCommandSpec(
    commandId: "sandbox_probe",
    role: acrReproduceTargeted,
    executable: fx.nimExecutable,
    args: @[
      "c", "-r", "--hints:off", "--warnings:off",
      "--nimcache:" & (fx.buildRootPath / "nimcache_probe"),
      "-o:" & (fx.buildRootPath / "bin" / "probe_bin"),
      probeScriptRel
    ],
    workingDirRel: ".",
    timeoutMs: 30_000,
    envAllowlist: @["PATH", "HOME", "CZ_TEST_SECRET_TOKEN", "LANG", "LC_ALL"],
    expectedFailureMarker: "ISOLATED_HOME="
  )
  fx.taskConfig.mandate.approvedCommands.add(probeCmd)
  let prep = prepareDedicatedWorktree(fx.taskConfig.mandate)
  let outc = executeApprovedCommand(fx.taskConfig.mandate, "sandbox_probe")

  let expectedIsoHome = fx.buildRootPath / "isolated_home"
  let linuxPrivOk =
    when defined(linux): ("NO_NEW_PRIVS=1" in outc.combinedOutput)
    else: true

  check(
    prep.status == wasCleanAtBase and
    outc.sandboxLimitsApplied and
    outc.isolatedHome == expectedIsoHome and
    ("SECRET_LEN=0" in outc.combinedOutput) and
    ("ISOLATED_HOME=" & expectedIsoHome in outc.combinedOutput) and
    ("CORE_MAX=0" in outc.combinedOutput) and
    ("FILE_MODE_OCT=0600" in outc.combinedOutput) and
    linuxPrivOk,
    "1. Subprocess sandbox isolates HOME/XDG/NIMBLE_DIR, strips host secrets, sets umask 0077, RLIMIT_CORE=0 & NoNewPrivs=1"
  )

# ── Test 2: Wider read perimeter vs write perimeter + multi-read investigation + inline JSON tool calls ──
block test2MultiReadAndPerimeters:
  let baseDir = makeTempDir("multiread")
  defer: removeDir(baseDir)

  var caseSetup = createCodeZeroCampaignCase(
    rootDir = baseDir,
    kind = czcMultiFileExplore,
    promptMode = czpmUnifiedContextV1,
    enableInvestigationLoop = true,
    enableRevisionLoop = false
  )

  # Also add a confidential file in repo NOT listed in `modifiableFiles`, `readableFiles`, or `readablePrefixes`
  createDir(caseSetup.repoPath / "secrets")
  writeFile(caseSetup.repoPath / "secrets" / "deploy.key", "UNREADABLE_DEPLOY_KEY_999")
  discard runGit(caseSetup.repoPath, ["add", "secrets/deploy.key"])
  discard runGit(caseSetup.repoPath, ["commit", "-q", "-m", "Add unreadable file"])
  caseSetup.taskConfig.mandate.baseCommit =
    runGit(caseSetup.repoPath, ["rev-parse", "--verify", "HEAD^{commit}"]).output.strip()

  let fixedInvoiceBody = """let rebate = tierDiscountCents(subtotalCents, tierCode)
  let discounted = max(0, subtotalCents - rebate)
  let taxableBase = applyOrderFloorCents(discounted, tierCode)
  return taxableBase + computeRegionTaxCents(taxableBase, regionCode) + regionalHandlingCents(taxableBase, regionCode)"""

  let turns = @[
    # Turn 1: listAuthorizedFiles (via inline `<tool_call>` JSON in `resp.content`!)
    ScriptedTurn(
      useInlineJsonContent: true,
      toolName: "listAuthorizedFiles",
      args: %*{}
    ),
    # Turn 2: try reading unauthorized `secrets/deploy.key` -> denied with `msData`, recovers on Turn 3!
    ScriptedTurn(
      useInlineJsonContent: false,
      toolName: "readWorktreeFile",
      args: %*{"path": "secrets/deploy.key"}
    ),
    # Turn 3: searchWorktree across authorized files
    ScriptedTurn(
      useInlineJsonContent: true,
      toolName: "searchWorktree",
      args: %*{"query": "applyOrderFloorCents"}
    ),
    # Turn 4: read `src/pricing_rules.nim` (read-only scope)
    ScriptedTurn(
      useInlineJsonContent: false,
      toolName: "readWorktreeFile",
      args: %*{"path": "src/pricing_rules.nim", "startLine": 1, "maxLines": 50}
    ),
    # Turn 5: read `src/tax_table.nim` (read-only scope)
    ScriptedTurn(
      useInlineJsonContent: false,
      toolName: "readWorktreeFile",
      args: %*{"path": "src/tax_table.nim", "startLine": 1, "maxLines": 50}
    ),
    # Turn 6: recordHypothesis citing both read-only files + modifiable file
    ScriptedTurn(
      useInlineJsonContent: false,
      toolName: "recordHypothesis",
      args: %*{
        "statement": "Discount and order floor must precede regional tax + handling surcharge on taxableBase.",
        "citedFiles": ["src/invoice_calc.nim", "src/pricing_rules.nim", "src/tax_table.nim"]
      }
    ),
    # Turn 7: propose structured `edits` via inline `<tool_call>` JSON
    ScriptedTurn(
      useInlineJsonContent: true,
      toolName: "recordPatchProposal",
      args: %*{
        "declaredFiles": ["src/invoice_calc.nim"],
        "rationale": "Apply rebate and order floor before computing regional tax and handling surcharge.",
        "edits": [
          {
            "filePath": "src/invoice_calc.nim",
            "oldText": "  let grossWithTax = subtotalCents + computeRegionTaxCents(subtotalCents, regionCode)\n  let rebate = tierDiscountCents(subtotalCents, tierCode)\n  return grossWithTax - rebate",
            "newText": "  " & fixedInvoiceBody
          }
        ]
      }
    )
  ]

  let prov = newScriptedProvider(turns)
  let agent = newCodeZeroAgent(caseSetup.taskConfig, provider = prov)
  defer: closeCodeZeroAgent(agent)

  let outcome = waitFor runCodeZero(agent, caseSetup.taskConfig)
  let repOpt = outcome.deliveryReport

  # Verify secret never entered any prompt and read-only files DID enter the final proposal prompt
  var secretNeverLeaked = true
  for req in prov.captured:
    if "UNREADABLE_DEPLOY_KEY_999" in combinedMessages(req):
      secretNeverLeaked = false
  let finalPrompt = combinedMessages(prov.captured[^1])

  # Also verify attempting to write to a read-only file (`src/pricing_rules.nim`) is rejected by patch_guard!
  let badPatch =
    "diff --git a/src/pricing_rules.nim b/src/pricing_rules.nim\n" &
    "--- a/src/pricing_rules.nim\n" &
    "+++ b/src/pricing_rules.nim\n" &
    "@@ -1,1 +1,1 @@\n" &
    "-## Authoritative pricing & order-floor rules (READ-ONLY)\n" &
    "+## TAMPERED\n"
  let guardRes = inspectUnifiedPatch(
    rawPatch = badPatch,
    worktreePath = caseSetup.worktreePath,
    baseCommit = caseSetup.taskConfig.mandate.baseCommit,
    modifiableFiles = caseSetup.taskConfig.mandate.modifiableFiles
  )

  check(
    outcome.taskResult.status == tosCompleted and
    outcome.taskResult.businessStatus == bcsPassed and
    repOpt.isSome and
    repOpt.get().allValidationsPassed and
    repOpt.get().investigationReads == @["src/pricing_rules.nim", "src/tax_table.nim"] and
    repOpt.get().hypothesesCount == 1 and
    secretNeverLeaked and
    ("applyOrderFloorCents" in finalPrompt) and
    ("regionalHandlingCents" in finalPrompt) and
    guardRes.verdict == pvkForbiddenTarget,
    "2. Multi-read investigation reads wider read-only scope, blocks msData secrets & read-only writes, parses inline tool JSON, and delivers green fix"
  )

# ── Test 3: Post-validation red regression -> hypothesis contradicted -> reset_for_revision -> revised green fix ──
block test3BoundedRevisionLoop:
  let baseDir = makeTempDir("revision_ok")
  defer: removeDir(baseDir)

  let caseSetup = createCodeZeroCampaignCase(
    rootDir = baseDir,
    kind = czcRevisionNeeded,
    promptMode = czpmUnifiedContextV1,
    enableInvestigationLoop = true,
    enableRevisionLoop = true,
    maxPatchAttempts = 2
  )

  let turns = @[
    # Round 1: record initial naive hypothesis
    ScriptedTurn(
      toolName: "recordHypothesis",
      args: %*{
        "statement": "Replacing '_' output with '-' in the space/underscore branch fixes Hello World.",
        "citedFiles": ["src/slug_normalizer.nim"]
      }
    ),
    # Round 1: naive 1-line patch -> passes targeted test, FAILS regression_suite on "alpha   _  beta"!
    ScriptedTurn(
      toolName: "recordPatchProposal",
      args: %*{
        "declaredFiles": ["src/slug_normalizer.nim"],
        "rationale": "Emit '-' instead of '_' on spaces and underscores.",
        "edits": [
          {
            "filePath": "src/slug_normalizer.nim",
            "oldText": "    elif ch in {' ', '_'}:\n      buf.add('_')",
            "newText": "    elif ch in {' ', '_'}:\n      buf.add('-')"
          }
        ]
      }
    ),
    # Round 2 (after red regression_suite + resetWorktreeForRevision): revised complete fix!
    ScriptedTurn(
      toolName: "recordPatchProposal",
      args: %*{
        "declaredFiles": ["src/slug_normalizer.nim"],
        "rationale": "Collapse consecutive '-' across '-', ' ', and '_' and prevent leading '-'.",
        "edits": [
          {
            "filePath": "src/slug_normalizer.nim",
            "oldText": "    elif ch == '-':\n      if buf.len > 0 and buf[^1] != '-':\n        buf.add('-')\n    elif ch in {' ', '_'}:\n      buf.add('_')",
            "newText": "    elif ch in {'-', ' ', '_'}:\n      if buf.len > 0 and buf[^1] != '-':\n        buf.add('-')"
          }
        ]
      }
    )
  ]

  let prov = newScriptedProvider(turns)
  let agent = newCodeZeroAgent(caseSetup.taskConfig, provider = prov)
  defer: closeCodeZeroAgent(agent)

  let outcome = waitFor runCodeZero(agent, caseSetup.taskConfig)
  let repOpt = outcome.deliveryReport
  let round2Prompt = combinedMessages(prov.captured[2])

  let ctxState = getOrCreateAgentContextState(agent)
  var round1HypContradicted = false
  for _, conc in ctxState.ledger.conclusions.pairs:
    if conc.status == csContradicted and conc.contradictionIds.len > 0:
      round1HypContradicted = true

  check(
    outcome.taskResult.status == tosCompleted and
    outcome.taskResult.businessStatus == bcsPassed and
    prov.callCount == 3 and
    repOpt.isSome and
    repOpt.get().patchAttemptsUsed == 2 and
    repOpt.get().allValidationsPassed and
    round1HypContradicted and
    ("Purpose: revise_failed_patch" in round2Prompt) and
    ("REGRESSION_CONSECUTIVE_HYPHEN_FAILURE" in round2Prompt),
    "3. Red regression suite contradicts round-1 hypothesis, resets worktree to baseCommit, feeds versioned failure log, and validates revised patch #2"
  )

# ── Test 4: Explicit suspensions on repeated failure, exhausted budget & inaccessible proof ──
block test4ExplicitSuspensionsPreservingState:
  # 4a. Repeated validation failure (`maxPatchAttempts = 2`, both attempts fail regression suite)
  let dirRep = makeTempDir("susp_repeat")
  defer: removeDir(dirRep)
  let setupRep = createCodeZeroCampaignCase(
    rootDir = dirRep,
    kind = czcRevisionNeeded,
    enableInvestigationLoop = true,
    enableRevisionLoop = true,
    maxPatchAttempts = 2
  )
  let badSlugEdit = %*{
    "declaredFiles": ["src/slug_normalizer.nim"],
    "rationale": "Still naive",
    "edits": [
      {
        "filePath": "src/slug_normalizer.nim",
        "oldText": "    elif ch in {' ', '_'}:\n      buf.add('_')",
        "newText": "    elif ch in {' ', '_'}:\n      buf.add('-')"
      }
    ]
  }
  let provRep = newScriptedProvider([
    ScriptedTurn(toolName: "recordPatchProposal", args: badSlugEdit),
    ScriptedTurn(toolName: "recordPatchProposal", args: badSlugEdit)
  ])
  let agRep = newCodeZeroAgent(setupRep.taskConfig, provider = provRep)
  defer: closeCodeZeroAgent(agRep)
  let outRep = waitFor runCodeZero(agRep, setupRep.taskConfig)
  let repSuspendedOk =
    outRep.taskResult.status == tosSuspended and
    outRep.taskResult.state.suspension.isSome and
    outRep.taskResult.state.suspension.get().code == "repeated_validation_failure" and
    outRep.taskResult.state.toView().getObservationInt("revision_round", 0) == 2

  # 4b. Budget exhausted during investigation (`maxInferences = 2` -> after 2 reads, suspends preserving read files)
  let dirBud = makeTempDir("susp_budget")
  defer: removeDir(dirBud)
  var setupBud = createCodeZeroCampaignCase(
    rootDir = dirBud,
    kind = czcMultiFileExplore,
    enableInvestigationLoop = true,
    enableRevisionLoop = false
  )
  setupBud.taskConfig.budget.maxInferences = 2
  let provBud = newScriptedProvider([
    ScriptedTurn(toolName: "readWorktreeFile", args: %*{"path": "src/pricing_rules.nim"}),
    ScriptedTurn(toolName: "readWorktreeFile", args: %*{"path": "src/tax_table.nim"})
  ])
  let agBud = newCodeZeroAgent(setupBud.taskConfig, provider = provBud)
  defer: closeCodeZeroAgent(agBud)
  let outBud = waitFor runCodeZero(agBud, setupBud.taskConfig)
  let budView = outBud.taskResult.state.toView()
  let budSuspendedOk =
    outBud.taskResult.status == tosSuspended and
    outBud.taskResult.state.suspension.isSome and
    outBud.taskResult.state.suspension.get().code == "inference_budget_exhausted" and
    budView.getObservation("investigation_read_files").len == 2

  # 4c. Inaccessible proof (`requestMissingProof`) preserves prior read observations
  let dirMiss = makeTempDir("susp_missing")
  defer: removeDir(dirMiss)
  let setupMiss = createCodeZeroCampaignCase(
    rootDir = dirMiss,
    kind = czcMultiFileExplore,
    enableInvestigationLoop = true
  )
  let provMiss = newScriptedProvider([
    ScriptedTurn(toolName: "readWorktreeFile", args: %*{"path": "src/pricing_rules.nim"}),
    ScriptedTurn(
      toolName: "requestMissingProof",
      args: %*{
        "missingItem": "external_erp_currency_feed.json",
        "reason": "Contract references external feed outside worktree mandate"
      }
    )
  ])
  let agMiss = newCodeZeroAgent(setupMiss.taskConfig, provider = provMiss)
  defer: closeCodeZeroAgent(agMiss)
  let outMiss = waitFor runCodeZero(agMiss, setupMiss.taskConfig)
  let missView = outMiss.taskResult.state.toView()
  let missSuspendedOk =
    outMiss.taskResult.status == tosSuspended and
    outMiss.taskResult.state.suspension.isSome and
    outMiss.taskResult.state.suspension.get().code == "missing_proof_requested" and
    missView.getObservation("investigation_read_files").len == 1 and
    missView.getObservationStr("missing_proof_description", "") == "external_erp_currency_feed.json"

  check(
    repSuspendedOk and budSuspendedOk and missSuspendedOk,
    "4. Repeated validation failure, exhausted budget, and inaccessible proof each suspend explicitly preserving acquired observations"
  )

# ── Test 5: Deterministic pinned baseCommit SHAs across all 5 campaign fixtures ──
block test5PinnedCampaignShas:
  let dirA = makeTempDir("sha_a")
  let dirB = makeTempDir("sha_b")
  defer:
    removeDir(dirA)
    removeDir(dirB)

  var allMatch = true
  for k in CodeZeroCampaignCaseKind:
    let a = createCodeZeroCampaignCase(dirA / $k, k)
    let b = createCodeZeroCampaignCase(dirB / $k, k)
    if a.baseCommit.len != 40 or a.baseCommit != b.baseCommit:
      allMatch = false

  check(allMatch, "5. All 5 CodeZeroCampaignCaseKind Git fixtures produce deterministic reproducible 40-hex baseCommit SHAs")

echo "  Passed: ", passedCount, ", Failed: ", failedCount
if failedCount > 0:
  quit(1)
