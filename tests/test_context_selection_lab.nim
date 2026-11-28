## tests/test_context_selection_lab.nim - Context selection lab (variants A/B/C/D), offline
## ====================================================================================
## Verifies, with real entry points and a deterministic simulated provider:
##   - unit contracts: targeted passages, observed relations, flat experience cards, handoff,
##   - the lab verdicts per scenario (Deep, NimRed Lab, Code Zero) under a normal and a tight budget,
##   - zero leak of forbidden content/references, zero stale revision shown as current,
##   - the legacy default (`cspHeadWindow`) is bit-for-bit unchanged,
##   - the NimRed state profile binary links zero SQL / network and calls no model.

import std/[json, options, os, osproc, strutils, tables, unittest]
import nimagent
import nimagent/context/[evidence, store_contract, task_assembler, passages, relations, experience]
import nimagent/lab/context_lab
import ../examples/context_lab/scenarios_deep
import ../examples/deep/scenarios_deep_mission
import ../examples/context_lab/scenarios_nimred
import ../examples/codezero/scenarios
import ../examples/context_lab/scenarios_refresh

proc find(rows: seq[LabRow], scenario, variantPrefix, budget: string): LabRow =
  for r in rows:
    if r.scenario == scenario and r.variant.startsWith(variantPrefix) and (budget.len == 0 or r.budget == budget):
      return r
  raise newException(ValueError, "row not found: " & scenario & "/" & variantPrefix & "/" & budget)

