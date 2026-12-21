## C1: one fixture per language + assertions on extracted symbols. Mixed-repo index.
import std/[options, os, sequtils, sets, strutils, tempfiles]
import nimagent
import nimagent/discovery
import nimagent/workspace/scopes

proc fixtureDir(): string =
  currentSourcePath().parentDir / "fixtures" / "language_registry"

proc names(rows: seq[DiscoveredSymbol]): HashSet[string] =
  for row in rows: result.incl(row.qualifiedName)

proc kinds(rows: seq[DiscoveredSymbol], qualified: string): seq[string] =
  for row in rows:
    if row.qualifiedName == qualified: result.add(row.kind)

proc testExtractors() =
  let root = fixtureDir()
  let py = pythonSymbolAdapter().extract("sample.py", readFile(root / "sample.py"))
  doAssert "sample.Greeter" in py.names and "sample.helper" in py.names and "sample.main" in py.names
  doAssert py.anyIt(it.kind == "import")
  doAssert py.anyIt(it.kind == "call" and it.qualifiedName == "sample.helper")

  let ts = typeScriptSymbolAdapter().extract("sample.ts", readFile(root / "sample.ts"))
  doAssert "sample.greet" in ts.names and "sample.Box" in ts.names and "sample.answer" in ts.names
  doAssert ts.anyIt(it.kind == "import")
  doAssert ts.anyIt(it.kind == "call" and it.qualifiedName == "sample.greet")

  let js = javaScriptSymbolAdapter().extract("sample.js", readFile(root / "sample.js"))
  doAssert "sample.add" in js.names and "sample.label" in js.names
  doAssert js.anyIt(it.kind == "call" and it.qualifiedName == "sample.add")

  let go = goSymbolAdapter().extract("sample.go", readFile(root / "sample.go"))
  doAssert "sample.Hello" in go.names and "sample.Box" in go.names
  doAssert go.anyIt(it.kind == "import")
  doAssert go.anyIt(it.kind == "call" and it.qualifiedName == "sample.Hello")

  let rs = rustSymbolAdapter().extract("sample.rs", readFile(root / "sample.rs"))
  doAssert "sample.hello" in rs.names and "sample.Box" in rs.names
  doAssert rs.anyIt(it.kind == "use")
  doAssert rs.anyIt(it.kind == "impl" and it.qualifiedName == "sample.Box")
  doAssert rs.anyIt(it.kind == "call" and it.qualifiedName == "sample.hello")

  let c = cSymbolAdapter().extract("sample.c","/*\nint ghost(int q) {\n*/\nint route(int q) {\n  return q;\n}\n")
  doAssert c.names == ["sample.route"].toHashSet
  let sql = sqlSymbolAdapter().extract("sample.sql","-- CREATE VIEW ghost AS\nCREATE VIEW route AS\nSELECT 1;\nCREATE TABLE IF NOT EXISTS inputs(q INTEGER);\n")
  doAssert sql.names == ["sample.route","sample.inputs"].toHashSet
  let nim = nimSymbolAdapter().extract("sample.nim", readFile(root / "sample.nim"))
  doAssert nimSymbolAdapter().id == "nim-declarations-v3"
  doAssert "sample.greet" in nim.names and "sample.run" in nim.names
  doAssert kinds(nim, "sample.greet") == @["proc"]

