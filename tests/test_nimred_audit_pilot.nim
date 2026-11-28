## tests/test_nimred_audit_pilot.nim - Offline recipe for NimRed audit pilot
## ========================================================================
## 1. Nominal fixture → conforme / non_conforme / indetermine + verify
## 2. Before/after corrected export (MFA + backup)
## 3. Cross-process resume after first finding; stale proof when source mutates
## 4. CLI compile + subprocess smoke (no network)

import std/[json, options, os, osproc, strutils, unittest]
import ../examples/nimred/nimred_audit

proc findingByRule(rep: AuditReport, ruleId: string): Option[AuditFinding] =
  for f in rep.findings:
    if f.ruleId == ruleId:
      return some(f)
  none(AuditFinding)

suite "NimRed Audit Pilot — fixture recipe (offline, Autonomous No-SQL)":

  test "1. Nominal: three verdicts + verify fingerprints":
    let root = getTempDir() / ("nimred_audit_nominal_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let setup = initAuditFixture(root, variant = "nominal")
    let outcome = waitFor runAuditTask(setup.cfg)
    check outcome.status == "tosCompleted"
    check outcome.report.isSome
    let rep = outcome.report.get()
    check rep.findings.len == 3

    let mfa = findingByRule(rep, $aridAdminMfa).get()
    let ret = findingByRule(rep, $aridLogRetention).get()
    let bak = findingByRule(rep, $aridBackupFreshness).get()
    check mfa.verdict == avNonConforme
    check ret.verdict == avConforme
    check bak.verdict == avIndetermine
    check "absente" in bak.reason.toLowerAscii() or "manquante" in bak.reason.toLowerAscii() or
          "absent" in bak.reason.toLowerAscii()
    check mfa.sourceFingerprint.len == 16
    check ret.sourceFingerprint.len == 16
    check fileExists(outcome.findingsPath)
    check fileExists(outcome.reportPath)

    let manifest = loadInputManifest(setup.inputDir)
    let v = verifyAuditReport(rep, setup.inputDir, manifest, outcome.effectiveReference)
    check v.passed
    check v.checkedFindings == 3
    check outcome.effectiveReference.referenceId == setup.cfg.reference.referenceId
    check outcome.effectiveReference.logRetentionDaysMin == 90

  test "2. Before/after correction: MFA and backup change with proof":
    let root = getTempDir() / ("nimred_audit_before_after_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let beforeRoot = root / "before"
    let afterRoot = root / "after"
    let before = initAuditFixture(beforeRoot, variant = "nominal")
    let after = initAuditFixture(afterRoot, variant = "corrected")

    let outBefore = waitFor runAuditTask(before.cfg)
    let outAfter = waitFor runAuditTask(after.cfg)
    let rb = outBefore.report.get()
    let ra = outAfter.report.get()

    let mfaB = findingByRule(rb, $aridAdminMfa).get()
    let mfaA = findingByRule(ra, $aridAdminMfa).get()
    check mfaB.verdict == avNonConforme
    check mfaA.verdict == avConforme
    check mfaB.sourceFingerprint != mfaA.sourceFingerprint
    check mfaB.sourceFile == mfaA.sourceFile

    let bakB = findingByRule(rb, $aridBackupFreshness).get()
    let bakA = findingByRule(ra, $aridBackupFreshness).get()
    check bakB.verdict == avIndetermine
    check bakA.verdict == avConforme
    check bakB.sourceFingerprint != bakA.sourceFingerprint

    let retB = findingByRule(rb, $aridLogRetention).get()
    let retA = findingByRule(ra, $aridLogRetention).get()
    check retB.verdict == avConforme
    check retA.verdict == avConforme
    check retB.observedValue == retA.observedValue

  test "3. Resume after first finding matches continuous; stale source invalidates":
    let root = getTempDir() / ("nimred_audit_resume_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let contRoot = root / "continuous"
    let splitRoot = root / "split"
    let cont = initAuditFixture(contRoot, variant = "nominal")
    let split = initAuditFixture(splitRoot, variant = "nominal")

    let continuous = waitFor runAuditTask(cont.cfg)
    check continuous.status == "tosCompleted"
    let contRep = continuous.report.get()

    let part1 = waitFor runAuditTask(
      split.cfg,
      stopAfterStep = "evaluate_admin_mfa_required"
    )
    check part1.status in ["tosSuspended", "tosCompleted"]
    check fileExists(split.cfg.runDir / "audit_checkpoint.json")

    # Mutate IAM export between processes → MFA proof must reopen.
    writeFile(
      split.inputDir / "exports" / "iam_admins.json",
      $(%*{
        "admins": [
          {"id": "admin-1", "username": "alice", "mfaEnabled": true},
          {"id": "admin-2", "username": "bob", "mfaEnabled": true}
        ]
      }) & "\n"
    )

    let part2 = waitFor resumeAuditTask(
      split.cfg,
      split.cfg.runDir / "audit_checkpoint.json"
    )
    check part2.status == "tosCompleted"
    check part2.report.isSome
    let splitRep = part2.report.get()
    let mfaSplit = findingByRule(splitRep, $aridAdminMfa).get()
    check mfaSplit.verdict == avConforme
    # Continuous still had non_conforme; resumed run must not present that as current.
    let mfaCont = findingByRule(contRep, $aridAdminMfa).get()
    check mfaCont.verdict == avNonConforme
    check mfaSplit.sourceFingerprint != mfaCont.sourceFingerprint

    let retSplit = findingByRule(splitRep, $aridLogRetention).get()
    check retSplit.verdict == avConforme
    check retSplit.observedValue == findingByRule(contRep, $aridLogRetention).get().observedValue

    let manifest = loadInputManifest(split.inputDir)
    let v = verifyAuditReport(splitRep, split.inputDir, manifest, part2.effectiveReference)
    check v.passed

  test "3b. Clean resume without mutation matches continuous findings":
    let root = getTempDir() / ("nimred_audit_resume_clean_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let contRoot = root / "continuous"
    let splitRoot = root / "split"
    let cont = initAuditFixture(contRoot, variant = "nominal")
    let split = initAuditFixture(splitRoot, variant = "nominal")

    let continuous = waitFor runAuditTask(cont.cfg)
    let part1 = waitFor runAuditTask(
      split.cfg,
      stopAfterStep = "evaluate_admin_mfa_required"
    )
    discard part1
    let part2 = waitFor resumeAuditTask(
      split.cfg,
      split.cfg.runDir / "audit_checkpoint.json"
    )
    check part2.status == "tosCompleted"
    let a = continuous.report.get()
    let b = part2.report.get()
    check a.findings.len == b.findings.len
    for i in 0 ..< a.findings.len:
      check a.findings[i].ruleId == b.findings[i].ruleId
      check a.findings[i].verdict == b.findings[i].verdict
      check a.findings[i].observedValue == b.findings[i].observedValue
      check a.findings[i].sourceFingerprint == b.findings[i].sourceFingerprint

  test "4. verify fails when source is modified after report":
    let root = getTempDir() / ("nimred_audit_verify_fail_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let setup = initAuditFixture(root, variant = "nominal")
    let outcome = waitFor runAuditTask(setup.cfg)
    let rep = outcome.report.get()

    writeFile(
      setup.inputDir / "exports" / "logging_policy.json",
      $(%*{"retentionDays": 30, "destinations": ["siem-primary"]}) & "\n"
    )
    let manifest = loadInputManifest(setup.inputDir)
    let v = verifyAuditReport(rep, setup.inputDir, manifest, outcome.effectiveReference)
    check v.passed == false
    check v.errors.len > 0
    var sawFp = false
    for e in v.errors:
      if "modifiée" in e or "divergente" in e or "différent" in e:
        sawFp = true
    check sawFp

  test "5. CLI compiles offline and runs init+run+verify":
    let repoRoot = getCurrentDir()
    let binDir = repoRoot / "build" / "tests"
    createDir(binDir)
    let bin = binDir / "nimred_audit_cli_testbin"
    let compile = execCmdEx(
      "nim c -d:nimagentNoNetwork -u:ssl --path:src -o:" & quoteShell(bin) &
      " " & quoteShell(repoRoot / "examples" / "nimred_audit_cli.nim")
    )
    check compile.exitCode == 0
    check fileExists(bin)

    let demo = getTempDir() / ("nimred_audit_cli_demo_" & $nowUnixMs())
    if dirExists(demo): removeDir(demo)
    defer:
      if dirExists(demo): removeDir(demo)

    proc lastJsonObject(raw: string): JsonNode =
      var last = newJNull()
      for line in raw.splitLines():
        let s = line.strip()
        if s.startsWith("{") and s.endsWith("}"):
          try:
            last = parseJson(s)
          except CatchableError:
            discard
      last

    let runOut = execCmdEx(
      quoteShell(bin) & " --init-fixture=" & quoteShell(demo) & " --run"
    )
    check runOut.exitCode == 0
    let runJson = lastJsonObject(runOut.output)
    check runJson.kind == JObject
    check runJson{"status"}.getStr("") == "tosCompleted"
    check runJson{"independentVerification"}{"passed"}.getBool(false)

    let verifyOut = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") & " --verify"
    )
    check verifyOut.exitCode == 0
    let verifyJson = lastJsonObject(verifyOut.output)
    check verifyJson.kind == JObject
    check verifyJson{"passed"}.getBool(false)
    check verifyJson{"independentVerification"}{"passed"}.getBool(false)

  test "5b. CLI: retention threshold 90→180 (same id/version) re-evaluates":
    let repoRoot = getCurrentDir()
    let bin = repoRoot / "build" / "tests" / "nimred_audit_cli_testbin"
    if not fileExists(bin):
      let compile = execCmdEx(
        "nim c -d:nimagentNoNetwork -u:ssl --path:src -o:" & quoteShell(bin) &
        " " & quoteShell(repoRoot / "examples" / "nimred_audit_cli.nim")
      )
      check compile.exitCode == 0

    proc lastJsonObject(raw: string): JsonNode =
      var last = newJNull()
      for line in raw.splitLines():
        let s = line.strip()
        if s.startsWith("{") and s.endsWith("}"):
          try: last = parseJson(s)
          except CatchableError: discard
      last

    let demo = getTempDir() / ("nimred_audit_cli_refchange_" & $nowUnixMs())
    if dirExists(demo): removeDir(demo)
    defer:
      if dirExists(demo): removeDir(demo)

    let part1 = execCmdEx(
      quoteShell(bin) & " --init-fixture=" & quoteShell(demo) &
      " --run --stop-after=evaluate_admin_mfa_required"
    )
    check part1.exitCode == 0
    let cp = demo / "run" / "audit_checkpoint.json"
    check fileExists(cp)

    # Same referenceId/version; only the retention threshold changes (90 → 180).
    # Nominal logging_policy has 120 days → must become non_conforme under 180.
    var refNode = parseFile(demo / "input" / "reference.json")
    let keptId = refNode{"referenceId"}.getStr("")
    let keptVersion = refNode{"referenceVersion"}.getStr("")
    refNode["logRetentionDaysMin"] = %180
    writeFile(demo / "input" / "reference.json", refNode.pretty() & "\n")

    let part2 = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") &
      " --resume=" & quoteShell(cp)
    )
    check part2.exitCode == 0
    let resumeJson = lastJsonObject(part2.output)
    check resumeJson{"status"}.getStr("") == "tosCompleted"
    check resumeJson{"independentVerification"}{"passed"}.getBool(false)
    check resumeJson{"effectiveReference"}{"referenceId"}.getStr("") == keptId
    check resumeJson{"effectiveReference"}{"referenceVersion"}.getStr("") == keptVersion
    check resumeJson{"effectiveReference"}{"logRetentionDaysMin"}.getInt(0) == 180
    var sawRetention = false
    if resumeJson.hasKey("findings") and resumeJson["findings"].kind == JArray:
      for f in resumeJson["findings"]:
        if f{"ruleId"}.getStr("") == $aridLogRetention:
          check f{"verdict"}.getStr("") == "non_conforme"
          check f{"expectedThreshold"}.getStr("") == "180 days"
          check f{"observedValue"}.getStr("") == "120"
          sawRetention = true
    check sawRetention

    let verifyOut = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") & " --verify"
    )
    check verifyOut.exitCode == 0
    let verifyJson = lastJsonObject(verifyOut.output)
    check verifyJson{"independentVerification"}{"passed"}.getBool(false)
    check verifyJson{"effectiveReference"}{"logRetentionDaysMin"}.getInt(0) == 180

  test "5b2. CLI: clean resume reuses verified findings":
    let repoRoot = getCurrentDir()
    let bin = repoRoot / "build" / "tests" / "nimred_audit_cli_testbin"
    if not fileExists(bin):
      let compile = execCmdEx(
        "nim c -d:nimagentNoNetwork -u:ssl --path:src -o:" & quoteShell(bin) &
        " " & quoteShell(repoRoot / "examples" / "nimred_audit_cli.nim")
      )
      check compile.exitCode == 0

    proc lastJsonObject(raw: string): JsonNode =
      var last = newJNull()
      for line in raw.splitLines():
        let s = line.strip()
        if s.startsWith("{") and s.endsWith("}"):
          try: last = parseJson(s)
          except CatchableError: discard
      last

    let demo = getTempDir() / ("nimred_audit_cli_clean_resume_" & $nowUnixMs())
    if dirExists(demo): removeDir(demo)
    defer:
      if dirExists(demo): removeDir(demo)

    let part1 = execCmdEx(
      quoteShell(bin) & " --init-fixture=" & quoteShell(demo) &
      " --run --stop-after=evaluate_admin_mfa_required"
    )
    check part1.exitCode == 0
    let cp = demo / "run" / "audit_checkpoint.json"
    let part2 = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") &
      " --resume=" & quoteShell(cp)
    )
    check part2.exitCode == 0
    let resumeJson = lastJsonObject(part2.output)
    check resumeJson{"status"}.getStr("") == "tosCompleted"
    check resumeJson{"independentVerification"}{"passed"}.getBool(false)
    check resumeJson{"effectiveReference"}{"logRetentionDaysMin"}.getInt(0) == 90
    var sawRetentionOk = false
    if resumeJson.hasKey("findings") and resumeJson["findings"].kind == JArray:
      for f in resumeJson["findings"]:
        if f{"ruleId"}.getStr("") == $aridLogRetention:
          check f{"verdict"}.getStr("") == "conforme"
          check f{"expectedThreshold"}.getStr("") == "90 days"
          sawRetentionOk = true
    check sawRetentionOk

  test "5c. CLI: independentVerification.passed false exits nonzero":
    let repoRoot = getCurrentDir()
    let bin = repoRoot / "build" / "tests" / "nimred_audit_cli_testbin"
    if not fileExists(bin):
      let compile = execCmdEx(
        "nim c -d:nimagentNoNetwork -u:ssl --path:src -o:" & quoteShell(bin) &
        " " & quoteShell(repoRoot / "examples" / "nimred_audit_cli.nim")
      )
      check compile.exitCode == 0

    proc lastJsonObject(raw: string): JsonNode =
      var last = newJNull()
      for line in raw.splitLines():
        let s = line.strip()
        if s.startsWith("{") and s.endsWith("}"):
          try: last = parseJson(s)
          except CatchableError: discard
      last

    let demo = getTempDir() / ("nimred_audit_cli_indep_fail_" & $nowUnixMs())
    if dirExists(demo): removeDir(demo)
    defer:
      if dirExists(demo): removeDir(demo)

    let runOut = execCmdEx(
      quoteShell(bin) & " --init-fixture=" & quoteShell(demo) & " --run"
    )
    check runOut.exitCode == 0

    # Tamper a finding field while leaving sources untouched → verify fails.
    var findings = parseFile(demo / "run" / "findings.json")
    check findings["findings"].kind == JArray
    for i in 0 ..< findings["findings"].len:
      if findings["findings"][i]{"ruleId"}.getStr("") == $aridLogRetention:
        findings["findings"][i]["observedValue"] = %"999"
    writeFile(demo / "run" / "findings.json", findings.pretty() & "\n")

    let verifyOut = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") & " --verify"
    )
    check verifyOut.exitCode != 0
    let verifyJson = lastJsonObject(verifyOut.output)
    check verifyJson{"independentVerification"}{"passed"}.getBool(true) == false
    check verifyJson{"passed"}.getBool(true) == false

  test "5d. CLI: proof source change → verify passed:false, nonzero exit":
    let repoRoot = getCurrentDir()
    let bin = repoRoot / "build" / "tests" / "nimred_audit_cli_testbin"
    if not fileExists(bin):
      let compile = execCmdEx(
        "nim c -d:nimagentNoNetwork -u:ssl --path:src -o:" & quoteShell(bin) &
        " " & quoteShell(repoRoot / "examples" / "nimred_audit_cli.nim")
      )
      check compile.exitCode == 0

    proc lastJsonObject(raw: string): JsonNode =
      var last = newJNull()
      for line in raw.splitLines():
        let s = line.strip()
        if s.startsWith("{") and s.endsWith("}"):
          try: last = parseJson(s)
          except CatchableError: discard
      last

    let demo = getTempDir() / ("nimred_audit_cli_proof_change_" & $nowUnixMs())
    if dirExists(demo): removeDir(demo)
    defer:
      if dirExists(demo): removeDir(demo)

    let runOut = execCmdEx(
      quoteShell(bin) & " --init-fixture=" & quoteShell(demo) & " --run"
    )
    check runOut.exitCode == 0

    writeFile(
      demo / "input" / "exports" / "logging_policy.json",
      $(%*{"retentionDays": 30, "destinations": ["siem-primary"]}) & "\n"
    )
    let verifyOut = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") & " --verify"
    )
    check verifyOut.exitCode != 0
    let verifyJson = lastJsonObject(verifyOut.output)
    check verifyJson{"independentVerification"}{"passed"}.getBool(true) == false
    check verifyJson{"passed"}.getBool(true) == false
    var sawReason = false
    if verifyJson.hasKey("errors") and verifyJson["errors"].kind == JArray:
      for e in verifyJson["errors"]:
        let s = e.getStr("")
        if "modifiée" in s or "divergente" in s or "différent" in s or "empreinte" in s.toLowerAscii():
          sawReason = true
    if verifyJson.hasKey("independentVerification") and
       verifyJson["independentVerification"].hasKey("errors"):
      for e in verifyJson["independentVerification"]["errors"]:
        let s = e.getStr("")
        if s.len > 0: sawReason = true
    check sawReason

  test "5e0. CLI: reference.json {} must be rejected (no parser defaults)":
    ## Red reproduction (pre-fix): empty object was admitted via referenceFromJson
    ## defaults (ref_default / retention 90) with exit 0 and independentVerification.passed.
    let repoRoot = getCurrentDir()
    let bin = repoRoot / "build" / "tests" / "nimred_audit_cli_testbin"
    if not fileExists(bin):
      let compile = execCmdEx(
        "nim c -d:nimagentNoNetwork -u:ssl --path:src -o:" & quoteShell(bin) &
        " " & quoteShell(repoRoot / "examples" / "nimred_audit_cli.nim")
      )
      check compile.exitCode == 0

    proc lastJsonObject(raw: string): JsonNode =
      var last = newJNull()
      for line in raw.splitLines():
        let s = line.strip()
        if s.startsWith("{") and s.endsWith("}"):
          try: last = parseJson(s)
          except CatchableError: discard
      last

    let demo = getTempDir() / ("nimred_audit_cli_empty_ref_" & $nowUnixMs())
    if dirExists(demo): removeDir(demo)
    defer:
      if dirExists(demo): removeDir(demo)

    discard execCmdEx(
      quoteShell(bin) & " --init-fixture=" & quoteShell(demo)
    )
    writeFile(demo / "input" / "reference.json", "{}\n")

    let runOut = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") & " --run"
    )
    check runOut.exitCode != 0
    let runJson = lastJsonObject(runOut.output)
    check runJson.kind == JObject
    check runJson{"independentVerification"}{"passed"}.getBool(true) == false
    let errText = (runOut.output & "\n" & runJson.pretty()).toLowerAscii()
    check(
      "reference.json" in errText or
      "référentiel" in errText or
      "referentiel" in errText or
      "champ" in errText
    )
    check runJson{"effectiveReference"}{"referenceId"}.getStr("") != "ref_default"
    check runJson{"status"}.getStr("") != "tosCompleted"

  test "5e. omitted reference.json falls back to embedded config reference":
    let root = getTempDir() / ("nimred_audit_embedded_ref_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let setup = initAuditFixture(root, variant = "nominal")
    removeFile(setup.inputDir / "reference.json")
    check not fileExists(setup.inputDir / "reference.json")

    let outcome = waitFor runAuditTask(setup.cfg)
    check outcome.status == "tosCompleted"
    check outcome.report.isSome
    check outcome.effectiveReference.referenceId == setup.cfg.reference.referenceId
    check outcome.effectiveReference.logRetentionDaysMin == 90
    let ret = findingByRule(outcome.report.get(), $aridLogRetention).get()
    check ret.verdict == avConforme
    check ret.expectedThreshold == "90 days"

    # Standalone resolution with empty embed and no file → explicit migration error.
    var raised = false
    var msg = ""
    try:
      discard resolveEffectiveReference(setup.inputDir, AuditReference())
    except CatchableError as e:
      raised = true
      msg = e.msg
    check raised
    check "Référentiel manquant" in msg or "Migrez" in msg

    # Present-but-corrupt file must not silently fall back.
    writeFile(setup.inputDir / "reference.json", "{not-json\n")
    var raisedCorrupt = false
    var corruptMsg = ""
    try:
      discard resolveEffectiveReference(setup.inputDir, setup.cfg.reference)
    except CatchableError as e:
      raisedCorrupt = true
      corruptMsg = e.msg
    check raisedCorrupt
    check "illisible" in corruptMsg

  test "5e1. empty/invalid reference.json rejected even with valid embedded config":
    let root = getTempDir() / ("nimred_audit_empty_ref_api_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let setup = initAuditFixture(root, variant = "nominal")
    writeFile(setup.inputDir / "reference.json", "{}\n")
    var raised = false
    var msg = ""
    try:
      discard waitFor runAuditTask(setup.cfg)
    except CatchableError as e:
      raised = true
      msg = e.msg
    check raised
    check "reference.json" in msg
    check(
      "referenceId" in msg or "champ" in msg.toLowerAscii() or
      "manquant" in msg.toLowerAscii()
    )
    check not fileExists(setup.cfg.runDir / "findings.json")

    writeFile(
      setup.inputDir / "reference.json",
      $(%*{
        "referenceId": "org_security_baseline",
        "referenceVersion": "2026-11-11",
        "adminMfaRequired": true,
        "logRetentionDaysMin": "ninety",
        "backupMaxAgeDays": 7,
        "asOfDate": "2026-11-11"
      }) & "\n"
    )
    raised = false
    msg = ""
    try:
      discard waitFor runAuditTask(setup.cfg)
    except CatchableError as e:
      raised = true
      msg = e.msg
    check raised
    check "logRetentionDaysMin" in msg

  test "5e2. valid file wins over divergent embedded; incomplete embedded alone fails":
    let root = getTempDir() / ("nimred_audit_file_vs_embed_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let setup = initAuditFixture(root, variant = "nominal")
    var divergent = setup.cfg
    divergent.reference.logRetentionDaysMin = 999
    divergent.referenceNode = %*{
      "referenceId": "embedded_only",
      "referenceVersion": "embed-1",
      "adminMfaRequired": true,
      "logRetentionDaysMin": 999,
      "backupMaxAgeDays": 7,
      "asOfDate": "2026-11-11"
    }
    let outcome = waitFor runAuditTask(divergent)
    check outcome.status == "tosCompleted"
    check outcome.effectiveReference.referenceId == "org_security_baseline"
    check outcome.effectiveReference.logRetentionDaysMin == 90

    removeFile(setup.inputDir / "reference.json")
    var incomplete = setup.cfg
    incomplete.reference = AuditReference()
    incomplete.referenceNode = %*{
      "referenceId": "partial",
      "referenceVersion": "1"
    }
    var raised = false
    var msg = ""
    try:
      discard waitFor runAuditTask(incomplete)
    except CatchableError as e:
      raised = true
      msg = e.msg
    check raised
    check "adminMfaRequired" in msg or "logRetentionDaysMin" in msg or "asOfDate" in msg

    # Complete embedded (file still absent) must pass the same contract.
    var completeEmbed = setup.cfg
    completeEmbed.reference = AuditReference()
    completeEmbed.referenceNode = %*{
      "referenceId": "embedded_ok",
      "referenceVersion": "e1",
      "adminMfaRequired": false,
      "logRetentionDaysMin": 90,
      "backupMaxAgeDays": 7,
      "asOfDate": "2026-11-11"
    }
    let embedOut = waitFor runAuditTask(completeEmbed)
    check embedOut.status == "tosCompleted"
    check embedOut.effectiveReference.referenceId == "embedded_ok"
    check embedOut.effectiveReference.adminMfaRequired == false

  test "5e3. resume rejects when live reference becomes invalid; verify alone too":
    let repoRoot = getCurrentDir()
    let bin = repoRoot / "build" / "tests" / "nimred_audit_cli_testbin"
    if not fileExists(bin):
      let compile = execCmdEx(
        "nim c -d:nimagentNoNetwork -u:ssl --path:src -o:" & quoteShell(bin) &
        " " & quoteShell(repoRoot / "examples" / "nimred_audit_cli.nim")
      )
      check compile.exitCode == 0

    proc lastJsonObject(raw: string): JsonNode =
      var last = newJNull()
      for line in raw.splitLines():
        let s = line.strip()
        if s.startsWith("{") and s.endsWith("}"):
          try: last = parseJson(s)
          except CatchableError: discard
      last

    let demo = getTempDir() / ("nimred_audit_cli_ref_invalid_resume_" & $nowUnixMs())
    if dirExists(demo): removeDir(demo)
    defer:
      if dirExists(demo): removeDir(demo)

    let part1 = execCmdEx(
      quoteShell(bin) & " --init-fixture=" & quoteShell(demo) &
      " --run --stop-after=evaluate_admin_mfa_required"
    )
    check part1.exitCode == 0
    let cp = demo / "run" / "audit_checkpoint.json"
    writeFile(demo / "input" / "reference.json", "{}\n")
    let part2 = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") &
      " --resume=" & quoteShell(cp)
    )
    check part2.exitCode != 0
    let resumeJson = lastJsonObject(part2.output)
    check resumeJson{"independentVerification"}{"passed"}.getBool(true) == false

    writeFile(
      demo / "input" / "reference.json",
      $(%*{
        "referenceId": "org_security_baseline",
        "referenceVersion": "2026-11-11",
        "adminMfaRequired": true,
        "logRetentionDaysMin": 90,
        "backupMaxAgeDays": 7,
        "asOfDate": "2026-11-11"
      }) & "\n"
    )
    let full = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") & " --run"
    )
    check full.exitCode == 0
    writeFile(demo / "input" / "reference.json", "{}\n")
    let verifyOut = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") & " --verify"
    )
    check verifyOut.exitCode != 0
    let verifyJson = lastJsonObject(verifyOut.output)
    check verifyJson{"independentVerification"}{"passed"}.getBool(true) == false

  test "6. verify detects threshold/value/reference drift with identical verdict":
    let root = getTempDir() / ("nimred_audit_verify_fields_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let setup = initAuditFixture(root, variant = "corrected")
    let outcome = waitFor runAuditTask(setup.cfg)
    var rep = outcome.report.get()
    let manifest = loadInputManifest(setup.inputDir)
    let effectiveRef = outcome.effectiveReference

    # Seuil altéré alors que le verdict recalculé reste conforme (120 >= 90 et >= 30).
    var repThreshold = rep
    for i in 0 ..< repThreshold.findings.len:
      if repThreshold.findings[i].ruleId == $aridLogRetention:
        repThreshold.findings[i].expectedThreshold = "30 days"
    let vThreshold = verifyAuditReport(repThreshold, setup.inputDir, manifest, effectiveRef)
    check vThreshold.passed == false
    var sawThreshold = false
    for e in vThreshold.errors:
      if "Seuil attendu divergent" in e: sawThreshold = true
    check sawThreshold

    # Valeur observée altérée, verdict toujours conforme.
    var repValue = rep
    for i in 0 ..< repValue.findings.len:
      if repValue.findings[i].ruleId == $aridLogRetention:
        repValue.findings[i].observedValue = "999"
    let vValue = verifyAuditReport(repValue, setup.inputDir, manifest, effectiveRef)
    check vValue.passed == false
    var sawValue = false
    for e in vValue.errors:
      if "Valeur observée divergente" in e: sawValue = true
    check sawValue

    # Référentiel divergente sans toucher aux sources.
    var altRef = effectiveRef
    altRef.referenceVersion = "tampered-version"
    let vRef = verifyAuditReport(rep, setup.inputDir, manifest, altRef)
    check vRef.passed == false
    var sawRef = false
    for e in vRef.errors:
      if "Version de référentiel divergente" in e: sawRef = true
    check sawRef

  test "7. rejected path fails the shared read gate for run and verify":
    let root = getTempDir() / ("nimred_audit_path_gate_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let setup = initAuditFixture(root, variant = "nominal")
    # Inject a path escape into the admitted manifest.
    writeFile(
      setup.inputDir / "manifest.json",
      $(%*{
        "manifestId": "audit_manifest_escape",
        "inputLabel": "escape",
        "admittedFiles": [
          {
            "relativePath": "../outside.json",
            "role": "iam_admins",
            "description": "path escape"
          },
          {
            "relativePath": "exports/logging_policy.json",
            "role": "logging_policy",
            "description": "ok"
          },
          {
            "relativePath": "exports/backup_status.json",
            "role": "backup_status",
            "description": "ok"
          }
        ]
      }) & "\n"
    )

    var raised = false
    try:
      discard loadInputManifest(setup.inputDir)
    except CatchableError:
      raised = true
    check raised

    # Restore a valid run first, then verify must also reject escaped report paths.
    writeFile(
      setup.inputDir / "manifest.json",
      $(%*{
        "manifestId": "audit_manifest_v1",
        "inputLabel": "nominal",
        "admittedFiles": [
          {"relativePath": "exports/iam_admins.json", "role": "iam_admins", "description": "iam"},
          {"relativePath": "exports/logging_policy.json", "role": "logging_policy", "description": "logs"},
          {"relativePath": "exports/backup_status.json", "role": "backup_status", "description": "backup"}
        ]
      }) & "\n"
    )
    let outcome = waitFor runAuditTask(setup.cfg)
    var rep = outcome.report.get()
    for i in 0 ..< rep.findings.len:
      if rep.findings[i].ruleId == $aridAdminMfa:
        rep.findings[i].sourceFile = "../outside.json"
    let manifest = loadInputManifest(setup.inputDir)
    let v = verifyAuditReport(rep, setup.inputDir, manifest, outcome.effectiveReference)
    check v.passed == false
    var sawPath = false
    for e in v.errors:
      if "Chemin de preuve divergent" in e or "hors manifeste" in e or "absente" in e:
        sawPath = true
    check sawPath

  test "8. asOfDate requires exact valid YYYY-MM-DD (no slash/trailing/invalid day)":
    proc tryAsOf(asOf: string): tuple[ok: bool, msg: string] =
      var n = %*{
        "referenceId": "org_security_baseline",
        "referenceVersion": "2026-11-11",
        "adminMfaRequired": true,
        "logRetentionDaysMin": 90,
        "backupMaxAgeDays": 7,
        "asOfDate": asOf
      }
      try:
        discard admitReferenceFromJson(n, "reference.json")
        (true, "")
      except CatchableError as e:
        (false, e.msg)
      except Defect as e:
        (false, e.msg)

    for bad in ["2026/11/11", "2026-11-11trailing", "2026-02-31", "2026-13-01"]:
      let r = tryAsOf(bad)
      check r.ok == false
      check "asOfDate" in r.msg

    let leap = tryAsOf("2024-02-29")
    check leap.ok
    let ok = tryAsOf("2026-11-11")
    check ok.ok

    # Typed path uses the same contract.
    var typed = AuditReference(
      referenceId: "org_security_baseline",
      referenceVersion: "1",
      adminMfaRequired: true,
      logRetentionDaysMin: 90,
      backupMaxAgeDays: 7,
      asOfDate: "2026/11/11"
    )
    var typedRaised = false
    try:
      discard admitReferenceValues(typed, "typed")
    except CatchableError:
      typedRaised = true
    check typedRaised

    let repoRoot = getCurrentDir()
    let bin = repoRoot / "build" / "tests" / "nimred_audit_cli_testbin"
    if not fileExists(bin):
      let compile = execCmdEx(
        "nim c -d:nimagentNoNetwork -u:ssl --path:src -o:" & quoteShell(bin) &
        " " & quoteShell(repoRoot / "examples" / "nimred_audit_cli.nim")
      )
      check compile.exitCode == 0
    let demo = getTempDir() / ("nimred_audit_cli_badasof_" & $nowUnixMs())
    if dirExists(demo): removeDir(demo)
    defer:
      if dirExists(demo): removeDir(demo)
    discard execCmdEx(quoteShell(bin) & " --init-fixture=" & quoteShell(demo))
    var refNode = parseFile(demo / "input" / "reference.json")
    refNode["asOfDate"] = %"2026-02-31"
    writeFile(demo / "input" / "reference.json", refNode.pretty() & "\n")
    let runOut = execCmdEx(
      quoteShell(bin) & " --config=" & quoteShell(demo / "audit_task_config.json") & " --run"
    )
    check runOut.exitCode != 0
    check "asOfDate" in runOut.output
    check not fileExists(demo / "run" / "findings.json")

  test "9. auditConfig load/save roundtrip preserves embedded reference":
    let root = getTempDir() / ("nimred_audit_cfg_roundtrip_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let setup = initAuditFixture(root, variant = "nominal")
    removeFile(setup.inputDir / "reference.json")
    var loaded = loadAuditConfig(setup.configPath)
    check loaded.referenceNode != nil
    check loaded.referenceNode{"referenceId"}.getStr("") == "org_security_baseline"
    check loaded.reference.referenceId.len == 0

    let copyPath = root / "audit_task_config_copy.json"
    saveAuditConfig(loaded, copyPath)
    let saved = parseFile(copyPath)
    check saved.hasKey("reference")
    check saved["reference"]{"referenceId"}.getStr("") == "org_security_baseline"
    check saved["reference"]{"referenceVersion"}.getStr("") == "2026-11-11"
    check saved["reference"]{"adminMfaRequired"}.getBool(false) == true
    check saved["reference"]{"logRetentionDaysMin"}.getInt(0) == 90
    check saved["reference"]{"backupMaxAgeDays"}.getInt(0) == 7
    check saved["reference"]{"asOfDate"}.getStr("") == "2026-11-11"

    var reloaded = loadAuditConfig(copyPath)
    let outcome = waitFor runAuditTask(reloaded)
    check outcome.status == "tosCompleted"
    check outcome.effectiveReference.referenceId == "org_security_baseline"
    check outcome.effectiveReference.logRetentionDaysMin == 90
    check outcome.effectiveReference.asOfDate == "2026-11-11"

    # File-only config: omit reference on save.
    var fileOnly = AuditTaskConfig(
      sessionId: "file_only",
      goal: setup.cfg.goal,
      inputDir: setup.inputDir,
      runDir: setup.runDir / "file_only_run",
      reference: AuditReference(),
      referenceNode: nil,
      budgetMaxSteps: 32,
      budgetMaxToolCalls: 24
    )
    writeFile(
      setup.inputDir / "reference.json",
      $(%*{
        "referenceId": "org_security_baseline",
        "referenceVersion": "2026-11-11",
        "adminMfaRequired": true,
        "logRetentionDaysMin": 90,
        "backupMaxAgeDays": 7,
        "asOfDate": "2026-11-11"
      }) & "\n"
    )
    let fileOnlyPath = root / "file_only_config.json"
    saveAuditConfig(fileOnly, fileOnlyPath)
    check parseFile(fileOnlyPath).hasKey("reference") == false

    # Incomplete embedded remains rejected after save/load.
    var incomplete = loaded
    incomplete.referenceNode = %*{
      "referenceId": "partial",
      "referenceVersion": "1"
    }
    removeFile(setup.inputDir / "reference.json")
    let incPath = root / "incomplete_config.json"
    saveAuditConfig(incomplete, incPath)
    var incLoaded = loadAuditConfig(incPath)
    var raised = false
    try:
      discard waitFor runAuditTask(incLoaded)
    except CatchableError:
      raised = true
    check raised

  test "10. optional MFA: mixed accounts are conforme with faithful observed mix":
    let root = getTempDir() / ("nimred_audit_optional_mfa_" & $nowUnixMs())
    createDir(root)
    defer:
      if dirExists(root): removeDir(root)

    let setup = initAuditFixture(root, variant = "nominal")
    var refNode = parseFile(setup.inputDir / "reference.json")
    refNode["adminMfaRequired"] = %false
    writeFile(setup.inputDir / "reference.json", refNode.pretty() & "\n")
    # Nominal IAM already has one true + one false.
    let outcome = waitFor runAuditTask(setup.cfg)
    check outcome.status == "tosCompleted"
    let mfa = findingByRule(outcome.report.get(), $aridAdminMfa).get()
    check mfa.verdict == avConforme
    check mfa.expectedThreshold == "false"
    check "1/2" in mfa.observedValue
    check "facultative" in mfa.reason.toLowerAscii() or "facultatif" in mfa.reason.toLowerAscii()

    let manifest = loadInputManifest(setup.inputDir)
    let vOk = verifyAuditReport(outcome.report.get(), setup.inputDir, manifest, outcome.effectiveReference)
    check vOk.passed

    var tampered = outcome.report.get()
    for i in 0 ..< tampered.findings.len:
      if tampered.findings[i].ruleId == $aridAdminMfa:
        tampered.findings[i].observedValue = "true"
    let vBad = verifyAuditReport(tampered, setup.inputDir, manifest, outcome.effectiveReference)
    check vBad.passed == false
    var sawObs = false
    for e in vBad.errors:
      if "Valeur observée divergente" in e: sawObs = true
    check sawObs

    # Required MFA still flags the false account.
    refNode["adminMfaRequired"] = %true
    writeFile(setup.inputDir / "reference.json", refNode.pretty() & "\n")
    createDir(setup.cfg.runDir / "required_run")
    var requiredCfg = setup.cfg
    requiredCfg.runDir = setup.cfg.runDir / "required_run"
    requiredCfg.sessionId = setup.cfg.sessionId & "_required"
    let reqOut = waitFor runAuditTask(requiredCfg)
    let mfaReq = findingByRule(reqOut.report.get(), $aridAdminMfa).get()
    check mfaReq.verdict == avNonConforme
