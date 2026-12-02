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

  let nim = nimSymbolAdapter().extract("sample.nim", readFile(root / "sample.nim"))
  doAssert nimSymbolAdapter().id == "nim-routine-docs-v2"
  doAssert "sample.greet" in nim.names and "sample.run" in nim.names
  doAssert kinds(nim, "sample.greet") == @["proc"]

proc testMixedRepoIndex() =
  let src = fixtureDir()
  let root = createTempDir("lang-registry-", "")
  defer: removeDir(root)
  for name in ["sample.py", "sample.ts", "sample.js", "sample.go", "sample.rs", "sample.nim"]:
    copyFile(src / name, root / name)
  let auth = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})]))
  let agent = newAgent(offline = true, config = AgentConfig(enableTracing: false))
  auth.bindSession(agent.session)
  let idx = newDiscoveryIndex(auth, root)
  let prep = idx.prepare("c1-language-registry")
  doAssert prep.state == ready and prep.extracted >= 6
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
  doAssert seenLangs == ["py", "ts", "js", "go", "rs", "nim"].toHashSet
  # Context composer consumes passages without a language field.
  let passages = idx.authorizedPassages()
  doAssert passages.state == ready and passages.hits.len > 0
  for hit in passages.hits:
    doAssert hit.qualifiedName.len > 0
    doAssert hit.kind.len > 0
  doAssert hits.coverage.adapter == "language-registry-v1"

proc testRegistrySelection() =
  let reg = defaultLanguageRegistry()
  doAssert reg.coverageId == "language-registry-v1"
  doAssert get(reg.adapterFor("a.py")).id == "python-line-filter-v1"
  doAssert get(reg.adapterFor("a.tsx")).id == "typescript-line-filter-v1"
  doAssert get(reg.adapterFor("a.mjs")).id == "javascript-line-filter-v1"
  doAssert get(reg.adapterFor("a.nim")).id == "nim-routine-docs-v2"
  let alone = registryFromAdapter(nimSymbolAdapter())
  doAssert alone.coverageId == "nim-routine-docs-v2"

when isMainModule:
  testExtractors()
  testRegistrySelection()
  when defined(linux):
    testMixedRepoIndex()
  echo "ok"
