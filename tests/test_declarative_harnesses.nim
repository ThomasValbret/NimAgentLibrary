## Host fixtures are deliberately outside the four independently usable examples.
import std/[unittest, os, tempfiles, options, strutils]
import nimagent
import nimagent/diagnostics
import ../examples/harnesses/[basic, code_review, document_meta, document_navigation]

type FixtureProvider = ref object of LLMProvider
  calls: int
  seen: seq[Message]

method generate(p: FixtureProvider, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  p.seen = messages
  return assistantMsg("Fixture answer")

proc fixture(): FixtureProvider =
  FixtureProvider(options: defaultGenerationOptions())

proc catalogueAdmitted(agent: Agent): bool =
  for record in agent.storage.listRecords({srkContextManifest}):
    if record.payload{"catalogueLayout"}{"status"}.getStr == "admitted": return true

suite "Consumer harnesses assembled through import nimagent":
  test "default agent and named cognitive configurations":
    let p = fixture()
    let a = basicHarness(p)
    check a.provider == p
    check a.config.workspaceTools
    check a.runSync("Reply").status == rsCompleted
    check p.calls == 1
    for profile in CognitiveProfile:
      if profile == amReact: continue
      let f = fixture()
      let b = newAgent(provider=f, config=buildConfig(workspaceTools=false,
        modules=[cognitionModule(profile)]))
      check b.hasCognition()
      check b.cognitivePolicySnapshot().get().metacognition == (profile in {amMeta,amExecutive})
      check f.calls == 0
    expect ValueError: discard cognitionModule(amReact)

  test "TUI-only authority does not admit argument control":
    let p = fixture()
    let a = newAgent(provider=p, config=buildConfig(interactive=true, argumentsEnabled=false))
    check a.allowsControl(cmInteractive)
    check not a.allowsControl(cmArguments)
    check not a.allowsControl(cmRemote)
    check a.config.systemPrompt == GeneralistAgentPrompt
    check p.calls == 0

  test "code and documentary harnesses use the actual catalogue":
    let dir = createTempDir("nimagent-harness-", "")
    defer: removeDir(dir)
    let code = dir / "code"
    let docs = dir / "docs"
    createDir(code)
    createDir(docs)
    writeFile(code / "example.nim", "proc dispatch*(): string = \"alpha\"\n")
    writeFile(docs / "protocol.txt", "Dispatch value: alpha.\n")
    let p = fixture()
    let coder = codeReviewHarness(code, p)
    check coder.tools.hasTool("scopeReadFile")
    check not coder.tools.hasTool("workspaceWrite")
    check coder.runSync("Find dispatch").status == rsCompleted
    check coder.catalogueAdmitted
    let q = fixture()
    let reader = documentHarness(docs, dir / "state", q)
    check reader.tools.hasTool("read_context_fragment")
    check not reader.tools.hasTool("workspaceWrite")
    check reader.runSync("What is the dispatch value?").status == rsCompleted
    check reader.catalogueAdmitted
    check p.calls > 0 and q.calls > 0
    check readFile(code / "example.nim") == "proc dispatch*(): string = \"alpha\"\n"
    check readFile(docs / "protocol.txt") == "Dispatch value: alpha.\n"
    let observed = observeReactJournal(reader.journal.events)
    check observed["complete"].getBool
    check observed["final"].getStr == "terminal"
    check observed["transitions"].len > 2
    expect ValueError: discard observeReactJournal(reader.journal.events, -1)

  test "on-demand documentary navigation has no unsolicited source payload":
    let dir = createTempDir("nimagent-harness-navigation-", "")
    defer: removeDir(dir)
    let docs = dir / "docs"
    createDir(docs)
    let secret = "Dispatch value: V-9876543210."
    writeFile(docs / "protocol.txt",secret)
    let baselineProvider = fixture()
    let baseline = documentHarness(docs,dir / "baseline",baselineProvider)
    check not baseline.tools.hasTool("searchRelevantPassages")
    check baseline.runSync("Find dispatch value").status == rsCompleted
    var admitted = false
    for m in baselineProvider.seen:
      if secret in m.content: admitted = true
    check admitted
    for withCatalogue in [true,false]:
      let p = fixture()
      let a = if withCatalogue: navigationHarness(docs,dir / "navigation",p)
        else: newAgent(provider=p,config=buildConfig(workspaceTools=false,
          modules=[documentaryModule(docs,dir / "search-only",catalogue=false,automaticRetrieval=false)]))
      check a.tools.hasTool("searchRelevantPassages")
      check a.tools.hasTool("read_context_fragment")
      check not a.tools.hasTool("workspaceWrite")
      check a.runSync("Find dispatch value").status == rsCompleted
      for m in p.seen:
        check secret notin m.content
      check a.catalogueAdmitted == withCatalogue

  test "documentary state cannot enter the corpus or replace an existing reader":
    let dir = createTempDir("nimagent-harness-refusal-", "")
    defer: removeDir(dir)
    createDir(dir / "docs")
    expect ValueError:
      discard documentHarness(dir / "docs", dir / "docs" / "state", fixture())
    check not dirExists(dir / "docs" / "state")
    expect ValueError:
      discard newAgent(provider=fixture(), config=buildConfig(workspaceTools=false,
        modules=[documentaryModule(dir / "docs", dir / "state"),
          documentaryModule(dir / "docs", dir / "state2")]))

  test "offline diagnostic projection retains typed reasons only":
    let events = @[JournalEvent(kind: jekPolicyDecision,
      message: "private raw text", attributes: %*{"policy":"nimagent/metacognition/1",
        "reason":"authority_denied","code":"cognitive_authority_denied","consecutive":1,
        "suspend":true,"revise":false,"hint":"private raw text"}),
      JournalEvent(kind:jekPolicyDecision, attributes: %*{"policy":"nimagent/metacognition/1",
        "reason":"unknown private value","code":"unknown private value","consecutive":999})]
    let rows = observeMetacognitionJournal(events)
    check rows.len == 2
    check rows[0].trigger.get == mtAuthorityDenied
    check rows[0].code.get == mdcAuthorityDenied
    check rows[0].suspended.get
    check rows[1].trigger.isNone and rows[1].code.isNone and rows[1].consecutive.isNone
