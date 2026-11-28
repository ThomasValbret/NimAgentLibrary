## tests/test_deep_v0.nim - Jalon C (Section 6) Verification Suite for Deep v0
## ===========================================================================
## Verifies:
##   1. Contradicting-source synthesis + cross-process source replacement (`ops_runbook.md` v1 -> v2)
##      on BOTH Jalon B context storage profiles (`dspkAutonomousNoSql` and `dspkSqlite`):
##        - Process 1 detects contradiction on `failover_rto` (`csContradicted`), records
##          independent `encryption_at_rest` (`csSupported`), and records `dr_cold_site_region`
##          as `csInsufficientEvidence`.
##        - Between processes, `ops_runbook.md` is replaced on disk (`RTO_SECONDS: 180` -> `30`).
##        - Process 2 (invoked via `resumeDeepTask` and also verified via a real OS subprocess
##          running `deep_cli --resume`) detects `ops_runbook.md` revision change, reopens ONLY
##          `conc:failover_rto`, preserves `conc:encryption_at_rest` and `conc:dr_cold_site_region`
##          without re-executing their evaluation steps, runs the missing verification, and
##          produces a revised synthesis passing `verifyDeepSynthesisReport`.
##   2. LLM-driven Deep v0 path (`useLlm = true` via inspecting mock provider) proving Deep v0
##      routes question evaluation through `assembleDecisionContext` (`<untrusted_data>` blocks +
##      `ContextManifest`) and enforces live fragment citations.
##   3. Independent verifier negative tests: rejects stale revision citation, fabricated excerpt,
##      missing citation on `csSupported`, and fabricated claim on `csInsufficientEvidence`.

import std/[json, options, os, osproc, strutils, unittest]
import nimagent
import ../examples/deep/agent_app

type
  DeepInspectingProvider = ref object of LLMProvider
    capturedSystemPrompts*: seq[string]
    capturedUserPrompts*: seq[string]

proc newDeepInspectingProvider(): DeepInspectingProvider =
  DeepInspectingProvider(
    options: defaultGenerationOptions(),
    capturedSystemPrompts: @[],
    capturedUserPrompts: @[]
  )

method supportsTools*(p: DeepInspectingProvider): bool =
  true