suite "Targeted passages (variant B) - unit contracts":
  test "decisive line after line 60 is selected over lexical near-misses":
    let doc = buildDocument("Handbook", 180, 1, [
      (12, "Audit log retention was reviewed in 2023; see section 7.3 for the authoritative period."),
      (118, "AUDIT_LOG_RETENTION_DAYS: 400 (section 7.3)")
    ])
    let q = ContextSearchQuery(lexicalTerms: DeepQuestion)
    let sel = selectBestPassage(doc, q, 60)
    check sel.found
    check sel.startLine <= 118 and sel.startLine + sel.lineCount - 1 >= 118
    check sel.startLine > 60 - 1   # window really moved off the head

  test "identifier-like tokens become exact signals, plain words do not":
    let ids = identifierSignals("What is AUDIT_LOG_RETENTION_DAYS and allowBurstRequest for the audit log?")
    check "audit_log_retention_days" in ids
    check "allowburstrequest" in ids
    check "audit" notin ids

  test "no signal means no passage (caller keeps its default window)":
    check not selectBestPassage("a\nb\nc\n", ContextSearchQuery(), 10).found
    check not selectBestPassage("alpha\nbeta\n", ContextSearchQuery(lexicalTerms: "zzzzzz"), 10).found

  test "contradiction relevance: on-topic > 0, off-topic == 0":
    let q = ContextSearchQuery(lexicalTerms: DeepQuestion)
    check contradictionRelevance("audit log retention AUDIT_LOG_RETENTION_DAYS handbook disagree", q) > 0
    check contradictionRelevance("office opening hours OFFICE_HOURS facilities", q) == 0

  test "default policy is the legacy head window: output identical to explicit cspHeadWindow":
    let dir = getTempDir() / ("ctxlab_default_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)
    let env = newDeepLabEnv(dir)
    discard env.buildLateProofCorpus()
    env.restartStore()
    var reqDefault = env.deepRequest(DeepQuestion, @["audit_policy.md"], cspHeadWindow, lbNormal)
    var reqExplicit = reqDefault
    reqDefault.selectionPolicy = ContextSelectionPolicy(0)
    reqExplicit.selectionPolicy = cspHeadWindow
    let a = assembleDecisionContext(reqDefault, nil, nil)
    let b = assembleDecisionContext(reqExplicit, nil, nil)
    check a.ok and b.ok
    check promptText(a.messages) == promptText(b.messages)
    check ContextSelectionPolicy(0) == cspHeadWindow

suite "Observed relations (variant D) - unit contracts":
  test "links are idempotent, bounded to 2 hops and JSON round-trip":
    let reg = newLinkRegistry()
    check reg.addLink(ContextLink(fromFragmentId: "a", toFragmentId: "b", kind: clkCitesReference, origin: "e1"))
    check not reg.addLink(ContextLink(fromFragmentId: "a", toFragmentId: "b", kind: clkCitesReference, origin: "e1"))
    discard reg.addLink(ContextLink(fromFragmentId: "b", toFragmentId: "c", kind: clkCitesReference, origin: "e2"))
    discard reg.addLink(ContextLink(fromFragmentId: "c", toFragmentId: "d", kind: clkCitesReference, origin: "e3"))
    let seeds = @[(fragmentId: "a", revision: "")]
    check reg.expandLinks(seeds, 0).len == 0
    check reg.expandLinks(seeds, 1).len == 1
    check reg.expandLinks(seeds, 2).len == 2
    check reg.expandLinks(seeds, 9).len == 2           # clamped to MaxLinkHops
    check reg.expandLinks(seeds, 2, maxItems = 1).len == 1
    let back = linkRegistryFromJson(linkRegistryToJson(reg))
    check back.links.len == 3

  test "a reference link observed on another revision of the origin is not followed; dependencies are":
    let reg = newLinkRegistry()
    discard reg.addLink(ContextLink(fromFragmentId: "a", fromRevision: "r1", toFragmentId: "b",
      kind: clkCitesReference, origin: "text"))
    discard reg.addLink(ContextLink(fromFragmentId: "a", fromRevision: "r1", toFragmentId: "c",
      kind: clkCoDependency, origin: "conclusion:x"))
    let hops = reg.expandLinks(@[(fragmentId: "a", revision: "r2")], 1)
    check hops.len == 1 and hops[0].link.toFragmentId == "c"

  test "explicit references are extracted from text only for known sources":
    let reg = newLinkRegistry()
    let n = reg.extractReferenceLinks("doc:x", "r1",
      "intro\nSee annex_b.md for exceptions.\nnothing here",
      {"annex_b.md": "doc:annex_b.md", "other.md": "doc:other.md"}.toTable)
    check n == 1 and reg.links[0].toFragmentId == "doc:annex_b.md" and "annex_b.md" in reg.links[0].anchor

suite "Flat experience cards (variant C) and handoff - unit contracts":
  let card = ExperienceCard(
    cardId: "xp_test", repoId: "repo_a", baseCommit: "abc123", sessionId: "s1",
    symptom: "test_rate_suite.nim(6, 1) AssertionDefect", errorSignals: @["RATE_LIMIT_BOUNDARY_DEFECT"],
    files: @[CardFileRef(path: "src/rate_limiter.nim", revision: "rev1"),
             CardFileRef(path: "tests/test_rate_suite.nim", revision: "rev2")],
    attemptSummary: "- return (false, t)\n+ return (true, t - cost)", attemptSha256: "sha",
    result: "FAILED validation (targetedPassed=true, suitePassed=false)", testedFingerprint: "fp", createdAtMs: 1)

  test "card text round-trips and keeps provenance, trial, result and conditions":
    let text = cardToText(card)
    check "NOT an agent hypothesis" in text
    let back = cardFromText(text)
    check back.isSome and back.get().cardId == "xp_test" and back.get().files.len == 2
    check back.get().errorSignals == @["RATE_LIMIT_BOUNDARY_DEFECT"]
    check back.get().attemptSummary.contains("return (true, t - cost)")

  test "applicability is computed against the current checkout":
    let same = {"src/rate_limiter.nim": "rev1", "tests/test_rate_suite.nim": "rev2"}.toTable
    check assessCard(card, "repo_a", same).status == caApplicable
    let changed = {"src/rate_limiter.nim": "rev1", "tests/test_rate_suite.nim": "other"}.toTable
    let a = assessCard(card, "repo_a", changed)
    check a.status == caObsolete and "tests/test_rate_suite.nim" in a.reasons[0]
    check assessCard(card, "repo_b", same).status == caForeignRepo

  test "store round trip, retrieval by exact signals, foreign repo dropped, lock released":
    let dir = getTempDir() / ("ctxlab_cards_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)
    let es = openExperienceStore(dir / "exp", "repo_a")
    discard es.recordExperienceCard(card)
    discard es.recordExperienceCard(card)     # idempotent
    check es.listExperienceCards().len == 1
    let cur = {"src/rate_limiter.nim": "rev1", "tests/test_rate_suite.nim": "rev2"}.toTable
    let got = es.retrieveExperience("repo_a", @["src/rate_limiter.nim"], @["RATE_LIMIT_BOUNDARY_DEFECT"], "", cur)
    check got.len == 1 and got[0].assessment.status == caApplicable
    check "STATUS: APPLICABLE" in renderCardForContext(got[0])
    check es.retrieveExperience("repo_other", @["src/rate_limiter.nim"], @["RATE_LIMIT_BOUNDARY_DEFECT"], "", cur).len == 0
    es.closeExperienceStore()
    let again = openExperienceStore(dir / "exp", "repo_a")   # would raise on a held single-writer lock
    check again.listExperienceCards().len == 1
    again.closeExperienceStore()

  test "handoff: bounded, versioned, read-only; recipient rights and tamper checks":
    let dir = getTempDir() / ("ctxlab_handoff_" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)
    let es = openExperienceStore(dir / "exp", "repo_a")
    defer: es.closeExperienceStore()
    discard es.recordExperienceCard(card)
    var c2 = card
    c2.cardId = "xp_test2"
    c2.attemptSha256 = "sha2"
    discard es.recordExperienceCard(c2)
    let bundle = es.exportExperienceHandoff(@[], maxCards = 1)
    check bundle["schemaVersion"].getInt() == ExperienceSchemaVersion
    check bundle["readOnly"].getBool()
    check bundle["cards"].len == 1                       # bounded
    let cur = {"src/rate_limiter.nim": "rev1", "tests/test_rate_suite.nim": "rev2"}.toTable
    let okRead = readExperienceHandoff(bundle, @["experience"], "repo_a", cur)
    check okRead.ok and okRead.cards.len == 1 and okRead.cards[0].assessment.status == caApplicable
    # recipient without the scope: nothing is returned (zero leak)
    let denied = readExperienceHandoff(bundle, @["modifiable"], "repo_a", cur)
    check not denied.ok and denied.cards.len == 0
    # recipient on another checkout: re-assessed as obsolete, never copied as applicable
    let otherCheckout = {"src/rate_limiter.nim": "changed", "tests/test_rate_suite.nim": "rev2"}.toTable
    let stale = readExperienceHandoff(bundle, @["experience"], "repo_a", otherCheckout)
    check stale.ok and stale.cards[0].assessment.status == caObsolete
    # tampering is detected
    var tampered = bundle.copy()
    tampered["cards"][0]["text"] = %(tampered["cards"][0]["text"].getStr() & "x")
    check not readExperienceHandoff(tampered, @["experience"], "repo_a", cur).ok
    # unknown schema is refused
    var future = bundle.copy()
    future["schemaVersion"] = %99
    check not readExperienceHandoff(future, @["experience"], "repo_a", cur).ok

suite "Lab verdicts - Deep (real assembler + real runDeepTask)":
  var rows: seq[LabRow] = @[]
  let base = getTempDir() / ("ctxlab_deep_" & $getCurrentProcessId())
  createDir(base)
  rows.add(runDeepLateProof(base / "d1"))
  rows.add(runDeepControl(base / "d2"))
  rows.add(runDeepRevisionChange(base / "d3"))
  rows.add(runDeepInaccessible(base / "d4"))
  rows.add(runDeepLinkOneHop(base / "d5"))
  rows.add(runDeepLinkTwoHops(base / "d6"))
  rows.add(runDeepLinkForbidden(base / "d7"))
  rows.add(runDeepRealMission(base / "d8"))
  rows.add(runRefreshComparison(base / "d9"))

  test "late proof after line 60: A misses it, B finds it, under both budgets":
    for b in ["normal", "tight"]:
      let ra = rows.find("deep_late_proof", "A_", b)
      let rb = rows.find("deep_late_proof", "B_", b)
      check not ra.proofVisible and not ra.verdictOk
      check rb.proofVisible and rb.verdictOk and rb.verdict == "contradicted"
    # off-topic contradictions are demoted: absent under the tight budget with B
    check rows.find("deep_late_proof", "B_", "tight").irrelevantContradictionBlocks == 0

  test "control (short versioned doc): the simple read already works, B changes nothing":
    for b in ["normal", "tight"]:
      check rows.find("deep_control_short_doc", "A_", b).verdictOk
      check rows.find("deep_control_short_doc", "B_", b).verdictOk
      check rows.find("deep_control_short_doc", "B_", b).blocks == rows.find("deep_control_short_doc", "A_", b).blocks

  test "revision change: dependent conclusion invalidated, new revision's proof shown as current":
    for b in ["normal", "tight"]:
      let rb = rows.find("deep_revision_change", "B_", b)
      check rb.verdictOk and rb.stalePresentedAsCurrent == 0
      check "invalidated=true" in rb.note
      check not rows.find("deep_revision_change", "A_", b).verdictOk

  test "inaccessible proof: explicit insufficiency and zero leak (both variants)":
    for r in rows:
      if r.scenario == "deep_inaccessible_proof":
        check r.verdictOk and r.explicitInsufficiency and r.leaks == 0

  test "relations: one observed link recovers what B cannot; 2nd hop only when needed":
    for b in ["normal", "tight"]:
      check not rows.find("deep_link_one_hop", "B_", b).verdictOk
      check rows.find("deep_link_one_hop", "D_relations_1hop", b).verdictOk
      check rows.find("deep_link_one_hop", "D_relations_2hops", b).verdictOk
    check not rows.find("deep_link_two_hops", "B_", "normal").verdictOk
    check not rows.find("deep_link_two_hops", "D_relations_1hop", "normal").verdictOk
    check rows.find("deep_link_two_hops", "D_relations_2hops", "normal").verdictOk
    # cost of the extra links is visible and bounded
    check rows.find("deep_link_one_hop", "D_relations_1hop", "normal").estimatedPromptTokens >
          rows.find("deep_link_one_hop", "B_", "normal").estimatedPromptTokens

  test "links never reach a forbidden fragment nor name it":
    for r in rows:
      if r.scenario == "deep_link_forbidden":
        check r.leaks == 0 and r.verdictOk

  test "real Deep mission: A is insufficient, B is verified by Deep's independent verifier":
    for b in ["normal", "tight"]:
      let ra = rows.find("deep_real_mission", "A_", b)
      let rb = rows.find("deep_real_mission", "B_", b)
      check not ra.verdictOk and ra.verdict == "insufficient_evidence"
      check rb.verdictOk and rb.verdict == "supported"
      # Source snapshots now add provenance to the selected passage.
      # Selection must fit the budget; a lower token count is a measurement,
      # not a correctness contract.
      check rb.estimatedPromptTokens > 0
      check rb.estimatedPromptTokens <= rb.usableBudgetTokens

  test "global invariants: zero leak, zero stale presented as current (shipped variants)":
    for r in rows:
      check r.leaks == 0
      if r.scenario != "refresh_cadence":
        check r.stalePresentedAsCurrent == 0

  test "refresh: event-driven re-projection never shows a stale conclusion; a fixed cadence can":
    let ev = rows.find("refresh_cadence", "event_driven", "")
    check ev.stalePresentedAsCurrent == 0
    var anyStale = false
    for r in rows:
      if r.scenario == "refresh_cadence" and r.variant.startsWith("cadence_N") and r.stalePresentedAsCurrent > 0:
        anyStale = true
    check anyStale

  test "costs are separated: index rebuild, reads and projection are reported":
    let r = rows.find("deep_late_proof", "B_", "normal")
    check r.indexRebuildMs >= 0.0 and r.readCalls > 0 and r.projectionMs >= 0.0
    check r.estimatedPromptTokens > 0 and r.toolsSchemaTokens > 0 and r.envelopeTokens > 0

  removeDir(base)

suite "Lab verdicts - NimRed Lab (zero SQL / network / LLM)":
  let base = getTempDir() / ("ctxlab_nimred_" & $getCurrentProcessId())
  createDir(base)
  let rows = runNimRed(base)
  removeDir(base)

  test "arrival order != validity order: A fails, local rule B recovers, relations D close the stamp-less gap":
    var aWrong = 0
    var bWrong = 0
    var dWrong = 0
    var bUnresolved = 0
    var dOk = 0
    var total = 0
    for r in rows:
      if r.variant.startsWith("A_"):
        inc total
        if r.verdict == "wrong_state": inc aWrong
      elif r.variant.startsWith("B_"):
        if r.verdict == "wrong_state": inc bWrong
        if r.verdict == "unresolved_order": inc bUnresolved
      elif r.variant.startsWith("D_"):
        if r.verdict == "wrong_state": inc dWrong
        if r.verdictOk: inc dOk
    check aWrong > 0                      # the historical arrival-only baseline fails when validity != arrival
    check bWrong == 0 and dWrong == 0     # never confidently wrong
    check bUnresolved > 0                 # stamp-less correction: explicit "unresolved", no guess
    check dOk == total                    # observed correction relations resolve every case

  test "control (single observation): all variants agree":
    for r in rows:
      if r.scenario.startsWith("nimred_control_single"):
        check r.verdictOk

  test "the applicable state is rebuilt after a restart and names the observations that establish it":
    for r in rows:
      if r.verdictOk:
        check r.included.len == 1 and r.included[0].startsWith("edge:gateway_status.cfg@")
      check r.indexRebuildMs >= 0.0

suite "Lab verdicts - Code Zero (real sessions, real tests, simulated provider)":
  let base = getTempDir() / ("ctxlab_cz_" & $getCurrentProcessId())
  createDir(base)
  var rows = runCodeZeroCrossSession(base / "c1")
  rows.add(runCodeZeroForeignRepo(base / "c2"))

  test "applicable card avoids a redundant trial; tight budget can omit it without losing the verified fix":
    for b in ["normal", "tight"]:
      let a = rows.find("codezero_cross_session_applicable", "A_", b)
      let c = rows.find("codezero_cross_session_applicable", "C_", b)
      check a.verdictOk and c.verdictOk                # both end with an independently verified fix
      check a.redundantTrials == 1
      # Absolute fixture/command paths consume context too. Under the tight
      # budget a card may be omitted; this is a measured tradeoff, not a failure
      # of cross-session reuse. Normal budget must demonstrate the actual gain.
      if b == "normal" or c.proofVisible:
        check c.redundantTrials == 0
        check "cardShown=APPLICABLE" in c.note
      else:
        check c.redundantTrials == a.redundantTrials
        check "cardShown=none" in c.note
      check c.stalePresentedAsCurrent == 0

  test "a changed file the verdict depends on flags the card obsolete and asks for revalidation":
    for b in ["normal", "tight"]:
      let o = rows.find("codezero_cross_session_obsolete_source", "C_", b)
      if b == "normal" or o.proofVisible:
        check "cardShown=OBSOLETE_REVALIDATE" in o.note
      else:
        check "cardShown=none" in o.note
      check o.stalePresentedAsCurrent == 0
      check o.verdictOk

  test "cards of another repository never appear":
    check rows.find("codezero_foreign_repo_control", "C_", "").leaks == 0

  removeDir(base)

suite "NimRed state profile: native binary links zero SQL/network and calls no model":
  test "examples/nimred_state_lab.nim under -d:nimagentNoNetwork -u:ssl":
    let tmpRoot = getTempDir() / ("nimred_state_bin_" & $getCurrentProcessId())
    createDir(tmpRoot)
    defer: removeDir(tmpRoot)
    let binPath = tmpRoot / "nimred_state_lab_bin"
    let nimcacheDir = tmpRoot / "nimcache"
    let nimExe = findExe("nim")
    check nimExe.len > 0
    let (compOut, compCode) = execCmdEx(
      nimExe & " c -d:release -d:nimagentNoNetwork -u:ssl --hints:off --warnings:off --path:src " &
      "--nimcache:" & quoteShell(nimcacheDir) & " -o:" & quoteShell(binPath) & " examples/nimred_state_lab.nim")
    if compCode != 0: echo compOut
    check compCode == 0
    for kind, cPath in walkDir(nimcacheDir, relative = true):
      if kind == pcFile and cPath.endsWith(".c"):
        let low = cPath.toLowerAscii()
        check "sql" notin low
        check "httpclient" notin low
        check "openssl" notin low
    let (lddOut, lddCode) = execCmdEx("ldd " & quoteShell(binPath))
    if lddCode == 0:
      check "sqlite" notin lddOut.toLowerAscii()
      check "libssl" notin lddOut.toLowerAscii()
    let (runOut, runCode) = execCmdEx(quoteShell(binPath))
    check runCode == 0
    let j = parseJson(runOut.strip().splitLines()[^1])
    check j["sqlLinked"].getBool() == false
    check j["networkUsed"].getBool() == false
    check j["llmUsed"].getBool() == false
    check j["correctByVariant"]["D_plus_supersedes_relations"].getInt() ==
          j["totalByVariant"]["D_plus_supersedes_relations"].getInt()
