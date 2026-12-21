## Bounded line-filter symbol adapters for non-Nim languages.
## No full parsers, no third-party deps, no AST — explicit declarations / imports / local calls.
import std/[os, strutils, sets]
import ../utils/digest
import ../context/evidence
import ./symbols

proc moduleName(relativePath: string): string =
  relativePath.changeFileExt("")

proc totalLines(source: string): int =
  source.count('\n') + ord(source.len > 0 and source[^1] != '\n')

proc normalizeSource(content: string): string =
  content.replace("\r\n", "\n").replace("\r", "\n")

proc makeSymbol(qualified, kind, signature: string, startLine, endLine, total: int): DiscoveredSymbol =
  DiscoveredSymbol(
    qualifiedName: qualified,
    kind: kind,
    signatureText: signature,
    signatureFingerprint: sha256Hex(signature),
    range: FragmentRange(startLine: startLine, endLine: endLine, totalLines: total))

proc stripLineComment(line: string, markers: openArray[string]): string =
  result = line
  for marker in markers:
    let idx = result.find(marker)
    if idx >= 0:
      result = result[0 ..< idx]

proc isIdentStart(ch: char): bool =
  ch.isAlphaAscii or ch == '_' or ch == '$'

proc isIdentChar(ch: char): bool =
  ch.isAlphaNumeric or ch == '_' or ch == '$'

proc readIdent(line: string, start: int): tuple[name: string, next: int] =
  if start >= line.len or not isIdentStart(line[start]):
    return ("", start)
  var i = start + 1
  while i < line.len and isIdentChar(line[i]): inc i
  (line[start ..< i], i)

proc skipWs(line: string, start: int): int =
  result = start
  while result < line.len and line[result] in {' ', '\t'}: inc result

proc afterKeyword(line, keyword: string): int =
  ## Returns index after `keyword` when line starts with it; else -1.
  ## Pass keywords with a trailing space (e.g. `"def "`) to avoid prefix matches.
  if not line.startsWith(keyword): return -1
  if keyword.len > 0 and keyword[^1] notin {' ', '\t'}:
    # Bare keyword: refuse when it is only a prefix of a longer identifier.
    if keyword.len < line.len and isIdentChar(line[keyword.len]):
      return -1
  skipWs(line, keyword.len)

proc takeLeadingExport(line: string): string =
  ## Strip a leading `export` / `export default` / `pub` / `pub(...)` prefix.
  var s = line
  if s.startsWith("export "):
    s = s["export ".len .. ^1].strip()
    if s.startsWith("default "):
      s = s["default ".len .. ^1].strip()
  elif s.startsWith("pub"):
    if s.startsWith("pub "):
      s = s["pub ".len .. ^1].strip()
    elif s.startsWith("pub("):
      let close = s.find(')')
      if close > 0 and close + 1 < s.len:
        s = s[close + 1 .. ^1].strip()
  s

proc addLocalCalls(relativePath, source: string, localDefs: HashSet[string],
                   commentMarkers: openArray[string], into: var seq[DiscoveredSymbol]) =
  ## Emit one `call` symbol per matching line that invokes a locally defined name.
  let total = totalLines(source)
  let module = moduleName(relativePath)
  var lineNo = 0
  for raw in source.splitLines():
    inc lineNo
    let line = stripLineComment(raw, commentMarkers).strip()
    if line.len == 0: continue
    for name in localDefs:
      let needle = name & "("
      var start = 0
      var emitted = false
      while true:
        let at = line.find(needle, start)
        if at < 0: break
        let beforeOk = at == 0 or not isIdentChar(line[at - 1])
        if beforeOk:
          # Skip definition lines that introduce the same name.
          let body = takeLeadingExport(line)
          let defStarts = ["def " & name, "async def " & name, "function " & name,
                           "async function " & name, "func " & name, "fn " & name,
                           "proc " & name]
          var isDef = false
          for p in defStarts:
            if body.startsWith(p):
              isDef = true
              break
          if not isDef:
            into.add makeSymbol(module & "." & name, "call", line, lineNo, lineNo, total)
            emitted = true
            break
        start = at + needle.len
      if emitted: break

# --- Python -----------------------------------------------------------------

