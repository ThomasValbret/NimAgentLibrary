## A headless ReAct consumer with a real scoped index and an independent lexical store.
import std/[json, options, os, sequtils, strutils, tempfiles]
import nimagent
import nimagent/discovery
import nimagent/retrieval
import nimagent/workspace/scopes
import nimagent/providers/openai_compatible

type Recorder = ref object of LLMProvider
  replies: seq[Message]
  requests: seq[JsonNode]

method generate(p: Recorder, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson = false): Future[Message] {.async.} =
  p.requests.add(buildOpenAIRequestBody("fixture", messages, toolsSchema))
  if p.replies.len == 0: return assistantMsg("finished")
  result = p.replies[0]
  p.replies.delete(0)

proc call(id, name: string, args: JsonNode): Message =
  Message(role: Role.Assistant, toolCalls: @[ToolCall(id: id, name: name, arguments: $args)])

const
  first = "## saffron-proof-274"
  second = "## indigo-proof-986"
  fileText = "# copper head\nproc caramel*() =\n  " & first &
    "\n  discard\nproc ultramarine*() =\n  " & second & "\n  discard\n# copper tail\n"

proc transcript(body: JsonNode): string =
  for message in body["messages"]:
    result.add(message{"content"}.getStr & "\n")

proc exercise(window, ceiling: int, admit: bool) =
  let root = createTempDir("ranked-admission-", "")
  defer: removeDir(root)
  let file = root / "swatches.nim"
  writeFile(file, fileText)
  let p = Recorder(options: defaultGenerationOptions())
  let agent = newAgent("admission", provider = p, executionMode = emReAct,
    config = AgentConfig(maxSteps: 8, maxContextTokens: window, enableTracing: false))
  var readable = true
  let scopes = newWorkspaceScopes(ScopePolicy(mode: singleRoot, maxBytes: 65536,
    roots: @[FileGrant(root: root, operations: {discover, FileOperation.readFile})],
    admit: proc(r, path: string, op: FileOperation): bool = readable or op != FileOperation.readFile))
  scopes.bindSession(agent.session)
  let idx = newDiscoveryIndex(scopes, root)
  doAssert idx.prepare("paint").state == ready
  let engine = newPassageRetriever(agent, idx)
  let mirror = newAutonomousContextStore()
  let meta = mirror.putContextSource(file, fileText, fragmentId = "mirror")
  agent.replaceContext(mirror, window)
  # Existing primary pagination and discovery share one governed public tool.
  if window == 16384:
    agent.tools.registerContextPaginationTool(mirror, proc(): seq[string] = @["context"])
  agent.installRetrieval(engine, admitPassages = admit, maxAdmissionTokens = ceiling)
  agent.tools.register(Tool(name: "ping", description: "Return a constant.", permissions: {tpReadOnly, tpNoNetwork},
    schema: %*{"type":"object","properties":{}}, action: proc(args: JsonNode): Future[string] {.async.} =
      return "pong"))
  p.replies = @[call("first", RetrievalToolName, %*{"query":"caramel"}),
    call("interlude", "ping", newJObject()),
    call("both", RetrievalToolName, %*{"query":"caramel ultramarine"}),
    call("second", RetrievalToolName, %*{"query":"ultramarine"}), assistantMsg("selected")]
  doAssert agent.runSync("Identify the two declarations").status == rsCompleted
  doAssert p.requests.len == 5
  let receipts = agent.session.entries.filterIt(it.message.role == Role.Tool and
    it.message.toolName == RetrievalToolName).mapIt(parseJson(it.message.content))
  doAssert receipts.len == 3
  for receipt in receipts:
    doAssert receipt.hasKey("coverage") and receipt["hits"].len > 0
    doAssert receipt["hits"][0].hasKey("passage") == (not admit)
  doAssert receipts[1]["hits"].len == 2
  if not admit:
    doAssert first in $receipts[0] and second in $receipts[2]
    return
  doAssert first notin $receipts and second notin $receipts
  let last = p.requests[^1].transcript
  if ceiling == 0:
    doAssert first in p.requests[1].transcript and first in p.requests[2].transcript
    doAssert last.count(first) == 1 and last.count(second) == 1, last
  else:
    doAssert first notin last and second notin last
    doAssert "ADDITIONAL EVIDENCE AVAILABLE BY REFERENCE" in last
    doAssert agent.lastContextManifest.get.omittedFragments.anyIt(it.omissionReason == "contributor_ceiling")
  let schema = p.requests[0]["tools"]
  for request in p.requests:
    doAssert $request["tools"] == $schema
    doAssert $request["messages"][0] == $p.requests[0]["messages"][0]
  # Compare the serialized bytes up to the decision evidence on the wire, with
  # prior retained dialogue as part of the reusable prefix.
  let a = receipts[0]["hits"][0]
  let args = %*{"fragmentId":a["fragmentId"], "revision":a["revision"], "startLine":2, "maxLines":2}
  proc page(): JsonNode =
    let tc = ToolCall(id:"page", name:ContextPaginationToolName, arguments: $args)
    parseJson((waitFor agent.dispatchToolCall(tc, "more", agent.journal.newRunId())).rawOutput)
  doAssert first in page()["content"].getStr

  # Resolve the same URI/revision through two different store-local IDs. The
  # store hit encloses both ranked ranges and supplies only the unprinted gaps.
  var req = contextRequest(mirror, "copper", window)
  agent.collectContributions(req)
  let candidates = req.contributions[0].fragments.candidates
  doAssert candidates.len == 2 and candidates.allIt(it.rank == 1)
  req.contributions[0].fragments.maxTokens = 0
  var contained = candidates[0]
  contained.pin.startLine = 3
  contained.pin.maxLines = 1
  contained.rank = 3
  req.contributions[0].fragments.candidates = @[candidates[1], contained, candidates[0]]
  # Give the later declaration the better rank. The manifest must expose this order.
  req.contributions[0].fragments.candidates[^1].rank = 2
  req.conversation.messages = @[systemMsg("Fixed policy"), userMsg("Earlier question"),
    assistantMsg("Earlier answer"), userMsg("Current question")]
  let assembled = prepareContext(req, toolsSchema = schema)
  doAssert assembled.ok
  let refs = assembled.manifest.includedFragments
  doAssert refs.len >= 4 and refs[0].startLine == 5 and refs[1].startLine == 2
  doAssert refs.anyIt(it.fragmentId == meta.fragmentId)
  doAssert assembled.manifest.omittedFragments.anyIt(it.omissionReason == "deduplicated_overlap")
  proc wire(): string =
    let selection = prepareContext(req, toolsSchema = schema)
    doAssert selection.ok
    buildOpenAIRequestBody("fixture", selection.messages, selection.toolsSchema).transcript
  # Spend the same history on two real window sizes. Locate the first filler
  # length that no longer admits both ranked blocks in the smaller window.
  # A fixed token reserve depends on the absolute source paths in the metadata;
  # use only the public manifest, leaving the pointer assertion independent.
  var underPressure = req
  underPressure.store = nil
  underPressure.maxContextTokens = 4096
  let history = underPressure.conversation.messages[1].content
  proc preparePressure(fillerBytes: int): DecisionContextOutcome =
    underPressure.conversation.messages[1].content = history & repeat('x', fillerBytes)
    prepareContext(underPressure, toolsSchema = schema)
  const maxFillerBytes = 64 * 1024 # Resource bound, not a token-budget reserve.
  let unpressured = preparePressure(0)
  doAssert unpressured.ok and unpressured.manifest.includedFragments.len == 2
  let exhausted = preparePressure(maxFillerBytes)
  doAssert not exhausted.ok or exhausted.manifest.includedFragments.len < 2
  var lo = 0
  var hi = maxFillerBytes
  while lo + 1 < hi:
    let mid = lo + (hi - lo) div 2
    let trial = preparePressure(mid)
    if trial.ok and trial.manifest.includedFragments.len == 2:
      lo = mid
    else:
      hi = mid
  let small = preparePressure(hi)
  underPressure.maxContextTokens = 16384
  let large = prepareContext(underPressure, toolsSchema = schema)
  doAssert small.ok and large.ok
  doAssert small.manifest.includedFragments.len == 1 and large.manifest.includedFragments.len == 2
  doAssert small.manifest.includedFragments[0].startLine == 5
  doAssert small.manifest.estimatedPromptTokens <= small.manifest.usableInputBudget
  let paged = small.messages.mapIt(it.content).join("\n")
  doAssert "ADDITIONAL EVIDENCE AVAILABLE BY REFERENCE" in paged
  let rendered = wire()
  for line in ["# copper head", first, second, "# copper tail"]:
    doAssert rendered.count(line) == 1, rendered
  doAssert rendered == wire()
  if window == 16384:
    # A host pager can explicitly deny this exact ID; discovery cannot turn
    # that denial into a successful page.
    discard mirror.putContextSource(file, fileText, scope = "restricted", fragmentId = a["fragmentId"].getStr)
    let denied = page()
    doAssert not denied["ok"].getBool and denied["status"].getStr == $frsForbiddenScope
  readable = false
  doAssert first notin wire() and second notin wire() and not page()["ok"].getBool
  readable = true
  writeFile(file, fileText & "# changed\n")
  let changed = prepareContext(req, toolsSchema = schema)
  doAssert changed.ok and changed.manifest.omittedFragments.len > 0
  let before = buildOpenAIRequestBody("fixture", assembled.messages, assembled.toolsSchema)
  let after = buildOpenAIRequestBody("fixture", changed.messages, changed.toolsSchema)
  doAssert $before != $after
  let anchor = $(%*{"role":"assistant","content":"Earlier answer"})
  let boundary = ($before).find(anchor)
  doAssert boundary > 0 and ($after).find(anchor) == boundary
  doAssert ($before)[0 ..< boundary + anchor.len] == ($after)[0 ..< boundary + anchor.len]
  doAssert $before["tools"] == $after["tools"]
  doAssert first notin wire() and second notin wire() and not page()["ok"].getBool
  doAssert agent.runSync("A fresh user turn").status == rsCompleted
  var fresh = contextRequest(mirror, "", window)
  agent.collectContributions(fresh)
  doAssert fresh.contributions[0].fragments.candidates.len == 0
  doAssert agent.session.entries.countIt(it.message.role == Role.Tool and it.message.toolName == RetrievalToolName) == 3
  let callsBefore = p.requests.len
  agent.addContextSource("required", idx.passageStore(), candidates[0].pin,
    required = true, allowedScopes = @[root])
  let suspended = agent.runSync("The host requires the original declaration")
  doAssert suspended.status == rsSuspended and suspended.code == "required_contribution_unavailable"
  doAssert p.requests.len == callsBefore

exercise(4096, 0, false)
exercise(4096, 0, true)
exercise(16384, 0, true)
exercise(4096, 1, true)
echo "PASS ranked admission, two search paths, pagination, freshness and stable prefix"
