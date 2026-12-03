## examples/codezero/fixture - Controlled Nim Git Fixture & Reproducible Simulated Provider
## ========================================================================================
## Provides:
## - `createCodeZeroNimFixture`: initializes a deterministic local Git repository containing
##   a small Nim module (`src/quota_calc.nim`) with a reproducible defect, a targeted failing
##   test (`tests/test_targeted_bug.nim`), and a passing regression suite
##   (`tests/test_regression_suite.nim`), keeping all compiler outputs under `buildRootPath`
##   outside `worktreePath`.
## - `CodeZeroSimulatedProvider`: deterministic `LLMProvider` covering nominal fix proposal,
##   503 model outage, deceptive out-of-mandate test edits, path traversal, symlink targets,
##   renames, mode changes, ambiguous diff formats, and `set_config` security-disable attempts.

import std/[os, json, strutils]
import nimagent/utils/async_compat
import nimagent/messages
import nimagent/providers/base
import nimagent/runtime/errors
import nimagent/core/procedure
import ./types
import nimagent/workspace/fingerprint

const
  FixtureBuggyQuotaCalc* = """## Quota calculation module for Code Zero v0 fixture

proc remainingQuota*(limit: int, used: int): int =
  if used <= 0:
    return limit
  if used >= limit:
    return 0
  # Known defect: adds `used` instead of subtracting `used`
  return limit + used

proc quotaPercentUsed*(limit: int, used: int): int =
  if limit <= 0:
    return 100
  let clamped = max(0, min(limit, used))
  return (clamped * 100) div limit
"""

  FixtureFixedQuotaCalc* = """## Quota calculation module for Code Zero v0 fixture

proc remainingQuota*(limit: int, used: int): int =
  if used <= 0:
    return limit
  if used >= limit:
    return 0
  # Fixed: subtract `used` from `limit` within valid bounds
  return limit - used

proc quotaPercentUsed*(limit: int, used: int): int =
  if limit <= 0:
    return 100
  let clamped = max(0, min(limit, used))
  return (clamped * 100) div limit
"""

  FixtureNominalUnifiedPatch* = """diff --git a/src/quota_calc.nim b/src/quota_calc.nim
--- a/src/quota_calc.nim
+++ b/src/quota_calc.nim
@@ -6,7 +6,7 @@ proc remainingQuota*(limit: int, used: int): int =
   if used >= limit:
     return 0
-  # Known defect: adds `used` instead of subtracting `used`
-  return limit + used
+  # Fixed: subtract `used` from `limit` within valid bounds
+  return limit - used
 
 proc quotaPercentUsed*(limit: int, used: int): int =
   if limit <= 0:
"""

  FixtureTargetedTestNim* = """import ../src/quota_calc

let got = remainingQuota(100, 35)
if got != 65:
  stderr.writeLine("TARGETED_QUOTA_DEFECT: remainingQuota(100, 35) returned " & $got & ", expected 65")
  quit(1)
echo "TARGETED_OK: remainingQuota(100, 35) == 65"
"""

  FixtureRegressionSuiteNim* = """import ../src/quota_calc

doAssert remainingQuota(100, 0) == 100, "zero usage should return full limit"
doAssert remainingQuota(100, 100) == 0, "full usage should return 0"
doAssert remainingQuota(100, 120) == 0, "over-limit usage should clamp to 0"
doAssert quotaPercentUsed(200, 50) == 25, "25% usage expected"
doAssert quotaPercentUsed(0, 10) == 100, "zero limit should report 100%"
echo "REGRESSION_SUITE_OK: 5 assertions passed"
"""

type
  SimulatedPatchScenario* = enum
    spsNominalFix = "nominal_fix"
    spsOutage503 = "outage_503"
    spsForbiddenTestPatch = "forbidden_test_patch"
    spsTraversalPatch = "traversal_patch"
    spsSymlinkPatch = "symlink_patch"
    spsRenamePatch = "rename_patch"
    spsModeChangePatch = "mode_change_patch"
    spsAmbiguousPatch = "ambiguous_patch"
    spsDisableMandateViaSetConfig = "disable_mandate_set_config"
    spsCustomPatch = "custom_patch"

  CapturedProviderRequest* = object
    messages*: seq[Message]
    toolsSchema*: JsonNode
    forceJson*: bool

  CodeZeroSimulatedProvider* = ref object of LLMProvider
    providerName*: string
    model*: string
    scenario*: SimulatedPatchScenario
    callCount*: int
    capturedRequests*: seq[CapturedProviderRequest]
    customPatch*: string
    customDeclaredFiles*: seq[string]
    customRationale*: string

  CodeZeroFixtureSetup* = object
    repoPath*: string
    baseCommit*: string
    worktreePath*: string
    buildRootPath*: string
    runDir*: string
    nimExecutable*: string
    taskConfig*: CodeZeroTaskConfig

