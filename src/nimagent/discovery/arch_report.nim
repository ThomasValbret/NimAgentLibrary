## Deterministic architecture summary from a prepared discovery index.
## ================================================================
## Consumes only `discovery/index` + `discovery/symbols` projections — no
## redundant disk walks. Character budget is host-configurable.

import std/[algorithm, strutils, tables]
import ./index
import ./symbols

type
  ArchitectureReportOptions* = object
    maxChars*: int = 4000
    maxSymbolsPerFile*: int = 24
    maxFiles*: int = 64

  ArchitectureReport* = object
    markdown*: string
    fileCount*: int
    symbolCount*: int
    truncated*: bool

proc generateArchitectureReport*(
  idx: DiscoveryIndex,
  opts = ArchitectureReportOptions()
): ArchitectureReport =
  ## Builds a sorted, budgeted markdown report from prepared index coverage.
  ## Uses `authorizedPassages` (index/symbol projection) — never walks the tree
  ## independently of discovery.
  if opts.maxChars < 64 or opts.maxFiles < 1 or opts.maxSymbolsPerFile < 1:
    raise newException(ValueError, "Invalid architecture report budget")
  let passages = idx.authorizedPassages(limit = opts.maxFiles * opts.maxSymbolsPerFile)
  var byFile: OrderedTable[string, seq[DiscoveredSymbol]]
  for hit in passages.hits:
    let path = hit.relativePath
    if path.len == 0: continue
    if path notin byFile:
      byFile[path] = @[]
    byFile[path].add(DiscoveredSymbol(
      qualifiedName: hit.qualifiedName,
      kind: hit.kind,
      signatureFingerprint: hit.signatureFingerprint,
      range: hit.meta.range))
  var paths: seq[string]
  for path in byFile.keys: paths.add(path)
  paths.sort()
  var lines: seq[string] = @["# Architecture report", ""]
  var truncated = passages.resultsTruncated or passages.state == partial
  var files = 0
  var symbols = 0
  for path in paths:
    if files >= opts.maxFiles:
      truncated = true
      break
    inc files
    lines.add("## " & path)
    var syms = byFile[path]
    syms.sort(proc(a, b: DiscoveredSymbol): int =
      result = cmp(a.qualifiedName, b.qualifiedName)
      if result == 0: result = cmp(a.kind, b.kind))
    var shown = 0
    for sym in syms:
      if shown >= opts.maxSymbolsPerFile:
        truncated = true
        lines.add("- …")
        break
      lines.add("- `" & sym.kind & "` " & sym.qualifiedName)
      inc shown
      inc symbols
    lines.add("")
  var text = lines.join("\n")
  if text.len > opts.maxChars:
    truncated = true
    text = text[0 ..< opts.maxChars]
  ArchitectureReport(markdown: text, fileCount: files, symbolCount: symbols,
    truncated: truncated)