proc extractPython(relativePath, content: string): seq[DiscoveredSymbol] =
  let source = normalizeSource(content)
  let total = totalLines(source)
  let module = moduleName(relativePath)
  var localDefs = initHashSet[string]()
  var lineNo = 0
  for raw in source.splitLines():
    inc lineNo
    let line = stripLineComment(raw, ["#"]).strip()
    if line.len == 0: continue
    if line.startsWith("import ") or line.startsWith("from "):
      result.add makeSymbol(module & ".<import>", "import", line, lineNo, lineNo, total)
      continue
    var body = line
    if body.startsWith("async "):
      body = body["async ".len .. ^1].strip()
    let defAt = afterKeyword(body, "def ")
    if defAt >= 0:
      let (name, _) = readIdent(body, defAt)
      if name.len > 0:
        localDefs.incl(name)
        result.add makeSymbol(module & "." & name, "def", line, lineNo, lineNo, total)
      continue
    let classAt = afterKeyword(body, "class ")
    if classAt >= 0:
      let (name, _) = readIdent(body, classAt)
      if name.len > 0:
        localDefs.incl(name)
        result.add makeSymbol(module & "." & name, "class", line, lineNo, lineNo, total)
  addLocalCalls(relativePath, source, localDefs, ["#"], result)

proc pythonSymbolAdapter*(): SymbolAdapter =
  SymbolAdapter(id: "python-line-filter-v1", extension: ".py", extract: extractPython)

# --- TypeScript / JavaScript ------------------------------------------------

proc extractTypeScript(relativePath, content: string): seq[DiscoveredSymbol] =
  let source = normalizeSource(content)
  let total = totalLines(source)
  let module = moduleName(relativePath)
  let isTypeScript = relativePath.splitFile.ext in [".ts", ".tsx"]
  var localDefs = initHashSet[string]()
  var lineNo = 0
  for raw in source.splitLines():
    inc lineNo
    let line = stripLineComment(raw, ["//"]).strip()
    if line.len == 0: continue
    if line.startsWith("import ") or line.startsWith("export * from ") or
        line.startsWith("export {") or (line.startsWith("export ") and " from " in line):
      result.add makeSymbol(module & ".<import>", "import", line, lineNo, lineNo, total)
      continue
    var body = takeLeadingExport(line)
    if body.startsWith("async "):
      body = body["async ".len .. ^1].strip()
    let fnAt = afterKeyword(body, "function ")
    if fnAt >= 0:
      let (name, _) = readIdent(body, fnAt)
      if name.len > 0:
        localDefs.incl(name)
        result.add makeSymbol(module & "." & name, "function", line, lineNo, lineNo, total)
      continue
    # TS-only explicit declarations. Keep the existing JS projection unchanged.
    if isTypeScript:
      if body.startsWith("declare "):
        body = body["declare ".len .. ^1].strip()
      if body.startsWith("abstract "):
        body = body["abstract ".len .. ^1].strip()
      var typeDecl = false
      for kind in ["type", "interface", "enum"]:
        let at = afterKeyword(body, kind & " ")
        if at < 0: continue
        let (name, _) = readIdent(body, at)
        if name.len > 0:
          result.add makeSymbol(module & "." & name, kind, line, lineNo, lineNo, total)
          typeDecl = true
        break
      if typeDecl: continue
    let classAt = afterKeyword(body, "class ")
    if classAt >= 0:
      let (name, _) = readIdent(body, classAt)
      if name.len > 0:
        localDefs.incl(name)
        result.add makeSymbol(module & "." & name, "class", line, lineNo, lineNo, total)
      continue
    var classified = false
    for kw in ["const ", "let ", "var "]:
      let at = afterKeyword(body, kw)
      if at >= 0:
        let (name, next) = readIdent(body, at)
        let rest = skipWs(body, next)
        if name.len > 0 and rest < body.len and body[rest] == '=':
          localDefs.incl(name)
          result.add makeSymbol(module & "." & name, "const", line, lineNo, lineNo, total)
          classified = true
        break
    if not classified and line.startsWith("export ") and
        not line.startsWith("export type ") and not line.startsWith("export interface "):
      # Remaining export forms (e.g. `export default …`) not already classified.
      result.add makeSymbol(module & ".<export>", "export", line, lineNo, lineNo, total)
  addLocalCalls(relativePath, source, localDefs, ["//"], result)

proc typeScriptSymbolAdapter*(): SymbolAdapter =
  SymbolAdapter(id: "typescript-line-filter-v2", extension: ".ts", extract: extractTypeScript)