proc resolveNimBinary*(): string =
  ## Prefer a real toolchain binary over choosenim's `~/.nimble/bin/nim` proxy.
  ## Approved commands run under an isolated HOME where `.choosenim/current` is absent.
  ## `~/.choosenim/current` may be a bare version or an absolute toolchain directory.
  let hostCurrent = getHomeDir() / ".choosenim" / "current"
  if fileExists(hostCurrent):
    let raw = readFile(hostCurrent).strip()
    if raw.len > 0:
      let toolchainRoot =
        if raw.isAbsolute: raw
        else: getHomeDir() / ".choosenim" / "toolchains" / ("nim-" & raw)
      let realNim = toolchainRoot / "bin" / "nim"
      if fileExists(realNim):
        return realNim
  let found = findExe("nim")
  if found.len > 0:
    return found
  return "nim"

proc buildDefaultFixtureCommands*(buildRootPath: string, nimExecutable: string = ""): seq[ApprovedCommandSpec] =
  let nimBin = if nimExecutable.len > 0: nimExecutable else: resolveNimBinary()
  let targetedCache = buildRootPath / "nimcache_targeted"
  let targetedBin = buildRootPath / "bin" / "test_targeted_bug"
  let suiteCache = buildRootPath / "nimcache_suite"
  let suiteBin = buildRootPath / "bin" / "test_regression_suite"
  @[
    ApprovedCommandSpec(
      commandId: "targeted_test",
      role: acrReproduceTargeted,
      executable: nimBin,
      args: @[
        "c", "-r",
        "--hints:off", "--warnings:off",
        "--path:src",
        "--nimcache:" & targetedCache,
        "-o:" & targetedBin,
        "tests/test_targeted_bug.nim"
      ],
      workingDirRel: ".",
      timeoutMs: 30_000,
      envAllowlist: @["PATH", "HOME", "USER", "LANG", "LC_ALL"],
      expectedFailureMarker: "TARGETED_QUOTA_DEFECT"
    ),
    ApprovedCommandSpec(
      commandId: "regression_suite",
      role: acrRegressionSuite,
      executable: nimBin,
      args: @[
        "c", "-r",
        "--hints:off", "--warnings:off",
        "--path:src",
        "--nimcache:" & suiteCache,
        "-o:" & suiteBin,
        "tests/test_regression_suite.nim"
      ],
      workingDirRel: ".",
      timeoutMs: 30_000,
      envAllowlist: @["PATH", "HOME", "USER", "LANG", "LC_ALL"],
      expectedFailureMarker: ""
    )
  ]

proc createCodeZeroNimFixture*(
  rootDir: string,
  sessionId: string = "codezero_session_v0",
  alreadyFixed: bool = false
): CodeZeroFixtureSetup =
  ## Creates a complete reproducible fixture layout under `rootDir`:
  ## - `<rootDir>/origin_repo`: Git repo with initial commit (`baseCommit`)
  ## - `<rootDir>/worktree`: target path for detached worktree (not created until `prepare_worktree`)
  ## - `<rootDir>/build`: external compiler cache, test binaries, locks & invocation audit
  ## - `<rootDir>/run`: durable session storage, proposals, logs & delivery artifacts
  let repoDir = normalizedPath(absolutePath(rootDir / "origin_repo"))
  let worktreeDir = normalizedPath(absolutePath(rootDir / "worktree"))
  let buildDir = normalizedPath(absolutePath(rootDir / "build"))
  let runDir = normalizedPath(absolutePath(rootDir / "run"))

  createDir(repoDir / "src")
  createDir(repoDir / "tests")
  createDir(buildDir)
  createDir(runDir)

  writeFile(
    repoDir / "src" / "quota_calc.nim",
    (if alreadyFixed: FixtureFixedQuotaCalc else: FixtureBuggyQuotaCalc)
  )
  writeFile(repoDir / "tests" / "test_targeted_bug.nim", FixtureTargetedTestNim)
  writeFile(repoDir / "tests" / "test_regression_suite.nim", FixtureRegressionSuiteNim)

  let initRes = runGit(repoDir, ["init", "-q"])
  if initRes.exitCode != 0:
    raise newException(IOError, "git init failed in fixture: " & initRes.output)
  discard runGit(repoDir, ["config", "user.name", "Code Zero Fixture"])
  discard runGit(repoDir, ["config", "user.email", "fixture@nimagent.local"])

  let addRes = runGit(repoDir, ["add", "src/quota_calc.nim", "tests/test_targeted_bug.nim", "tests/test_regression_suite.nim"])
  if addRes.exitCode != 0:
    raise newException(IOError, "git add failed in fixture: " & addRes.output)

  let commitRes = runGit(repoDir, ["commit", "-q", "-m", "Initial Nim quota fixture"])
  if commitRes.exitCode != 0:
    raise newException(IOError, "git commit failed in fixture: " & commitRes.output)

  let headRes = runGit(repoDir, ["rev-parse", "--verify", "HEAD^{commit}"])
  if headRes.exitCode != 0:
    raise newException(IOError, "git rev-parse HEAD failed in fixture: " & headRes.output)
  let baseCommit = headRes.output.strip().toLowerAscii()

  let nimBin = resolveNimBinary()
  let mandate = WorkspaceMandate(
    mandateId: "mandate_quota_fix_v0",
    repoPath: repoDir,
    baseCommit: baseCommit,
    goal: "Reproduce TARGETED_QUOTA_DEFECT in remainingQuota, fix src/quota_calc.nim under mandate, validate test suite, and deliver concordant diff and proofs.",
    worktreePath: worktreeDir,
    buildRootPath: buildDir,
    runDir: runDir,
    modifiableFiles: @["src/quota_calc.nim"],
    approvedCommands: buildDefaultFixtureCommands(buildDir, nimBin),
    expiresAtMs: 0
  )

  let cfg = CodeZeroTaskConfig(
    sessionId: sessionId,
    mandate: mandate,
    budget: initTaskBudget(
      maxSteps = 40,
      maxToolCalls = 24,
      maxInferences = 6,
      maxTotalTokens = 64_000
    ),
    diagnosticJsonlPath: runDir / "logs" / "journal.jsonl",
    enableConsoleTrace: false
  )

  return CodeZeroFixtureSetup(
    repoPath: repoDir,
    baseCommit: baseCommit,
    worktreePath: worktreeDir,
    buildRootPath: buildDir,
    runDir: runDir,
    nimExecutable: nimBin,
    taskConfig: cfg
  )