proc testTypeDeclarations() =
  let source = [
    "# type CommentGhost = object",
    "const text = \"\"\"",
    "type StringGhost = object",
    "\"\"\"",
    "type Inline* = object",
    "  field*: int",
    "type",
    "  RefNode*[T] = ref object of RootObj",
    "    child: T",
    "  PtrNode = ptr object",
    "    data: int",
    "  Mode* = enum",
    "    idle, running",
    "  Pair = tuple[left, right: int]",
    "  Id = distinct int",
    "  Alias = seq[",
    "    string]",
    "when defined(debug):",
    "  type ConditionalGhost = object",
    "proc demo*(): int =",
    "  type LocalGhost = object",
    "  42",
    "type Last = int"
  ].join("\r\n")
  let adapter = nimSymbolAdapter()
  let rows = adapter.extract("unit.nim", source)
  let expected = [
    ("Inline", "object", 5, 6), ("RefNode", "ref object", 8, 9),
    ("PtrNode", "ptr object", 10, 11), ("Mode", "enum", 12, 13),
    ("Pair", "tuple", 14, 14), ("Id", "distinct", 15, 15),
    ("Alias", "type", 16, 17), ("demo", "proc", 20, 20),
    ("Last", "type", 23, 23)]
  doAssert rows.len == expected.len, $rows
  for i, item in expected:
    let (name, kind, first, last) = item
    let row = rows[i]
    doAssert row.qualifiedName == "unit." & name and row.kind == kind, $row
    doAssert row.range.startLine == first and row.range.endLine == last, $row
    doAssert row.range.totalLines == 23 and row.signatureFingerprint.len == 64
  doAssert "child: T" in rows[1].signatureText and "PtrNode" notin rows[1].signatureText
  let legacy = nimSymbolAdapter(false)
  let old = legacy.extract("unit.nim", source)
  doAssert legacy.id == "nim-routine-docs-v2" and old.len == 1
  doAssert old[0].qualifiedName == rows[7].qualifiedName
  doAssert old[0].signatureFingerprint == rows[7].signatureFingerprint
  doAssert nimSymbolAdapter().extract("unit.nim", source.replace("\r\n", "\n")) == rows

  let tsSource = [
    "// interface CommentGhost {}",
    "export interface Reader<T> {",
    "  read(): T",
    "}",
    "export type Name = string",
    "enum Mode { Idle, Ready }",
    "export abstract class Base {}",
    "declare class External {}",
    "export type { Alias } from './types'"
  ].join("\n")
  let ts = typeScriptSymbolAdapter().extract("unit.ts", tsSource)
  doAssert kinds(ts, "unit.Reader") == @["interface"]
  doAssert kinds(ts, "unit.Name") == @["type"]
  doAssert kinds(ts, "unit.Mode") == @["enum"]
  doAssert kinds(ts, "unit.Base") == @["class"]
  doAssert kinds(ts, "unit.External") == @["class"]
  doAssert "unit.CommentGhost" notin ts.names and "unit.Alias" notin ts.names
  doAssert ts.filterIt(it.qualifiedName == "unit.Reader")[0].range.startLine == 2
  doAssert ts.filterIt(it.qualifiedName == "unit.Reader")[0].range.endLine == 2
  let js = javaScriptSymbolAdapter().extract("unit.js", "interface Ghost {}\nclass Real {}")
  doAssert "unit.Ghost" notin js.names and "unit.Real" in js.names

proc testMixedRepoIndex() =
  let src = fixtureDir()
  let root = createTempDir("lang-registry-", "")
  defer: removeDir(root)
  for name in ["sample.py", "sample.ts", "sample.js", "sample.go", "sample.rs", "sample.nim"]:
    copyFile(src / name, root / name)
  writeFile(root / "sample.c","int route(int q) {\n  return q;\n}\n")
  writeFile(root / "sample.sql","CREATE VIEW route AS\nSELECT 1;\n")
  let auth = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})]))
  let agent = newAgent(offline = true, config = AgentConfig(enableTracing: false))
  auth.bindSession(agent.session)
  let idx = newDiscoveryIndex(auth, root)
  let prep = idx.prepare("c1-language-registry")
  doAssert prep.state == ready and prep.extracted >= 8
  let hits = idx.search(symbol, "sample.", maxResults = 64)
  doAssert hits.outcome == found
  var seenLangs = initHashSet[string]()
  for hit in hits.hits:
    if hit.relativePath.endsWith(".py"): seenLangs.incl("py")
    elif hit.relativePath.endsWith(".ts"): seenLangs.incl("ts")
    elif hit.relativePath.endsWith(".js"): seenLangs.incl("js")
    elif hit.relativePath.endsWith(".go"): seenLangs.incl("go")
    elif hit.relativePath.endsWith(".rs"): seenLangs.incl("rs")
    elif hit.relativePath.endsWith(".nim"): seenLangs.incl("nim")
    elif hit.relativePath.endsWith(".c"): seenLangs.incl("c")
    elif hit.relativePath.endsWith(".sql"): seenLangs.incl("sql")
  doAssert seenLangs == ["py", "ts", "js", "go", "rs", "nim", "c", "sql"].toHashSet
  # Context composer consumes passages without a language field.
  let passages = idx.authorizedPassages()
  doAssert passages.state == ready and passages.hits.len > 0
  for hit in passages.hits:
    doAssert hit.qualifiedName.len > 0
    doAssert hit.kind.len > 0
  doAssert hits.coverage.adapter == "language-registry-v3"

proc testRegistrySelection() =
  let reg = defaultLanguageRegistry()
  doAssert reg.coverageId == "language-registry-v3"
  doAssert get(reg.adapterFor("a.py")).id == "python-line-filter-v1"
  doAssert get(reg.adapterFor("a.tsx")).id == "typescript-line-filter-v2"
  doAssert get(reg.adapterFor("a.mjs")).id == "javascript-line-filter-v1"
  doAssert get(reg.adapterFor("a.c")).id == "c-line-filter-v1"
  doAssert get(reg.adapterFor("a.sql")).id == "sql-line-filter-v1"
  doAssert get(reg.adapterFor("a.nim")).id == "nim-declarations-v3"
  let alone = registryFromAdapter(nimSymbolAdapter())
  doAssert alone.coverageId == "nim-declarations-v3"

when isMainModule:
  testExtractors()
  testTypeDeclarations()
  testRegistrySelection()
  when defined(linux):
    testMixedRepoIndex()
  echo "ok"
