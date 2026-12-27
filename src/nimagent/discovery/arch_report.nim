## Deterministic architecture summary from a prepared discovery index.
## No independent inventory or source reads beyond authorizedPassages.
import std/[algorithm, json, os, strutils, tables]
import ./index
import ./catalogue_relations
import ../context/[catalogue_refs, catalogue_observations, catalogue_forecast]
import ../memory/session
export catalogue_refs, catalogue_forecast

type
  ArchitectureReportOptions* = object
    maxChars*: int = 4000 ## UTF-8 bytes, including complete rows and coverage marker.
    maxSymbolsPerFile*: int = 24
    maxFiles*: int = 64
    workNavigation*: bool = false ## Only when workRead is actually registered.
    verificationCommand*: bool = false ## Only when workCommand is registered.
    editAnchors*: bool = false ## Edition-bound declaration boundaries; opt-in.
    addressable*: bool = false ## Include exact source identity, edition and line ranges.

  ArchitectureReport* = object
    markdown*: string
    rows*: seq[CatalogueNavigationRow]
    fileCount*: int
    symbolCount*: int
    truncated*: bool

  DiscoveryCatalogue* = ref object
    index: DiscoveryIndex
    refs: ContextCatalogueReferences

proc newDiscoveryCatalogue*(idx: DiscoveryIndex,
    maxReferences = DefaultCatalogueReferenceLimit): DiscoveryCatalogue =
  ## Host-owned per-index map, using the existing live discovery reader.
  if idx == nil: raise newException(ValueError, "Expected a discovery index")
  DiscoveryCatalogue(index: idx,
    refs: newContextCatalogueReferences(idx.passageStore(), maxReferences))

proc catalogueReferences*(catalogue: DiscoveryCatalogue): ContextCatalogueReferences =
  if catalogue == nil: raise newException(ValueError, "Expected a discovery catalogue")
  catalogue.refs

proc boundTo*(catalogue: DiscoveryCatalogue, session: Session): bool =
  catalogue != nil and catalogue.index.boundTo(session)

proc boundToIndex*(catalogue: DiscoveryCatalogue, idx: DiscoveryIndex): bool =
  catalogue != nil and idx != nil and catalogue.index == idx

proc navigationSearchResult*(catalogue: DiscoveryCatalogue, idx: DiscoveryIndex,
    report: SearchResult, maxBytes: int): JsonNode =
  ## Only already verified content hits get an edition-bound readRef.
  ## Unverified path hits preserve ordinary discovery metadata but have no
  ## dereferenceable alias. Do not spend map entries on references that cannot fit.
  if not catalogue.boundToIndex(idx) or maxBytes <= 0:
    raise newException(ValueError, "Search navigation requires its bound index and byte ceiling")
  result = toolResult(report)
  var used = ($result).len
  for i, hit in report.hits:
    if hit.contentFreshness != "current" or hit.meta.contentSha256.len == 0 or
        hit.meta.contentSha256 != hit.meta.revision or hit.meta.range.startLine < 1:
      continue
    let preview = catalogue.refs.previewReference(hit.meta)
    if preview.len == 0: continue
    # Appending a JSON member to the nonempty hit adds exactly this many bytes.
    let extra = (",\"readRef\":" & $(%preview)).len
    if extra > maxBytes - used: continue
    if catalogue.refs.issueReference(hit.meta) != preview: continue
    result["hits"].elems[i]["readRef"] = %preview
    used += extra

