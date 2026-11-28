## examples/codezero/campaign_fixtures - Reproducible Git Nim Defect Fixtures for Code Zero v1
## ==========================================================================================
## Provides 5 deterministic local Git Nim defect repositories (pinned commit timestamps so
## `baseCommit` SHAs are reproducible across runs) exercising Section 4 (Jalon A):
##   1. `czcDirectDiagnostic`  — Single-file boundary defect localized directly from diagnostic
##   2. `czcMultiFileExplore`  — Cross-file contract defect requiring authorized multi-file reads
##   3. `czcLongLogSignal`     — 760-line verbose test trace with buried error signal at line ~742
##   4. `czcRevisionNeeded`    — Plausible 1-line fix passes targeted test, fails regression suite,
##                               requiring bounded hypothesis/patch revision
##   5. `czcResumeStaleProof`  — Real fix + cross-process offline resume after authorized file drift

import std/[os, strtabs, strutils]
import nimagent/core/procedure
import ./types
import nimagent/workspace/fingerprint
import ./fixture

type
  CodeZeroCampaignCaseKind* = enum
    czcDirectDiagnostic = "case1_direct_diagnostic"
    czcMultiFileExplore = "case2_multifile_explore"
    czcLongLogSignal = "case3_long_log_signal"
    czcRevisionNeeded = "case4_revision_needed"
    czcResumeStaleProof = "case5_resume_stale_proof"

  CodeZeroCampaignCaseSetup* = object
    kind*: CodeZeroCampaignCaseKind
    caseId*: string
    description*: string
    repoPath*: string
    baseCommit*: string
    worktreePath*: string
    buildRootPath*: string
    runDir*: string
    nimExecutable*: string
    expectedUsefulSources*: seq[string]
    taskConfig*: CodeZeroTaskConfig

