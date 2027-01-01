## Public API and existing runtime. No external model or terminal is needed here.
import std/[json, options, os, sequtils, strutils, tempfiles, unittest]
import nimagent
import "nimagent/interface/terminal"
import nimagent/controls/declarations
import nimagent/mission_trace
import nimagent/testing
import nimagent/diagnostics/pricing
import nimagent/storage/session_copy
import "nimagent/interface/gui_views"
import "nimagent/interface/tui_port"

type RejectSettings = ref object of JournalSink

method writeEvent(sink: RejectSettings, ev: JournalEvent) =
  if ev.kind == jekConfigUpdated:
    raise newException(StorageError, "Strict export refused")

var additions = 0
llmTool("Sum integers", defaultSafePermissions()):
  proc add(a, b: int): int =
    inc additions
    a + b

proc change(a: Agent, id, value: string, channel = cmInteractive) =
  discard waitFor a.invokeControl(id, value, channel)

proc ids(a: Agent, level: DetailLevel, channel = cmInteractive): seq[string] =
  a.settingList(channel, level).mapIt(it.id)

proc sum(a: Agent): ToolDispatchResult =
  let call = ToolCall(id: "sum", name: "add", arguments: """{"a":20,"b":22}""")
  waitFor a.dispatchToolCall(call, "Sum", a.journal.newRunId())

