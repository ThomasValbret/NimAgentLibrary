## F7: four tests — admission; modification→revalidation; deletion→withdrawal; injected extractor.
import std/[json, os, strutils, tempfiles, unittest]
import nimagent
import nimagent/memory
import nimagent/context/documentary_ingestion

proc writeCorpusFile(root, rel, body: string) =
  let path = root / rel
  createDir(parentDir(path))
  writeFile(path, body)

suite "Documentary ingestion":
  test "admission registers pieces with provenance, revision, and extracted passages":
    let corpus = createTempDir("nimagent-doc-admit-corpus-", "")
    let store = createTempDir("nimagent-doc-admit-store-", "")
    writeCorpusFile(corpus, "policy.txt", "Alpha paragraph.\n\nBeta paragraph.\n")
    let scope = projectMemoryScope("doc-admit")
    let memory = openMemory(store, @[scope])
    var clockMs = 1_700_000_100_000'i64
    proc clock(): int64 = clockMs
    let ing = openDocumentaryIngestion(corpus, store, memory, scope, clock)
    let admitted = admitCorpus(ing)
    check admitted.len == 1
    check admitted[0].relativePath == "policy.txt"
    check admitted[0].revision.len > 0
    check admitted[0].contentSha256.len == 64
    check admitted[0].sourceUri.len > 0
    check admitted[0].passages.len == 2
    check admitted[0].passages[0].text == "Alpha paragraph."
    check admitted[0].passages[0].startLine == 1
    check admitted[0].passages[1].text == "Beta paragraph."
    # Reading view must not re-walk: catalogue only.
    let listed = listAdmittedDocuments(ing)
    check listed.len == 1
    check listAdmittedPassages(ing, "policy.txt").len == 2
    let source = memory.observeMemorySource(scope, "policy.txt", "Alpha paragraph.\n\nBeta paragraph.\n")
    check source.revision == admitted[0].revision

  test "modification revalidates dependent cards and enqueues a notice":
    let corpus = createTempDir("nimagent-doc-mod-corpus-", "")
    let store = createTempDir("nimagent-doc-mod-store-", "")
    writeCorpusFile(corpus, "limits.txt", "LIMIT=10\n")
    let scope = projectMemoryScope("doc-mod")
    let memory = openMemory(store, @[scope])
    var clockMs = 1_700_000_200_000'i64
    proc clock(): int64 = clockMs
    let ing = openDocumentaryIngestion(corpus, store, memory, scope, clock)
    let first = admitCorpus(ing)
    check first.len == 1
    let proof = memory.observeMemorySource(scope, "limits.txt", "LIMIT=10\n")
    let card = memory.createMemory(scope, "finding", "LIMIT is 10",
      @[memoryDependency(proof)]).card.get()
    check card.state == mcsCurrent
    writeCorpusFile(corpus, "limits.txt", "LIMIT=20\n")
    clockMs = clockMs + 1
    let sync = syncDocumentaryCorpus(ing)
    check sync.modified == @["limits.txt"]
    check memory.readMemory(scope, "finding").get().state == mcsNeedsReverification
    let notices = listRevalidationNotices(ing)
    check notices.len == 1
    check notices[0].kind == rnkModified
    check notices[0].relativePath == "limits.txt"
    check notices[0].previousRevision == first[0].revision
    check notices[0].newRevision.len > 0
    check notices[0].newRevision != first[0].revision

  test "deletion withdraws dependent cards and enqueues a notice":
    let corpus = createTempDir("nimagent-doc-del-corpus-", "")
    let store = createTempDir("nimagent-doc-del-store-", "")
    writeCorpusFile(corpus, "retired.txt", "RETIRE_ME\n")
    let scope = projectMemoryScope("doc-del")
    let memory = openMemory(store, @[scope])
    var clockMs = 1_700_000_300_000'i64
    proc clock(): int64 = clockMs
    let ing = openDocumentaryIngestion(corpus, store, memory, scope, clock)
    discard admitCorpus(ing)
    let proof = memory.observeMemorySource(scope, "retired.txt", "RETIRE_ME\n")
    let card = memory.createMemory(scope, "note", "depends on retired",
      @[memoryDependency(proof)]).card.get()
    check card.state == mcsCurrent
    removeFile(corpus / "retired.txt")
    clockMs = clockMs + 1
    let sync = syncDocumentaryCorpus(ing)
    check sync.deleted == @["retired.txt"]
    check memory.readMemory(scope, "note").get().state == mcsWithdrawn
    check memory.searchMemory().len == 0
    let notices = listRevalidationNotices(ing)
    check notices.len == 1
    check notices[0].kind == rnkDeleted
    check notices[0].relativePath == "retired.txt"
    check listAdmittedDocuments(ing).len == 0

  test "injected extractor replaces the default at admission":
    let corpus = createTempDir("nimagent-doc-ext-corpus-", "")
    let store = createTempDir("nimagent-doc-ext-store-", "")
    writeCorpusFile(corpus, "body.txt", "one\ntwo\nthree\n")
    let scope = projectMemoryScope("doc-ext")
    let memory = openMemory(store, @[scope])
    var clockMs = 1_700_000_400_000'i64
    proc clock(): int64 = clockMs
    var calls = 0
    proc customExtractor(relativePath, content: string): seq[ExtractedPassage] =
      inc calls
      check relativePath == "body.txt"
      check "one" in content
      @[ExtractedPassage(
        text: "CUSTOM",
        startLine: 1,
        endLine: 3,
        metadata: %*{"kind": "custom", "path": relativePath}
      )]
    let ing = openDocumentaryIngestion(
      corpus, store, memory, scope, clock, extractor = customExtractor
    )
    let admitted = admitCorpus(ing)
    check calls == 1
    check admitted.len == 1
    check admitted[0].passages.len == 1
    check admitted[0].passages[0].text == "CUSTOM"
    check admitted[0].passages[0].metadata{"kind"}.getStr() == "custom"
    check listAdmittedPassages(ing, "body.txt")[0].text == "CUSTOM"
