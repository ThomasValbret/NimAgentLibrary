## F7: four tests — admission; modification→revalidation; deletion→withdrawal; injected extractor.
import std/[base64, json, os, strutils, tempfiles, unittest]
import nimagent
import nimagent/memory
import nimagent/context/documentary_ingestion
import nimagent/context/live_documentary
import nimagent/context/evidence
import nimagent/context/store_contract
import nimagent/context/ocr_chain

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

const OcrPngFixture = "iVBORw0KGgoAAAANSUhEUgAAAPAAAABACAAAAAAB9KU7AAADgklEQVR42u2aW0yURxTHf+Mu60JD3UBdURt5QEODjYiN2lQfrLe4UQkthqprs5rUmBhv+OTlUdNqYryVB9qYFJVqUSwWm+IlRk1UykPrQzUh2ibialSIQaQouML4sN/HLoq4m3xkkvacp7P/M/PN+U3Oztlvskrz/7IhCLAAC7AAC7AAC7AAC7AAC7AAC/Dbgccq9esblLFKqdS2WKBcKaW2xw16oF63ZQMv33Jqy5zx/hRfXrA6Eif/vTk/Iy0neHowiHVfy4FTb1ByAL6LBaYCbIsbdL+fxwf1gJYTG/lBQ6+632tpxU+005ZsSR/s9RobnN35xk//tLyydZ2Wd6I4YvY7/AlXb9l+BUzrG82ydzEfDltu5cAPHLl034XG1kjz2SA8XR3VbpZC9tGWjvpCOLfXbEl/D1stuXs0H63qW9K6H+CEbR8Q1lprXQLvP9Raax0CX5vRki6YwGHrEuzcPUJObvzqNAgDPPkFdvsB+NbH41qzbSnEnQt2RXuWOpmIywUZAHVd+D+PaulBqDELHHRbx1bbSeZnOplIZTvjcgGuwQyXJc6Fa2aBR8zjxL8AVZ0sT3TSV/3057L4AT2tV9auwFsOwA340A6Mh9sdZn9pheiojlb08IAzGWxSypUxvay7oH4mAA8g245lg242C1yYwUHgZj3BFEcTKameGHXaId0W3V5oNwvsWcyl21BBEmf0gX66w5pXBx0bV9oNwDMY2qt64anhl4fl6EP0VJI/0aEMdmgduf9bierZuxKAVOjqDXZCmmHgyXkc4nzY0SbszgpUHVP8cBEgPa6KX3TG1bep18MQ/1yuwB10uF0sWgJHALKgyRabQPlNAy9zsb+GQBJ5vLUtATATGgHy4Lqt3YDsd0wDj5rD8WeJN+GELQIugElwsdvSzkKB+RuPEJC5wHHgOhgDEPDQ/LPVoX6Ez8wDF/lgiSeJCQm1pfJamAfwbiFsbAFg7WOGFToM7E5+irfVsdW3/jFrqv893/N7DRXnIbcYgO0nX9ydvHN26l9f18LmYYMPvDDmfvHT4N6odZw5E/uQWRUtm9xdG2habJ1kpf/dW8vZv+db3vo99p1WUY0H8yXtoH1TdLk+3PIoxZc7pWRSTN4w/0BduCvr4y8Dzi+p5F88AizAAizAAizAAizAAizAAizAAizAAizAAizAAizAAizAAuyYvQTtSXM3rhntigAAAABJRU5ErkJggg=="

suite "Opt-in PNG OCR chain":
  test "exact PNG bytes admitted as text, cited, superseded even with same transcription":
    let corpus = createTempDir("nimagent-ocr-corpus-", "")
    defer: removeDir(corpus)
    let store = createTempDir("nimagent-ocr-store-", "")
    defer: removeDir(store)
    let scope = projectMemoryScope("ocr")
    let memory = openMemory(store, @[scope])
    let original = decode(OcrPngFixture)
    var expected = original
    var calls = 0
    var clockMs = 1234567'i64
    proc clock(): int64 = clockMs
    proc engine(path, raw, lang: string): string =
      check path == "scan.png"
      check raw == expected
      check lang == "eng"
      inc calls
      "LIMIT=30\n"
    writeFile(corpus / "scan.png", original)
    let ing = openOcrIngestion(corpus, store, memory, scope, clock, engine,
      engineId = "fixture")
    let first = ing.admitCorpus()
    check calls == 1
    check first.len == 1
    check first[0].sourceSha256 == "22cac4ece30153c3bb0d7f7f6d57a13e1759310375ddbbb82ddde184ee63706d"
    check first[0].passages.len == 1
    check first[0].passages[0].text == "LIMIT=30"
    check first[0].passages[0].metadata["page"].getInt() == 1
    check first[0].passages[0].metadata["sourceSha256"].getStr() == first[0].sourceSha256
    let snap = ing.documentarySnapshot("scan.png", 0)
    check ing.verifyDocumentarySnapshot(snap).ok
    check verifySnapshotCitation(ing.documentaryContextStore(), snap, @[memoryScopeName(scope)]).ok
    discard ing.syncDocumentaryCorpus()
    check calls == 1
    # Valid ancillary PNG tEXt chunk inserted before IEND, same visible pixels.
    expected = original[0..<original.len-12] & decode("AAAAEHRFWHRDb21tZW50AG1vZGlmaWVkffuQkw==") & original[original.len-12..^1]
    writeFile(corpus / "scan.png", expected)
    inc clockMs
    check ing.verifyDocumentarySnapshot(snap).code == "stale_revision"
    check ing.syncDocumentaryCorpus().modified == @["scan.png"]
    check calls == 2
    let newer = ing.documentarySnapshot("scan.png", 0)
    check newer.revision != snap.revision
    check ing.verifyDocumentarySnapshot(newer).ok
    check not verifySnapshotCitation(ing.documentaryContextStore(), snap, @[memoryScopeName(scope)]).ok
    removeFile(corpus / "scan.png")
    check ing.syncDocumentaryCorpus().deleted == @["scan.png"]
    check not ing.verifyDocumentarySnapshot(newer).ok
    check not verifySnapshotCitation(ing.documentaryContextStore(), newer, @[memoryScopeName(scope)]).ok

  test "oversized image refuses before engine":
    var calls = 0
    proc engine(path, raw, lang: string): string =
      inc calls
      "should not run"
    let decoder = pngOcrDecoder(engine, maxPixels = 100)
    expect ValueError:
      discard decoder("scan.png", decode(OcrPngFixture))
    check calls == 0