suite "progressive composition":
  when NimAgentWithOllama:
    test "local model changes require only an adjustable terminal, without remote access":
      let a = newAgent(model = ollama("alpha"), modules = [tui(), cli()])
      check not a.allowsControl(cmRemote)
      check "--provider" in a.cliHelpText()
      discard a.configureFromCli(@["--provider=ollama", "--model=beta", "--prompt=unused"])
      check a.provider.resolvedModel() == "beta"
      a.applyRuntimeConfig(%*{"model": "gamma"}, cmInteractive)
      check a.provider.resolvedModel() == "gamma"
      when NimAgentWithLMStudio:
        discard a.configureFromCli(@["--provider=lmstudio", "--model=delta", "--prompt=unused"])
        check a.provider.providerKind() == "lmstudio" and a.provider.resolvedModel() == "delta"
        a.applyRuntimeConfig(%*{"provider": {"kind": "ollama", "model": "alpha"}}, cmInteractive)
        check a.provider.providerKind() == "Ollama" and a.provider.resolvedModel() == "alpha"
      let local = newAgent(model = ollama("alpha"), modules = [cli(settings = false), tui()])
      check "--provider" notin local.cliHelpText()
      expect ValueError: discard local.configureFromCli(@["--model=beta", "--prompt=unused"])
      local.applyRuntimeConfig(%*{"model": "accepted"}, cmInteractive)
      check local.provider.resolvedModel() == "accepted"
      let fixed = newAgent(model = ollama("alpha"), modules = [cli(), tui(settings = false)])
      expect ValueError: fixed.applyRuntimeConfig(%*{"model": "beta"}, cmInteractive)
      check not fixed.canConfigure(cfgModel, cmInteractive)
      let locked = ollama("alpha")
      locked.lockProvider = true
      let restricted = newAgent(model = locked, modules = [cli(), tui()])
      check not restricted.canConfigure(cfgProvider)
      restricted.applyRuntimeConfig(%*{"model": "beta"}, cmInteractive)
      check restricted.provider.resolvedModel() == "beta"
      restricted.provider.lockModel = true
      expect ValueError: restricted.applyRuntimeConfig(%*{"model": "gamma"}, cmInteractive)
      let single = newAgent(providers = [(name: "only", provider: ollama("alpha"))], modules = [cli()])
      expect ValueError: discard single.configureFromCli(@["--model=beta", "--prompt=unused"])


  test "channel, depth and live host constraints are independent":
    let modules = [memory(7), lifecycle(5, repeatedReads = 4), tui(), cli(),
      planning(allowed = {answerOnly, planFirst})]
    let a = newAgent(modules = modules, offline = true)
    let other = newAgent(modules = modules, offline = true)
    check a.ids(dlSimple) == @["level", "steps", "strategy"]
    check "recent" in a.ids(dlDetailed)
    check "repeats" notin a.ids(dlDetailed)
    check a.ids(dlExpert, cmArguments) == a.ids(dlExpert)
    check a.ids(dlExpert, cmRemote).len == 0
    check not a.canConfigure(cfgExecution)
    let settings = a.settingList(cmInteractive, dlExpert)
    check settings.filterIt(it.id == "strategy")[0].choices == @["direct", "plan"]
    a.change("level", "expert")
    a.change("recent", "3")
    a.change("steps", "2", cmArguments)
    a.change("strategy", "direct")
    a.change("repeats", "2")
    check a.detailLevel == dlExpert and other.detailLevel == dlSimple
    check a.executionMode == emDirect and other.executionMode == emPlanAndExecute
    check a.config.maxSteps == 2 and other.config.maxSteps == 5
    check a.config.contextBudget.preferredRecentTurns == 3
    check a.config.maxRepeatedReadTurns == 2
    let before = a.journal.events.len
    expect ValueError: a.change("steps", "6")
    expect ValueError: a.change("recent", "0")
    expect ValueError: a.change("repeats", "1")
    expect ValueError: a.change("strategy", "react")
    expect ValueError: a.change("level", "private-raw-text")
    expect ValueError: a.change("steps", "4", cmEmbedded)
    check a.session.tryAcquireSessionRun("busy")
    expect ValueError: a.change("steps", "3")
    a.session.releaseSessionRun("busy")
    check a.journal.events.len == before
    check a.config.maxSteps == 2
    a.journal.emitEvent(jekToolRequested, runId = "r", actionId = "pending")
    expect ValueError: a.change("steps", "3")
    check a.config.maxSteps == 2

  test "only declared settings and interfaces, including with reusable modules":
    let a = newAgent(modules = [tui(settings = false), cli(), memory(adjustable = false),
      lifecycle(3), planning(allowed = {planFirst})], offline = true)
    check a.ids(dlExpert).len == 0
    check a.ids(dlExpert, cmArguments) == @["level", "steps"]
    expect ValueError: a.change("steps", "1")
    expect ValueError: a.change("strategy", "direct", cmArguments)
    expect ValueError: a.change("recent", "1", cmArguments)
    let headless = newAgent(modules = [memory()], offline = true)
    expect ValueError: discard headless.start()
    expect ValueError: discard newAgent(modules = [memory(), persistentMemory()], offline = true)
    expect ValueError: discard newAgent(modules = [tui(), tui()], offline = true)
    expect ValueError: discard newAgent(modules = [editing(@["README.md"])], offline = true)
    expect ValueError: discard newAgent(modules = [switchableTools(["missing"])], offline = true)
    expect ValueError: discard newAgent(modules = [cli()])

  test "roles never add grants, reset history or raise the strictest limit":
    let a = newAgent(modules = [lifecycle(50, maxProviderSends = 30), tui(), cli(),
      roles([coder, documentalist])], offline = true)
    check a.activeRoleId == "coder"
    check a.config.maxSteps == 20
    check a.config.maxProviderSends == 30 and a.config.maxProviderPosts == 120
    a.session.setFact("key", "prior")
    a.change("steps", "2")
    a.change("persona", "documentalist")
    check a.activeRoleId == "documentalist" and a.config.maxSteps == 2
    check a.session.getFact("key") == "prior"
    check not a.tools.hasTool("workEdit")
    expect ValueError: a.change("persona", "assistant")
    discard a.controlRole("select", "coder", channel = cmInteractive)
    check a.journal.events[^1].attributes{"control"}.getStr == "persona"
    expect ValueError:
      discard newAgent(role = coder, modules = [roles([researcher])], offline = true)

  test "a live strategy change reaches the same provider and preserves history":
    let model = newScriptedProvider([assistantMsg("one"), assistantMsg("two")])
    let a = newAgent(modules = [tui(), memory(), planning(actWithTools)], model = model)
    check (waitFor a.run("first")) == "one"
    let count = a.session.entries.len
    a.change("strategy", "direct")
    a.change("recent", "1")
    check (waitFor a.run("second")) == "two"
    check a.session.entries.len > count and model.calls == 2
    check a.executionMode == emDirect

  test "a pause changes the schema and direct dispatch, never the registry":
    let modules = [switchableTools(["add"]), tui(), cli()]
    let a = newAgent(modules = modules, tools = [addTool()], offline = true)
    let b = newAgent(modules = modules, tools = [addTool()], offline = true)
    let initial = additions
    a.change("tool-add", "false")
    check a.getEffectiveToolsSchema().isNil
    check a.tools.hasTool("add") and not b.toolPaused("add")
    let denied = a.sum()
    check denied.state == asDenied and denied.denialStage == "operator_pause"
    check a.journal.events.anyIt(it.kind == jekToolDenied)
    check additions == initial
    a.change("tool-add", "true", cmArguments)
    check a.getEffectiveToolsSchema().len == 1
    check a.sum().rawOutput == "42"
    check additions == initial + 1

  test "persistent restrictions, diagnostic export and passive replay":
    let root = createTempDir("composition-", "")
    defer: removeDir(root)
    let path = root / "events.jsonl"
    let parts = [tui(), lifecycle(4), persistentMemory(root / "state"), safeguards(),
      tracing(path, console = false), switchableTools(["add"])]
    let a = newAgent(modules = parts, tools = [addTool()], offline = true)
    check a.config.requireVerifiedEffects and a.config.requireDurableEffects
    a.session.setFact("note", "secret-record")
    a.change("steps", "02")
    check a.journal.events[^1].attributes{"to"}.getStr == "2"
    check a.sum().state == asCompleted
    a.change("tool-add", "false")
    let total = additions
    let before = readFile(path)
    check before.len > 0 and "secret-record" notin before
    a.storage.close()
    expect StorageError: a.change("steps", "3")
    check a.config.maxSteps == 2
    let b = newAgent(modules = parts, tools = [addTool()], offline = true)
    check b.session.getFact("note") == "secret-record"
    check b.toolPaused("add")
    check b.config.maxSteps == 4
    check readFile(path) == before
    let trace = projectMissionTraceFromJournal(b.journal.events, "local", b.session.sessionId)
    let report = replayMissionTraceJson(trace)
    check report.decision == trdValid
    check not report.replayExecutedTools and not report.replayReadFilesystem
    check not report.replayAttemptedPromotion and additions == total
    check "secret-record" notin $trace
    check b.sum().state == asDenied
    b.change("tool-add", "true")
    b.storage.close()
    let c = newAgent(modules = parts, tools = [addTool()], offline = true)
    check not c.toolPaused("add") and additions == total
    c.storage.close()
    let d = newAgent(modules = [persistentMemory(root / "state"), tui()], offline = true)
    check not d.tools.hasTool("add")
    check "tool-add" notin d.ids(dlExpert)
    d.storage.close()

  test "public host preferences use the same value and never journal arbitrary input":
    let language = hostSetting("language", "Langue", "fr", operatorChannels, {cmInteractive},
      accepts = proc(v: string): bool = v in ["fr", "private-test-value"])
    let a = newAgent(modules = [tui(), cli(), setting(language, dlExpert)], offline = true)
    check "language" notin a.ids(dlDetailed)
    check "language" notin a.ids(dlExpert, cmArguments)
    a.change("language", "private-test-value")
    check language.value(a) == "private-test-value"
    check a.settingList(cmInteractive, dlExpert)[^1].value == language.value(a)
    check "private-test-value" notin $a.journal.events[^1].attributes
    let count = a.journal.events.len
    let activity = waitFor a.invokeControl("activity", "", cmInteractive)
    check "private-test-value" notin activity and "language" in activity
    check a.journal.events.len == count
    expect ValueError: a.change("language", "invalid")
    expect ValueError: discard setting(hostSetting("hidden", "X", 1, {cmEmbedded}, operatorChannels))

  test "combining project and documents preserves both scopes and manual access":
    let root = createTempDir("combined-", "")
    defer: removeDir(root)
    createDir(root / "docs")
    createDir(root / "code")
    writeFile(root / "docs" / "manual.txt", "Dispatch protocol beta.")
    writeFile(root / "code" / "source.nim", "const dispatch = 42")
    let a = newAgent(role = researcher, modules = [project(root / "code"), tui(),
      reviewer(tools = @["read_context_fragment"]), documents(root / "docs", root / "index"),
      reflection(), verification()], model = newScriptedProvider([assistantMsg("done")]))
    check a.tools.hasTool("read_context_fragment") and a.tools.hasTool("searchDiscovery")
    check a.tools.hasTool("reviewer") and not a.tools.hasTool("workEdit")
    discard a.session.appendMessage(userMsg("Dispatch protocol"))
    proc candidates(): int =
      var req: DecisionContextRequest
      a.collectContributions(req)
      for source in req.contributions:
        if source.id == "live-documentary": return source.fragments.candidates.len
    check candidates() > 0
    a.change("recall", "false")
    check candidates() == 0 and a.tools.hasTool("read_context_fragment")
    a.change("recall", "true")
    check candidates() > 0
    check a.runSync("Find dispatch").status == rsCompleted
    expect ValueError:
      discard newAgent(role = researcher, modules = [reviewer(tools = @["scopeReadFile"]),
        project(root / "code")], offline = true)

    let manual = newAgent(modules = [documents(root / "docs", root / "manual",
      automaticRetrieval = false), project(root / "code"), tui()], offline = true)
    check manual.tools.hasTool("searchDocuments")
    check manual.tools.hasTool("searchRelevantPassages")
    check "recall" notin manual.ids(dlExpert)

  test "resuming an opaque tool cannot bypass effect verification":
    var calls = 0
    let write = Tool(name: "write", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone, action: proc(args: JsonNode): Future[string] {.async.} =
        inc calls
        return "unexpected")
    let a = newAgent(modules = [safeguards(), cli(), tui(), switchableTools(["write"])],
      tools = [write], offline = true)
    a.change("tool-write", "false")
    a.change("tool-write", "true", cmArguments)
    let reply = waitFor a.dispatchToolCall(ToolCall(id: "one", name: "write",
      arguments: "{}"), "", a.journal.newRunId())
    check reply.state == asDenied and calls == 0
    expect ValueError: a.applyRuntimeConfig(%*{"security": false}, cmInteractive)
    check a.security and a.config.requireVerifiedEffects

  test "a paused parent tool cannot be delegated, even with a valid child contract":
    let model = newScriptedProvider([assistantMsg("analysis")])
    let a = newAgent(role = researcher, model = model, tools = [addTool()],
      modules = [tui(), switchableTools(["add"])])
    let ctx = newAutonomousContextStore().contextRequest("question", 2048, 128,
      allowedScopes = @["test"])
    let child = DelegationChildSpec(id: "review", prompt: "Check", provider: model,
      context: ctx, toolNames: @["add"], maxInferences: 1, maxPosts: 1, maxSteps: 1,
      maxToolCalls: 1, timeoutMs: 2000)
    let controller = newDelegator(a, 2)
    a.change("tool-add", "false")
    expect ValueError: discard controller.startDelegation("task", [child])
    check model.calls == 0
    a.change("tool-add", "true")
    let handle = controller.startDelegation("task", [child])
    discard waitFor handle.awaitDelegation()
    check model.calls == 1

  test "a write-ahead receipt cannot accidentally reactivate a paused tool":
    let root = createTempDir("strict-setting-", "")
    defer: removeDir(root)
    let parts = [tui(), persistentMemory(root), switchableTools(["add"])]
    let a = newAgent(modules = parts, tools = [addTool()], offline = true)
    a.change("tool-add", "false")
    a.journal.addSink(RejectSettings(name: "strict", enabled: true, mode: jsmStrict))
    expect StorageError: a.change("tool-add", "true")
    check a.toolPaused("add")
    check a.journal.events[^1].attributes{"to"}.getStr == "true"
    a.storage.close()
    let b = newAgent(modules = parts, tools = [addTool()], offline = true)
    defer: b.storage.close()
    check b.toolPaused("add") and b.sum().state == asDenied
    check "_nimagent.pausedTool" notin b.session.workingMemory.formatWorkingMemoryBlock()

  test "an extension gets a metadata-only receipt and the same session gate":
    let plugin = operatorModule(proc(): ModuleInstance =
      let theme = declareControl[string]("theme", "Style", {cmInteractive},
        proc(a: Agent, v: string, ch: ControlMode): Future[string] {.async.} =
          a.setLocalPreference("theme", v)
          return "ok")
      result.commands = @[theme.asSetting(dlDetailed, proc(a: Agent): string =
        a.localPreference("theme"))])
    let a = newAgent(modules = [tui(), plugin], offline = true)
    a.change("theme", "custom-palette")
    check a.journal.events[^1].attributes{"control"}.getStr == "theme"
    check "custom-palette" notin $a.journal.events[^1].attributes
    a.journal.emitEvent(jekToolRequested, runId = "r", actionId = "pending")
    expect ValueError: a.change("theme", "other")
    check a.localPreference("theme") == "custom-palette"

