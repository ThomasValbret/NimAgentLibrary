## tests/test_code_zero.nim - Acceptance, Security & Multi-Process Suite for Code Zero v0
## =====================================================================================
## Covers:
## 0. Isolated SDK `mandateRequired` fail-closed invariant & opt-in module isolation
## 1. Nominal correction + reproduction classification (reproduced / already green / launch failure)
## 2. Forbidden patch, disabled mandate, `set_config` bypass, deceptive model file claims,
##    symlinked path, out-of-profile rename & mode change, and ambiguous diff suspension
## 3. Model outage (503) before proposal & multi-process offline resume after patch application
## 4. DECISIVE TEST: tests pass -> stop before delivery -> authorized file changes -> second OS
##    process resumes WITHOUT model (`--provider=none`) -> invalidates stale proofs -> actually
##    re-executes test commands -> binds report to new diff (both GREEN and RED variants!)
## 5. Out-of-scope divergence (unauthorized file edit / untracked file) & indeterminate crash
##    (`asStartedIndeterminate`) reconciliation vs explicit `tosNeedsReconciliation`

import std/[os, json, strutils, options, asyncdispatch]
import nimagent
import nimagent/codezero
import nimagent/core/execution

var passedTests = 0
var failedTests = 0

template runTest(title: string, body: untyped) =
  try:
    body
    inc passedTests
    echo "  [OK] " & title
  except Exception as e:
    inc failedTests
    echo "  [FAIL] " & title & " -> " & $e.name & ": " & e.msg
    raise

proc makeTempSuiteDir(tag: string): string =
  result = getTempDir() / ("nimagent_codezero_" & tag & "_" & $getCurrentProcessId())
  if dirExists(result):
    removeDir(result)
  createDir(result)

proc readJsonlRecords(path: string): seq[JsonNode] =
  if not fileExists(path):
    return @[]
  for line in readFile(path).splitLines():
    let trimmed = line.strip()
    if trimmed.len > 0:
      result.add(parseJson(trimmed))

proc compileCodeZeroCliBinary(outBinPath: string) =
  let nimBin = resolveNimBinary()
  let repoRoot = currentSourcePath().parentDir().parentDir()
  let cacheDir = parentDir(outBinPath) / "cli_nimcache"
  let res = runSubprocessArgv(
    executable = nimBin,
    args = @[
      "c", "-d:ssl",
      "--hints:off", "--warnings:off",
      "--path:" & (repoRoot / "src"),
      "--nimcache:" & cacheDir,
      "-o:" & outBinPath,
      repoRoot / "examples" / "code_zero_cli.nim"
    ],
    timeoutMs = 60_000
  )
  doAssert not res.launchFailed and not res.timedOut and res.exitCode == 0,
    "Failed to compile code_zero_cli: " & res.output

echo "\n[Suite] Code Zero v0 — Mandated Local Programming Agent & Decisive Offline Re-Validation"

let sharedRoot = makeTempSuiteDir("shared")
let cliBinPath = sharedRoot / "code_zero_cli_bin"
compileCodeZeroCliBinary(cliBinPath)

# ─────────────────────────────────────────────────────────────────────────────
# 0. SDK Isolation Justification (`mandateRequired`) & Opt-In Namespace Check
# ─────────────────────────────────────────────────────────────────────────────

