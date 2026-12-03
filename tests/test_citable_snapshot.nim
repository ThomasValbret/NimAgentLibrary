## F6: one test — stubbed acquisition, snapshot recorded, fresh citation OK, refuse after change.
import std/[options, strutils, unittest]
import nimagent
import nimagent/context/citable_snapshot

suite "Citable snapshot":
  test "stubbed acquire; cite at fresh revision; refuse after source change":
    let store = newAutonomousContextStore()
    let ledger = newEvidenceLedger()
    var bodies = ["LINE_A=alpha\nLINE_B=beta\n", "LINE_A=omega\nLINE_B=beta\n"]
    var acquireIdx = 0
    proc acquire(source: string): string =
      doAssert source == "https://example.test/policy.txt"
      result = bodies[acquireIdx]
      inc acquireIdx
    var clockMs = 1_700_000_000_000'i64
    proc clock(): int64 = clockMs

    let passage = CitedPassage(excerpt: "LINE_A=alpha", startLine: 1, endLine: 1)
    let snap = acquireAndRegisterCitableSnapshot(
      store,
      source = "https://example.test/policy.txt",
      acquire = acquire,
      clock = clock,
      provenance = "fixture-stub",
      scope = "corpus",
      passage = passage,
      ledger = ledger
    )
    check snap.acquiredAtMs == clockMs
    check snap.revision.len == 16
    check snap.contentSha256.len == 64
    check snap.provenance.startsWith("citable_snapshot:")
    check store.latestRevision(snap.source).get() == snap.revision

    let okCite = verifySnapshotCitation(store, snap, @["corpus"])
    check okCite.ok
    check okCite.code == "ok"

    clockMs = clockMs + 1
    let changedPassage = CitedPassage(excerpt: "LINE_A=omega", startLine: 1, endLine: 1)
    let newer = acquireAndRegisterCitableSnapshot(
      store,
      source = "https://example.test/policy.txt",
      acquire = acquire,
      clock = clock,
      provenance = "fixture-stub-v2",
      scope = "corpus",
      passage = changedPassage,
      ledger = ledger
    )
    check newer.revision != snap.revision
    check store.latestRevision(snap.source).get() == newer.revision

    let stale = verifySnapshotCitation(store, snap, @["corpus"])
    check not stale.ok
    check stale.code == "stale_revision"
