## Deterministic architecture summary from a prepared discovery index.
## No independent inventory or source reads beyond authorizedPassages.
import std/[algorithm, json, os, strutils, tables]
import ./index
import ../context/[catalogue_refs, catalogue_observations, catalogue_forecast]
import ../memory/session
export catalogue_refs, catalogue_forecast

type
  ArchitectureReportOptions* = object
    maxChars*: int = 4000 ## UTF-8 bytes, including complete rows and coverage marker.
    maxSymbolsPerFile*: int = 24
    maxFiles*: int = 64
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
  let passages = idx.authorizedPassages(limit = limit)
  var byFile: OrderedTable[string, seq[DiscoveryReference]]
  for hit in passages.hits:
    if hit.relativePath.len == 0: continue
    byFile.mgetOrPut(hit.relativePath, @[]).add(hit)
  var paths: seq[string]
  for path in byFile.keys: paths.add(path)
  paths.sort()
  var features: seq[CatalogueSourceFeatures]
  for i,path in paths:
    var terms = path
    for sym in byFile[path]:
      if terms.len >= 4096: break
      terms.add(" " & sym.qualifiedName)
    features.add(sourceFeatures(query,"code",terms,i+1))
  let order = rankCatalogueSources(features,ranking,activeModel)
  const partialMarker = "\n\n[Partial inventory]"
  let bodyBudget = opts.maxChars - partialMarker.len
  result.markdown = "# Architecture report"
  if catalogue != nil:
    const hint = "\nread_context_fragment: fragmentId=ref; startLine=absolute line; maxLines=count."
    if hint.len <= bodyBudget - result.markdown.len: result.markdown.add(hint)
  result.truncated = passages.resultsTruncated or passages.state != ready
  for index in order.indices:
    let path = paths[index]
    if result.fileCount >= opts.maxFiles:
      result.truncated = true
      break
    var syms = byFile[path]
    syms.sort(proc(a, b: DiscoveryReference): int =
      cmp((a.qualifiedName, a.kind, a.meta.range.startLine, a.meta.range.endLine, a.signatureFingerprint),
          (b.qualifiedName, b.kind, b.meta.range.startLine, b.meta.range.endLine, b.signatureFingerprint)))
    let first = syms[0]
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
    var shown = 0
    for sym in syms:
      if shown >= opts.maxSymbolsPerFile:
        result.truncated = true
        break
      var line = "\n- `" & sym.kind & "` " & sym.qualifiedName
      if opts.addressable:
        if sym.meta.fragmentId != first.meta.fragmentId or sym.meta.revision != first.meta.revision or
            sym.meta.sourceUri != first.meta.sourceUri or sym.meta.scope != first.meta.scope or
            sym.meta.dataSubject != first.meta.dataSubject or
            sym.meta.contentSha256 != first.meta.contentSha256 or sym.meta.range.startLine < 1 or
            sym.meta.range.endLine < sym.meta.range.startLine:
          result.truncated = true
          continue
        let prefix = path.changeFileExt("") & "."
        let name = if sym.qualifiedName.startsWith(prefix): sym.qualifiedName[prefix.len .. ^1]
                   else: sym.qualifiedName
        line = "\n- " & $(%sym.kind) & " " & $(%name) &
          " L" & $sym.meta.range.startLine & "-" & $sym.meta.range.endLine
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
        row.features = features[index]
        row.rankingMode = order.mode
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