suite "Live documentary refresh":
  test "changed and deleted files invalidate ledger and cannot be served stale":
    let corpus = createTempDir("nimagent-live-doc-", "")
    let store = createTempDir("nimagent-live-store-", "")
    defer: removeDir(corpus); removeDir(store)
    let scope = projectMemoryScope("live-corpus")
    let memory = openMemory(store, @[scope])
    var clockMs = 1700000000000'i64
    proc clock(): int64 = clockMs
    writeCorpusFile(corpus, "nested/limits.txt", "LIMIT=10")
    let ing = openDocumentaryIngestion(corpus, store, memory, scope, clock,
      maxSourceBytes = 1024)
    let view = newLiveDocumentaryStore(ing, fallbackMillis = 60000)
    defer: view.close()
    let ledger = newEvidenceLedger()
    view.refresh(ledger)
    let first = ing.listAdmittedDocuments()[0]
    let meta = view.listAllFragments()[0]
    let conclusion = EvidenceConclusion(conclusionId: "finding", status: csSupported,
      dependencies: @[memoryDependency(meta)])
    check ledger.recordConclusion(conclusion).status == csSupported
    writeCorpusFile(corpus, "nested/limits.txt", "LIMIT=20")
    check view.getFragment(first.fragmentId, first.revision, @[view.corpusScope()]).status != frsOk
    inc clockMs
    view.refresh(ledger)
    let second = ing.listAdmittedDocuments()[0]
    check second.revision != first.revision
    check ledger.recordConclusion(conclusion).status == csNeedsReverification
    check view.getFragment(second.fragmentId, second.revision, @[view.corpusScope()]).content == "LIMIT=20"
    removeFile(corpus / "nested/limits.txt")
    inc clockMs
    view.refresh(ledger)
    check ing.listAdmittedDocuments().len == 0
    check not ledger.isRevisionCurrent(second.sourceUri, second.revision)
    let restored = evidenceLedgerFromJson(evidenceLedgerToJson(ledger))
    check not restored.isRevisionCurrent(second.sourceUri, second.revision)
    check view.getFragment(second.fragmentId, second.revision, @[view.corpusScope()]).status != frsOk

  test "partial enumeration does not withdraw unexamined documents":
    let corpus = createTempDir("nimagent-live-partial-", "")
    let store = createTempDir("nimagent-live-partial-store-", "")
    defer: removeDir(corpus); removeDir(store)
    let scope = projectMemoryScope("partial-corpus")
    let memory = openMemory(store, @[scope])
    proc clock(): int64 = 1700000000000'i64
    writeCorpusFile(corpus, "a.txt", "a")
    writeCorpusFile(corpus, "b.txt", "b")
    let ing = openDocumentaryIngestion(corpus, store, memory, scope, clock,
      maxSourceBytes = 1024)
    discard ing.admitCorpus()
    let receipt = ing.syncDocumentaryCorpus(maxEntries = 1)
    check not receipt.complete
    check receipt.deleted.len == 0
    check ing.listAdmittedDocuments().len == 2


  test "unavailable source fences generic memory cards across restart":
    let corpus = createTempDir("nimagent-live-unavailable-", "")
    let store = createTempDir("nimagent-live-unavailable-store-", "")
    defer: removeDir(corpus); removeDir(store)
    let scope = projectMemoryScope("unavailable-corpus")
    let memory = openMemory(store, @[scope])
    var clockMs = 1700000000000'i64
    proc clock(): int64 = clockMs
    writeCorpusFile(corpus, "policy.txt", "LIMIT=10")
    let ing = openDocumentaryIngestion(corpus, store, memory, scope, clock,
      maxSourceBytes = 16)
    let view = newLiveDocumentaryStore(ing, fallbackMillis=60000)
    defer: view.close()
    view.refresh()
    let first = view.listAllFragments()[0]
    discard memory.createMemory(scope, "limit", "Limit is 10", @[memoryDependency(first)])
    check memory.searchMemory().len == 1
    writeCorpusFile(corpus, "policy.txt", repeat("x", 64))
    inc clockMs
    view.refresh()
    let reopened = openMemory(store, @[scope])
    check reopened.searchMemory().len == 0
    check reopened.readMemory(scope, "limit").get().state == mcsNeedsReverification
    check reopened.memorySourceContextStore(scope).getFragment(first.fragmentId,
      first.revision, @[memoryScopeName(scope)]).status != frsOk
    writeCorpusFile(corpus, "policy.txt", "LIMIT=10")
    inc clockMs
    view.refresh()
    check view.listAllFragments()[0].revision != first.revision
    check reopened.searchMemory().len == 0