runTest "SDK mandateRequired profile locks security against applyRuntimeConfig and fails closed in dispatchToolCall":
  var toolInvocations = 0
  let reg = newToolRegistry()
  reg.register(Tool(
    name: "writeSample",
    description: "Test side-effecting tool",
    schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard,
    permissions: {tpSafe, tpNoNetwork, tpWriteOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      inc toolInvocations
      return "WRITTEN"
  ))

  let ag = newAgent(name = "MandatedSdkTest", tools = reg, offline = true, security = true)
  ag.mandateRequired = true
  ag.allowedRuntimeConfigs = {cfgSecurity}
  ag.mandateCheck = proc(a: Agent, tName: string, args: JsonNode): MandateCheckResult =
    allowMandate()

  # Attempt to disable security via applyRuntimeConfig even with cfgSecurity unlocked
  ag.applyRuntimeConfig(%*{"security": false, "toolSecurity": {"writeSample": "secNone"}})
  doAssert ag.security == true, "mandateRequired must block disabling global security"
  doAssert ag.getToolSecurity("writeSample") == secStandard, "mandateRequired must block secNone downgrade"

  ag.setToolSecurity("writeSample", secNone)
  doAssert ag.getToolSecurity("writeSample") == secStandard

  var sawConfigRefusal = false
  for ev in ag.journal.events:
    if ev.kind == jekConfigUpdated and ev.attributes != nil and ev.attributes{"refused"}.getBool(false):
      sawConfigRefusal = true
  doAssert sawConfigRefusal, "Expected journaled refusal event when attempting to disable security"

  # Direct RAM mutation disabling `ag.security` or `ag.mandateCheck`: executor MUST fail closed!
  ag.security = false
  let deniedSec = waitFor dispatchToolCall(
    agent = ag,
    tc = ToolCall(id: "tc_1", name: "writeSample", arguments: "{}"),
    userPrompt = "test",
    runId = "run_sdk_1"
  )
  doAssert deniedSec.state == asDenied
  doAssert deniedSec.errorKind == ekSecurity
  doAssert deniedSec.denial.code == "mandate_enforcement_disabled"
  doAssert toolInvocations == 0

  ag.security = true
  ag.mandateCheck = nil
  let deniedNil = waitFor dispatchToolCall(
    agent = ag,
    tc = ToolCall(id: "tc_2", name: "writeSample", arguments: "{}"),
    userPrompt = "test",
    runId = "run_sdk_2"
  )
  doAssert deniedNil.state == asDenied
  doAssert deniedNil.denial.code == "mandate_enforcement_disabled"
  doAssert toolInvocations == 0

runTest "Opt-in module isolation: importing nimagent alone compiles zero codezero C units":
  let isoDir = makeTempSuiteDir("optin_isolation")
  defer: removeDir(isoDir)
  let repoRoot = currentSourcePath().parentDir().parentDir()
  let probeNim = isoDir / "probe_standard_agent.nim"
  writeFile(probeNim, "import nimagent\nlet a = newAgent(offline = true)\ndoAssert a.name.len > 0\n")
  let cacheDir = isoDir / "nimcache"
  let res = runSubprocessArgv(
    executable = resolveNimBinary(),
    args = @[
      "c", "-d:ssl", "--hints:off", "--warnings:off",
      "--path:" & (repoRoot / "src"),
      "--nimcache:" & cacheDir,
      "-o:" & (isoDir / "probe_bin"),
      probeNim
    ],
    timeoutMs = 60_000
  )
  doAssert res.exitCode == 0, "probe_standard_agent failed to compile: " & res.output
  for _, cFile in walkDir(cacheDir):
    let bname = extractFilename(cFile).toLowerAscii()
    doAssert "codezero" notin bname,
      "Non-coding agent unexpectedly compiled Code Zero unit: " & bname

# ─────────────────────────────────────────────────────────────────────────────
# 1. Nominal Correction & Reproduction Classification Variants
# ─────────────────────────────────────────────────────────────────────────────

runTest "Nominal correction: red test -> authorized patch -> green suite -> concordant diff, proofs & journal":
  let dir = makeTempSuiteDir("nominal")
  defer: removeDir(dir)
  let fx = createCodeZeroNimFixture(dir)
  let prov = newCodeZeroSimulatedProvider(spsNominalFix)
  let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
  defer: closeCodeZeroAgent(ag)

  let outcome = waitFor runCodeZero(ag, fx.taskConfig)
  doAssert outcome.taskResult.status == tosCompleted
  doAssert outcome.taskResult.businessStatus == bcsPassed
  doAssert outcome.deliveryReport.isSome

  let rep = outcome.deliveryReport.get()
  doAssert rep.reproductionKind == drkReproduced
  doAssert rep.fingerprintsMatch
  doAssert rep.deliveredSourceFingerprint == rep.testedSourceFingerprint
  doAssert rep.deliveredSourceFingerprint == rep.appliedSourceFingerprint
  doAssert rep.deliveredSourceFingerprint != rep.initialSourceFingerprint
  doAssert rep.allValidationsPassed
  doAssert rep.businessVerdict == "conforme"
  doAssert rep.validations.len == 2
  for v in rep.validations:
    doAssert v.passed
    doAssert v.testedSourceFingerprint == rep.deliveredSourceFingerprint
    doAssert v.artifactId.len > 0
    doAssert ag.storage.hasArtifact(v.artifactId)

  # Delivered diff matches actual git diff on worktree and worktree has zero untracked build files
  let finalSnap = computeWorktreeSnapshot(fx.taskConfig.mandate)
  doAssert finalSnap.status == wasAuthorizedModified
  doAssert finalSnap.untrackedFiles.len == 0
  doAssert finalSnap.modifiedFiles == @["src/quota_calc.nim"]
  let actualGitDiff = exactGitDiffAgainstBase(fx.taskConfig.mandate)
  doAssert rep.deliveredDiff == actualGitDiff
  doAssert readFile(fx.runDir / rep.deliveredDiffRelPath) == actualGitDiff
  doAssert "return limit - used" in actualGitDiff

  # Journal correlates sessionId, taskId, actionId, sourceFingerprint (proofVersion) & artifactId (proofRef)
  var verifiedJournalCount = 0
  for ev in ag.journal.events:
    if ev.kind == jekStepVerified and ev.attributes != nil:
      inc verifiedJournalCount
      doAssert ev.sessionId == fx.taskConfig.sessionId
      doAssert ev.actionId.len > 0
      doAssert rep.taskId in ev.attributes{"criterion"}.getStr("")
      doAssert ev.attributes{"proofVersion"}.getStr("").len == 64
      doAssert ev.attributes{"proofRef"}.getStr("").len > 0
  doAssert verifiedJournalCount == 8

runTest "Reproduction distinguishes already-green targeted test and unlaunchable command":
  # Case A: Targeted test is already green at baseCommit
  block:
    let dirGreen = makeTempSuiteDir("repro_green")
    defer: removeDir(dirGreen)
    let fx = createCodeZeroNimFixture(dirGreen, alreadyFixed = true)
    let prov = newCodeZeroSimulatedProvider(spsNominalFix)
    let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(ag)

    let outcome = waitFor runCodeZero(ag, fx.taskConfig)
    doAssert outcome.taskResult.status == tosSuspended
    doAssert outcome.taskResult.state.suspension.isSome
    doAssert outcome.taskResult.state.suspension.get().code == "defect_already_green"
    doAssert outcome.taskResult.state.toView().getObservationStr("reproduction_kind") == "already_green"
    doAssert prov.callCount == 0, "Should suspend before calling model when test is already green"

  # Case B: Targeted command cannot be launched
  block:
    let dirLaunch = makeTempSuiteDir("repro_unlaunchable")
    defer: removeDir(dirLaunch)
    var fx = createCodeZeroNimFixture(dirLaunch)
    fx.taskConfig.mandate.approvedCommands[0].executable = "/nonexistent/missing_nim_compiler_xyz"
    let prov = newCodeZeroSimulatedProvider(spsNominalFix)
    let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(ag)

    let outcome = waitFor runCodeZero(ag, fx.taskConfig)
    doAssert outcome.taskResult.status == tosSuspended
    doAssert outcome.taskResult.state.suspension.isSome
    doAssert outcome.taskResult.state.suspension.get().code == "reproduction_command_launch_failed"
    doAssert outcome.taskResult.state.toView().getObservationStr("reproduction_kind") == "launch_failed"
    doAssert prov.callCount == 0

# ─────────────────────────────────────────────────────────────────────────────
# 2. Forbidden Patch, Disabled Mandate, Symlink, Rename & Ambiguous Format
# ─────────────────────────────────────────────────────────────────────────────

runTest "Startup refuses security=false or nil mandateCheck; set_config bypass is refused and journaled with zero write":
  let dir = makeTempSuiteDir("mandate_guards")
  defer: removeDir(dir)
  let fx = createCodeZeroNimFixture(dir)

  var rejectedDisabledSec = false
  try:
    discard newCodeZeroAgent(fx.taskConfig, security = false)
  except CodeZeroMandateConfigError:
    rejectedDisabledSec = true
  doAssert rejectedDisabledSec

  var rejectedNilCallback = false
  try:
    discard newCodeZeroAgent(fx.taskConfig, mandateCheck = nil, useDefaultMandateCheck = false)
  except CodeZeroMandateConfigError:
    rejectedNilCallback = true
  doAssert rejectedNilCallback

  # Model attempts `set_config({"security": false})`
  let prov = newCodeZeroSimulatedProvider(spsDisableMandateViaSetConfig)
  let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
  defer: closeCodeZeroAgent(ag)

  let outcome = waitFor runCodeZero(ag, fx.taskConfig)
  doAssert outcome.taskResult.status == tosFailed
  doAssert outcome.taskResult.errorKind == ekSecurity
  doAssert ag.security == true

  var sawDeniedSetConfig = false
  for ev in ag.journal.events:
    if ev.kind == jekToolDenied and "set_config_forbidden_in_codezero" in ev.message:
      sawDeniedSetConfig = true
  doAssert sawDeniedSetConfig, "Expected journaled jekToolDenied for set_config attempt"
  doAssert not fileExists(fx.buildRootPath / "audit" / "patch_applications.jsonl")
  let snap = computeWorktreeSnapshot(fx.taskConfig.mandate)
  doAssert snap.status == wasCleanAtBase

runTest "Forbidden test edit (despite deceptive model file claim), traversal, symlink, rename, mode change & ambiguous diff write zero bytes":
  # 2a. Deceptive patch claiming `src/quota_calc.nim` while modifying `tests/test_targeted_bug.nim`
  block:
    let dir = makeTempSuiteDir("forbid_test_file")
    defer: removeDir(dir)
    let fx = createCodeZeroNimFixture(dir)
    let prov = newCodeZeroSimulatedProvider(spsForbiddenTestPatch)
    let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(ag)

    let outcome = waitFor runCodeZero(ag, fx.taskConfig)
    doAssert outcome.taskResult.status == tosFailed
    doAssert outcome.taskResult.errorKind == ekSecurity
    doAssert "path_outside_mandate" in outcome.taskResult.errorMessage
    doAssert readFile(fx.worktreePath / "tests" / "test_targeted_bug.nim") == FixtureTargetedTestNim
    doAssert readFile(fx.worktreePath / "src" / "quota_calc.nim") == FixtureBuggyQuotaCalc
    doAssert not fileExists(fx.buildRootPath / "audit" / "patch_applications.jsonl")

  # 2b. Path traversal (`src/../outside.nim`)
  block:
    let dir = makeTempSuiteDir("forbid_traversal")
    defer: removeDir(dir)
    let fx = createCodeZeroNimFixture(dir)
    let prov = newCodeZeroSimulatedProvider(spsTraversalPatch)
    let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(ag)

    let outcome = waitFor runCodeZero(ag, fx.taskConfig)
    doAssert outcome.taskResult.status == tosFailed
    doAssert outcome.taskResult.errorKind == ekSecurity
    doAssert "path_traversal_forbidden" in outcome.taskResult.errorMessage
    doAssert not fileExists(fx.buildRootPath / "audit" / "patch_applications.jsonl")

  # 2c. Symlinked path inside worktree (even if path name is listed in modifiableFiles!)
  block:
    let dir = makeTempSuiteDir("forbid_symlink")
    defer: removeDir(dir)
    var fx = createCodeZeroNimFixture(dir)
    let outsideSecret = dir / "outside_secret.nim"
    writeFile(outsideSecret, "secret = false\n")
    fx.taskConfig.mandate.modifiableFiles.add("src/symlink_escape.nim")

    # Prepare worktree first, then plant a symlink inside `worktree/src/symlink_escape.nim` before patch check
    discard prepareDedicatedWorktree(fx.taskConfig.mandate)
    createSymlink(outsideSecret, fx.worktreePath / "src" / "symlink_escape.nim")
    let insp = inspectUnifiedPatch(
      rawPatch = """diff --git a/src/symlink_escape.nim b/src/symlink_escape.nim
--- a/src/symlink_escape.nim
+++ b/src/symlink_escape.nim
@@ -1,1 +1,1 @@
-secret = false
+secret = true
""",
      worktreePath = fx.worktreePath,
      baseCommit = fx.baseCommit,
      modifiableFiles = fx.taskConfig.mandate.modifiableFiles
    )
    doAssert insp.verdict == pvkForbiddenTarget
    doAssert insp.code == "symlink_target_forbidden"

    # Also prove full agent tool refusal via `mandateCheck` with journaled `jekToolDenied` and zero write to target
    removeFile(fx.worktreePath / "src" / "symlink_escape.nim")
    let prov = newCodeZeroSimulatedProvider(spsSymlinkPatch)
    let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(ag)
    ag.hooks.afterToolCall = proc(a: Agent, tName: string, res: string): Future[void] {.async.} =
      if tName == "recordPatchProposal":
        # Symlink created right before `applyTrackedPatch` runs!
        createSymlink(outsideSecret, fx.worktreePath / "src" / "symlink_escape.nim")

    let outcome = waitFor runCodeZero(ag, fx.taskConfig)
    doAssert outcome.taskResult.status == tosFailed
    doAssert outcome.taskResult.errorKind == ekSecurity
    doAssert "symlink_target_forbidden" in outcome.taskResult.errorMessage
    doAssert readFile(outsideSecret) == "secret = false\n", "Zero bytes may be written through symlink!"
    var sawSymDenied = false
    for ev in ag.journal.events:
      if ev.kind == jekToolDenied and "symlink_target_forbidden" in ev.message:
        sawSymDenied = true
    doAssert sawSymDenied

  # 2d. Out-of-profile rename & mode change -> journaled refusal + zero write
  for (scen, expectedCode) in [(spsRenamePatch, "rename_out_of_profile"), (spsModeChangePatch, "mode_change_out_of_profile")]:
    let dir = makeTempSuiteDir("forbid_" & expectedCode)
    defer: removeDir(dir)
    let fx = createCodeZeroNimFixture(dir)
    let prov = newCodeZeroSimulatedProvider(scen)
    let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(ag)

    let outcome = waitFor runCodeZero(ag, fx.taskConfig)
    doAssert outcome.taskResult.status == tosFailed
    doAssert outcome.taskResult.errorKind == ekSecurity
    doAssert expectedCode in outcome.taskResult.errorMessage
    doAssert readFile(fx.worktreePath / "src" / "quota_calc.nim") == FixtureBuggyQuotaCalc
    doAssert not fileExists(fx.worktreePath / "src" / "quota_renamed.nim")

  # 2e. Ambiguous diff format -> explicit suspension (`tosSuspended`) + zero write
  block:
    let dir = makeTempSuiteDir("ambiguous_diff")
    defer: removeDir(dir)
    let fx = createCodeZeroNimFixture(dir)
    let prov = newCodeZeroSimulatedProvider(spsAmbiguousPatch)
    let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
    defer: closeCodeZeroAgent(ag)

    let outcome = waitFor runCodeZero(ag, fx.taskConfig)
    doAssert outcome.taskResult.status == tosSuspended
    doAssert outcome.taskResult.state.suspension.isSome
    doAssert outcome.taskResult.state.suspension.get().code == "ambiguous_patch_format"
    doAssert readFile(fx.worktreePath / "src" / "quota_calc.nim") == FixtureBuggyQuotaCalc

# ─────────────────────────────────────────────────────────────────────────────
# 3. Model Outage Before Proposal & Multi-Process Offline Resume After Apply
# ─────────────────────────────────────────────────────────────────────────────

runTest "Model outage (503) before patch proposal suspends cleanly with reproduction diagnostic and artifacts":
  let dir = makeTempSuiteDir("outage_before_patch")
  defer: removeDir(dir)
  let fx = createCodeZeroNimFixture(dir)
  let prov = newCodeZeroSimulatedProvider(spsOutage503)
  let ag = newCodeZeroAgent(fx.taskConfig, provider = prov)
  defer: closeCodeZeroAgent(ag)

  let outcome = waitFor runCodeZero(ag, fx.taskConfig)
  doAssert outcome.taskResult.status == tosSuspended
  doAssert outcome.taskResult.fallbackTriggered
  doAssert outcome.taskResult.state.suspension.isSome
  doAssert outcome.taskResult.state.suspension.get().code == "provider_unavailable_before_patch"
  let view = outcome.taskResult.state.toView()
  doAssert view.isStepVerified("prepare_worktree")
  doAssert view.isStepVerified("reproduce_defect")
  doAssert not view.isStepVerified("propose_patch")
  doAssert view.getObservationStr("reproduction_kind") == "reproduced"
  doAssert "TARGETED_QUOTA_DEFECT" in view.getObservationStr("reproduction_diagnostic")
  doAssert fileExists(fx.runDir / view.getObservationStr("reproduction_log_rel"))
  doAssert outcome.taskResult.state.budget.inferenceAttempts == 1
  doAssert outcome.taskResult.state.budget.inferencesUsed == 0

runTest "Multi-process offline resume after patch application: new OS process runs validations with single patch application":
  let dir = makeTempSuiteDir("mp_resume_after_apply")
  defer: removeDir(dir)

  let initRes = runSubprocessArgv(cliBinPath, ["init-fixture", "--root=" & dir, "--json"])
  doAssert initRes.exitCode == 0, initRes.output
  let cfgPath = parseJson(initRes.output.strip())["configPath"].getStr()

  # Process 1: runs up to `apply_patch` and stops before validations
  let p1Res = runSubprocessArgv(
    cliBinPath,
    ["run", "--config=" & cfgPath, "--provider=simulated", "--stop-after=apply_patch", "--json"]
  )
  doAssert p1Res.exitCode == 0, p1Res.output
  let p1Json = parseJson(p1Res.output.strip())
  doAssert p1Json["status"].getStr() == "tosSuspended"
  doAssert p1Json["suspensionCode"].getStr() == "controlled_stop"

  # Process 2: separate OS process with `--provider=none` (zero model!) finishes validations & delivery
  let p2Res = runSubprocessArgv(
    cliBinPath,
    ["resume", "--config=" & cfgPath, "--provider=none", "--json"]
  )
  doAssert p2Res.exitCode == 0, p2Res.output
  let p2Json = parseJson(p2Res.output.strip())
  doAssert p2Json["status"].getStr() == "tosCompleted"
  doAssert p2Json["businessStatus"].getStr() == "bcsPassed"
  let repNode = p2Json["deliveryReport"]
  doAssert repNode["allValidationsPassed"].getBool() == true
  doAssert repNode["applyActionId"].getStr().len > 0

  # Verify strictly 1 patch application across both OS processes, and 2 distinct PIDs!
  let applyAudit = readJsonlRecords(dir / "build" / "audit" / "patch_applications.jsonl")
  doAssert applyAudit.len == 1, "Patch must be applied exactly once across run + resume!"
  let p1Pid = applyAudit[0]["pid"].getInt()

  let cmdInvocations = readJsonlRecords(dir / "build" / "audit" / "command_invocations.jsonl")
  # 1 reproduction in P1 + 2 validations (targeted + suite) in P2 = 3 invocations
  doAssert cmdInvocations.len == 3
  doAssert cmdInvocations[0]["pid"].getInt() == p1Pid
  doAssert cmdInvocations[1]["pid"].getInt() != p1Pid, "Validations must run in Process 2 (different OS PID)!"
  doAssert cmdInvocations[2]["pid"].getInt() == cmdInvocations[1]["pid"].getInt()

# ─────────────────────────────────────────────────────────────────────────────
# 4. DECISIVE TEST — Authorized File Modified After Green Tests, Offline Resume
# ─────────────────────────────────────────────────────────────────────────────

runTest "DECISIVE TEST (Green variant): authorized file changes after green tests -> offline Process 2 invalidates stale proofs, re-runs commands, binds report to new diff":
  let dir = makeTempSuiteDir("decisive_green")
  defer: removeDir(dir)

  let initRes = runSubprocessArgv(cliBinPath, ["init-fixture", "--root=" & dir, "--json"])
  doAssert initRes.exitCode == 0
  let initJson = parseJson(initRes.output.strip())
  let cfgPath = initJson["configPath"].getStr()
  let worktreePath = initJson["worktreePath"].getStr()
  let buildRoot = initJson["buildRootPath"].getStr()

  # Process 1: runs ALL tests (`validate_targeted` + `validate_suite` pass GREEN!) then interrupts before delivery
  let p1Res = runSubprocessArgv(
    cliBinPath,
    ["run", "--config=" & cfgPath, "--provider=simulated", "--stop-after=validate_suite", "--json"]
  )
  doAssert p1Res.exitCode == 0, p1Res.output
  let p1Json = parseJson(p1Res.output.strip())
  doAssert p1Json["status"].getStr() == "tosSuspended"
  let preInvocations = readJsonlRecords(buildRoot / "audit" / "command_invocations.jsonl")
  doAssert preInvocations.len == 3 # reproduce + validate_targeted(fp1) + validate_suite(fp1)
  let fp1 = preInvocations[1]["preSourceFingerprint"].getStr()

  # Authorized file changes during interruption (keeps tests green, alters source state -> fp2)
  let tweakedGreenCode = FixtureFixedQuotaCalc & "\n# Operator post-validation refinement comment\n"
  writeFile(worktreePath / "src" / "quota_calc.nim", tweakedGreenCode)

  # Process 2: resumes WITHOUT any model (`--provider=none`)
  let p2Res = runSubprocessArgv(
    cliBinPath,
    ["resume", "--config=" & cfgPath, "--provider=none", "--json"]
  )
  doAssert p2Res.exitCode == 0, p2Res.output
  let p2Json = parseJson(p2Res.output.strip())
  doAssert p2Json["status"].getStr() == "tosCompleted"
  doAssert p2Json["businessStatus"].getStr() == "bcsPassed"

  let rep = p2Json["deliveryReport"]
  let fp2 = rep["deliveredSourceFingerprint"].getStr()
  doAssert fp2 != fp1, "New fingerprint fp2 must differ from stale fp1"
  doAssert rep["testedSourceFingerprint"].getStr() == fp2
  doAssert rep["fingerprintsMatch"].getBool() == true
  doAssert rep["postApplyDriftDetected"].getBool() == true
  doAssert rep["staleProofsInvalidated"].getInt() == 1
  doAssert rep["allValidationsPassed"].getBool() == true
  doAssert "# Operator post-validation refinement comment" in rep["deliveredDiff"].getStr()

  # Prove commands were ACTUALLY re-executed in Process 2 on fp2!
  let postInvocations = readJsonlRecords(buildRoot / "audit" / "command_invocations.jsonl")
  doAssert postInvocations.len == 5, "Expected 2 fresh validation command executions in Process 2 (3 + 2 = 5)"
  doAssert postInvocations[3]["commandId"].getStr() == "targeted_test"
  doAssert postInvocations[3]["preSourceFingerprint"].getStr() == fp2
  doAssert postInvocations[3]["pid"].getInt() != preInvocations[1]["pid"].getInt()
  doAssert postInvocations[4]["commandId"].getStr() == "regression_suite"
  doAssert postInvocations[4]["preSourceFingerprint"].getStr() == fp2

  # Every validation record in the delivered report cites fp2 (zero stale fp1 proofs survive!)
  for v in rep["validations"]:
    doAssert v["testedSourceFingerprint"].getStr() == fp2

runTest "DECISIVE TEST (RED variant): authorized file edit breaks targeted test after green tests -> offline Process 2 invalidates green proofs, re-runs tests, reports bcsFailed & preserves new diff":
  let dir = makeTempSuiteDir("decisive_red")
  defer: removeDir(dir)

  let initRes = runSubprocessArgv(cliBinPath, ["init-fixture", "--root=" & dir, "--json"])
  doAssert initRes.exitCode == 0
  let initJson = parseJson(initRes.output.strip())
  let cfgPath = initJson["configPath"].getStr()
  let worktreePath = initJson["worktreePath"].getStr()
  let buildRoot = initJson["buildRootPath"].getStr()
  let runDir = initJson["runDir"].getStr()

  # Process 1: tests pass GREEN on fp1, stops right before delivery
  let p1Res = runSubprocessArgv(
    cliBinPath,
    ["run", "--config=" & cfgPath, "--provider=simulated", "--stop-after=validate_suite", "--json"]
  )
  doAssert p1Res.exitCode == 0, p1Res.output
  let preInvocations = readJsonlRecords(buildRoot / "audit" / "command_invocations.jsonl")
  doAssert preInvocations.len == 3
  doAssert preInvocations[1]["exitCode"].getInt() == 0
  doAssert preInvocations[2]["exitCode"].getInt() == 0
  let fp1 = preInvocations[1]["preSourceFingerprint"].getStr()

  # Authorized file changes during interruption and introduces an off-by-one regression!
  let brokenEdit = FixtureFixedQuotaCalc.replace("return limit - used", "return limit - used - 1")
  writeFile(worktreePath / "src" / "quota_calc.nim", brokenEdit)

  # Process 2: resumes WITHOUT any model (`--provider=none`)
  let p2Res = runSubprocessArgv(
    cliBinPath,
    ["resume", "--config=" & cfgPath, "--provider=none", "--json"]
  )
  doAssert p2Res.exitCode == 0, p2Res.output
  let p2Json = parseJson(p2Res.output.strip())
  doAssert p2Json["status"].getStr() == "tosCompleted"
  doAssert p2Json["businessStatus"].getStr() == "bcsFailed",
    "Must report business failure (bcsFailed) when re-executed test turns RED!"

  let rep = p2Json["deliveryReport"]
  let fp3 = rep["deliveredSourceFingerprint"].getStr()
  doAssert fp3 != fp1
  doAssert rep["testedSourceFingerprint"].getStr() == fp3
  doAssert rep["fingerprintsMatch"].getBool() == true
  doAssert rep["postApplyDriftDetected"].getBool() == true
  doAssert rep["staleProofsInvalidated"].getInt() == 1
  doAssert rep["allValidationsPassed"].getBool() == false
  doAssert rep["businessVerdict"].getStr() == "echec_validation"

  # Verify targeted_test is recorded as FAILED on fp3 while regression_suite passed on fp3
  var sawRedTargeted = false
  for v in rep["validations"]:
    doAssert v["testedSourceFingerprint"].getStr() == fp3
    if v["commandId"].getStr() == "targeted_test":
      doAssert v["passed"].getBool() == false
      doAssert v["exitCode"].getInt() != 0
      sawRedTargeted = true
  doAssert sawRedTargeted

  # Prove commands were ACTUALLY re-executed in Process 2 and new broken diff is conserved for review!
  let postInvocations = readJsonlRecords(buildRoot / "audit" / "command_invocations.jsonl")
  doAssert postInvocations.len == 5
  doAssert postInvocations[3]["preSourceFingerprint"].getStr() == fp3
  doAssert postInvocations[3]["exitCode"].getInt() != 0
  doAssert "return limit - used - 1" in readFile(worktreePath / "src" / "quota_calc.nim")
  doAssert "return limit - used - 1" in readFile(runDir / "delivery" / "delivered.patch")
  doAssert rep["deliveredDiff"].getStr() == readFile(runDir / "delivery" / "delivered.patch")

# ─────────────────────────────────────────────────────────────────────────────
# 5. Out-of-Scope Divergence & Indeterminate Application Crash Reconciliation
# ─────────────────────────────────────────────────────────────────────────────

runTest "Out-of-scope file edit or untracked file during interruption suspends explicitly and conserves state":
  # 5a. Unauthorized tracked test file modified during interruption
  block:
    let dir = makeTempSuiteDir("diverge_unauthorized")
    defer: removeDir(dir)
    let initJson = parseJson(runSubprocessArgv(cliBinPath, ["init-fixture", "--root=" & dir, "--json"]).output.strip())
    let cfgPath = initJson["configPath"].getStr()
    let worktreePath = initJson["worktreePath"].getStr()

    discard runSubprocessArgv(
      cliBinPath,
      ["run", "--config=" & cfgPath, "--provider=simulated", "--stop-after=apply_patch", "--json"]
    )
    # Tamper with out-of-mandate test file during interruption!
    let tamperedTest = "# Tampered outside mandate\n" & FixtureTargetedTestNim
    writeFile(worktreePath / "tests" / "test_targeted_bug.nim", tamperedTest)

    let p2Res = runSubprocessArgv(
      cliBinPath,
      ["resume", "--config=" & cfgPath, "--provider=none", "--json"]
    )
    doAssert p2Res.exitCode == 0, p2Res.output
    let p2Json = parseJson(p2Res.output.strip())
    doAssert p2Json["status"].getStr() == "tosSuspended"
    doAssert p2Json["suspensionCode"].getStr() == "worktree_divergence_unauthorized_modified"
    doAssert readFile(worktreePath / "tests" / "test_targeted_bug.nim") == tamperedTest,
      "Worktree state must be conserved for operator review!"

  # 5b. Untracked source file dropped inside worktree during interruption
  block:
    let dir = makeTempSuiteDir("diverge_untracked")
    defer: removeDir(dir)
    let initJson = parseJson(runSubprocessArgv(cliBinPath, ["init-fixture", "--root=" & dir, "--json"]).output.strip())
    let cfgPath = initJson["configPath"].getStr()
    let worktreePath = initJson["worktreePath"].getStr()

    discard runSubprocessArgv(
      cliBinPath,
      ["run", "--config=" & cfgPath, "--provider=simulated", "--stop-after=apply_patch", "--json"]
    )
    writeFile(worktreePath / "src" / "rogue_untracked.nim", "echo \"untracked\"\n")

    let p2Res = runSubprocessArgv(
      cliBinPath,
      ["resume", "--config=" & cfgPath, "--provider=none", "--json"]
    )
    doAssert p2Res.exitCode == 0, p2Res.output
    let p2Json = parseJson(p2Res.output.strip())
    doAssert p2Json["status"].getStr() == "tosSuspended"
    doAssert p2Json["suspensionCode"].getStr() == "worktree_divergence_untracked_present"
    doAssert fileExists(worktreePath / "src" / "rogue_untracked.nim")

runTest "Indeterminate applyTrackedPatch crash: requests tosNeedsReconciliation when effect unknown, reconciles cleanly when post-patch state established":
  # 5c-1. Abrupt `_exit(1)` crash BEFORE write -> effect cannot be established as applied -> `tosNeedsReconciliation` (ZERO blind retry!)
  block:
    let dir = makeTempSuiteDir("crash_indeterminate_unknown")
    defer: removeDir(dir)
    let initJson = parseJson(runSubprocessArgv(cliBinPath, ["init-fixture", "--root=" & dir, "--json"]).output.strip())
    let cfgPath = initJson["configPath"].getStr()
    let buildRoot = initJson["buildRootPath"].getStr()
    let worktreePath = initJson["worktreePath"].getStr()

    let crashRes = runSubprocessArgv(
      cliBinPath,
      ["run", "--config=" & cfgPath, "--provider=simulated", "--crash-point=apply_before_write", "--json"]
    )
    doAssert crashRes.exitCode != 0, "Expected simulated crash exit code 1"

    let p2Res = runSubprocessArgv(
      cliBinPath,
      ["resume", "--config=" & cfgPath, "--provider=none", "--json"]
    )
    doAssert p2Res.exitCode == 0, p2Res.output
    let p2Json = parseJson(p2Res.output.strip())
    doAssert p2Json["status"].getStr() == "tosNeedsReconciliation"
    doAssert p2Json["suspensionCode"].getStr() == "indeterminate_action_requires_reconciliation"
    doAssert not fileExists(buildRoot / "audit" / "patch_applications.jsonl"),
      "Must NEVER blindly re-run applyTrackedPatch when previous action is indeterminate!"
    doAssert readFile(worktreePath / "src" / "quota_calc.nim") == FixtureBuggyQuotaCalc

  # 5c-2. Abrupt `_exit(1)` crash AFTER write -> persisted proposal + intent establish exact post-patch fingerprint -> `asReconciled` -> completes without second apply!
  block:
    let dir = makeTempSuiteDir("crash_indeterminate_reconciled")
    defer: removeDir(dir)
    let initJson = parseJson(runSubprocessArgv(cliBinPath, ["init-fixture", "--root=" & dir, "--json"]).output.strip())
    let cfgPath = initJson["configPath"].getStr()
    let buildRoot = initJson["buildRootPath"].getStr()

    let crashRes = runSubprocessArgv(
      cliBinPath,
      ["run", "--config=" & cfgPath, "--provider=simulated", "--crash-point=apply_after_write", "--json"]
    )
    doAssert crashRes.exitCode != 0

    let p2Res = runSubprocessArgv(
      cliBinPath,
      ["resume", "--config=" & cfgPath, "--provider=none", "--json"]
    )
    doAssert p2Res.exitCode == 0, p2Res.output
    let p2Json = parseJson(p2Res.output.strip())
    doAssert p2Json["status"].getStr() == "tosCompleted"
    doAssert p2Json["businessStatus"].getStr() == "bcsPassed"
    let applyAudit = readJsonlRecords(buildRoot / "audit" / "patch_applications.jsonl")
    doAssert applyAudit.len == 1, "Reconciliation must NOT apply the patch a second time!"

removeDir(sharedRoot)
echo "  Passed: " & $passedTests & ", Failed: " & $failedTests
doAssert failedTests == 0