suite "local window and price receipts":
  test "independent window, shared operator and explicit routing":
    var visits = 0
    proc run(a: Agent): Future[void] {.async.} =
      inc visits
      check a.allowsControl(cmGraphical)
      expect ValueError: discard a.claimOperator()
      discard await a.invokeControl("level","expert",cmGraphical)
    let window = localWindowInterface(true,dlSimple,run)
    let local = newAgent(modules = [window,memory()],offline = true)
    check local.start() == 0
    check local.detailLevel == dlExpert
    check not local.allowsControl(cmInteractive) and not local.allowsControl(cmRemote)
    let mixed = newAgent(modules = [window,cli(),tui()],offline = true)
    check mixed.startGui() == 0 and visits == 2
    let headless = newAgent(modules = [memory()],offline = true)
    expect ValueError: discard headless.startGui()
    expect ValueError: discard newAgent(modules = [window,window],offline = true)

  when NimAgentWithOllama:
    test "first model, accepted switches, refusal and reopen preserve identity":
      let folder = createTempDir("window-copy-", "")
      defer: removeDir(folder)
      proc run(a: Agent): Future[void] {.async.} = discard
      let gui = localWindowInterface(true,dlSimple,run)
      let a = newAgent(modules = [gui,memory()],model = ollama("alpha"))
      check a.journal.events[0].attributes{"phase"}.getStr == "initial"
      for name in ["beta","alpha"]:
        a.applyRuntimeConfig(%*{"model":name},cmGraphical)
      let rows = a.journal.events.filterIt(it.attributes{"phase"}.getStr == "applied")
      check rows.len == 2
      check rows[0].attributes{"fromModel"}.getStr == "alpha"
      check rows[1].attributes{"fromModel"}.getStr == "beta"
      check rows[1].attributes{"model"}.getStr == "alpha"
      check eventToDiagnosticJson(rows[1]){"attributes","fromModel"}.getStr == "beta"
      a.journal.addSink(RejectSettings(name: "strict", enabled: true, mode: jsmStrict))
      expect StorageError: a.applyRuntimeConfig(%*{"model":"gamma"},cmGraphical)
      check a.provider.resolvedModel == "alpha"
      check a.journal.events[^1].attributes{"phase"}.getStr == "prepared"
      let copy = folder / a.saveSessionCopy(folder)
      let saved = savedSessionId(copy)
      check sessionCopyLocation(copy / saved) == (copy, saved)
      check sessionCopyLocation(copy) == (copy, saved)
      let b = newAgent(modules = [gui,persistentMemory(copy,saved)],model = ollama("alpha"))
      defer: b.storage.close()
      check b.journal.events.countIt(it.attributes{"phase"}.getStr == "initial") == 1
      check b.journal.events.countIt(it.attributes{"phase"}.getStr == "applied") == 2
      check b.journal.events[0].attributes{"model"}.getStr == "alpha"
      expect ValueError: discard savedSessionId(folder)

  test "exact supplier, inclusive price boundary, counters, immutable historical cost":
    let raw = """{"schema":1,"date":"2026-02-01","unit":"USD/1M",
      "aliases":{"red":"red","blue":"blue","blue labs":"blue"},
      "models":{"allmodels/red":{"m":["allmodels",[0,2,4,1],[99,4,8,2]]},
        "allmodels/blue":{"m":["allmodels",[0,1,2,0.5]]},
        "anthropic":{"m":["host",[0,2,4,1]]},"gemini":{"m":["host",[0,2,4,1]]}}}"""
    let book = parsePrices(raw)
    let u = TokenUsage(isReported:true,promptTokens:100,completionTokens:20,cacheTokens:10,
      reasoningTokens:5,totalTokens:120)
    check book.estimateUsd("allmodels","m",u).isNone
    check book.estimateUsd("allmodels","m",u,"other").isNone
    check book.estimateUsd("allmodels","m:floor",u,"red") == book.estimateUsd("allmodels","m:nitro",u,"red")
    check book.estimateUsd("allmodels","m:floor",u,"red").isSome
    check book.estimateUsd("allmodels","m",u,"RED").get == 540.0/1e6
    check book.quote("allmodels","m",99,"red").get.input == 2.0
    check book.estimateUsd("allmodels","m",u,"Blue Labs").get == 135.0/1e6
    check book.estimateUsd("anthropic","m",u).get == 290.0/1e6
    check book.estimateUsd("gemini","m",u).get == 290.0/1e6
    check book.estimateUsd("gemini","m",TokenUsage(isReported:true,
      counterPresence:some({ucTotal}),totalTokens:120)).isNone
    check book.estimateUsd("gemini","m",TokenUsage(isReported:true)).get == 0
    expect ValueError: discard parsePrices(raw.replace("[0,2,4,1]","[0,-2,4,1]"))
    let a = newAgent(modules = [memory()], offline = true)
    a.trackPrices(book)
    let attrs = %*{"priceFamily":"allmodels","model":"m","servedProvider":"red"}
    a.priceSnapshot("allmodels","m","red",u,attrs)
    let j = newExecutionJournal("rates")
    let receipt = j.emitEvent(jekInferenceCompleted, usage=u, attributes=attrs)
    discard j.emitEvent(jekRunCompleted,usage=u)
    discard j.emitEvent(jekInferenceCompleted,usage=u)
    let fresh = parsePrices(raw.replace("[99,4,8,2]","[99,18,19,3]"))
    check fresh.usageEstimate(j).usd == 540.0/1e6
    check fresh.usageEstimate(j).total == 240
    check fresh.usageEstimate(j).unpriced == 1
    let replayed = eventFromJson(eventToDiagnosticJson(receipt))
    check replayed.attributes["priceDate"].getStr == "2026-02-01"
    check replayed.attributes["estimatedUsd"].getFloat == 540.0/1e6
    check replayed.attributes["servedProvider"].getStr == "red"
    check bundledPrices().date.len == 10

  when NimAgentWithOpenAI:
    test "AllModels uses the actual endpoint, preserves price provenance and excludes keys":
      let a = newAgent(modules = [memory()],offline = true)
      let book = parsePrices("""{"schema":1,"unit":"USD/1M","date":"2026-03-10",
        "aliases":{"red":"red","blue":"blue"},"models":{"allmodels/red":{"m":["allmodels",[0,10,20,null]]},
        "allmodels/blue":{"m":["allmodels",[0,1,2,null]]}}}""")
      a.trackPrices(book)
      let p = newAllModelsProvider("m",apiKey="provider-canary")
      var reply = assistantMsg("visible",usage=TokenUsage(isReported:true,promptTokens:10,completionTokens:5))
      for actual in ["red","blue",""]:
        reply.servedProvider = actual
        let attrs = a.withPriceIdentity(p, reply, nil)
        let ev = a.journal.emitEvent(jekInferenceCompleted, usage=reply.usage, attributes=attrs)
        check attrs{"model"}.getStr == "m"
        check attrs{"servedProvider"}.getStr == actual
        check "provider-canary" notin $eventToJson(ev)
        check attrs{"priceStatus"}.getStr == (if actual.len > 0: "estimated" else: "unknown")
      let estimate = book.usageEstimate(a.journal)
      check estimate.priced == 2 and estimate.unpriced == 1
      check abs(estimate.usd - 0.00022) < 1e-12
      check newOpenAIProvider(model="m",baseUrl="http://127.0.0.1:8080/v1").publicPriceFamily.len == 0

  test "native views read existing receipts without disclosing raw text in metadata mode":
    let a = newAgent(model = newScriptedProvider([assistantMsg("private-response")]),
      modules = [memory()])
    discard waitFor a.runResult("private-question")
    let count = a.journal.events.len
    var page = 0
    let metadata = a.tracePage(page,false).text
    check "private-question" notin metadata
    check "private-question" in a.tracePage(page,true).text
    check "Entrée estimée" in a.contextText()
    check "private-question" notin a.contextText()
    check "indisponible" in a.telemetryText(bundledPrices())
    check a.journal.events.len == count
    a.setLocalPreference("operator.recording","anonymous")
    check "private-question" notin a.tracePage(page,true).text

  test "embedded TUI uses the same typed settings, secure reader, session and agent":
    var captured = ""
    var received = false
    var turns = @["/theme papier","/palette secret","/menu","/secret demo","hello","/quit"]
    var selections = @["0","1","3","0"]
    let input = TuiPort()
    input.write = proc(text:string) = captured.add(text)
    input.clear = proc() = captured = ""
    input.poll = proc():string = ""
    input.ask = proc(label:string,secret:bool,value:var string):bool =
      if secret: value = "secret-canary"
      else:
        if selections.len == 0: return false
        value = selections[0]
        selections.delete(0)
      true
    input.read = proc(label:string, suggestions:Completion):Future[TerminalLine] {.async.} =
      check "/menu" in suggestions("/men")
      check "/theme indigo" in suggestions("/theme i")
      check "/palette " in suggestions("/pal")
      if turns.len == 0: return (false,"")
      let line = turns[0]
      turns.delete(0)
      return (true,line)
    let secret = operatorModule(proc():ModuleInstance =
      result.commands = @[declareSecureControl("secret","Local secret",@["demo"],
        proc(a:Agent,name,value:string):bool =
          received = value == "secret-canary"
          received)])
    proc run(a: Agent): Future[void] {.async.} =
      await a.embeddedTerminal()(a,input)
    let p = newScriptedProvider([assistantMsg("same-session")])
    let a = newAgent(model = p,modules = [localWindowInterface(true,dlSimple,run),
      tui(stream=false),memory(),secret])
    let session = a.session
    check a.start() == 0
    check p.calls == 1 and a.session == session and a.session.entries.len == 2
    check a.detailLevel == dlExpert
    check "Aucun réglage" in captured and "Thème · papier" in captured
    check "\e" notin captured
    check received and "secret-canary" notin captured
    check "same-session" in captured
    for ev in a.journal.events:
      check "secret-canary" notin $eventToJson(ev)