proc javaScriptSymbolAdapter*(): SymbolAdapter =
  ## Same extractor as TypeScript; distinct id so cache namespaces stay per entry.
  SymbolAdapter(id: "javascript-line-filter-v1", extension: ".js", extract: extractTypeScript)

# --- Go ---------------------------------------------------------------------

proc extractGo(relativePath, content: string): seq[DiscoveredSymbol] =
  let source = normalizeSource(content)
  let total = totalLines(source)
  let module = moduleName(relativePath)
  var localDefs = initHashSet[string]()
  var lineNo = 0
  for raw in source.splitLines():
    inc lineNo
    let line = stripLineComment(raw, ["//"]).strip()
    if line.len == 0: continue
    if line.startsWith("import "):
      result.add makeSymbol(module & ".<import>", "import", line, lineNo, lineNo, total)
      continue
    # Grouped import lines: `"fmt"` inside `import (` … `)`
    if line.startsWith("\"") and line.endsWith("\""):
      result.add makeSymbol(module & ".<import>", "import", line, lineNo, lineNo, total)
      continue
    let funcAt = afterKeyword(line, "func ")
    if funcAt >= 0:
      var at = funcAt
      # Method receiver: func (t *T) Name(
      if at < line.len and line[at] == '(':
        let close = line.find(')', at)
        if close < 0: continue
        at = skipWs(line, close + 1)
      let (name, next) = readIdent(line, at)
      let rest = skipWs(line, next)
      if name.len > 0 and rest < line.len and line[rest] == '(':
        localDefs.incl(name)
        result.add makeSymbol(module & "." & name, "func", line, lineNo, lineNo, total)
      continue
    let typeAt = afterKeyword(line, "type ")
    if typeAt >= 0:
      let (name, _) = readIdent(line, typeAt)
      if name.len > 0:
        localDefs.incl(name)
        result.add makeSymbol(module & "." & name, "type", line, lineNo, lineNo, total)
  addLocalCalls(relativePath, source, localDefs, ["//"], result)

proc goSymbolAdapter*(): SymbolAdapter =
  SymbolAdapter(id: "go-line-filter-v1", extension: ".go", extract: extractGo)

# --- Rust -------------------------------------------------------------------

proc extractRust(relativePath, content: string): seq[DiscoveredSymbol] =
  let source = normalizeSource(content)
  let total = totalLines(source)
  let module = moduleName(relativePath)
  var localDefs = initHashSet[string]()
  var lineNo = 0
  for raw in source.splitLines():
    inc lineNo
    let line = stripLineComment(raw, ["//"]).strip()
    if line.len == 0: continue
    if line.startsWith("use "):
      result.add makeSymbol(module & ".<import>", "use", line, lineNo, lineNo, total)
      continue
    var body = takeLeadingExport(line)
    if body.startsWith("async "):
      body = body["async ".len .. ^1].strip()
    let fnAt = afterKeyword(body, "fn ")
    if fnAt >= 0:
      var at = fnAt
      # Skip generic params on the function name: fn name<T>(
      let (name, next) = readIdent(body, at)
      at = skipWs(body, next)
      if at < body.len and body[at] == '<':
        let close = body.find('>', at)
        if close < 0: continue
        at = skipWs(body, close + 1)
      if name.len > 0 and at < body.len and body[at] == '(':
        localDefs.incl(name)
        result.add makeSymbol(module & "." & name, "fn", line, lineNo, lineNo, total)
      continue
    let structAt = afterKeyword(body, "struct ")
    if structAt >= 0:
      let (name, _) = readIdent(body, structAt)
      if name.len > 0:
        localDefs.incl(name)
        result.add makeSymbol(module & "." & name, "struct", line, lineNo, lineNo, total)
      continue
    # `impl` may be followed by generics then Type, or `Trait for Type`
    if body.startsWith("impl ") or body.startsWith("impl<"):
      var at = if body.startsWith("impl "): skipWs(body, 5) else: 4
      if at < body.len and body[at] == '<':
        let close = body.find('>', at)
        if close < 0: continue
        at = skipWs(body, close + 1)
      let (first, next) = readIdent(body, at)
      if first.len == 0: continue
      at = skipWs(body, next)
      var typeName = first
      if body.continuesWith("for ", at):
        at = skipWs(body, at + 4)
        let (second, _) = readIdent(body, at)
        if second.len > 0: typeName = second
      result.add makeSymbol(module & "." & typeName, "impl", line, lineNo, lineNo, total)
  addLocalCalls(relativePath, source, localDefs, ["//"], result)

