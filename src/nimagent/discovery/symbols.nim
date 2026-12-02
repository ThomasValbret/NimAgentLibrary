## Indexes explicit, column-one Nim routine declarations. Ranges cover the
## declaration signature (inclusive, one-based), including multiline parameters.
## Local/conditional declarations, types and macro-generated names are outside this adapter. Adjacent Nim documentation after the signature is optional.
##
## `SymbolAdapter` extracts definitions (and, for line-filter languages, imports /
## local calls) from a single file. Project scope is the discovery index walk —
## the context composer stays language-agnostic and consumes `DiscoveredSymbol` only.
import std/[os, strutils, tables, options]
import packages/docutils/highlite
import ../context/evidence
import ../utils/digest

type
  DiscoveredSymbol* = object
    qualifiedName*, kind*, signatureFingerprint*: string
    signatureText*, docText*: string
    docEndLine*: int
    range*: FragmentRange
  SymbolAdapter* = object
    id*, extension*: string ## Version id is also the persistent cache namespace.
    extract*: proc(relativePath, content: string): seq[DiscoveredSymbol] {.closure.}
  SymbolAdapterRegistry* = object
    ## Extension → adapter. One adapter may be registered under several extensions.
    id*: string
    byExtension: Table[string, SymbolAdapter]
  Token = object
    start, stop, line, endLine, column: int
    kind: TokenClass

proc initSymbolAdapterRegistry*(id: string): SymbolAdapterRegistry =
  if id.len == 0:
    raise newException(ValueError, "Expected a versioned symbol adapter registry id")
  SymbolAdapterRegistry(id: id, byExtension: initTable[string, SymbolAdapter]())

proc register*(reg: var SymbolAdapterRegistry, adapter: SymbolAdapter) =
  if adapter.extract == nil or adapter.id.len == 0 or adapter.extension.len < 2:
    raise newException(ValueError, "Expected a versioned symbol adapter with extract")
  reg.byExtension[adapter.extension] = adapter

proc register*(reg: var SymbolAdapterRegistry, adapter: SymbolAdapter,
               extensions: openArray[string]) =
  if adapter.extract == nil or adapter.id.len == 0:
    raise newException(ValueError, "Expected a versioned symbol adapter with extract")
  if extensions.len == 0:
    raise newException(ValueError, "Expected at least one file extension")
  for ext in extensions:
    if ext.len < 2 or ext[0] != '.':
      raise newException(ValueError, "Expected dotted file extensions")
    reg.byExtension[ext] = adapter

proc registryFromAdapter*(adapter: SymbolAdapter): SymbolAdapterRegistry =
  result = initSymbolAdapterRegistry(adapter.id)
  result.register(adapter)

proc adapterFor*(reg: SymbolAdapterRegistry, relativePath: string): Option[SymbolAdapter] =
  let ext = relativePath.splitFile.ext
  if ext.len > 0 and reg.byExtension.hasKey(ext):
    return some(reg.byExtension[ext])
  none(SymbolAdapter)

proc hasAdapterExtension*(reg: SymbolAdapterRegistry, relativePath: string): bool =
  reg.adapterFor(relativePath).isSome

proc coverageId*(reg: SymbolAdapterRegistry): string =
  ## Single-adapter registries keep reporting that adapter's id (Nim zero-change).
  if reg.byExtension.len == 1:
    for adapter in reg.byExtension.values:
      return adapter.id
  reg.id

proc len*(reg: SymbolAdapterRegistry): int = reg.byExtension.len

proc sourceTokens(source: string, docs: var Table[int, Token]): seq[Token] =
  var tokenizer: GeneralTokenizer
  tokenizer.initGeneralTokenizer(source)
  defer: tokenizer.deinitGeneralTokenizer()
  var line = 1
  var column = 0
  while true:
    tokenizer.getNextToken(langNim)
    if tokenizer.kind == gtEof: break
    let stop = tokenizer.start + tokenizer.length
    var token = Token(start: tokenizer.start, stop: stop, line: line, column: column, kind: tokenizer.kind)
    for i in tokenizer.start ..< stop:
      if source[i] == '\n':
        inc line
        column = 0
      else: inc column
    token.endLine = line
    if token.kind in {gtComment, gtLongComment}:
      if source.continuesWith("##", token.start): docs[token.line] = token
    elif token.kind != gtWhitespace: result.add(token)

proc extractNim(relativePath, content: string): seq[DiscoveredSymbol] =
  let source = content.replace("\r\n", "\n").replace("\r", "\n")
  var docs: Table[int, Token]
  let tokens = sourceTokens(source, docs)
  let total = source.count('\n') + ord(source.len > 0 and source[^1] != '\n')
  let moduleName = relativePath.changeFileExt("")
  template lex(i: int): string = source[tokens[i].start ..< tokens[i].stop]
  for first, token in tokens:
    if token.kind != gtKeyword or token.column != 0: continue
    let kind = lex(first)
    if kind notin ["proc", "func", "method", "iterator", "template", "macro", "converter"]: continue
    var i = first + 1
    if i >= tokens.len or tokens[i].line != token.line: continue
    var name = lex(i)
    if name == "`":
      let begin = tokens[i].stop
      inc i
      while i < tokens.len and tokens[i].line == token.line and lex(i) != "`": inc i
      if i >= tokens.len or lex(i) != "`": continue
      name = source[begin ..< tokens[i].start]
    elif tokens[i].kind != gtIdentifier: continue
    var last = i
    var depth = 0
    inc i
    while i < tokens.len:
      let part = lex(i)
      if depth == 0 and part == "=": break
      if tokens[i].column == 0 and tokens[i].line > tokens[last].endLine and
          (depth == 0 or tokens[i].kind == gtKeyword): break
      if part in ["(", "[", "{", "{."]: inc depth
      elif part in [")", "]", "}", ".}"]: dec depth
      last = i
      inc i
    if depth != 0: continue
    let signature = source[token.start ..< tokens[last].stop]
    var docText = ""
    var docEnd = 0
    # Only the first indented documentation in the routine body, or an inline
    # documentation comment immediately following the equals, belongs to it.
    if i < tokens.len and lex(i) == "=":
      let eq = tokens[i]
      let nextCode = if i + 1 < tokens.len: tokens[i+1].start else: source.len
      var line = if docs.hasKey(eq.line): eq.line else: eq.line + 1
      var after = eq.stop
      while docs.hasKey(line):
        let d = docs[line]
        if d.column <= token.column or d.start < after or d.start >= nextCode or
            source[after ..< d.start].strip.len > 0: break
        if d.stop - d.start > 4096 - docText.len - 1: break
        if docText.len > 0: docText.add('\n')
        docText.add(source[d.start ..< d.stop])
        docEnd = d.endLine
        after = d.stop
        line = docEnd + 1
    result.add DiscoveredSymbol(qualifiedName: moduleName & "." & name, kind: kind,
      signatureText: signature, signatureFingerprint: sha256Hex(signature),
      docText: docText, docEndLine: docEnd,
      range: FragmentRange(startLine: token.line, endLine: tokens[last].endLine, totalLines: total))

proc nimSymbolAdapter*(): SymbolAdapter =
  SymbolAdapter(id: "nim-routine-docs-v2", extension: ".nim", extract: extractNim)
