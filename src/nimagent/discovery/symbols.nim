## Indexes explicit, column-one Nim routine declarations. Ranges cover the
## declaration signature (inclusive, one-based), including multiline parameters.
## Local/conditional declarations, types and macro-generated names are outside v1.
import std/[os, strutils]
import packages/docutils/highlite
import ../context/evidence
import ../utils/digest

type
  DiscoveredSymbol* = object
    qualifiedName*, kind*, signatureFingerprint*: string
    range*: FragmentRange
  SymbolAdapter* = object
    id*, extension*: string ## Version id is also the persistent cache namespace.
    extract*: proc(relativePath, content: string): seq[DiscoveredSymbol] {.closure.}
  Token = object
    start, stop, line, endLine, column: int
    kind: TokenClass

proc sourceTokens(source: string): seq[Token] =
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
    if token.kind notin {gtWhitespace, gtComment, gtLongComment}: result.add(token)

proc extractNim(relativePath, content: string): seq[DiscoveredSymbol] =
  let source = content.replace("\r\n", "\n").replace("\r", "\n")
  let tokens = sourceTokens(source)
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
    result.add DiscoveredSymbol(qualifiedName: moduleName & "." & name, kind: kind,
      signatureFingerprint: sha256Hex(source[token.start ..< tokens[last].stop]),
      range: FragmentRange(startLine: token.line, endLine: tokens[last].endLine, totalLines: total))

proc nimSymbolAdapter*(): SymbolAdapter =
  SymbolAdapter(id: "nim-routine-signatures-v1", extension: ".nim", extract: extractNim)