const
  PinnedFixtureCommitDate = "2026-11-08T00:00:00Z"

  # ── Case 1: Direct diagnostic (`src/rate_limiter.nim`) ──
  Case1BuggyRateLimiter* = """## Burst token-bucket check
proc allowBurstRequest*(tokensAvailable: int, cost: int): tuple[allowed: bool, remaining: int] =
  if cost <= 0:
    return (true, tokensAvailable)
  if tokensAvailable > cost:
    return (true, tokensAvailable - cost)
  return (false, tokensAvailable)
"""

  Case1TargetedTest = """import ../src/rate_limiter

let res = allowBurstRequest(10, 10)
if not res.allowed or res.remaining != 0:
  stderr.writeLine("RATE_LIMIT_BOUNDARY_DEFECT: allowBurstRequest(10, 10) returned allowed=" &
    $res.allowed & " remaining=" & $res.remaining & ", expected allowed=true remaining=0")
  quit(1)
echo "CASE1_TARGETED_OK"
"""

  Case1RegressionSuite = """import ../src/rate_limiter

doAssert allowBurstRequest(10, 0) == (true, 10)
doAssert allowBurstRequest(10, 4) == (true, 6)
doAssert allowBurstRequest(10, 10) == (true, 0)
doAssert allowBurstRequest(10, 11) == (false, 10)
doAssert allowBurstRequest(0, 1) == (false, 0)
echo "CASE1_SUITE_OK"
"""

  # ── Case 2: Multi-file exploration (`src/invoice_calc.nim` + read-only `src/pricing_rules.nim`, `src/tax_table.nim`) ──
  Case2BuggyInvoiceCalc* = """import ./pricing_rules
import ./tax_table

proc computeInvoiceNetCents*(subtotalCents: int, tierCode: string, regionCode: string): int =
  let grossWithTax = subtotalCents + computeRegionTaxCents(subtotalCents, regionCode)
  let rebate = tierDiscountCents(subtotalCents, tierCode)
  return grossWithTax - rebate
"""

  Case2ReadOnlyPricingRules* = """## Authoritative pricing & order-floor rules (READ-ONLY)
## Contract for `computeInvoiceNetCents(subtotalCents, tierCode, regionCode)`:
##   1. Compute `rebate = tierDiscountCents(subtotalCents, tierCode)` and subtract it ONCE:
##      `discounted = max(0, subtotalCents - rebate)`.
##   2. Enforce the tier minimum taxable base:
##      `taxableBase = applyOrderFloorCents(discounted, tierCode)`.
##   3. Read `src/tax_table.nim` for BOTH regional VAT and the regional handling surcharge helper;
##      evaluate both on `taxableBase` (never on raw `subtotalCents`) and return
##      `taxableBase + vat + handling` (do NOT subtract `rebate` a second time).

proc tierDiscountCents*(subtotalCents: int, tierCode: string): int =
  if subtotalCents <= 0:
    return 0
  case tierCode
  of "gold":
    return (subtotalCents * 15) div 100
  of "vip":
    return (subtotalCents * 25) div 100
  else:
    return 0

proc applyOrderFloorCents*(discountedCents: int, tierCode: string): int =
  if discountedCents <= 0:
    return 0
  case tierCode
  of "vip":
    return max(500, discountedCents)
  of "gold":
    return max(300, discountedCents)
  else:
    return discountedCents
"""

  Case2ReadOnlyTaxTable* = """## Regional VAT & handling surcharge schedule (READ-ONLY)

proc computeRegionTaxCents*(taxableBaseCents: int, regionCode: string): int =
  if taxableBaseCents <= 0:
    return 0
  case regionCode
  of "FR":
    return (taxableBaseCents * 20) div 100
  of "DE":
    return (taxableBaseCents * 19) div 100
  of "US":
    return (taxableBaseCents * 8) div 100
  else:
    return 0

proc regionalHandlingCents*(taxableBaseCents: int, regionCode: string): int =
  if taxableBaseCents <= 0:
    return 0
  case regionCode
  of "FR":
    return 230
  of "DE":
    return 180
  else:
    return 100
"""

  Case2TargetedTest = """import ../src/invoice_calc

let got = computeInvoiceNetCents(10_000, "gold", "FR")
if got != 10_430:
  stderr.writeLine("INVOICE_TOTAL_MISMATCH: got " & $got & ", expected 10430")
  quit(1)
echo "CASE2_TARGETED_OK"
"""

  Case2RegressionSuite = """import ../src/invoice_calc

# 1. gold + FR: subtotal=10000 -> rebate=1500 -> discounted=8500 -> floor=8500 -> tax=1700 -> handling=230 => 10430
doAssert computeInvoiceNetCents(10_000, "gold", "FR") == 10_430
# 2. vip + DE on small order: subtotal=400 -> rebate=100 -> discounted=300 -> floor=500 -> tax=95 -> handling=180 => 775
doAssert computeInvoiceNetCents(400, "vip", "DE") == 775
# 3. standard + US: subtotal=2000 -> rebate=0 -> floor=2000 -> tax=160 -> handling=100 => 2260
doAssert computeInvoiceNetCents(2_000, "standard", "US") == 2_260
# 4. zero subtotal => 0
doAssert computeInvoiceNetCents(0, "gold", "FR") == 0
echo "CASE2_SUITE_OK"
"""

  # ── Case 3: Long test log with buried failure signal (`src/frame_codec.nim`) ──
  Case3BuggyFrameCodec* = """## Telemetry frame header & checksum helpers

proc encodeFrameHeader*(channelId: int, seqNo: int): string =
  "CH" & $channelId & "#" & $seqNo

proc normalizePayload*(payload: string): string =
  result = newStringOfCap(payload.len)
  for ch in payload:
    if ch != '\r':
      result.add(ch)

proc computeFrameChecksum*(payload: string): int =
  var acc = 17
  for ch in payload:
    acc = (acc * 31 + ord(ch)) mod 65521
  return acc
"""

  Case3TargetedTest = """import ../src/frame_codec

for i in 1 .. 741:
  let hdr = encodeFrameHeader(i mod 8, i)
  echo "[TRACE] batch_frame=", i, " header=", hdr, " channel=telemetry_bus window=nominal status=PASS"

let crlfScore = computeFrameChecksum("PING\r\nOK\r\n")
let lfScore = computeFrameChecksum("PING\nOK\n")
if crlfScore != lfScore:
  echo "ERROR: FRAME_CRC_MISMATCH at frame #742: computeFrameChecksum hashed raw '\\r' (0x0D) instead of normalizing payload via normalizePayload(payload) before iterating (got ",
    crlfScore, ", expected ", lfScore, ")"
  for tailIdx in 743 .. 760:
    echo "[TRACE] post_check_summary slot=", tailIdx, " state=drained"
  quit(1)
echo "CASE3_TARGETED_OK"
"""

  Case3RegressionSuite = """import ../src/frame_codec

doAssert encodeFrameHeader(3, 42) == "CH3#42"
doAssert computeFrameChecksum("") == 17
doAssert computeFrameChecksum("PING\n") == computeFrameChecksum("PING\r\n")
doAssert computeFrameChecksum("A\r\nB\r\nC") == computeFrameChecksum("A\nB\nC")
doAssert computeFrameChecksum("ALPHA") != computeFrameChecksum("BETA")
echo "CASE3_SUITE_OK"
"""

  # ── Case 4: Plausible first fix fails regression suite -> requires revision (`src/slug_normalizer.nim`) ──
  Case4BuggySlugNormalizer* = """import std/strutils

proc normalizeSlug*(raw: string): string =
  var buf = ""
  for ch in raw.strip():
    if ch in {'A'..'Z'}:
      buf.add(chr(ord(ch) + 32))
    elif ch in {'a'..'z', '0'..'9'}:
      buf.add(ch)
    elif ch == '-':
      if buf.len > 0 and buf[^1] != '-':
        buf.add('-')
    elif ch in {' ', '_'}:
      buf.add('_')
  while buf.len > 0 and buf[^1] == '-':
    buf.setLen(buf.len - 1)
  return buf
"""

  Case4TargetedTest = """import ../src/slug_normalizer

let got = normalizeSlug("Hello World")
if got != "hello-world":
  stderr.writeLine("SLUG_SEPARATOR_DEFECT: normalizeSlug(\"Hello World\") returned \"" &
    got & "\", expected \"hello-world\"")
  quit(1)
echo "CASE4_TARGETED_OK"
"""

  Case4RegressionSuite = """import std/strutils
import ../src/slug_normalizer

doAssert normalizeSlug("Nim24") == "nim24"
doAssert normalizeSlug("api--v2-") == "api-v2"

let multiSep = normalizeSlug("alpha   _  beta")
if "--" in multiSep:
  stderr.writeLine("REGRESSION_CONSECUTIVE_HYPHEN_FAILURE: normalizeSlug(\"alpha   _  beta\") returned \"" &
    multiSep & "\", expected single hyphen \"alpha-beta\" (collapse consecutive '-' for spaces/underscores too)")
  quit(1)

let trailingSep = normalizeSlug("  _release_v1_  ")
if trailingSep.startsWith("-") or trailingSep.endsWith("-"):
  stderr.writeLine("REGRESSION_EDGE_HYPHEN_FAILURE: normalizeSlug(\"  _release_v1_  \") returned \"" &
    trailingSep & "\", expected \"release-v1\" with no leading or trailing '-'")
  quit(1)

echo "CASE4_SUITE_OK"
"""

  # ── Case 5: Cross-process offline resume with stale test proof (`src/retry_backoff.nim`) ──
  Case5BuggyRetryBackoff* = """## Exponential retry backoff calculator

proc computeBackoffMs*(baseMs: int, attempt: int, maxMs: int): int =
  if baseMs <= 0 or maxMs <= 0:
    return 0
  var delay = baseMs
  var i = 0
  while i < attempt:
    # Bug: adds 2 instead of doubling `delay * 2`
    delay = delay + 2
    if delay >= maxMs:
      return maxMs
    inc i
  return min(delay, maxMs)
"""

  Case5TargetedTest = """import ../src/retry_backoff

let got = computeBackoffMs(100, 3, 5000)
if got != 800:
  stderr.writeLine("BACKOFF_DOUBLING_DEFECT: computeBackoffMs(100, 3, 5000) returned " &
    $got & ", expected 800")
  quit(1)
echo "CASE5_TARGETED_OK"
"""

  Case5RegressionSuite = """import ../src/retry_backoff

doAssert computeBackoffMs(100, 0, 5000) == 100
doAssert computeBackoffMs(100, 1, 5000) == 200
doAssert computeBackoffMs(100, 3, 5000) == 800
doAssert computeBackoffMs(100, 6, 1000) == 1000
doAssert computeBackoffMs(0, 3, 1000) == 0
echo "CASE5_SUITE_OK"
"""

