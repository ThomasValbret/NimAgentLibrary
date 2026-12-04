## Port of origine test_memory_commit_adapter with real writes (no fabricated ids).
import std/[unittest, options, os, tempfiles, strutils, sequtils]
import nimagent/memory
import nimagent/memory/basic_memory
import nimagent/messages

suite "Memory commit adapter (DEM-5)":
  test "preference commits to editable and survives reopen":
    let dir = createTempDir("nimagent-mem-commit-", "")
    defer: removeDir(dir)
    let scope = projectMemoryScope("prefs")
    let mem = openMemory(dir, @[scope])
    let backends = MemoryCommitBackends(
      editable: some(mem),
      editableScope: some(scope),
      personal: none(PersonalMemoryStore),
      basic: none(MemoryHistory)
    )
    let candidate = MemoryCandidate(
      kind: mckPreference, scope: csPersonal,
      content: "Prefers concise answers", confidence: 0.9, sensitivity: 0
    )
    let gateRes = MemoryWriteGateResult(decision: mwdAllow, candidate: candidate,
      warnings: @[], reason: "ok")
    let res = commitMemoryCandidate(gateRes, backends)
    check res.status == mcsCommitted
    check res.target == mctEditable
    check res.memoryId.len > 0
    check res.revision.len > 0
    # close handle semantics: reopen same dir and reread
    let reopened = openMemory(dir, @[scope])
    let card = reopened.readMemory(scope, res.memoryId)
    check card.isSome
    check card.get().text == "Prefers concise answers"
    check card.get().revision == res.revision

  test "secret denied even if gate allow":
    let backends = MemoryCommitBackends()
    let candidate = MemoryCandidate(
      kind: mckSecret, scope: csPersonal, content: "sk-12345",
      confidence: 1.0, sensitivity: 10
    )
    let gateRes = MemoryWriteGateResult(decision: mwdAllow, candidate: candidate,
      warnings: @[], reason: "")
    let res = commitMemoryCandidate(gateRes, backends)
    check res.status == mcsDenied
    check "Safety Net" in res.reason

  test "ask user does not commit":
    let backends = MemoryCommitBackends()
    let candidate = MemoryCandidate(
      kind: mckHabit, scope: csPersonal, content: "Codes at night",
      confidence: 0.5, sensitivity: 0
    )
    let gateRes = MemoryWriteGateResult(decision: mwdAskUser, candidate: candidate,
      warnings: @[], reason: "")
    let res = commitMemoryCandidate(gateRes, backends)
    check res.status == mcsPendingApproval
    check res.target == mctNone
    check res.memoryId.len == 0

  test "ephemeral only does not write durable store":
    let dir = createTempDir("nimagent-mem-eph-", "")
    defer: removeDir(dir)
    let scope = sessionMemoryScope("sess-eph")
    let mem = openMemory(dir, @[scope])
    let backends = MemoryCommitBackends(
      editable: some(mem), editableScope: some(scope)
    )
    let candidate = MemoryCandidate(
      kind: mckEpisodic, scope: csSession, content: "Reading DEM-5",
      confidence: 0.9, sensitivity: 0
    )
    let gateRes = MemoryWriteGateResult(decision: mwdEphemeralOnly,
      candidate: candidate, warnings: @[], reason: "")
    let res = commitMemoryCandidate(gateRes, backends)
    check res.status == mcsEphemeralOnly
    check res.target == mctEphemeral
    check res.memoryId.startsWith("eph-")
    check mem.searchMemory("Reading DEM-5").len == 0

  test "project fact fails without editable backend":
    let backends = MemoryCommitBackends()
    let candidate = MemoryCandidate(
      kind: mckProjectFact, scope: csProject, content: "Nim 2.4.0 is used",
      confidence: 0.9, sensitivity: 0
    )
    let gateRes = MemoryWriteGateResult(decision: mwdAllow, candidate: candidate,
      warnings: @[], reason: "")
    let res = commitMemoryCandidate(gateRes, backends)
    check res.status == mcsFailed
    check res.target == mctEditable
    check res.warnings.len > 0
    check res.memoryId.len == 0

  test "missing backends fail without fabricating id":
    let backends = MemoryCommitBackends()
    let candidate = MemoryCandidate(
      kind: mckPreference, scope: csPersonal, content: "Prefers tabs",
      confidence: 0.9, sensitivity: 0
    )
    let gateRes = MemoryWriteGateResult(decision: mwdAllow, candidate: candidate,
      warnings: @[], reason: "")
    let res = commitMemoryCandidate(gateRes, backends)
    check res.status == mcsFailed
    check res.memoryId.len == 0
    check "No suitable backend" in res.warnings[0]

  test "gate deny never commits":
    let backends = MemoryCommitBackends(basic: some(newMemoryHistory()))
    let candidate = MemoryCandidate(
      kind: mckPreference, scope: csPersonal, content: "sk-token",
      confidence: 0.9, sensitivity: 10
    )
    let gateRes = MemoryWriteGateResult(decision: mwdDeny, candidate: candidate,
      warnings: @[], reason: "deny")
    let res = commitMemoryCandidate(gateRes, backends)
    check res.status == mcsDenied
    check res.target == mctNone
    check backends.basic.get().messages.len == 0

  test "basic history fallback performs a real write":
    let hist = newMemoryHistory()
    let backends = MemoryCommitBackends(basic: some(hist))
    let candidate = MemoryCandidate(
      kind: mckPreference, scope: csPersonal, content: "Prefers dark mode",
      confidence: 0.9, sensitivity: 0
    )
    let gateRes = MemoryWriteGateResult(decision: mwdAllow, candidate: candidate,
      warnings: @[], reason: "")
    let res = commitMemoryCandidate(gateRes, backends)
    check res.status == mcsCommitted
    check res.target == mctBasicHistory
    check res.memoryId.len > 0
    check hist.messages.anyIt("Prefers dark mode" in it.content)

  test "classify and evaluate deny secrets":
    let c = classifyMemoryCandidate("my api key is sk-abc")
    check c.kind == mckSecret
    let g = evaluateMemoryCandidate(c)
    check g.decision == mwdDeny

  test "repeated candidate preserves revision and withdrawal cannot be resurrected":
    let dir = createTempDir("nimagent-mem-tombstone-", "")
    defer: removeDir(dir)
    let scope = projectMemoryScope("prefs")
    let mem = openMemory(dir, @[scope])
    let hist = newMemoryHistory()
    let backends = MemoryCommitBackends(editable:some(mem),editableScope:some(scope),basic:some(hist))
    let gate = MemoryWriteGateResult(decision:mwdAllow,
      candidate:MemoryCandidate(kind:mckPreference,scope:csPersonal,content:"Prefers plain text"))
    let first = commitMemoryCandidate(gate,backends)
    check first.status == mcsCommitted
    let again = commitMemoryCandidate(gate,backends)
    check again.memoryId == first.memoryId and again.revision == first.revision
    check mem.withdrawMemory(scope,first.memoryId,first.revision,"user withdrawal").status == mwsApplied
    let rejected = commitMemoryCandidate(gate,backends)
    check rejected.status == mcsFailed and rejected.target == mctEditable
    check hist.messages.len == 0
    check mem.searchMemory("").len == 0
    check mem.readMemory(scope,first.memoryId).get.state == MemoryCardState.mcsWithdrawn

  test "forbidden editable scope never falls through to another store":
    let dir = createTempDir("nimagent-mem-scope-", "")
    defer: removeDir(dir)
    let mem = openMemory(dir,@[projectMemoryScope("allowed")])
    let hist = newMemoryHistory()
    let backends = MemoryCommitBackends(editable:some(mem),
      editableScope:some(projectMemoryScope("other")),basic:some(hist))
    let gate = MemoryWriteGateResult(decision:mwdAllow,
      candidate:MemoryCandidate(kind:mckPreference,scope:csPersonal,content:"Prefers plain text"))
    let res = commitMemoryCandidate(gate,backends)
    check res.status == mcsFailed and res.memoryId.len == 0
    check hist.messages.len == 0

  test "forged allow cannot persist a secret in candidate metadata":
    let hist = newMemoryHistory()
    let backends = MemoryCommitBackends(basic:some(hist))
    let candidate = MemoryCandidate(kind:mckPreference,scope:csPersonal,
      content:"Prefers plain text",sourcePrompt:"password: fake-fixture")
    check evaluateMemoryCandidate(candidate).decision == mwdDeny
    let res = commitMemoryCandidate(MemoryWriteGateResult(decision:mwdAllow,candidate:candidate),backends)
    check res.status == mcsDenied and hist.messages.len == 0