suite "declarative local panels":
  test "validate structure before the first window or terminal read":
    expect ValueError: discard tui(tabs = [])
    expect ValueError: discard tab(" ", [text("a")])
    expect ValueError: discard tab("A", [])
    expect ValueError: discard tab("A", [Widget()])
    expect ValueError: discard tui(tabs = [context("A"), traces(title = "a")])
    expect ValueError: discard tui(tabs = [terminal("A"), terminal("B")])
    expect ValueError: discard tui(tabs = [telemetry("A"), telemetry("B")])
    expect ValueError: discard terminal().withWidgets([text("unsafe input owner")])
    expect ValueError: discard meter("Invalid", proc(a: Agent): int = 0, 0)
    expect ValueError: discard tab("A\nB", [text("a")])

  test "shared layout, separate sessions, filtered controls and stale action refusal":
    let secret = operatorModule(proc(): ModuleInstance =
      result.commands = @[declareSecureControl("secret", "Secret", @["demo"],
        proc(a: Agent, name, value: string): bool = true)])
    let custom = tab("Mission", [
      widget("Summary", [text("safe\e[2J"), widget("Name", proc(a: Agent): string = a.name)]),
      meter("Steps", proc(a: Agent): int = a.config.maxSteps, 10),
      button("Expert", "level", "expert"),
      button("Recent", "recent", "2"),
      button("Secret", "secret"), button("Missing", "missing"),
      settingEditor("steps")])
    let ui = panelLayout([custom, settings(), context(), traces(full = true)], indigo)
    let modules = [memory(5), lifecycle(7), tui(tabs = ui.tabs), secret]
    let a = newAgent(name = "First", modules = modules, offline = true)
    let b = newAgent(name = "Second", modules = modules, offline = true)
    let view = ui.openPanels(a, cmInteractive)
    let other = ui.openPanels(b, cmInteractive)
    let before = a.journal.events.len
    let simple = view.frame()
    check "Summary" in simple.body and "First" in simple.body and "7 / 10" in simple.body and "\e" notin simple.body
    check "Second" in other.frame().body
    check a.journal.events.len == before
    check simple.actions.len == 2 and simple.actions[0].label == "Expert"
    check a.localPreference("appearance.theme") == "indigo"
    discard waitFor simple.actions[0].invoke("")
    check a.detailLevel == dlExpert and b.detailLevel == dlSimple
    let expert = view.frame()
    check expert.actions.len == 3 and expert.actions[1].label == "Recent"
    discard waitFor expert.actions[2].invoke("3")
    check a.config.maxSteps == 3 and b.config.maxSteps == 7
    check "3 / 10" in view.frame().body
    expect ValueError: discard waitFor expert.actions[2].invoke("8")
    a.change("level", "simple")
    expect ValueError: discard waitFor expert.actions[1].invoke("")
    check a.config.contextBudget.preferredRecentTurns == 5
    check a.journal.events.len > before
    expect ValueError: discard ui.openPanels(a, cmGraphical)
    expect ValueError: discard ui.openPanels(a, cmRemote)
    a.setLocalPreference("operator.recording", "anonymous")
    view.index = 3
    check "Mode anonyme" in view.frame().body
    let fixed = newAgent(modules = [tui(tabs = ui.tabs, settings = false)], offline = true)
    check ui.openPanels(fixed, cmInteractive).frame().actions.len == 0

  test "TUI switches pages without sending navigation to the model, including from terminal":
    let model = newScriptedProvider([assistantMsg("panel-answer"), assistantMsg("terminal-answer")])
    let layout = [conversation(), terminal(stream = false), telemetry(pricePath = ""),
      context(), traces(), providers(), settings()]
    var lines = @["/unknown", "hello", "/next", "hello again", "/tab 3", "/next", "/tab 7",
                  "/do 1", "/theme papier", "/tab Conversation", "/quit"]
    var captured = ""
    let port = TuiPort()
    port.write = proc(body: string) = captured.add(body)
    port.clear = proc() = discard
    port.poll = proc(): string = ""
    port.ask = proc(prompt: string, secret: bool, value: var string): bool =
      check not secret
      value = "expert"
      true
    port.read = proc(label: string, suggestions: Completion): Future[TerminalLine] {.async.} =
      if lines.len == 0: return (false, "")
      let line = lines[0]
      lines.delete(0)
      return (true, line)
    proc run(a: Agent): Future[void] {.async.} = await a.embeddedTerminal()(a, port)
    let a = newAgent(model = model, modules = [
      localWindowInterface(true, dlSimple, run), tui(tabs = layout, theme = dune)])
    check a.priceSnapshot != nil
    check a.start() == 0
    check lines.len == 0 and model.calls == 2 and a.session.entries.len == 4
    check a.detailLevel == dlExpert and a.localPreference("appearance.theme") == "papier"
    check "JETONS" in captured and "Entrée estimée" in captured
    check "panel-answer" in captured and "terminal-answer" in captured and "\e" notin captured
    check "priceStatus" in $a.journal.events.mapIt(it.attributes)
    for ev in a.journal.events: check "/tab 3" notin $eventToJson(ev)

  when NimAgentWithOllama:
    test "provider panel respects locking and records the model change":
      let source = ollama("alpha")
      source.lockProvider = true
      let ui = panelLayout([providers()], dune)
      let a = newAgent(model = source, modules = [tui(tabs = ui.tabs)])
      let view = ui.openPanels(a, cmInteractive)
      let edit = view.frame().actions[0]
      discard waitFor edit.invoke("beta")
      check a.provider.resolvedModel() == "beta"
      check "beta" in view.frame().body
      check a.journal.events.anyIt(it.kind == jekConfigUpdated and it.attributes{"fromModel"}.getStr == "alpha")
      a.provider.lockModel = true
      check view.frame().actions.len == 0
      expect ValueError: discard waitFor edit.invoke("gamma")
      check a.provider.resolvedModel() == "beta"