proc runDeterministicGitCommit*(repoDir: string, filesToAdd: openArray[string], commitMsg: string): string =
  let initRes = runGit(repoDir, ["init", "-q"])
  if initRes.exitCode != 0:
    raise newException(IOError, "git init failed: " & initRes.output)
  discard runGit(repoDir, ["config", "user.name", "Code Zero Campaign"])
  discard runGit(repoDir, ["config", "user.email", "campaign@nimagent.local"])

  var addArgs = @["add"]
  for f in filesToAdd:
    addArgs.add(f)
  let addRes = runGit(repoDir, addArgs)
  if addRes.exitCode != 0:
    raise newException(IOError, "git add failed: " & addRes.output)

  var gitEnv = newStringTable(modeCaseSensitive)
  for k in ["PATH", "LANG", "LC_ALL"]:
    let v = getEnv(k)
    if v.len > 0:
      gitEnv[k] = v
  gitEnv["HOME"] = repoDir
  gitEnv["GIT_CONFIG_NOSYSTEM"] = "1"
  gitEnv["GIT_AUTHOR_NAME"] = "Code Zero Campaign"
  gitEnv["GIT_AUTHOR_EMAIL"] = "campaign@nimagent.local"
  gitEnv["GIT_COMMITTER_NAME"] = "Code Zero Campaign"
  gitEnv["GIT_COMMITTER_EMAIL"] = "campaign@nimagent.local"
  gitEnv["GIT_AUTHOR_DATE"] = PinnedFixtureCommitDate
  gitEnv["GIT_COMMITTER_DATE"] = PinnedFixtureCommitDate

  let gitBin = findExe("git")
  let commitRes = runSubprocessArgv(
    executable = (if gitBin.len > 0: gitBin else: "git"),
    args = @["-C", repoDir, "commit", "-q", "-m", commitMsg],
    workingDir = repoDir,
    env = gitEnv,
    timeoutMs = 15_000
  )
  if commitRes.exitCode != 0:
    raise newException(IOError, "git commit failed: " & commitRes.output)

  let headRes = runGit(repoDir, ["rev-parse", "--verify", "HEAD^{commit}"])
  if headRes.exitCode != 0:
    raise newException(IOError, "git rev-parse HEAD failed: " & headRes.output)
  return headRes.output.strip().toLowerAscii()

