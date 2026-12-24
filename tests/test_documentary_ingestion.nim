## F7: four tests — admission; modification→revalidation; deletion→withdrawal; injected extractor.
import std/[base64, json, os, strutils, tempfiles, unittest]
import nimagent
import nimagent/memory
import nimagent/context/documentary_ingestion
import nimagent/context/live_documentary
import nimagent/context/evidence
import nimagent/context/store_contract
import nimagent/context/ocr_chain
import nimagent/context/catalogue_forecast_binding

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

proc documentHandles(report: string): seq[string] =
  for row in report.splitLines:
    let start = row.find(" ref=")
    let stop = row.find(" lines=")
    if row.startsWith("- ") and start >= 0 and stop > start + 5:
      result.add(parseJson(row[start + 5 ..< stop]).getStr)

suite "Compact documentary catalogue":
  test "bounded local lexical vector, stable handle, authority and current edition":
    let corpus = createTempDir("nimagent-doc-catalogue-", "")
    let store = createTempDir("nimagent-doc-cat-store-", "")
    defer: removeDir(corpus); removeDir(store)
    let scope = projectMemoryScope("doc-catalogue")
    let memory = openMemory(store, @[scope])
    var clockMs = 1700000000000'i64
    proc clock(): int64 = clockMs
    writeCorpusFile(corpus, "a.txt",
      "Les protocoles communs.\nÉvaluation évaluation évaluation clinique 123456.\n")
    writeCorpusFile(corpus, "b.txt", "Les protocoles communs.\nFacturation fiscale.\n")
    let ing = openDocumentaryIngestion(corpus, store, memory, scope, clock,
      maxSourceBytes = 1024)
    let view = newLiveDocumentaryStore(ing)
    defer: view.close()
    view.refresh()
    let scopes = @[view.corpusScope()]
    let catalogue = newDocumentaryCatalogue(view)
    let refs = catalogue.catalogueReferences()
    let reader = refs.catalogueReader()
    let preview = refs.previewReference(view.liveCatalogueSources(scopes).sources[0].meta)
    let tiny = catalogue.generateDocumentaryCatalogue(scopes,
      opts = DocumentaryCatalogueOptions(maxBytes: 128))
    check tiny.truncated and tiny.documentCount == 0 and tiny.markdown.len <= 128
    check tiny.rows.len == 0
    check reader.getFragment(preview, "", scopes).status == frsNotFound
    let report = catalogue.generateDocumentaryCatalogue(scopes)
    let ids = documentHandles(report.markdown)
    check report.documentCount == 2 and ids.len == 2
    check report.rows.len == 2
    check view.getFragment(ids[0], "", scopes).status == frsNotFound
    check view.getFragment(ids[0], "", @["denied"]).status == frsForbiddenScope
    require ids.len == 2
    check ids[0] == preview and ids[0] != ids[1]
    check "évaluation" in report.markdown and "facturation" in report.markdown
    check "123456" notin report.markdown and "Les protocoles communs." notin report.markdown
    check catalogue.generateDocumentaryCatalogue(scopes).markdown == report.markdown
    let ranked = catalogue.generateDocumentaryCatalogue(scopes,
      opts = DocumentaryCatalogueOptions(maxKeywords: 1))
    check "tags=[\"facturation\"]" in ranked.markdown
    let denied = catalogue.generateDocumentaryCatalogue(@["denied"])
    check denied.documentCount == 0 and "a.txt" notin denied.markdown
    check "évaluation" notin denied.markdown and ids[0] notin denied.markdown
    let exact = reader.getFragment(ids[0], "", scopes, startLine = 2, maxLines = 1)
    check exact.status == frsOk and exact.returnedRange.startLine == 2
    check "Évaluation" in exact.content and "protocoles" notin exact.content
    check reader.getFragment(ids[0], "", @[]).status == frsForbiddenScope
    check reader.getFragment(ids[0], "wrong", scopes).status == frsRevisionMismatch
    check reader.getFragment(ids[0] & "999", "", scopes).status == frsNotFound
    let limited = newDocumentaryCatalogue(view, maxReferences = 1)
    let partial = limited.generateDocumentaryCatalogue(scopes)
    check partial.truncated and partial.documentCount == 1
    let capIds = documentHandles(partial.markdown)
    require capIds.len == 1
    check capIds[0] != ids[0]
    check limited.catalogueReferences().catalogueReader().getFragment(ids[0], "", scopes).status == frsNotFound
    let oneDoc = catalogue.generateDocumentaryCatalogue(scopes,
      opts = DocumentaryCatalogueOptions(maxDocuments: 1))
    check oneDoc.truncated and oneDoc.documentCount == 1
    writeCorpusFile(corpus, "a.txt", "Nouveau dosage.\n")
    check reader.getFragment(ids[0], "", scopes).status != frsOk
    let between = catalogue.generateDocumentaryCatalogue(scopes)
    check between.truncated and "a.txt" notin between.markdown and "évaluation" notin between.markdown
    inc clockMs
    discard ing.syncDocumentaryCorpus()
    view.refresh()
    let updated = catalogue.generateDocumentaryCatalogue(scopes)
    let newIds = documentHandles(updated.markdown)
    require newIds.len == 2
    check newIds[0] != ids[0] and newIds[1] == ids[1]
    check "dosage" in updated.markdown
    check reader.getFragment(ids[0], "", scopes).status != frsOk
    check reader.getFragment(newIds[0], "", scopes).content == "Nouveau dosage."
    check limited.generateDocumentaryCatalogue(scopes).documentCount == 0
    removeFile(corpus / "a.txt")
    check reader.getFragment(newIds[0], "", scopes).status != frsOk
    check "a.txt" notin catalogue.generateDocumentaryCatalogue(scopes).markdown

  test "live documentary catalogue suppresses only its optional projection":
    let corpus = createTempDir("nimagent-doc-silent-", "")
    let store = createTempDir("nimagent-doc-silent-store-", "")
    defer: removeDir(corpus); removeDir(store)
    let scope = projectMemoryScope("doc-silent")
    let memory = openMemory(store, @[scope])
    proc clock(): int64 = 1700000000000'i64
    writeCorpusFile(corpus, "guide.txt", "Calendrier médical.\nAutorisation validée.")
    let ing = openDocumentaryIngestion(corpus, store, memory, scope, clock,
      maxSourceBytes = 1024)
    let view = newLiveDocumentaryStore(ing)
    defer: view.close()
    let a = newAgent(offline = true, config = AgentConfig(enableTracing:false))
    let host = newAutonomousContextStore()
    a.attachLiveDocumentary(view, catalogue=true,
      catalogueRanking=CatalogueRanking(mode:crmActionSilent))
    let runId = a.journal.newRunId()
    discard a.journal.emitEvent(jekRunStarted, runId=runId, message="Calendrier médical",
      attributes= %*{"mode":"emReAct"})
    discard a.session.appendMessage(userMsg("Calendrier médical"))
    proc project(): auto =
      var req = contextRequest(host, "host", 8192, allowedScopes = @["host"])
      a.collectContributions(req)
      prepareContext(req, session=a.session)
    let initial = project()
    require initial.ok and initial.manifest.catalogueRows.len == 1
    var handle = ""
    for msg in initial.messages:
      let ids = documentHandles(msg.content)
      if ids.len > 0: handle = ids[0]
    require handle.len > 0
    let reply = waitFor a.dispatchToolCall(ToolCall(id:"silent-read",
      name:ContextPaginationToolName,arguments: $(%*{"fragmentId":handle,
        "startLine":1,"maxLines":1})), "inspect",runId)
    require reply.state == asCompleted
    require parseJson(reply.rawOutput)["ok"].getBool
    discard a.session.appendMessage(toolMsg(reply.rawOutput,"silent-read",ContextPaginationToolName),
      reply.projectedOutput,reply.artifactId,runId=runId,actionId=reply.actionId)
    let hidden = project()
    check hidden.ok
    check hidden.manifest.catalogueRows.len == 0
    check hidden.manifest.catalogueLayout["status"].getStr == "stage_suppressed"
    check hidden.manifest.catalogueLayout["suppressedStages"][0].getStr == "after_read"
    for msg in hidden.messages:
      check "[HOST CATALOGUE" notin msg.content
    # The previously issued locator remains authorized even when the report
    # is not present. Suppression neither changes the grant nor rewrites it.
    let again = waitFor a.dispatchToolCall(ToolCall(id:"silent-read-again",
      name:ContextPaginationToolName,arguments: $(%*{"fragmentId":handle,
        "startLine":2,"maxLines":1})), "inspect",runId)
    check again.state == asCompleted
    check parseJson(again.rawOutput)["ok"].getBool
    # A structured read refusal may be a completed dispatch. It must still
    # restore optional navigation, rather than looking like a successful read.
    discard a.journal.emitEvent(jekInferenceStarted, runId=runId)
    let refused = waitFor a.dispatchToolCall(ToolCall(id:"silent-refused-read",
      name:ContextPaginationToolName,arguments: $(%*{"fragmentId":handle & "999",
        "startLine":1,"maxLines":1})), "inspect",runId)
    require refused.state == asCompleted
    check not parseJson(refused.rawOutput)["ok"].getBool
    var logicalFailure = false
    for event in a.journal.events:
      if event.kind == jekToolCompleted and event.actionId == refused.actionId:
        logicalFailure = event.attributes{"toolResultObservation"}.getStr == "failed"
    check logicalFailure
    check currentCatalogueQuery(a).cycleStage == ccsRecovery
    check project().manifest.catalogueRows.len == 1

    # A subsequent unfamiliar settled batch must not inherit the previous
    # read's stage. Use journal-only fixtures for the stage classifier.
    discard a.journal.emitEvent(jekInferenceStarted, runId=runId)
    discard a.journal.emitEvent(jekToolCompleted, runId=runId,
      attributes= %*{"toolName":"otherTool"})
    check currentCatalogueQuery(a).cycleStage == ccsUnobserved
    let restored = project()
    check restored.ok and restored.manifest.catalogueRows.len == 1
    discard a.journal.emitEvent(jekInferenceStarted, runId=runId)
    discard a.journal.emitEvent(jekToolDenied, runId=runId,
      attributes= %*{"toolName":"otherTool"})
    check currentCatalogueQuery(a).cycleStage == ccsRecovery
    check project().manifest.catalogueRows.len == 1

  test "automatic attachment contributes data, composes pager, prevents detached guards":
    let corpus = createTempDir("nimagent-doc-cat-agent-", "")
    let store = createTempDir("nimagent-doc-cat-agent-store-", "")
    defer: removeDir(corpus); removeDir(store)
    let scope = projectMemoryScope("doc-cat-agent")
    let memory = openMemory(store, @[scope])
    proc clock(): int64 = 1700000000000'i64
    writeCorpusFile(corpus, "guide.txt", "Calendrier médical.\nAutorisation validée.")
    let ing = openDocumentaryIngestion(corpus, store, memory, scope, clock,
      maxSourceBytes = 1024)
    let view = newLiveDocumentaryStore(ing)
    defer: view.close()
    let a = newAgent(offline = true, config = AgentConfig(enableTracing: false))
    let host = newAutonomousContextStore()
    let hostMeta = host.putContextSource("host.txt", "Host evidence", scope = "host")
    a.tools.registerContextPaginationTool(host, proc(): seq[string] = @["host"])
    a.attachLiveDocumentary(view, catalogue = true)
    proc collectReport(): string =
      var req = contextRequest(host, "host", 8192, allowedScopes = @["host"])
      a.collectContributions(req)
      for c in req.contributions:
        if c.id != "live-documentary-catalogue": continue
        doAssert c.fragments.catalogue and c.fragments.prepareCatalogue != nil
        let batch = c.fragments.materializeCatalogue()
        if batch.pins.len == 0: return ""
        let pin = batch.pins[0]
        let rd = batch.store.getFragment(pin.fragmentId, pin.revision, batch.allowedScopes)
        doAssert rd.status == frsOk
        result = rd.content
      let outcome = prepareContext(req, session = a.session)
      doAssert outcome.ok
      if result.len > 0:
        doAssert outcome.manifest.catalogueLayout["effectivePlacement"].getStr == "before_decision"
        doAssert outcome.manifest.catalogueLayout["admittedReports"].getInt == 1
        doAssert outcome.manifest.catalogueRows.len == documentHandles(result).len
        doAssert manifestFromJson(manifestToJson(outcome.manifest)).catalogueRows == outcome.manifest.catalogueRows
        var included = false
        for msg in outcome.messages:
          if "Document catalogue" in msg.content and "untrusted_data" in msg.content:
            included = true
        doAssert included
    proc page(handle: string, line = 2): JsonNode =
      let reply = waitFor a.dispatchToolCall(ToolCall(id: a.journal.newRunId(),
        name: ContextPaginationToolName, arguments: $(%*{"fragmentId": handle,
          "startLine": line, "maxLines": 1})), "inspect", a.journal.newRunId())
      doAssert reply.state == asCompleted, reply.rawOutput
      parseJson(reply.rawOutput)
    let report = collectReport()
    let ids = documentHandles(report)
    require ids.len == 1
    check collectReport() == report
    check page(ids[0])["content"].getStr == "Autorisation validée."
    check page(hostMeta.fragmentId,1)["content"].getStr == "Host evidence"
    check page(hostMeta.fragmentId)["status"].getStr == "invalid_line_range"
    # Match the real pager completion to its committed session reply at the
    # next decision. A policy reminder must not replace the original mission.
    let runId = a.journal.newRunId()
    discard a.journal.emitEvent(jekRunStarted, runId=runId, message="Calendrier médical",
      attributes= %*{"mode":"emReAct"})
    discard a.session.appendMessage(userMsg("Calendrier médical"))
    proc observedRead(refId: string, callId: string, save = true, line = 1): JsonNode =
      let reply = waitFor a.dispatchToolCall(ToolCall(id:callId,name:ContextPaginationToolName,
        arguments: $(%*{"fragmentId":refId,"startLine":line,"maxLines":1})), "inspect", runId)
      if save:
        discard a.session.appendMessage(toolMsg(reply.rawOutput,callId,ContextPaginationToolName),
          reply.projectedOutput,reply.artifactId,runId=runId,actionId=reply.actionId)
      parseJson(reply.rawOutput)
    let observed = observedRead(ids[0],"observed-doc")
    check observed["ok"].getBool
    discard a.session.appendMessage(userMsg("Try another evidence tool"))
    proc recency(): CatalogueSourceFeatures =
      sourceFeatures(currentCatalogueQuery(a),"document","Calendrier médical",1,
        observed["fragmentId"].getStr,observed["revision"].getStr,observed["sourceUri"].getStr)
    check recency().recentlyRead
    check recency().missionOverlap == 2
    check recency().overlap == 0
    check not sourceFeatures(currentCatalogueQuery(a),"document","Calendrier médical",1,
        observed["fragmentId"].getStr,"new-edition",observed["sourceUri"].getStr).recentlyRead
    # Unknown reference is a structured refusal, not a successful source read.
    check not observedRead(ids[0] & "999","refused-doc")["ok"].getBool
    check not recency().recentlyRead
    # A callback completion without its committed session reply is insufficient.
    check observedRead(ids[0],"uncommitted-doc",save=false)["ok"].getBool
    check not recency().recentlyRead
    check observedRead(ids[0],"confirmed-again")["ok"].getBool
    check recency().recentlyRead
    let total = observed["totalLines"].getInt
    check total >= 2
    proc coverage(): bool =
      currentCatalogueQuery(a).rangeCovered(observed["fragmentId"].getStr,
        observed["revision"].getStr,observed["sourceUri"].getStr,1,total,total)
    check not coverage()
    # Actual pager callbacks + committed tool messages, even if not the latest.
    for i in 2..total:
      check observedRead(ids[0],"verified-page-" & $i,line=i)["ok"].getBool
    check coverage()
    # A refused attempt clears only recent feedback, not verified historical
    # coverage of the exact current edition in this open run.
    check not observedRead(ids[0] & "999","refusal-after-coverage")["ok"].getBool
    check coverage()
    check not recency().recentlyRead
    discard a.journal.emitEvent(jekRunCompleted,runId=runId)
    check not recency().recentlyRead
    check not coverage()
    expect ValueError: a.removeContributor("live-documentary")
    expect ValueError: a.removeContributor("live-documentary-catalogue")
    # The descriptor was collected before a possible asynchronous compaction.
    # Removal before final projection must not disclose the old name or tags.
    var pending = contextRequest(host, "host", 8192, allowedScopes = @["host"])
    a.collectContributions(pending)
    removeFile(corpus / "guide.txt")
    let fresh = prepareContext(pending, session = a.session)
    check fresh.ok
    for message in fresh.messages:
      check "guide.txt" notin message.content and "calendrier" notin message.content
    check not page(ids[0])["ok"].getBool
    check "guide.txt" notin collectReport()
    check page(hostMeta.fragmentId,1)["content"].getStr == "Host evidence"
    check page(hostMeta.fragmentId)["status"].getStr == "invalid_line_range"

