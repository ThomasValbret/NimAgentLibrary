## Public consumer. Inputs are real, precomputed encoder outputs, keyed by SHA-256 of text.
import std/[base64, json, options, os, sequtils, strutils, tempfiles]
import nimagent
import nimagent/discovery
import nimagent/retrieval
import nimagent/workspace/scopes

type Replay = ref object of LLMProvider
  vectors: JsonNode
  calls: int
  sends: int
  lastMessages: seq[Message]
  beforeReply: proc() {.closure.}

method generate(p: Replay, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  inc p.sends
  p.lastMessages = messages
  return assistantMsg("observed")

method getEmbedding(p: Replay, text: string): Future[seq[float]] {.async.} =
  inc p.calls
  if p.beforeReply != nil: p.beforeReply()
  let raw = decode(p.vectors[computeContentSha256(text)].getStr)
  doAssert raw.len == 384 * 4
  for i in countup(0, raw.high, 4):
    let bits = uint32(raw[i]) or (uint32(raw[i+1]) shl 8) or
      (uint32(raw[i+2]) shl 16) or (uint32(raw[i+3]) shl 24)
    result.add(float(cast[float32](bits)))

proc expectedRank(response: JsonNode, target: string): int =
  for i in 0..<response["hits"].len:
    if response["hits"][i]["qualifiedName"].getStr.endsWith("/" & target): return i+1

proc documentedRanges() =
  let adapter = nimSymbolAdapter()
  let rows = adapter.extract("unit.nim", """## module header
proc first*(x: int): int =
  ##[ A multiline description.
  It ends here. ]##
  x # ordinary implementation
proc second() = discard # normal comment
proc third() = ## inline documentation
  discard
""")
  doAssert adapter.id == "nim-declarations-v3" and rows.len == 3
  doAssert rows[0].range.endLine == 2 and rows[0].docEndLine == 4
  doAssert "ends here" in rows[0].docText and "module header" notin rows[0].docText
  doAssert rows[1].docText.len == 0 and rows[2].docEndLine == 7

proc qualify(repo, split: string) =
  documentedRanges()
  let files = repo / "tests/consumers/retrieval"
  let questions = parseFile(files / "questions.json")
  let frozen = questions["fusion"]
  doAssert frozen["constant"].getInt == FusionConstant and frozen["depth"].getInt == DefaultArmDepth
  let root = createTempDir("sdk-retrieval-", "")
  defer: removeDir(root)
  for name in questions["corpus"]:
    let dest = root / name.getStr
    createDir(dest.parentDir)
    copyFile(repo / name.getStr, dest)
  let p = Replay(vectors: parseFile(files / "embeddings.json")["inputs"], options: defaultGenerationOptions())
  let agent = newAgent("retrieval-consumer", provider = p, executionMode = emDirect,
    config = AgentConfig(enableTracing: false))
  var readable = true
  var revokeAtRead = 0
  let target = "src/nimagent/memory/session.nim"
  let authority = newWorkspaceScopes(ScopePolicy(mode: singleRoot, maxBytes: 1024*1024,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})],
    admit: proc(r, rel: string, op: FileOperation): bool =
      if op == FileOperation.readFile and rel == target:
        if revokeAtRead > 0:
          dec revokeAtRead
          if revokeAtRead == 0: readable = false
        return readable
      true))
  authority.bindSession(agent.session)
  # The committed encoder outputs were generated for the routine-only projection.
  # Keep the frozen comparison population; new types need a separate benchmark.
  let idx = newDiscoveryIndex(authority, root, nimSymbolAdapter(false))
  let prep = idx.prepare("retrieval-benchmark")
  doAssert prep.state == ready
  let inventory = idx.authorizedPassages()
  doAssert inventory.state == ready and inventory.hits.len > 10
  let engine = newPassageRetriever(agent, idx, p, EmbeddingPrefixes(query: "query: ", passage: "passage: "))
  agent.installRetrieval(engine)
  var seqNo = 0
  proc dispatch(q: string, mode: RetrievalMode): JsonNode =
    inc seqNo
    let tc = ToolCall(id: "r" & $seqNo, name: RetrievalToolName, arguments: $(%*{"query":q, "mode": $mode}))
    let d = waitFor agent.dispatchToolCall(tc, "search", agent.journal.newRunId())
    doAssert d.state == asCompleted, d.rawOutput
    parseJson(d.rawOutput)
  let noProvider = newPassageRetriever(agent, idx)
  doAssert (waitFor noProvider.searchRelevantPassages("tryAcquireSessionRun")).effectiveMode == lexical
  let count = waitFor engine.prepareEmbeddings(100)
  when NimAgentNoNetwork:
    doAssert count == 0 and p.calls == 0
    let r = dispatch("tryAcquireSessionRun", hybrid)
    doAssert r["effectiveMode"].getStr == "lexical" and r["vectorState"].getStr == "unavailable"
    doAssert expectedRank(r, "session.tryAcquireSessionRun") == 1 and p.calls == 0
    echo "PASS offline profile: lexical fallback, no encoder calls"
  else:
    doAssert count == inventory.hits.len
    doAssert (waitFor engine.prepareEmbeddings(100)) == 0
    var vectorOnlyRescues = 0
    for entry in questions[split]:
      let q = entry[0].getStr
      let gold = entry[1].getStr
      var positions: array[RetrievalMode, int]
      var recoveredIndependently = false
      for mode in RetrievalMode:
        let first = dispatch(q, mode)
        doAssert first == dispatch(q, mode)
        doAssert first["effectiveMode"].getStr == $mode and first["preparation"].getStr == "ready"
        doAssert first["hits"].len <= frozen["topK"].getInt
        positions[mode] = expectedRank(first, gold)
        for hit in first["hits"]:
          let l = hit["lexicalRank"].getInt
          let v = hit["vectorRank"].getInt
          if mode == hybrid and hit["qualifiedName"].getStr.endsWith("/" & gold) and l == 0 and v > 0:
            recoveredIndependently = true
          let score = (if l > 0: 1.0/float(60+l) else: 0.0) + (if v > 0: 1.0/float(60+v) else: 0.0)
          doAssert abs(hit["score"].getFloat - score) < 1e-12
          doAssert hit["arms"].len == ord(l > 0) + ord(v > 0)
        if q == "tryAcquireSessionRun": doAssert positions[mode] == 1 or mode == vector
      if positions[lexical] == 0 and positions[hybrid] > 0 and recoveredIndependently:
        inc vectorOnlyRescues
      echo split, " | ", q, " | ", positions[lexical], " ", positions[vector], " ", positions[hybrid]
    if split == "development": doAssert vectorOnlyRescues > 0
    let query = "tryAcquireSessionRun"
    let hits = waitFor engine.searchRelevantPassages(query)
    let guard = hits.hits.filterIt(it.qualifiedName.endsWith(".tryAcquireSessionRun"))[0]
    let pin = guard.exactPin()
    var ctx = contextRequest(idx.passageStore(), query, 4096, allowedScopes = @[root])
    ctx.pinnedFragments = @[pin]
    doAssert prepareContext(ctx).messages.anyIt("concurrent mutations cannot interleave" in it.content)
    agent.replaceContext(newAutonomousContextStore(), 8192)
    agent.addContextSource("selected", idx.passageStore(), pin, required = true, allowedScopes = @[root])
    doAssert agent.runSync("Inspect the selected declaration").status == rsCompleted
    doAssert p.sends == 1 and p.lastMessages.anyIt("concurrent mutations cannot interleave" in it.content)
    let admitted = agent.lastContextManifest.get.includedFragments.filterIt(it.contributorId == "selected")
    doAssert admitted.len == 1 and admitted[0].completeLines and not admitted[0].completeSource
    doAssert admitted[0].startLine == pin.startLine and admitted[0].endLine == pin.startLine + pin.maxLines - 1
    proc expectSuspension() =
      let run = agent.runSync("Verify the selected declaration again")
      doAssert run.status == rsSuspended and run.code == "required_contribution_unavailable" and p.sends == 1
    # Revocation during the query embedding must precede both candidate lists and all wire metadata.
    p.beforeReply = proc() = readable = false
    let denied = dispatch(query, hybrid)
    doAssert "tryAcquireSessionRun" notin $denied and target notin $denied and denied["comparableVectors"].getInt < count
    doAssert not prepareContext(ctx).messages.anyIt("concurrent mutations cannot interleave" in it.content)
    expectSuspension()
    readable = true
    p.beforeReply = nil
    revokeAtRead = 3 # Inventory metadata + content reads precede the final live pin.
    let lateDenial = dispatch(query, hybrid)
    doAssert not readable and target notin $lateDenial and lateDenial["comparableVectors"].getInt < count
    readable = true
    p.beforeReply = proc() =
      writeFile(root / target, readFile(root / target) & "\n# new revision\n")
    let stale = dispatch(query, hybrid)
    doAssert stale["coverage"]["staleFiles"].getInt == 1 and target notin $stale
    expectSuspension()
    p.beforeReply = nil
    discard idx.prepare("refresh")
    expectSuspension() # A refreshed index still cannot satisfy the previous revision.
    let fresh = dispatch(query, hybrid)
    doAssert expectedRank(fresh, "session.tryAcquireSessionRun") > 0
    let current = (waitFor engine.searchRelevantPassages(query, lexical)).hits.filterIt(
      it.qualifiedName == guard.qualifiedName)[0]
    doAssert current.meta.revision != pin.revision
    agent.removeContributor("selected")
    agent.addContextSource("selected", idx.passageStore(), current.exactPin(), required = true,
      allowedScopes = @[root])
    doAssert agent.runSync("Inspect the refreshed declaration").status == rsCompleted and p.sends == 2
    for hit in fresh["hits"]:
      if hit["sourceUri"].getStr.endsWith(target): doAssert hit["vectorRank"].getInt == 0
    doAssert engine.rootAuthorized and fresh["comparableVectors"].getInt < count
    # Exact ties from duplicate real documentation use path and numeric line.
    let decl = "proc tryAcquireSessionRun*(x: $1): bool =\n" &
      "  ## Reentrant per-owner run guard. Distinct owners sharing the same `Session`\n" &
      "  ## instance are refused so concurrent mutations cannot interleave.\n  false\n"
    writeFile(root / "a.nim", (decl % "int") & (decl % "string"))
    writeFile(root / "b.nim", decl % "int")
    discard idx.prepare("tied-passages")
    discard waitFor engine.prepareEmbeddings(100)
    let ties = dispatch(query, lexical)["hits"]
    doAssert ties.len == 3 and ties[0]["sourceUri"].getStr == root / "a.nim"
    doAssert ties[1]["sourceUri"] == ties[0]["sourceUri"] and ties[2]["sourceUri"].getStr == root / "b.nim"
    doAssert ties[0]["range"]["startLine"].getInt < ties[1]["range"]["startLine"].getInt
    echo "PASS governed ranking, repeatability, exact pin, revocation and revision"

qualify(expandFilename(if paramCount() >= 1: paramStr(1) else: "."),
        (if paramCount() == 2: paramStr(2) else: "development"))
