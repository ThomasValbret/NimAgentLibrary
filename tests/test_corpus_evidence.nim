import std/[os, tempfiles, tables, unittest]
import nimagent/context
import nimagent/context/corpus

suite "Filesystem corpus evidence":
  test "authorized discovery, live citations and selective invalidation":
    let dir = createTempDir("corpus-evidence-", "")
    defer: removeDir(dir)
    writeFile(dir / "policy.txt", "RETENTION_DAYS=30\n")
    writeFile(dir / "unrelated.txt", "SKU=other\n")
    writeFile(dir / "private.txt", "Data-Subject: private\nRETENTION_DAYS=1\n")
    let scopes = @["corpus"]
    let denied = @["private"]
    let hits = discoverCorpusSourcesByDirectSearch(dir, "RETENTION_DAYS", allowedScopes = scopes,
      forbiddenDataSubjects = denied, limit = 1)
    require hits.len == 1 and hits[0].sourceUri == "policy.txt"
    let ledger = newEvidenceLedger()
    let store = newAutonomousContextStore()
    check ensureCorpusSourcesIndexed(store, ledger, dir, ["policy.txt", "unrelated.txt", "private.txt"],
      scopes, denied) == @["policy.txt", "unrelated.txt"]
    let pins = pinsFromResolvedSourceUris(["policy.txt", "unrelated.txt"], dir, store)
    require pins.len == 2
    for pin in pins:
      let proof = EvidenceDependency(fragmentId: "doc:" & pin.sourceUri, sourceUri: pin.sourceUri, requiredRevision: pin.revision)
      check ledger.recordConclusion(EvidenceConclusion(conclusionId: pin.sourceUri,
        status: csSupported, dependencies: @[proof])).status == csSupported
    let proof = ledger.conclusions["policy.txt"].dependencies[0]
    check verifyCorpusCitation(dir, proof, "RETENTION_DAYS=30", scopes, denied).ok
    check verifyCorpusCitation(dir, proof, "RETENTION_DAYS=20", scopes, denied).code == "excerpt_missing"
    check verifyCorpusCitation(dir, proof, "RETENTION_DAYS=30", @[], denied).code == "scope_denied"
    writeFile(dir / "policy.txt", "RETENTION_DAYS=45\n")
    check verifyCorpusCitation(dir, proof, "RETENTION_DAYS=30", scopes, denied).code == "stale_revision"
    discard ensureCorpusSourcesIndexed(store, ledger, dir, ["policy.txt"], scopes, denied)
    check ledger.conclusions["policy.txt"].status == csNeedsReverification
    check ledger.conclusions["unrelated.txt"].status == csSupported
    check not decisionSourcePinsEqual(pins, pinsFromResolvedSourceUris(["policy.txt", "unrelated.txt"], dir, store))

  test "empty excerpt rejected; present accepted; absent rejected":
    let dir = createTempDir("corpus-excerpt-", "")
    defer: removeDir(dir)
    writeFile(dir / "policy.txt", "RETENTION_DAYS=30\n")
    let scopes = @["corpus"]
    let denied = @["private"]
    let store = newAutonomousContextStore()
    let ledger = newEvidenceLedger()
    discard ensureCorpusSourcesIndexed(store, ledger, dir, ["policy.txt"], scopes, denied)
    let pins = pinsFromResolvedSourceUris(["policy.txt"], dir, store)
    require pins.len == 1
    let proof = EvidenceDependency(fragmentId: "doc:" & pins[0].sourceUri,
      sourceUri: pins[0].sourceUri, requiredRevision: pins[0].revision)
    check verifyCorpusCitation(dir, proof, "", scopes, denied).code == "excerpt_empty"
    check verifyCorpusCitation(dir, proof, "   \n\t  ", scopes, denied).code == "excerpt_empty"
    check verifyCorpusCitation(dir, proof, "RETENTION_DAYS=30", scopes, denied).ok
    check verifyCorpusCitation(dir, proof, "RETENTION_DAYS=20", scopes, denied).code == "excerpt_missing"