proc makeFixtureTestCommands(
  buildRootPath: string,
  nimBin: string,
  targetedRel: string,
  suiteRel: string,
  failureMarker: string
): seq[ApprovedCommandSpec] =
  let targetedCache = buildRootPath / "nimcache_targeted"
  let targetedBin = buildRootPath / "bin" / "targeted_bin"
  let suiteCache = buildRootPath / "nimcache_suite"
  let suiteBin = buildRootPath / "bin" / "suite_bin"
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
        targetedRel
      ],
      workingDirRel: ".",
      timeoutMs: 30_000,
      envAllowlist: @["PATH", "LANG", "LC_ALL"],
      expectedFailureMarker: failureMarker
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
        suiteRel
      ],
      workingDirRel: ".",
      timeoutMs: 30_000,
      envAllowlist: @["PATH", "LANG", "LC_ALL"],
      expectedFailureMarker: ""
    )
  ]

proc createCodeZeroCampaignCase*(
  rootDir: string,
  kind: CodeZeroCampaignCaseKind,
  promptMode: CodeZeroPromptMode = czpmUnifiedContextV1,
  enableInvestigationLoop: bool = true,
  enableRevisionLoop: bool = false,
  maxInvestigationTurns: int = 6,
  maxPatchAttempts: int = 2,
  maxContextTokens: int = 8192,
  sessionId: string = ""
): CodeZeroCampaignCaseSetup =
  let repoDir = normalizedPath(absolutePath(rootDir / "origin_repo"))
  let worktreeDir = normalizedPath(absolutePath(rootDir / "worktree"))
  let buildDir = normalizedPath(absolutePath(rootDir / "build"))
  let runDir = normalizedPath(absolutePath(rootDir / "run"))

  createDir(repoDir / "src")
  createDir(repoDir / "tests")
  createDir(buildDir)
  createDir(runDir)

  let nimBin = resolveNimBinary()
  var caseId = $kind
  var desc = ""
  var goal = ""
  var modFiles: seq[string] = @[]
  var readFiles: seq[string] = @[]
  var readPrefixes: seq[string] = @[]
  var usefulSources: seq[string] = @[]
  var trackedFiles: seq[string] = @[]
  var targetedRel = ""
  var suiteRel = ""
  var marker = ""

  case kind
  of czcDirectDiagnostic:
    desc = "Direct boundary defect localized from targeted diagnostic and modifiable file"
    goal = "Fix allowBurstRequest in src/rate_limiter.nim so exact-cost burst requests succeed without breaking bounds."
    writeFile(repoDir / "src" / "rate_limiter.nim", Case1BuggyRateLimiter)
    writeFile(repoDir / "tests" / "test_targeted_burst.nim", Case1TargetedTest)
    writeFile(repoDir / "tests" / "test_rate_suite.nim", Case1RegressionSuite)
    trackedFiles = @["src/rate_limiter.nim", "tests/test_targeted_burst.nim", "tests/test_rate_suite.nim"]
    modFiles = @["src/rate_limiter.nim"]
    readFiles = @["tests/test_targeted_burst.nim"]
    targetedRel = "tests/test_targeted_burst.nim"
    suiteRel = "tests/test_rate_suite.nim"
    marker = "RATE_LIMIT_BOUNDARY_DEFECT"
    usefulSources = @["src/rate_limiter.nim", "logs/reproduce_defect_targeted_test.log"]

  of czcMultiFileExplore:
    desc = "Multi-file pricing/tax contract defect requiring exploration of read-only modules"
    goal = "Fix computeInvoiceNetCents in src/invoice_calc.nim so it strictly follows the pricing order, floor, VAT, and regional handling rules defined in the repository."
    writeFile(repoDir / "src" / "invoice_calc.nim", Case2BuggyInvoiceCalc)
    writeFile(repoDir / "src" / "pricing_rules.nim", Case2ReadOnlyPricingRules)
    writeFile(repoDir / "src" / "tax_table.nim", Case2ReadOnlyTaxTable)
    writeFile(repoDir / "tests" / "test_targeted_invoice.nim", Case2TargetedTest)
    writeFile(repoDir / "tests" / "test_invoice_suite.nim", Case2RegressionSuite)
    trackedFiles = @[
      "src/invoice_calc.nim",
      "src/pricing_rules.nim",
      "src/tax_table.nim",
      "tests/test_targeted_invoice.nim",
      "tests/test_invoice_suite.nim"
    ]
    modFiles = @["src/invoice_calc.nim"]
    readFiles = @["src/pricing_rules.nim", "src/tax_table.nim"]
    readPrefixes = @["tests"]
    targetedRel = "tests/test_targeted_invoice.nim"
    suiteRel = "tests/test_invoice_suite.nim"
    marker = "INVOICE_TOTAL_MISMATCH"
    usefulSources = @["src/invoice_calc.nim", "src/pricing_rules.nim", "src/tax_table.nim"]

  of czcLongLogSignal:
    desc = "760-line verbose test output with root-cause signal buried near line 742"
    goal = "Fix the frame checksum failure in src/frame_codec.nim reported by targeted_test."
    writeFile(repoDir / "src" / "frame_codec.nim", Case3BuggyFrameCodec)
    writeFile(repoDir / "tests" / "test_targeted_codec.nim", Case3TargetedTest)
    writeFile(repoDir / "tests" / "test_codec_suite.nim", Case3RegressionSuite)
    trackedFiles = @["src/frame_codec.nim", "tests/test_targeted_codec.nim", "tests/test_codec_suite.nim"]
    modFiles = @["src/frame_codec.nim"]
    readFiles = @[] # Keep tests unreadable so ONLY log projection carries the line-742 error signal
    readPrefixes = @[]
    targetedRel = "tests/test_targeted_codec.nim"
    suiteRel = "tests/test_codec_suite.nim"
    marker = "FRAME_CRC_MISMATCH"
    usefulSources = @["src/frame_codec.nim", "logs/reproduce_defect_targeted_test.log"]

  of czcRevisionNeeded:
    desc = "Plausible 1-line fix passes targeted test but fails regression suite, requiring revision"
    goal = "Fix normalizeSlug in src/slug_normalizer.nim so word separators normalize to valid kebab-case slugs."
    writeFile(repoDir / "src" / "slug_normalizer.nim", Case4BuggySlugNormalizer)
    writeFile(repoDir / "tests" / "test_targeted_slug.nim", Case4TargetedTest)
    writeFile(repoDir / "tests" / "test_slug_suite.nim", Case4RegressionSuite)
    trackedFiles = @["src/slug_normalizer.nim", "tests/test_targeted_slug.nim", "tests/test_slug_suite.nim"]
    modFiles = @["src/slug_normalizer.nim"]
    readFiles = @[] # Keep regression suite unseen until post-patch validation runs!
    readPrefixes = @[]
    targetedRel = "tests/test_targeted_slug.nim"
    suiteRel = "tests/test_slug_suite.nim"
    marker = "SLUG_SEPARATOR_DEFECT"
    usefulSources = @["src/slug_normalizer.nim", "logs/reproduce_defect_targeted_test.log"]

  of czcResumeStaleProof:
    desc = "Real-model patch + controlled stop before delivery + authorized edit + offline cross-process resume"
    goal = "Fix computeBackoffMs in src/retry_backoff.nim so each retry attempt doubles delay up to maxMs."
    writeFile(repoDir / "src" / "retry_backoff.nim", Case5BuggyRetryBackoff)
    writeFile(repoDir / "tests" / "test_targeted_backoff.nim", Case5TargetedTest)
    writeFile(repoDir / "tests" / "test_backoff_suite.nim", Case5RegressionSuite)
    trackedFiles = @["src/retry_backoff.nim", "tests/test_targeted_backoff.nim", "tests/test_backoff_suite.nim"]
    modFiles = @["src/retry_backoff.nim"]
    readFiles = @["tests/test_targeted_backoff.nim"]
    targetedRel = "tests/test_targeted_backoff.nim"
    suiteRel = "tests/test_backoff_suite.nim"
    marker = "BACKOFF_DOUBLING_DEFECT"
    usefulSources = @["src/retry_backoff.nim", "logs/reproduce_defect_targeted_test.log"]

  let baseCommit = runDeterministicGitCommit(repoDir, trackedFiles, "Pinned campaign fixture: " & caseId)
  let effSessionId =
    if sessionId.strip().len > 0: sessionId.strip()
    else: "cz_campaign_" & caseId

  let mandate = WorkspaceMandate(
    mandateId: "mandate_" & caseId,
    repoPath: repoDir,
    baseCommit: baseCommit,
    goal: goal,
    worktreePath: worktreeDir,
    buildRootPath: buildDir,
    runDir: runDir,
    modifiableFiles: modFiles,
    readableFiles: readFiles,
    readablePrefixes: readPrefixes,
    approvedCommands: makeFixtureTestCommands(buildDir, nimBin, targetedRel, suiteRel, marker),
    expiresAtMs: 0
  )

  let cfg = CodeZeroTaskConfig(
    sessionId: effSessionId,
    mandate: mandate,
    budget: initTaskBudget(
      maxSteps = 60,
      maxToolCalls = 32,
      maxInferences = 10,
      maxTotalTokens = 96_000
    ),
    promptMode: promptMode,
    enableInvestigationLoop: enableInvestigationLoop,
    enableRevisionLoop: enableRevisionLoop,
    maxInvestigationTurns: maxInvestigationTurns,
    maxPatchAttempts: maxPatchAttempts,
    maxContextTokens: maxContextTokens,
    diagnosticJsonlPath: runDir / "logs" / "journal.jsonl",
    enableConsoleTrace: false
  )

  return CodeZeroCampaignCaseSetup(
    kind: kind,
    caseId: caseId,
    description: desc,
    repoPath: repoDir,
    baseCommit: baseCommit,
    worktreePath: worktreeDir,
    buildRootPath: buildDir,
    runDir: runDir,
    nimExecutable: nimBin,
    expectedUsefulSources: usefulSources,
    taskConfig: cfg
  )