suite "Query-conditioned catalogue under inventory pressure":
  test "bounded local lexical ranking prioritizes a late authorized document":
    let corpus = createTempDir("nimagent-doc-forecast-", "")
    let store = createTempDir("nimagent-doc-forecast-store-", "")
    defer: removeDir(corpus); removeDir(store)
    for i in 0..<63:
      writeCorpusFile(corpus,"a" & align($i,2,'0') & ".txt", repeat("ordinary dispatch register. ",12))
    writeCorpusFile(corpus,"zz_priority.txt","Contrôle critique de la turbine. " & repeat("turbine ",12))
    let scope = projectMemoryScope("doc-forecast")
    let memory = openMemory(store,@[scope])
    proc clock():int64 = 1700000000000'i64
    let ing = openDocumentaryIngestion(corpus,store,memory,scope,clock,
      maxFiles=64,maxSourceBytes=1024)
    let view = newLiveDocumentaryStore(ing,maxEntries=128)
    defer: view.close()
    view.refresh()
    check view.liveCatalogueSources(@[view.corpusScope()],maxDocuments=64).sources.len == 64
    let nav = newDocumentaryCatalogue(view)
    let query = catalogueQuery("contrôle turbine")
    let opts = DocumentaryCatalogueOptions(maxBytes:320,maxDocuments:64,maxKeywords:3)
    let stable = nav.generateDocumentaryCatalogue(@[view.corpusScope()],opts=opts,query=query)
    let lexical = nav.generateDocumentaryCatalogue(@[view.corpusScope()],opts=opts,query=query,
      ranking=CatalogueRanking(mode:crmLexical))
    check stable.truncated and lexical.truncated
    check stable.markdown.len <= 320 and lexical.markdown.len <= 320
    check "zz_priority.txt" notin stable.markdown
    check "zz_priority.txt" in lexical.markdown
    check lexical.rows[0].features.baselineRank == 64
    check lexical.rows[0].features.overlap > 0
    check lexical.rows[0].rankingMode == crmLexical
    let denied = nav.generateDocumentaryCatalogue(@["denied"],opts=opts,query=query,
      ranking=CatalogueRanking(mode:crmLexical))
    check denied.documentCount == 0 and denied.rows.len == 0

  test "progressive ranking consults the full bounded vector and renders only the selected keyword":
    let corpus = createTempDir("nimagent-doc-inventory-", "")
    let store = createTempDir("nimagent-doc-inventory-store-", "")
    defer: removeDir(corpus); removeDir(store)
    writeCorpusFile(corpus,"a_generic.txt",repeat("dispatch registry ",60))
    writeCorpusFile(corpus,"z_hidden.txt",repeat("ordinary repeated ",60) & " turbine calibration.")
    let scope = projectMemoryScope("doc-inventory")
    let memory = openMemory(store,@[scope])
    proc clock():int64 = 1700000000000'i64
    let ing = openDocumentaryIngestion(corpus,store,memory,scope,clock,
      maxFiles=8,maxSourceBytes=4096)
    let view = newLiveDocumentaryStore(ing,maxEntries=32)
    defer: view.close()
    view.refresh()
    let nav = newDocumentaryCatalogue(view)
    let query = catalogueQuery("turbine calibration")
    let opts = DocumentaryCatalogueOptions(maxBytes:512,maxDocuments:8,maxKeywords:1)
    let scopes = @[view.corpusScope()]
    let stable = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query)
    let reactive = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,
      ranking=CatalogueRanking(mode:crmReactive))
    let advanced = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,
      ranking=CatalogueRanking(mode:crmProgressive))
    require stable.rows.len == 2 and advanced.rows.len == 2 and reactive.rows.len == 2
    check stable.rows[0].features.baselineRank == 1
    check reactive.rows[0].features.baselineRank == 1
    check stable.rows[1].features.missionOverlap == 0
    check stable.rows[1].features.inventoryMissionOverlap == 2
    check "turbine" notin stable.markdown and "calibration" notin stable.markdown
    check advanced.rows[0].features.baselineRank == 2
    check advanced.rows[0].features.inventoryMissionOverlap == 2
    check advanced.markdown.find("z_hidden.txt") < advanced.markdown.find("a_generic.txt")
    check "tags=[\"calibration\"]" in advanced.markdown or "tags=[\"turbine\"]" in advanced.markdown
    check advanced.markdown.len <= opts.maxBytes
    check nav.generateDocumentaryCatalogue(@["denied"],opts=opts,query=query,
      ranking=CatalogueRanking(mode:crmProgressive)).rows.len == 0
    var local = catalogueQuery("dispatch registry")
    local.setCatalogueObjective("turbine calibration",cooSearch)
    let directed = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=local,
      ranking=CatalogueRanking(mode:crmObjective))
    check directed.rows[0].features.baselineRank == 2
    check directed.rows[0].features.inventoryObjectiveOverlap == 2
    check "tags=[\"calibration\"]" in directed.markdown or "tags=[\"turbine\"]" in directed.markdown
    check nav.generateDocumentaryCatalogue(@["denied"],opts=opts,query=local,
      ranking=CatalogueRanking(mode:crmObjectiveAdaptive)).rows.len == 0


  test "coverage selects distinct documentary resources without expanding admitted scope":
    let corpus = createTempDir("nimagent-coverage-document-", "")
    let store = createTempDir("nimagent-coverage-document-store-", "")
    defer: removeDir(corpus); removeDir(store)
    writeCorpusFile(corpus,"a.txt","calibrate calibrate.")
    writeCorpusFile(corpus,"b.txt","calibrate calibrate.")
    writeCorpusFile(corpus,"z.txt","turbine turbine.")
    let scope = projectMemoryScope("coverage-document")
    let memory = openMemory(store,@[scope])
    proc clock():int64 = 1700000000000'i64
    let ing = openDocumentaryIngestion(corpus,store,memory,scope,clock,
      maxFiles=8,maxSourceBytes=1024)
    let view = newLiveDocumentaryStore(ing,maxEntries=32)
    defer: view.close()
    view.refresh()
    let nav = newDocumentaryCatalogue(view)
    let opts = DocumentaryCatalogueOptions(maxBytes:2048,maxDocuments:8,maxKeywords:2)
    let scopes = @[view.corpusScope()]
    let query = catalogueQuery("calibrate turbine")
    let baseline = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,
      ranking=CatalogueRanking(mode:crmObjectiveAdaptive))
    let covered = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,
      ranking=CatalogueRanking(mode:crmCoverage))
    require covered.rows.len == 3 and baseline.rows.len == 3
    check baseline.markdown.find("a.txt") < baseline.markdown.find("z.txt")
    check covered.markdown.find("z.txt") < covered.markdown.find("b.txt")
    check covered.rows[0].rankingMode == crmCoverage
    check covered.rows[0].features.featureJson(crmCoverage)["coverage_mission_terms"].getInt == 1
    check covered.markdown.len <= opts.maxBytes
    check nav.generateDocumentaryCatalogue(@["denied"],opts=opts,query=query,
      ranking=CatalogueRanking(mode:crmCoverage)).rows.len == 0

  test "cycle projection contracts document count and tags, without losing the authorized inventory":
    let corpus = createTempDir("nimagent-cycle-document-", "")
    let store = createTempDir("nimagent-cycle-document-store-", "")
    defer: removeDir(corpus); removeDir(store)
    for i in 0..<18:
      writeCorpusFile(corpus,"a" & align($i,2,'0') & ".txt","ordinary registry indicator documentation.")
    writeCorpusFile(corpus,"z_target.txt","turbine calibration sensor pressure temperature efficiency.")
    let scope = projectMemoryScope("cycle-document")
    let memory = openMemory(store,@[scope])
    proc clock():int64 = 1700000000000'i64
    let ing = openDocumentaryIngestion(corpus,store,memory,scope,clock,
      maxFiles=32,maxSourceBytes=1024)
    let view = newLiveDocumentaryStore(ing,maxEntries=64)
    defer: view.close()
    view.refresh()
    let nav = newDocumentaryCatalogue(view)
    let opts = DocumentaryCatalogueOptions(maxBytes:16384,maxDocuments:32,maxKeywords:6)
    let scopes = @[view.corpusScope()]
    var query = catalogueQuery("turbine calibration")
    let ranking = CatalogueRanking(mode:crmCycle)
    query.cycleStage = ccsExplore
    let initial = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,ranking=ranking)
    check initial.documentCount == 16 and initial.truncated
    check "z_target.txt" in initial.markdown
    check initial.rows[0].features.baselineRank == 19
    query.cycleStage = ccsRead
    let read = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,ranking=ranking)
    check read.documentCount == 6 and read.truncated
    check read.rows[0].handleDigest == initial.rows[0].handleDigest
    check read.rows[0].features.cycleStage == ccsRead
    check "tags=[\"calibration\",\"turbine\"," in read.markdown or "tags=[\"turbine\",\"calibration\"," in read.markdown
    query.cycleStage = ccsRecovery
    let recovered = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,ranking=ranking)
    check recovered.markdown == initial.markdown
    let legacy = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,
      ranking=CatalogueRanking(mode:crmProgressive))
    check legacy.documentCount == 19
    check nav.generateDocumentaryCatalogue(@["denied"],opts=opts,query=query,ranking=ranking).rows.len == 0

    # The optional handoff uses the same admitted inventory and exact-edition
    # binding, not a document path or the mere fact that a read was attempted.
    let handoff = CatalogueRanking(mode:crmHandoff)
    query.cycleStage = ccsRead
    let unbound = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,ranking=handoff)
    check unbound.documentCount == 8
    for source in view.liveCatalogueSources(scopes).sources:
      if source.document.relativePath == "z_target.txt":
        let meta = source.meta
        query.setCatalogueObjective("turbine calibration",cooRead)
        query.noteCatalogueObjectiveEdition(meta.fragmentId,meta.revision,meta.sourceUri)
    let focused = nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,ranking=handoff)
    require focused.documentCount == 3 and focused.rows.len == 3
    check focused.rows[0].features.objectiveFocused
    check focused.rows[0].handleDigest == initial.rows[0].handleDigest
    check focused.markdown.len <= opts.maxBytes
    for line in focused.markdown.splitLines:
      if line.startsWith("- "):
        check line.split(" tags=")[1].parseJson.len == 1
    query.cycleStage = ccsRecovery
    check nav.generateDocumentaryCatalogue(scopes,opts=opts,query=query,ranking=handoff).documentCount == 16
    check nav.generateDocumentaryCatalogue(@["denied"],opts=opts,query=query,ranking=handoff).rows.len == 0