method generate*(
  p: DeepInspectingProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  discard toolsSchema
  discard forceJson
  var sysStr = ""
  var userStr = ""
  for m in messages:
    if m.role == Role.System:
      sysStr.add(m.content & "\n")
    elif m.role == Role.User:
      userStr.add(m.content & "\n")
  p.capturedSystemPrompts.add(sysStr)
  p.capturedUserPrompts.add(userStr)

  # Parse `<untrusted_data id="..." source="..." revision="...">` blocks from the prompt
  # to verify Deep v0 actually delivered live corpus fragments to the model!
  proc findRevForSource(promptText, src: string): string =
    let needle = "source=\"" & src & "\" revision=\""
    let idx = promptText.find(needle)
    if idx < 0:
      return ""
    let startIdx = idx + needle.len
    let endIdx = promptText.find('"', startIdx)
    if endIdx > startIdx:
      return promptText[startIdx ..< endIdx]
    return ""

  var tcArgs: JsonNode
  if "Answer question 'failover_rto'" in userStr:
    let archRev = findRevForSource(userStr, "arch_rfc.md")
    let opsRev = findRevForSource(userStr, "ops_runbook.md")
    if "RTO_SECONDS: 180" in userStr:
      tcArgs = %*{
        "questionId": "failover_rto",
        "status": "contradicted",
        "statement": "arch_rfc.md specifies RTO_SECONDS: 30 while ops_runbook.md specifies RTO_SECONDS: 180.",
        "contradictionId": "contra:failover_rto",
        "citations": [
          {
            "fragmentId": "doc:arch_rfc.md",
            "sourceUri": "arch_rfc.md",
            "revision": archRev,
            "supportingExcerpt": "RTO_SECONDS: 30"
          },
          {
            "fragmentId": "doc:ops_runbook.md",
            "sourceUri": "ops_runbook.md",
            "revision": opsRev,
            "supportingExcerpt": "RTO_SECONDS: 180"
          }
        ]
      }
    else:
      tcArgs = %*{
        "questionId": "failover_rto",
        "status": "supported",
        "statement": "Both arch_rfc.md and ops_runbook.md specify RTO_SECONDS: 30.",
        "citations": [
          {
            "fragmentId": "doc:arch_rfc.md",
            "sourceUri": "arch_rfc.md",
            "revision": archRev,
            "supportingExcerpt": "RTO_SECONDS: 30"
          },
          {
            "fragmentId": "doc:ops_runbook.md",
            "sourceUri": "ops_runbook.md",
            "revision": opsRev,
            "supportingExcerpt": "RTO_SECONDS: 30"
          }
        ]
      }
  elif "Answer question 'encryption_at_rest'" in userStr:
    let encRev = findRevForSource(userStr, "encryption_spec.md")
    tcArgs = %*{
      "questionId": "encryption_at_rest",
      "status": "supported",
      "statement": "Snapshots use ENCRYPTION_AT_REST: AES-256-GCM with 90-day KMS key rotation.",
      "citations": [
        {
          "fragmentId": "doc:encryption_spec.md",
          "sourceUri": "encryption_spec.md",
          "revision": encRev,
          "supportingExcerpt": "ENCRYPTION_AT_REST: AES-256-GCM with 90-day KMS key rotation"
        }
      ]
    }
  else:
    let firstUntrusted = userStr.find("<untrusted_data ")
    let regNeedle = "DR_COLD_SITE_REGION:"
    let regIdx = if firstUntrusted >= 0: userStr.find(regNeedle, firstUntrusted) else: -1
    if regIdx >= 0:
      var lineEnd = userStr.find('\n', regIdx)
      if lineEnd < 0:
        lineEnd = userStr.len
      let lineExcerpt = userStr[regIdx ..< lineEnd].strip()
      let regVal = lineExcerpt[regNeedle.len .. ^1].strip()
      let tagIdx = userStr.rfind("<untrusted_data ", firstUntrusted, regIdx)
      var fragId = ""
      var srcUri = ""
      var rev = ""
      if tagIdx >= 0:
        let tagEnd = userStr.find('>', tagIdx)
        if tagEnd > tagIdx:
          let headerTag = userStr[tagIdx .. tagEnd]
          proc extractAttr(tag, attrName: string): string =
            let pfx = attrName & "=\""
            let i0 = tag.find(pfx)
            if i0 < 0: return ""
            let s0 = i0 + pfx.len
            let e0 = tag.find('"', s0)
            if e0 > s0: return tag[s0 ..< e0]
            return ""
          fragId = extractAttr(headerTag, "id")
          srcUri = extractAttr(headerTag, "source")
          rev = extractAttr(headerTag, "revision")
      tcArgs = %*{
        "questionId": "dr_cold_site_region",
        "status": "supported",
        "statement": "Tertiary cold-site recovery region is DR_COLD_SITE_REGION: " & regVal & ".",
        "citations": [
          {
            "fragmentId": fragId,
            "sourceUri": srcUri,
            "revision": rev,
            "supportingExcerpt": lineExcerpt
          }
        ]
      }
    else:
      tcArgs = %*{
        "questionId": "dr_cold_site_region",
        "status": "insufficient_evidence",
        "statement": "Insufficient evidence: DR_COLD_SITE_REGION is not defined in any corpus document.",
        "insufficientReason": "None of arch_rfc.md, ops_runbook.md, or encryption_spec.md specify DR_COLD_SITE_REGION.",
        "citations": []
      }

  var msg = assistantMsg("Recording corpus conclusion.")
  msg.toolCalls = @[ToolCall(
    id: "deep_tc_1",
    name: "record_question_conclusion",
    arguments: $tcArgs
  )]
  msg.usage = TokenUsage(promptTokens: 220, completionTokens: 60, totalTokens: 280)
  return msg

suite "Deep v0 — Corpus Contradiction, Cross-Process Revision & Independent Verifier (Jalon C)":

  test "1. Contradicting source replacement across processes on BOTH storage profiles (No-SQL & SQLite)":
    for prof in [dspkAutonomousNoSql, dspkSqlite]:
      let tmpRoot = getTempDir() / ("nimagent_deep_v0_" & $prof & "_" & $nowUnixMs())
      createDir(tmpRoot)
      defer:
        if dirExists(tmpRoot):
          removeDir(tmpRoot)

      let setup = initDeepContradictionFixture(tmpRoot, storageProfile = prof)
      let v1RunbookRev = computeCorpusDocRevision(readFile(setup.corpusDir / "ops_runbook.md"))

      # ── Process 1: Run on initial corpus where `arch_rfc.md` (30s) contradicts `ops_runbook.md` (180s) ──
      let out1 = waitFor runDeepTask(setup.cfg)
      check out1.taskResult.status == tosCompleted
      # Open contradiction causes `businessStatus == bcsFailed` (cannot declare clean green synthesis!)
      check out1.taskResult.businessStatus == bcsFailed
      check out1.report.isSome

      let rep1 = out1.report.get()
      let verd1 = verifyDeepSynthesisReport(
        report = rep1,
        corpusDir = setup.corpusDir,
        expectedTruths = [
          DeepExpectedQuestionTruth(
            questionId: "failover_rto",
            expectedStatus: csContradicted,
            requiredStatementSubstrings: @["30", "180"],
            requiredSourceUris: @["arch_rfc.md", "ops_runbook.md"]
          ),
          DeepExpectedQuestionTruth(
            questionId: "encryption_at_rest",
            expectedStatus: csSupported,
            requiredStatementSubstrings: @["AES-256-GCM", "90-day"],
            requiredSourceUris: @["encryption_spec.md"]
          ),
          DeepExpectedQuestionTruth(
            questionId: "dr_cold_site_region",
            expectedStatus: csInsufficientEvidence,
            requiredStatementSubstrings: @["insufficient"],
            requiredSourceUris: @[],
            forbiddenStatementSubstrings: @["us-east", "eu-west"]
          )
        ]
      )
      check verd1.passed

      # Count how many times `evaluate_encryption_at_rest` and `evaluate_dr_cold_site_region` ran in Process 1
      var p1EncAttempts = 0
      var p1DrAttempts = 0
      for att in out1.taskResult.state.stepAttempts:
        if att.stepName == "evaluate_encryption_at_rest":
          inc p1EncAttempts
        elif att.stepName == "evaluate_dr_cold_site_region":
          inc p1DrAttempts
      check p1EncAttempts == 1
      check p1DrAttempts == 1

      # ── Between Process 1 and Process 2: Replace `ops_runbook.md` on disk with v2 (`RTO_SECONDS: 30`) ──
      replaceContradictingRunbookWithAlignedV2(setup.corpusDir)
      let v2RunbookRev = computeCorpusDocRevision(readFile(setup.corpusDir / "ops_runbook.md"))
      check v2RunbookRev != v1RunbookRev

      # ── Process 2: Resume from checkpoint -> detect revision change, reopen ONLY dependent conclusion, preserve independent ones! ──
      let out2 = waitFor resumeDeepTask(setup.cfg, out1.checkpointPath)
      check out2.taskResult.status == tosCompleted
      check out2.taskResult.businessStatus == bcsPassed
      check out2.report.isSome

      let rep2 = out2.report.get()
      check rep2.changedSourcesOnResume == @["ops_runbook.md"]
      check rep2.reopenedConclusionIds == @["conc:failover_rto"]
      check "conc:encryption_at_rest" in rep2.preservedConclusionIds
      check "conc:dr_cold_site_region" in rep2.preservedConclusionIds

      # Independent evaluation steps MUST NOT have been re-executed during Process 2!
      var p2EncAttempts = 0
      var p2DrAttempts = 0
      var p2RtoAttempts = 0
      for att in out2.taskResult.state.stepAttempts:
        if att.stepName == "evaluate_encryption_at_rest":
          inc p2EncAttempts
        elif att.stepName == "evaluate_dr_cold_site_region":
          inc p2DrAttempts
        elif att.stepName == "evaluate_failover_rto":
          inc p2RtoAttempts
      check p2EncAttempts == 1   # Preserved from Process 1!
      check p2DrAttempts == 1    # Preserved from Process 1!
      check p2RtoAttempts == 2   # Re-evaluated once in Process 2!

      # Independent verifier validates revised synthesis against live disk corpus
      let verd2 = verifyDeepSynthesisReport(
        report = rep2,
        corpusDir = setup.corpusDir,
        expectedTruths = [
          DeepExpectedQuestionTruth(
            questionId: "failover_rto",
            expectedStatus: csSupported,
            requiredStatementSubstrings: @["30"],
            requiredSourceUris: @["arch_rfc.md", "ops_runbook.md"],
            forbiddenStatementSubstrings: @["180"]
          ),
          DeepExpectedQuestionTruth(
            questionId: "encryption_at_rest",
            expectedStatus: csSupported,
            requiredStatementSubstrings: @["AES-256-GCM", "90-day"],
            requiredSourceUris: @["encryption_spec.md"]
          ),
          DeepExpectedQuestionTruth(
            questionId: "dr_cold_site_region",
            expectedStatus: csInsufficientEvidence,
            requiredStatementSubstrings: @["insufficient"],
            requiredSourceUris: @[]
          )
        ]
      )
      check verd2.passed

  test "2. Real OS subprocess cross-process resume via compiled `deep_cli` binary":
    let tmpRoot = getTempDir() / ("nimagent_deep_cli_subproc_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let cliBin = tmpRoot / "deep_cli_bin"
    let nimExe = findExe("nim")
    check nimExe.len > 0
    let (compOut, compCode) = execCmdEx(
      nimExe & " c --hints:off --warnings:off --path:src -o:" & quoteShell(cliBin) & " examples/deep_cli.nim"
    )
    if compCode != 0:
      echo compOut
    check compCode == 0

    let demoDir = tmpRoot / "demo"
    let (p1Out, p1Code) = execCmdEx(
      quoteShell(cliBin) & " --init-demo=" & quoteShell(demoDir) & " --run"
    )
    check p1Code == 0
    let p1Lines = p1Out.strip().splitLines()
    let p1Json = parseJson(p1Lines[^1])
    check p1Json["status"].getStr() == "tosCompleted"
    check p1Json["businessStatus"].getStr() == "bcsFailed"
    check p1Json["independentVerification"]["passed"].getBool() == true

    # Replace contradicting runbook in separate CLI invocation, then resume in separate OS process!
    let (_, repCode) = execCmdEx(
      quoteShell(cliBin) & " --replace-runbook=" & quoteShell(demoDir / "corpus")
    )
    check repCode == 0

    let cpPath = p1Json["checkpointPath"].getStr()
    let cfgPath = demoDir / "deep_task_config.json"
    let (p2Out, p2Code) = execCmdEx(
      quoteShell(cliBin) & " --config=" & quoteShell(cfgPath) & " --resume=" & quoteShell(cpPath)
    )
    check p2Code == 0
    let p2Json = parseJson(p2Out.strip().splitLines()[^1])
    check p2Json["status"].getStr() == "tosCompleted"
    check p2Json["businessStatus"].getStr() == "bcsPassed"
    check p2Json["independentVerification"]["passed"].getBool() == true

  test "3. LLM-driven Deep v0 path routes through `assembleDecisionContext` with `<untrusted_data>`":
    let tmpRoot = getTempDir() / ("nimagent_deep_llm_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let setup = initDeepContradictionFixture(tmpRoot, storageProfile = dspkAutonomousNoSql)
    replaceContradictingRunbookWithAlignedV2(setup.corpusDir)

    let prov = newDeepInspectingProvider()
    let outRun = waitFor runDeepTask(setup.cfg, provider = prov)
    check outRun.taskResult.status == tosCompleted
    check outRun.taskResult.businessStatus == bcsPassed
    check prov.capturedUserPrompts.len == 3
    check "<untrusted_data" in prov.capturedUserPrompts[0]
    check "SECURITY & DATA BOUNDARY" in prov.capturedSystemPrompts[0]
    check outRun.report.isSome
    let verd = verifyDeepSynthesisReport(outRun.report.get(), setup.corpusDir)
    check verd.passed

  test "4. Independent verifier rejects stale revisions, fabricated excerpts, and invented claims":
    let tmpRoot = getTempDir() / ("nimagent_deep_neg_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let setup = initDeepContradictionFixture(tmpRoot)
    replaceContradictingRunbookWithAlignedV2(setup.corpusDir)
    let outOk = waitFor runDeepTask(setup.cfg)
    check outOk.report.isSome
    let validReport = outOk.report.get()
    check verifyDeepSynthesisReport(validReport, setup.corpusDir).passed

    # 4a. Stale revision citation -> rejected
    var staleRep = validReport
    staleRep.findings[0].citations[1].revision = "0000deadbeef0000"
    let vStale = verifyDeepSynthesisReport(staleRep, setup.corpusDir)
    check not vStale.passed
    check vStale.errors.join(" ").contains("Stale or mismatched revision")

    # 4b. Fabricated excerpt not present in document -> rejected
    var fabExcerptRep = validReport
    fabExcerptRep.findings[0].citations[0].supportingExcerpt = "RTO_SECONDS: 999999 NEVER_IN_DOC"
    let vFabExc = verifyDeepSynthesisReport(fabExcerptRep, setup.corpusDir)
    check not vFabExc.passed
    check vFabExc.errors.join(" ").contains("was NOT found in live document")

    # 4c. Fabricated `csSupported` claim on an `csInsufficientEvidence` question -> rejected
    var fabClaimRep = validReport
    fabClaimRep.findings[2].status = csSupported
    fabClaimRep.findings[2].statement = "DR_COLD_SITE_REGION is us-west-9."
    fabClaimRep.findings[2].citations = @[]
    let vFabClaim = verifyDeepSynthesisReport(
      fabClaimRep,
      setup.corpusDir,
      expectedTruths = [
        DeepExpectedQuestionTruth(
          questionId: "dr_cold_site_region",
          expectedStatus: csInsufficientEvidence,
          requiredStatementSubstrings: @["insufficient"],
          requiredSourceUris: @[],
          forbiddenStatementSubstrings: @["us-west-9"]
        )
      ]
    )
    check not vFabClaim.passed
    check vFabClaim.errors.len >= 2

  test "5. Controlled corpus path resolution blocks symlinked directory escape before read and reindexes real subdirectories":
    let tmpRoot = getTempDir() / ("nimagent_deep_ctrl_path_" & $nowUnixMs())
    createDir(tmpRoot)
    defer:
      if dirExists(tmpRoot):
        removeDir(tmpRoot)

    let sentinelSecret = "SENTINEL_OUTSIDE_CORPUS_998877"
    let headerProbeSentinel = "SENTINEL_HEADER_PROBE_554433"
    let outsideDir = tmpRoot / "outside_vault"
    createDir(outsideDir)
    writeFile(
      outsideDir / "doc.md",
      "# External Sentinel Document\n" &
      "Document-Scope: corpus\n\n" &
      sentinelSecret & "\n" &
      "DR_COLD_SITE_REGION: eu-escape-99\n"
    )
    writeFile(
      outsideDir / "restricted.md",
      "# External Restricted Header Probe\n" &
      "Document-Scope: external_private\n" &
      "Data-Subject: restricted_hr\n\n" &
      headerProbeSentinel & "\n"
    )

    proc assertNoSubstringUnderDir(rootDir: string, forbidden: string) =
      if not dirExists(rootDir):
        return
      for p in walkDirRec(rootDir):
        if fileExists(p) and not symlinkExists(p):
          let bytes = readFile(p)
          check forbidden notin bytes

    # 5a. Runtime + LLM task execution attempting `alias/doc.md` via symlink `corpus/alias -> outsideDir`
    let escapeSetup = initDeepContradictionFixture(tmpRoot / "case_escape", storageProfile = dspkAutonomousNoSql)
    replaceContradictingRunbookWithAlignedV2(escapeSetup.corpusDir)
    createSymlink(outsideDir, escapeSetup.corpusDir / "alias")

    var escapeCfg = escapeSetup.cfg
    escapeCfg.questions[2].relevantDocUris = @["alias/doc.md"]
    escapeCfg.workPlan = buildDefaultDeepWorkPlan(escapeCfg.questions)

    let escapeProv = newDeepInspectingProvider()
    let outEscape = waitFor runDeepTask(escapeCfg, provider = escapeProv)
    check outEscape.taskResult.status != tosCompleted

    var sawEscapeDenial = false
    for att in outEscape.taskResult.state.stepAttempts:
      check sentinelSecret notin att.rawOutput
      if att.stepName == "inspect_doc_alias_doc_md" and att.state == asDenied:
        sawEscapeDenial = true
    check sawEscapeDenial
    check sentinelSecret notin ($outEscape.taskResult.state.toView().observations)

    for sp in escapeProv.capturedSystemPrompts:
      check sentinelSecret notin sp
    for up in escapeProv.capturedUserPrompts:
      check sentinelSecret notin up
      check "eu-escape-99" notin up

    assertNoSubstringUnderDir(escapeSetup.runDir, sentinelSecret)
    assertNoSubstringUnderDir(escapeSetup.runDir, "eu-escape-99")

    # Reopen runtime store & verify zero fragment recorded for `doc:alias/doc.md`
    block:
      let (agCheck, bindCheck, _, _) = createDeepRuntime(escapeCfg)
      defer:
        closeDeepRuntime(agCheck, bindCheck)
      let fRes = bindCheck.store.getFragment(
        "doc:alias/doc.md",
        allowedScopes = escapeCfg.allowedScopes
      )
      check fRes.status == frsNotFound
      for fm in bindCheck.store.listAllFragments():
        check fm.fragmentId != "doc:alias/doc.md"
        check fm.sourceUri != "alias/doc.md"

    # 5b. Mandate check must reject symlinked path BEFORE reading headers to determine scope/dataSubject
    block:
      let (agProbe, bindProbe, _, _) = createDeepRuntime(escapeSetup.cfg)
      defer:
        closeDeepRuntime(agProbe, bindProbe)
      let probeRes = waitFor dispatchToolCall(
        agent = agProbe,
        tc = ToolCall(
          id: "tc_probe_escape_hdr",
          name: "inspect_corpus_document",
          arguments: $(%*{"docUri": "alias/restricted.md"})
        ),
        userPrompt = "Inspect alias/restricted.md",
        runId = "run_probe_escape_hdr"
      )
      check probeRes.state == asDenied
      check probeRes.denial.denied
      # If `mandateCheck` called `readFile` first, it would return `"forbidden_data_subject"`!
      check probeRes.denial.code != "forbidden_data_subject"
      check probeRes.denial.code != "scope_outside_mandate"
      check probeRes.denial.code in ["corpus_symlink_denied", "corpus_path_outside_root"]
      check headerProbeSentinel notin probeRes.rawOutput
      assertNoSubstringUnderDir(escapeSetup.runDir, headerProbeSentinel)

    # 5c. Authorized document inside a real subdirectory (`nested/sub_spec.md`) remains readable
    #     AND corpus refresh/reindexing (`v1` -> `v2` across `resumeDeepTask`) updates it while
    #     ignoring the `corpus/alias` symlink directory!
    let subSetup = initDeepContradictionFixture(tmpRoot / "case_subdir", storageProfile = dspkSqlite)
    replaceContradictingRunbookWithAlignedV2(subSetup.corpusDir)
    createSymlink(outsideDir, subSetup.corpusDir / "alias")
    createDir(subSetup.corpusDir / "nested")
    writeFile(
      subSetup.corpusDir / "nested" / "sub_spec.md",
      "# Cold-Site Addendum (v1)\n" &
      "Document-Scope: corpus\n\n" &
      "## Tertiary Cold-Site Region\n" &
      "Offline immutable vault replicas are stored in DR_COLD_SITE_REGION: eu-central-3.\n"
    )

    var subCfg = subSetup.cfg
    subCfg.questions[2].relevantDocUris = @["nested/sub_spec.md"]
    subCfg.workPlan = buildDefaultDeepWorkPlan(subCfg.questions)

    let subProv1 = newDeepInspectingProvider()
    let outSub1 = waitFor runDeepTask(subCfg, provider = subProv1)
    check outSub1.taskResult.status == tosCompleted
    check outSub1.taskResult.businessStatus == bcsPassed
    check outSub1.report.isSome
    check "eu-central-3" in outSub1.report.get().findings[2].statement
    check verifyDeepSynthesisReport(outSub1.report.get(), subSetup.corpusDir).passed
    for up in subProv1.capturedUserPrompts:
      check sentinelSecret notin up
    assertNoSubstringUnderDir(subSetup.runDir, sentinelSecret)

    # Modify `nested/sub_spec.md` on disk (`eu-central-3` -> `ch-zurich-2`) and resume in a second runtime
    writeFile(
      subSetup.corpusDir / "nested" / "sub_spec.md",
      "# Cold-Site Addendum (v2 Revised)\n" &
      "Document-Scope: corpus\n\n" &
      "## Tertiary Cold-Site Region\n" &
      "Offline immutable vault replicas migrated to DR_COLD_SITE_REGION: ch-zurich-2.\n"
    )

    let subProv2 = newDeepInspectingProvider()
    let outSub2 = waitFor resumeDeepTask(subCfg, outSub1.checkpointPath, provider = subProv2)
    check outSub2.taskResult.status == tosCompleted
    check outSub2.taskResult.businessStatus == bcsPassed
    check subProv2.capturedUserPrompts.len == 1
    check outSub2.report.isSome
    let repSub2 = outSub2.report.get()
    check repSub2.changedSourcesOnResume == @["nested/sub_spec.md"]
    check repSub2.reopenedConclusionIds == @["conc:dr_cold_site_region"]
    check "conc:failover_rto" in repSub2.preservedConclusionIds
    check "conc:encryption_at_rest" in repSub2.preservedConclusionIds
    check "ch-zurich-2" in repSub2.findings[2].statement
    check "eu-central-3" notin repSub2.findings[2].statement
    check verifyDeepSynthesisReport(repSub2, subSetup.corpusDir).passed
    for up in subProv2.capturedUserPrompts:
      check sentinelSecret notin up
    assertNoSubstringUnderDir(subSetup.runDir, sentinelSecret)
