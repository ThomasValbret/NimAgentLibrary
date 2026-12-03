## F5: one fixture — two editions of the same source; verified citation; stale revision.
import std/[options, os, tempfiles, unittest]
import nimagent
import nimagent/context/[builder, citation_compose]

suite "Citation short form":
  test "verified quote accepted; stale revision rejected after second edition":
    let dir = createTempDir("citation-short-", "")
    defer: removeDir(dir)
    writeFile(dir / "policy.txt", "RETENTION_DAYS=30\n")
    let session = openTextCorpus(dir, newAutonomousContextStore(), newEvidenceLedger(),
      @["corpus"], @["restricted"])
    let found = discover(session, "RETENTION_DAYS", limit = 1)
    require found.code == "ok" and found.sources.len == 1
    let agent = newAgent(executionMode = emDirect)
    attachSources(agent, session, found.sources, maxContextTokens = 4096)
    let rev = found.sources[0].revision
    agent.lastContextManifest = some(ContextManifest(
      includedFragments: @[ManifestFragmentRef(
        fragmentId: "doc:policy.txt",
        sourceUri: "policy.txt",
        revision: rev,
        scope: "corpus",
        startLine: 1,
        endLine: 1,
        totalLines: 1
      )]
    ))
    let okQuote = verifyPresentedQuote(agent, session,
      PresentedQuote(source: "policy.txt", excerpt: "RETENTION_DAYS=30"))
    check okQuote.ok
    check okQuote.code == "ok"
    check okQuote.proof.requiredRevision == rev
    let finding = recordFinding(session, "retention", "RETENTION_DAYS",
      "RETENTION_DAYS=30", csSupported, @[okQuote.proof])
    check finding.status == csSupported

    writeFile(dir / "policy.txt", "RETENTION_DAYS=45\n")
    let stale = verifyPresentedQuote(agent, session,
      PresentedQuote(source: "policy.txt", excerpt: "RETENTION_DAYS=30"))
    check not stale.ok
    check stale.code == "stale_revision"
