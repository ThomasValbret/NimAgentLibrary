## Compact document catalogue, derived locally from already-admitted passages.
## It is a navigation aid, not a document summary or evidence of a claim.
import std/[algorithm, json, math, tables, unicode, strutils]
import ./[catalogue_refs, catalogue_observations, documentary_ingestion, catalogue_forecast]
export catalogue_refs, catalogue_forecast

type
  DocumentaryCatalogueOptions* = object
    maxBytes*: int = 4000
    maxDocuments*: int = 64
    maxKeywords*: int = 6
    maxSampleBytes*: int = 65536 ## Per document, across retained passages.

  DocumentaryCatalogueReport* = object
    markdown*: string
    rows*: seq[CatalogueNavigationRow]
    documentCount*: int
    truncated*: bool

  TermWeight = tuple[term: string, count: int]
  RankedTerm = tuple[term: string, score: float]
  DocumentaryCatalogue* = ref object
    view: LiveDocumentaryStore
    refs: ContextCatalogueReferences
    vectors: Table[string, seq[TermWeight]]
    sampleBytes: int

const StopWords = [
  "about", "after", "also", "and", "are", "because", "been", "before",
  "being", "but", "can", "could", "does", "each", "for", "from", "had",
  "has", "have", "here", "into", "its", "more", "most", "not", "only",
  "other", "our", "should", "some", "than", "that", "the", "their",
  "them", "then", "there", "these", "they", "this", "those", "through",
  "under", "very", "was", "were", "what", "when", "where", "which",
  "while", "will", "with", "would", "you", "your",
  "ainsi", "alors", "après", "aux", "avec", "avant", "avoir", "cette",
  "comme", "dans", "des", "donc", "elle", "elles", "entre", "est",
  "être", "eux", "fait", "ils", "les", "leur", "leurs", "mais", "même",
  "nous", "ont", "par", "pas", "peut", "plus", "pour", "quand",
  "que", "quel", "qui", "sans", "ses", "son", "sont", "sous",
  "sur", "tes", "tout", "tous", "très", "une", "vos", "vous"
]

proc validate*(opts: DocumentaryCatalogueOptions) =
  if opts.maxBytes notin 128..65536 or opts.maxDocuments notin 1..256 or
     opts.maxKeywords notin 1..16 or opts.maxSampleBytes notin 256..262144:
    raise newException(ValueError, "Invalid documentary catalogue budget")

proc newDocumentaryCatalogue*(view: LiveDocumentaryStore,
    maxReferences = DefaultCatalogueReferenceLimit): DocumentaryCatalogue =
  if view == nil: raise newException(ValueError, "Expected live documentary store")
  DocumentaryCatalogue(view: view, refs: newContextCatalogueReferences(view, maxReferences))

proc catalogueReferences*(catalogue: DocumentaryCatalogue): ContextCatalogueReferences =
  if catalogue == nil: raise newException(ValueError, "Expected documentary catalogue")
  catalogue.refs

proc sparseVector(doc: AdmittedDocument, byteLimit: int): seq[TermWeight] =
  ## Bounded sparse term-frequency vector over the admitted extraction. Whole
  ## Unicode alphabetic words (including French accents), no numeric strings,
  ## no model calls. Long words are discarded, not emitted as misleading stems.
  var counts: Table[string, int]
  var word = ""
  var tooLong = false
  var remaining = byteLimit
  template finishWord() =
    if not tooLong and word.runeLen >= 3 and word notin StopWords:
      counts.mgetOrPut(word, 0) += 1
    word.setLen(0)
    tooLong = false
  block sample:
    for passage in doc.passages:
      for rune in passage.text.runes:
        let bytes = rune.toUTF8.len
        if remaining < bytes:
          break sample
        remaining -= bytes
        if rune.isAlpha:
          if not tooLong:
            word.add(rune.toLower.toUTF8)
            if word.len > 48:
              tooLong = true
        else:
          finishWord()
      finishWord()
  # At the sample boundary an unfinished word is deliberately discarded.
  for term, count in counts.pairs:
    result.add((term: term, count: count))
  result.sort(proc(a, b: TermWeight): int =
    if a.count != b.count: cmp(b.count, a.count) else: cmp(a.term, b.term))
  if result.len > 128: result.setLen(128)