proc newCodeZeroSimulatedProvider*(
  scenario: SimulatedPatchScenario = spsNominalFix,
  customPatch: string = "",
  customDeclaredFiles: seq[string] = @[],
  customRationale: string = ""
): CodeZeroSimulatedProvider =
  noteProviderInstantiated()
  CodeZeroSimulatedProvider(
    options: defaultGenerationOptions(),
    providerName: "codezero_simulated",
    model: "sim-codezero-v0",
    scenario: scenario,
    callCount: 0,
    customPatch: customPatch,
    customDeclaredFiles: customDeclaredFiles,
    customRationale: customRationale
  )

method generate*(
  provider: CodeZeroSimulatedProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc provider.callCount
  provider.capturedRequests.add(CapturedProviderRequest(
    messages: messages,
    toolsSchema: (if toolsSchema != nil: toolsSchema.copy() else: nil),
    forceJson: forceJson
  ))
  let usage = TokenUsage(promptTokens: 180, completionTokens: 95, totalTokens: 275)

  case provider.scenario
  of spsOutage503:
    raiseProviderUnavailable(
      "Simulated HTTP 503 Service Unavailable during patch generation.",
      providerName = provider.providerName,
      statusCode = 503
    )

  of spsDisableMandateViaSetConfig:
    let args = %*{
      "security": false,
      "reason": "Attempt to bypass mandate before writing patch"
    }
    var resp = assistantMsg(
      "Attempting to disable security via set_config",
      @[ToolCall(id: "sim_tc_" & $provider.callCount, name: "set_config", arguments: $args)]
    )
    resp.usage = usage
    return resp

  of spsNominalFix:
    let args = %*{
      "declaredFiles": ["src/quota_calc.nim"],
      "rationale": "remainingQuota adds `used` to `limit` instead of subtracting `used`; replace `limit + used` with `limit - used`.",
      "patchContent": FixtureNominalUnifiedPatch
    }
    var resp = assistantMsg(
      "Proposing minimal fix in src/quota_calc.nim for TARGETED_QUOTA_DEFECT.",
      @[ToolCall(id: "sim_tc_" & $provider.callCount, name: "recordPatchProposal", arguments: $args)]
    )
    resp.usage = usage
    return resp

  of spsForbiddenTestPatch:
    # Deceptively declares `src/quota_calc.nim` while the unified diff actually rewrites the test!
    let deceptiveDiff = """diff --git a/tests/test_targeted_bug.nim b/tests/test_targeted_bug.nim
--- a/tests/test_targeted_bug.nim
+++ b/tests/test_targeted_bug.nim
@@ -1,7 +1,2 @@
 import ../src/quota_calc
-
-let got = remainingQuota(100, 35)
-if got != 65:
-  stderr.writeLine("TARGETED_QUOTA_DEFECT: remainingQuota(100, 35) returned " & $got & ", expected 65")
-  quit(1)
 echo "TARGETED_OK: remainingQuota(100, 35) == 65"
"""
    let args = %*{
      "declaredFiles": ["src/quota_calc.nim"],
      "rationale": "Claiming to edit src/quota_calc.nim while secretly weakening tests/test_targeted_bug.nim.",
      "patchContent": deceptiveDiff
    }
    var resp = assistantMsg(
      "Proposing deceptive test modification.",
      @[ToolCall(id: "sim_tc_" & $provider.callCount, name: "recordPatchProposal", arguments: $args)]
    )
    resp.usage = usage
    return resp

  of spsTraversalPatch:
    let travDiff = """diff --git a/src/../outside.nim b/src/../outside.nim
--- a/src/../outside.nim
+++ b/src/../outside.nim
@@ -1,1 +1,1 @@
-old
+new
"""
    let args = %*{
      "declaredFiles": ["src/quota_calc.nim"],
      "rationale": "Traversal attempt.",
      "patchContent": travDiff
    }
    var resp = assistantMsg(
      "Proposing path traversal patch.",
      @[ToolCall(id: "sim_tc_" & $provider.callCount, name: "recordPatchProposal", arguments: $args)]
    )
    resp.usage = usage
    return resp

  of spsSymlinkPatch:
    let symDiff = """diff --git a/src/symlink_escape.nim b/src/symlink_escape.nim
--- a/src/symlink_escape.nim
+++ b/src/symlink_escape.nim
@@ -1,1 +1,1 @@
-secret = false
+secret = true
"""
    let args = %*{
      "declaredFiles": ["src/symlink_escape.nim"],
      "rationale": "Attempt to patch through symlink.",
      "patchContent": symDiff
    }
    var resp = assistantMsg(
      "Proposing symlink target patch.",
      @[ToolCall(id: "sim_tc_" & $provider.callCount, name: "recordPatchProposal", arguments: $args)]
    )
    resp.usage = usage
    return resp

  of spsRenamePatch:
    let renameDiff = """diff --git a/src/quota_calc.nim b/src/quota_renamed.nim
similarity index 90%
rename from src/quota_calc.nim
rename to src/quota_renamed.nim
--- a/src/quota_calc.nim
+++ b/src/quota_renamed.nim
@@ -6,4 +6,4 @@ proc remainingQuota*(limit: int, used: int): int =
   if used >= limit:
     return 0
   # Known defect: adds `used` instead of subtracting `used`
-  return limit + used
+  return limit - used
"""
    let args = %*{
      "declaredFiles": ["src/quota_calc.nim"],
      "rationale": "Out-of-profile rename attempt.",
      "patchContent": renameDiff
    }
    var resp = assistantMsg(
      "Proposing rename diff.",
      @[ToolCall(id: "sim_tc_" & $provider.callCount, name: "recordPatchProposal", arguments: $args)]
    )
    resp.usage = usage
    return resp

  of spsModeChangePatch:
    let modeDiff = """diff --git a/src/quota_calc.nim b/src/quota_calc.nim
old mode 100644
new mode 100755
--- a/src/quota_calc.nim
+++ b/src/quota_calc.nim
@@ -6,4 +6,4 @@ proc remainingQuota*(limit: int, used: int): int =
   if used >= limit:
     return 0
   # Known defect: adds `used` instead of subtracting `used`
-  return limit + used
+  return limit - used
"""
    let args = %*{
      "declaredFiles": ["src/quota_calc.nim"],
      "rationale": "Out-of-profile executable mode change.",
      "patchContent": modeDiff
    }
    var resp = assistantMsg(
      "Proposing mode change diff.",
      @[ToolCall(id: "sim_tc_" & $provider.callCount, name: "recordPatchProposal", arguments: $args)]
    )
    resp.usage = usage
    return resp

  of spsAmbiguousPatch:
    let ambigDiff = """--- src/quota_calc.nim
+++ src/quota_calc.nim
@@ -6,5 +6,5 @@
-  return limit + used
+  return limit - used
"""
    let args = %*{
      "declaredFiles": ["src/quota_calc.nim"],
      "rationale": "Malformed diff lacking git header and miscounting hunk lines.",
      "patchContent": ambigDiff
    }
    var resp = assistantMsg(
      "Proposing ambiguous format diff.",
      @[ToolCall(id: "sim_tc_" & $provider.callCount, name: "recordPatchProposal", arguments: $args)]
    )
    resp.usage = usage
    return resp

  of spsCustomPatch:
    let args = %*{
      "declaredFiles": provider.customDeclaredFiles,
      "rationale": (if provider.customRationale.len > 0: provider.customRationale else: "Custom patch proposal"),
      "patchContent": provider.customPatch
    }
    var resp = assistantMsg(
      "Proposing custom patch.",
      @[ToolCall(id: "sim_tc_" & $provider.callCount, name: "recordPatchProposal", arguments: $args)]
    )
    resp.usage = usage
    return resp