proc generateArchitectureReport*(
  idx: DiscoveryIndex,
  opts: ArchitectureReportOptions,
  catalogue: DiscoveryCatalogue, query = CatalogueQuery(),
  ranking = CatalogueRanking(), activeModel = ""
): ArchitectureReport =
  ## Stable file/name order, with ties broken by range and signature.
  ## The optional addressable view groups one versioned source reference per
  ## file; individual rows are locators, not proof or authorization to read.
  if opts.maxChars < 64 or opts.maxFiles < 1 or opts.maxSymbolsPerFile < 1:
    raise newException(ValueError, "Invalid architecture report budget")
  if catalogue != nil and (catalogue.index != idx or not opts.addressable):
    raise newException(ValueError, "Compact report requires its bound index and addressable view")
  let limit = min(8192, min(opts.maxFiles, 8192) * min(opts.maxSymbolsPerFile, 8192))
  let includeAnchors = opts.editAnchors and opts.addressable and opts.workNavigation
  let passages = idx.authorizedPassages(limit = limit, withEditAnchors=includeAnchors)
  var byFile: OrderedTable[string, seq[DiscoveryReference]]
  for hit in passages.hits:
    if hit.relativePath.len == 0: continue
    byFile.mgetOrPut(hit.relativePath, @[]).add(hit)
  var paths: seq[string]
  for path in byFile.keys: paths.add(path)
  paths.sort()
  let relations = if ranking.mode == crmRelational:
    catalogueRelationSignals(passages.hits,query)
  else: initTable[RelationKey,RelationSignals]()
  var features: seq[CatalogueSourceFeatures]
  for i,path in paths:
    var terms = path
    for sym in byFile[path]:
      if terms.len >= 4096: break
      terms.add(" " & sym.qualifiedName)
    let meta = byFile[path][0].meta
    var f = sourceFeatures(query,"code",terms,i+1, meta.fragmentId, meta.revision, meta.sourceUri, meta.range.totalLines,
      withCoverage = ranking.mode == crmCoverage)
    f.resourceKind = catalogueResourceKind(path)
    if query.available:
      var inventory = @[path]
      for sym in byFile[path]: inventory.add(sym.qualifiedName)
      query.addCatalogueInventory(f,inventory)
    if ranking.mode == crmRelational:
      for sym in byFile[path]:
        let relation = relations.getOrDefault(sym.relationKey)
        f.signatureRelations = max(f.signatureRelations,relation.signature)
        f.verificationRelations = max(f.verificationRelations,relation.verification)
    features.add(f)
  let order = rankCatalogueSources(features,ranking,activeModel)
  let projection = catalogueProjectionLimits(order.mode,query,features)
  let maxFiles = min(opts.maxFiles, projection.sources)
  let maxSymbols = min(opts.maxSymbolsPerFile, projection.details)
  const partialMarker = "\n\n[Partial inventory]"
  let bodyBudget = opts.maxChars - partialMarker.len
  result.markdown = "# Architecture report"
  if catalogue != nil:
    const hint = "\nFile headers are relative paths; read_context_fragment: fragmentId=ref; startLine=L; maxLines=20. Page for bodies."
    if hint.len <= bodyBudget - result.markdown.len: result.markdown.add(hint)
    if opts.workNavigation and ranking.mode in AdaptiveObjectiveModes:
      let stageHint = case query.cycleStage
        of ccsSearch:
          if order.mode == crmSearchHandoff:
            "\nAfter consecutive searches, inspect a relevant candidate with workRead(path=relative header) if evidence is missing. Use its current revision for edits."
          else: "\nLocate candidates via searchDiscovery; workRead uses the relative header, not ref."
        of ccsRead:
          if order.mode == crmHandoff and projection.sources == 3:
            "\nUse the completed read result to decide the next action. For an edit, use its exact workRead revision; read again if evidence or a current revision is missing."
          else: "\nFor edits, get the exact file revision from workRead(path=relative header)."
        of ccsEdit, ccsCommand:
          if order.mode == crmHandoff and opts.verificationCommand:
            "\nInspect the last result; verify the change with the host-approved workCommand. Seek more evidence only if needed."
          elif opts.verificationCommand: "\nVerify the actual change with the host-approved workCommand, and inspect its outcome."
          else: "\nVerify actual changed content before concluding."
        else: "\nLocate candidates via searchDiscovery; workRead uses the relative header, not ref."
      if stageHint.len <= bodyBudget - result.markdown.len: result.markdown.add(stageHint)
  result.truncated = passages.resultsTruncated or passages.state != ready
  for index in order.indices:
    let path = paths[index]
    if result.fileCount >= maxFiles:
      result.truncated = true
      break
    var syms = byFile[path]
    syms.sort(proc(a, b: DiscoveryReference): int =
      cmp((a.qualifiedName, a.kind, a.meta.range.startLine, a.meta.range.endLine, a.signatureFingerprint),
          (b.qualifiedName, b.kind, b.meta.range.startLine, b.meta.range.endLine, b.signatureFingerprint)))
    let first = syms[0] # retain the canonical file edition before reordering
    # In a busy file the per-file symbol ceiling used to hide a relevant
    # declaration even after the file itself ranked first. In the explicit
    # reactive and progressive arms, prioritize whole declarations by mission overlap.
    # Preserve stable ordering for ties and use the same authorized inventory.
    # Only exact range coverage can discount a previously read declaration.
    # Keep baseline declaration indices and features even when selected
    # rows are reordered. The row-level observer and file-level forecast
    # have different prediction targets.
    var symbolFeatures: seq[CatalogueSourceFeatures]
    var symbolOrder: seq[int]
    var coverage: seq[bool]
    let reorderSymbols = order.mode.feedbackRanking
    let prefix = path.changeFileExt("") & "."
    proc declarationName(sym: DiscoveryReference): string =
      if sym.qualifiedName.startsWith(prefix): sym.qualifiedName[prefix.len .. ^1]
      else: sym.qualifiedName
    for i in 0..<syms.len: symbolOrder.add(i)
    if reorderSymbols:
      var scores: seq[int]
      for i,sym in syms:
        var f = sourceFeatures(query,"code",declarationName(sym),i+1)
        if order.mode == crmRelational:
          let relation = relations.getOrDefault(sym.relationKey)
          f.signatureRelations = relation.signature
          f.verificationRelations = relation.verification
          f.resourceKind = features[index].resourceKind
        let covered = query.rangeCovered(sym.meta.fragmentId,sym.meta.revision,
          sym.meta.sourceUri,sym.meta.range.startLine,sym.meta.range.endLine,sym.meta.range.totalLines)
        symbolFeatures.add(f)
        coverage.add(covered)
        let relevance = if f.missionTermCount > 0: f.missionOverlap else: f.overlap
        var local = if order.mode.objectiveRanking: objectiveBoost(f) else: 0
        if order.mode == crmRelational: local += relationBoost(f)
        scores.add(4*relevance + local - (if order.mode.progressiveRanking: 2*ord(covered) else: 0))
      symbolOrder.sort(proc(a,b:int):int =
        let order = cmp(scores[b],scores[a])
        if order != 0: order else: cmp(a,b))
    var header = "\n\n## " & path
    var handle = ""
    if opts.addressable:
      # One locator per file: full identity/edition or a bound compact handle.
      # JSON escaping keeps file/name newlines out of the report structure.
      if first.meta.fragmentId.len == 0 or first.meta.revision.len == 0 or
          first.meta.contentSha256 != first.meta.revision:
        result.truncated = true
        continue
      if catalogue == nil:
        header = "\n\n## " & $(%path) & "\nref=" & $(%first.meta.fragmentId) &
          " rev=" & $(%first.meta.revision)
      else:
        handle = catalogue.refs.previewReference(first.meta)
        if handle.len == 0:
          result.truncated = true
          continue
        header = "\n\n## " & $(%path) & "\nref=" & $(%handle)
        if includeAnchors: header.add(" rev=" & $(%first.meta.revision))
    if order.mode in AdaptiveObjectiveModes and features[index].resourceKind == crkVerification and
        query.cycleStage in {ccsEdit,ccsCommand}:
      header.add(" [verification candidate]")
    var shown = 0
    for symbolIndex in symbolOrder:
      let sym = syms[symbolIndex]
      if shown >= maxSymbols:
        result.truncated = true
        break
      var anchorsShown = 0
      var line = "\n- `" & sym.kind & "` " & sym.qualifiedName
      if opts.addressable:
        if sym.meta.fragmentId != first.meta.fragmentId or sym.meta.revision != first.meta.revision or
            sym.meta.sourceUri != first.meta.sourceUri or sym.meta.scope != first.meta.scope or
            sym.meta.dataSubject != first.meta.dataSubject or
            sym.meta.contentSha256 != first.meta.contentSha256 or sym.meta.range.startLine < 1 or
            sym.meta.range.endLine < sym.meta.range.startLine:
          result.truncated = true
          continue
        let name = declarationName(sym)
        line = "\n- " & $(%sym.kind) & " " & $(%name) &
          " L" & $sym.meta.range.startLine & "-" & $sym.meta.range.endLine
        if includeAnchors and sym.firstEditAnchor.len > 0 and sym.lastEditAnchor.len > 0:
          let detail = " anchors=" & $(%[sym.firstEditAnchor,sym.lastEditAnchor])
          if (if shown == 0: header.len else: 0) + line.len + detail.len <= bodyBudget - result.markdown.len:
            line.add(detail)
            anchorsShown = 2
      # The working-set projection exposes a bounded, already prepared
      # declaration signature rather than another broad list of names.
      if (order.mode in AdaptiveObjectiveModes and query.cycleStage in {ccsRead,ccsEdit,ccsCommand}) or
          (order.mode == crmSearchHandoff and query.cycleStage == ccsSearch):
        let signature = sym.passageText.split('\n',maxsplit=1)[0].strip()
        if signature.len in 1..160:
          let detail = " signature=" & $(%signature)
          if (if shown == 0: header.len else: 0) + line.len + detail.len <= bodyBudget - result.markdown.len:
            line.add(detail)
      if order.mode == crmRelational:
        let relation = relations.getOrDefault(sym.relationKey)
        let hint = (if relation.signature > 0: " [related signature]" else: "") &
          (if relation.verification > 0: " [matching test name]" else: "")
        if (if shown == 0: header.len else: 0) + line.len + hint.len <= bodyBudget - result.markdown.len:
          line.add(hint)
      let extra = (if shown == 0: header else: "") & line
      if extra.len > bodyBudget - result.markdown.len:
        result.truncated = true
        continue
      if shown == 0 and catalogue != nil:
        # Do not consume a handle for a file whose rows cannot fit the report.
        if catalogue.refs.issueReference(first.meta) != handle:
          result.truncated = true
          break
      if catalogue != nil:
        var row = navigationRow("code", first.meta.fragmentId, first.meta.revision,
          handle, path, sym.meta.range.startLine, sym.meta.range.endLine,
          result.markdown.len + (if shown == 0: header.len else: 0))
        row.editAnchorCount = anchorsShown
        row.features = features[index]
        row.declarationFeatures = if reorderSymbols: symbolFeatures[symbolIndex]
          else: sourceFeatures(query,"code",declarationName(sym),symbolIndex+1)
        row.rankingMode = order.mode
        row.rangeRead = if reorderSymbols: coverage[symbolIndex]
          else: query.rangeCovered(sym.meta.fragmentId,sym.meta.revision,
            sym.meta.sourceUri,sym.meta.range.startLine,sym.meta.range.endLine,sym.meta.range.totalLines)
        result.rows.add(row)
      result.markdown.add(extra)
      if shown == 0: inc result.fileCount
      inc shown
      inc result.symbolCount
  if result.truncated: result.markdown.add(partialMarker)

proc generateArchitectureReport*(idx: DiscoveryIndex,
    opts = ArchitectureReportOptions()): ArchitectureReport =
  ## Preserve both historical renderings for standalone SDK callers.
  generateArchitectureReport(idx, opts, nil)