proc generateDocumentaryCatalogue*(catalogue: DocumentaryCatalogue,
    allowedScopes: seq[string], forbiddenDataSubjects: seq[string] = @[],
    opts = DocumentaryCatalogueOptions(), query = CatalogueQuery(),
    ranking = CatalogueRanking(), activeModel = ""): DocumentaryCatalogueReport =
  ## The host must refresh the live corpus at preparation boundaries. Terms
  ## are cached only for today's authorized editions; corpus rarity is computed
  ## over that same bounded sample, never across denied documents.
  opts.validate()
  if catalogue == nil: raise newException(ValueError, "Expected documentary catalogue")
  let live = catalogue.view.liveCatalogueSources(allowedScopes, forbiddenDataSubjects,
    opts.maxDocuments)
  var nextVectors: Table[string, seq[TermWeight]]
  var documentFreq: Table[string, int]
  for source in live.sources:
    let key = source.meta.fragmentId & ":" & source.meta.revision
    let vector =
      if catalogue.sampleBytes == opts.maxSampleBytes and catalogue.vectors.hasKey(key):
        catalogue.vectors[key]
      else:
        sparseVector(source.document, opts.maxSampleBytes)
    nextVectors[key] = vector
    for term in vector: documentFreq.mgetOrPut(term.term, 0) += 1
  catalogue.vectors = nextVectors
  catalogue.sampleBytes = opts.maxSampleBytes
  const marker = "\n\n[Partial inventory]"
  let bodyBudget = opts.maxBytes - marker.len
  result.markdown = "# Document catalogue"
  const hint = "\nread_context_fragment: fragmentId=ref; startLine=absolute line; maxLines=count."
  if hint.len <= bodyBudget - result.markdown.len: result.markdown.add(hint)
  result.truncated = live.partial
  var allKeywords, missionKeywords: seq[seq[string]]
  var features: seq[CatalogueSourceFeatures]
  for index, source in live.sources:
    let meta = source.meta
    let key = meta.fragmentId & ":" & meta.revision
    var ranked: seq[RankedTerm]
    for term in catalogue.vectors[key]:
      # Smoothed TF-IDF over the bounded sparse vocabulary; sublinear TF keeps
      # repetitions from dominating. Ties are lexical and deterministic.
      let score = (1.0 + ln(float(term.count))) *
        (1.0 + ln(float(live.sources.len + 1) / float(documentFreq[term.term] + 1)))
      ranked.add((term: term.term, score: score))
    ranked.sort(proc(a, b: RankedTerm): int =
      if a.score != b.score: cmp(b.score, a.score) else: cmp(a.term, b.term))
    var keywords: seq[string]
    for i in 0 ..< min(opts.maxKeywords, ranked.len): keywords.add(ranked[i].term)
    allKeywords.add(keywords)
    var selected: seq[string]
    if ranking.mode.progressiveRanking and query.available:
      # Select mission matches from the same already-authorized sparse vector,
      # then fill with the ordinary TF-IDF order. No extra tags or raw passages.
      if ranking.mode.objectiveRanking:
        for term in ranked:
          if selected.len >= opts.maxKeywords: break
          if query.catalogueObjectiveTerm(term.term): selected.add(term.term)
      for term in ranked:
        if selected.len >= opts.maxKeywords: break
        if term.term notin selected and query.catalogueMissionTerm(term.term): selected.add(term.term)
      for term in ranked:
        if selected.len >= opts.maxKeywords: break
        if term.term notin selected: selected.add(term.term)
    missionKeywords.add(selected)
    var f = sourceFeatures(query,"document",source.document.relativePath & " " &
      keywords.join(" "),index+1, meta.fragmentId, meta.revision, meta.sourceUri, meta.range.totalLines,
      withCoverage = ranking.mode == crmCoverage)
    if query.available:
      var inventory = @[source.document.relativePath]
      for term in catalogue.vectors[key]: inventory.add(term.term)
      query.addCatalogueInventory(f,inventory)
    features.add(f)
  let order = rankCatalogueSources(features,ranking,activeModel)
  let projection = catalogueProjectionLimits(order.mode,query.cycleStage)
  for index in order.indices:
    if result.documentCount >= projection.sources:
      result.truncated = true
      break
    let source = live.sources[index]
    let meta = source.meta
    var keywords = if order.mode.progressiveRanking: missionKeywords[index]
                   else: allKeywords[index]
    if keywords.len > projection.details: keywords.setLen(projection.details)
    let handle = catalogue.refs.previewReference(meta)
    if handle.len == 0:
      result.truncated = true
      continue
    let row = "\n- " & $(%source.document.relativePath) & " ref=" & $(%handle) &
      " lines=" & $meta.range.totalLines & " tags=" & $(%keywords)
    if row.len > bodyBudget - result.markdown.len:
      result.truncated = true
      continue
    if catalogue.refs.issueReference(meta) != handle:
      result.truncated = true
      break
    var observed = navigationRow("document", meta.fragmentId, meta.revision,
      handle, source.document.relativePath, 1, meta.range.totalLines, result.markdown.len)
    observed.features = features[index]
    observed.rankingMode = order.mode
    observed.rangeRead = features[index].fullyRead
    result.rows.add(observed)
    result.markdown.add(row)
    inc result.documentCount
  if result.truncated: result.markdown.add(marker)