proc rustSymbolAdapter*(): SymbolAdapter =
  SymbolAdapter(id: "rust-line-filter-v1", extension: ".rs", extract: extractRust)

# --- C and SQL ---------------------------------------------------------------
# Narrow declaration-only line filters, not parsers. Mask block comments
# across lines and reject strings/quoted identifiers in the declaration prefix.
proc withoutBlockComments(line:string, inside:var bool): string =
  var i=0
  while i<line.len:
    if inside:
      let stop=line.find("*/",i)
      if stop<0: return
      inside=false
      result.add(' ')
      i=stop+2
    elif line.continuesWith("/*",i):
      inside=true
      i+=2
    elif line[i] in {'"', '\''}:
      # Preserve the remainder; the caller will refuse quoted prefixes. Do
      # not treat apparent block-comment openers in a literal as comments.
      result.add(line[i..^1])
      return
    else:
      result.add(line[i])
      inc i

proc extractC(relativePath,content:string): seq[DiscoveredSymbol] =
  let source=normalizeSource(content)
  let module=moduleName(relativePath)
  let total=totalLines(source)
  var inside=false
  var lineNo=0
  for raw in source.splitLines():
    inc lineNo
    let line=withoutBlockComments(stripLineComment(raw,["//"]),inside).strip()
    if raw.len==0 or raw[0] in {' ','\t'} or line.len==0 or line.startsWith("#"): continue
    let paren=line.find('(')
    if paren<2: continue
    let closing=line.find(')',paren+1)
    if closing<0 or line[closing+1..^1].strip() notin ["{",";"]: continue
    let prefix=line[0..<paren].strip()
    if prefix.contains('"') or prefix.contains('\'') or '=' in prefix: continue
    let words=prefix.splitWhitespace()
    if words.len<2 or words[0] notin ["void","char","short","int","long","float","double",
        "signed","unsigned","struct","enum","static","extern","const","inline","_Bool"]: continue
    let name=words[^1].strip(chars={'*'})
    let (ident,next)=readIdent(name,0)
    if ident.len==0 or next!=name.len or ident in ["if","for","while","switch","return"]: continue
    result.add makeSymbol(module & "." & name,"function",line,lineNo,lineNo,total)

proc cSymbolAdapter*(): SymbolAdapter =
  SymbolAdapter(id:"c-line-filter-v1",extension:".c",extract:extractC)

proc extractSql(relativePath,content:string): seq[DiscoveredSymbol] =
  let source=normalizeSource(content)
  let module=moduleName(relativePath)
  let total=totalLines(source)
  var inside=false
  var lineNo=0
  for raw in source.splitLines():
    inc lineNo
    let line=withoutBlockComments(stripLineComment(raw,["--"]),inside).strip()
    let lower=line.toLowerAscii
    var at=afterKeyword(lower,"create ")
    if at<0: continue
    if lower.continuesWith("temp ",at): at=skipWs(lower,at+5)
    elif lower.continuesWith("temporary ",at): at=skipWs(lower,at+10)
    if lower.continuesWith("unique ",at): at=skipWs(lower,at+7)
    let (kind,next)=readIdent(lower,at)
    if kind notin ["view","table","index","trigger"]: continue
    at=skipWs(lower,next)
    if lower.continuesWith("if not exists ",at): at=skipWs(lower,at+14)
    let (name,stop)=readIdent(line,at)
    if name.len==0 or (stop<line.len and line[stop] notin {' ','\t','(',';'}): continue
    result.add makeSymbol(module & "." & name,kind,line,lineNo,lineNo,total)

proc sqlSymbolAdapter*(): SymbolAdapter =
  SymbolAdapter(id:"sql-line-filter-v1",extension:".sql",extract:extractSql)

# --- Default registry -------------------------------------------------------

proc defaultLanguageRegistry*(): SymbolAdapterRegistry =
  ## Nim tokenized declarations; other languages remain bounded line filters.
  result = initSymbolAdapterRegistry("language-registry-v3")
  result.register(nimSymbolAdapter())
  result.register(pythonSymbolAdapter())
  result.register(typeScriptSymbolAdapter(), [".ts", ".tsx"])
  result.register(javaScriptSymbolAdapter(), [".js", ".jsx", ".mjs", ".cjs"])
  result.register(goSymbolAdapter())
  result.register(rustSymbolAdapter())
  result.register(cSymbolAdapter(),[".c",".h"])
  result.register(sqlSymbolAdapter())
