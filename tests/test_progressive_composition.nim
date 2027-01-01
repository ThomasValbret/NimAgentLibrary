## Public API and existing runtime. No external model or terminal is needed here.
import std/[json, os, sequtils, strutils, tempfiles, unittest]
import nimagent
import "nimagent/interface/terminal"
import nimagent/controls/declarations
import nimagent/mission_trace
import nimagent/testing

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
