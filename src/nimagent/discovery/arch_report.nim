## Deterministic architecture summary from a prepared discovery index.
## No independent inventory or source reads beyond authorizedPassages.
import std/[algorithm, json, os, strutils, tables]
import ./index

type
  ArchitectureReportOptions* = object
    maxChars*: int = 4000 ## UTF-8 bytes, including complete rows and coverage marker.
    maxSymbolsPerFile*: int = 24
    maxFiles*: int = 64
    addressable*: bool = false ## Include exact source identity, edition and line ranges.

  ArchitectureReport* = object
    markdown*: string
    fileCount*: int
    symbolCount*: int
    truncated*: bool

proc generateArchitectureReport*(
  idx: DiscoveryIndex,
  opts = ArchitectureReportOptions()
): ArchitectureReport =
  ## Stable file/name order, with ties broken by range and signature.
  ## The optional addressable view groups one versioned source reference per
  ## file; individual rows are locators, not proof or authorization to read.
  if opts.maxChars < 64 or opts.maxFiles < 1 or opts.maxSymbolsPerFile < 1:
    raise newException(ValueError, "Invalid architecture report budget")
  let limit = min(8192, min(opts.maxFiles, 8192) * min(opts.maxSymbolsPerFile, 8192))
  let passages = idx.authorizedPassages(limit = limit)
  var byFile: OrderedTable[string, seq[DiscoveryReference]]
  for hit in passages.hits:
    if hit.relativePath.len == 0: continue
    byFile.mgetOrPut(hit.relativePath, @[]).add(hit)
  var paths: seq[string]
  for path in byFile.keys: paths.add(path)
  paths.sort()
  const partialMarker = "\n\n[Partial inventory]"
  let bodyBudget = opts.maxChars - partialMarker.len
  result.markdown = "# Architecture report"
  result.truncated = passages.resultsTruncated or passages.state != ready
  for path in paths:
    if result.fileCount >= opts.maxFiles:
      result.truncated = true
      break
    var syms = byFile[path]
    syms.sort(proc(a, b: DiscoveryReference): int =
      cmp((a.qualifiedName, a.kind, a.meta.range.startLine, a.meta.range.endLine, a.signatureFingerprint),
          (b.qualifiedName, b.kind, b.meta.range.startLine, b.meta.range.endLine, b.signatureFingerprint)))
    let first = syms[0]
    var header = "\n\n## " & path
    if opts.addressable:
      # One canonical locator and full edition hash per file, not per symbol.
      # JSON escaping keeps file/name newlines out of the report structure.
      if first.meta.fragmentId.len == 0 or first.meta.revision.len == 0 or
          first.meta.contentSha256 != first.meta.revision:
        result.truncated = true
        continue
      header = "\n\n## " & $(%path) & "\nref=" & $(%first.meta.fragmentId) &
        " rev=" & $(%first.meta.revision)
    var shown = 0
    for sym in syms:
      if shown >= opts.maxSymbolsPerFile:
        result.truncated = true
        break
      var line = "\n- `" & sym.kind & "` " & sym.qualifiedName
      if opts.addressable:
        if sym.meta.fragmentId != first.meta.fragmentId or sym.meta.revision != first.meta.revision or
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
      result.markdown.add(extra)
      if shown == 0: inc result.fileCount
      inc shown
      inc result.symbolCount
  if result.truncated: result.markdown.add(partialMarker)
