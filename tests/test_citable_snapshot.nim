## F6: one test — stubbed acquisition, snapshot recorded, fresh citation OK, refuse after change.
import std/[json, options, strutils, unittest]
import nimagent
import nimagent/context/citable_snapshot
import nimagent/tools/web_search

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

suite "Opt-in web search and citable acquisition":
  test "search tool dispatch returns bounded candidates, never evidence":
    let url = "https://example.test/policy"
    let backend = fixtureWebSearchBackend("retention", @[
      WebSearchCandidate(url: url, title: "Policy", excerpt: "unverified snippet", source: "fixture"),
      WebSearchCandidate(url: "file:///etc/passwd", title: "Invalid", source: "fixture")])
    let agent = newAgent(offline = true, tools = [webSearchTool(backend)])
    let reply = waitFor agent.dispatchToolCall(
      ToolCall(id: "web1", name: "webSearch", arguments: """{"query":"retention","limit":2}"""),
      "retention", "web-test")
    check reply.state == asCompleted
    let parsed = parseJson(reply.rawOutput)
    check parsed["candidates"].len == 1
    check parsed["candidates"][0]["url"].getStr() == url
    check not parsed["evidence"].getBool()

  test "acquisition stores exact fixture passage and refuses stale revision":
    let store = newAutonomousContextStore()
    let url = "https://example.test/policy"
    proc clock(): int64 = 1234567'i64
    let first = waitFor acquireWebSnapshot(fixtureWebAcquireBackend(url, "HEADER\nRETENTION=30\n"),
      store, url, clock, "web", startLine = 2, maxLines = 1)
    check first.passage.excerpt == "RETENTION=30"
    check first.acquiredAtMs == 1234567'i64
    check verifySnapshotCitation(store, first, @["web"]).ok
    discard waitFor acquireWebSnapshot(fixtureWebAcquireBackend(url, "HEADER\nRETENTION=45\n"),
      store, url, clock, "web", startLine = 2, maxLines = 1)
    check verifySnapshotCitation(store, first, @["web"]).code == "stale_revision"
