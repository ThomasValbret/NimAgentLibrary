## Model-free constructor and scope qualification.
import std/[unittest, os, tempfiles, json, options, strutils, tables, sequtils]
import nimagent
import nimagent/compat/constructors
import nimagent/recipes
import nimagent/workspace/change_watch
import nimagent/utils/platform
import nimagent/utils/digest

type RecipeFixture = ref object of LLMProvider
type FrontierFixture = ref object of LLMProvider
  calls: int
  receivedCap: int
method resolvedModel(p: FrontierFixture): string = "fixture-frontier"
method modelSelectionId(p: FrontierFixture): string = "fixture-endpoint:model"
method sameModelSelection(p: FrontierFixture, candidate: LLMProvider): bool =
  candidate of FrontierFixture and candidate.modelSelectionId() == p.modelSelectionId()
method copyWithModel(p: FrontierFixture, model: string): LLMProvider =
  if model != p.resolvedModel(): raise newException(ValueError, "wrong fixture model")
  FrontierFixture(options: snapshotGenerationOptions(p.options))
method knownContextTokens(p: FrontierFixture): int = 8192
method generate(p: FrontierFixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  p.receivedCap = requestOptions.maxTokens.get()
  return assistantMsg("fixture reply")

type FeedbackFixture = ref object of LLMProvider
  calls: int
method resolvedModel(p: FeedbackFixture): string = "fixture-feedback"
method knownContextTokens(p: FeedbackFixture): int = 32768
method generate(p: FeedbackFixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  if p.calls == 1:
    return assistantMsg("", @[ToolCall(id:"feedback-search",name:"searchDiscovery",
      arguments: """{"mode":"symbol","query":"calibrateTurbine"}""")])
  return assistantMsg("Done")

type CycleFixture = ref object of LLMProvider
  calls: int
  sections: seq[string]
  active: Agent
  features: seq[JsonNode]
  silenceRead, silenceInitial, silenceSearch: bool
method resolvedModel(p: CycleFixture): string = "fixture-cycle"
method knownContextTokens(p: CycleFixture): int = 32768
method generate(p: CycleFixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  var count = 0
  for msg in messages:
    let first = msg.content.find("[HOST CATALOGUE")
    let last = msg.content.find("[END HOST CATALOGUE]")
    if first >= 0:
      doAssert last > first
      inc count
      p.sections.add(msg.content[first..<last])
  let initialSilent = p.silenceInitial and p.calls in [0,4]
  let searchSilent = p.silenceSearch and p.calls == 1
  if initialSilent or searchSilent or (p.silenceRead and p.calls == 2):
    doAssert count == 0
    p.sections.add("")
    let manifest = p.active.lastContextManifest.get
    doAssert manifest.catalogueRows.len == 0
    doAssert manifest.catalogueLayout["status"].getStr == "stage_suppressed"
    doAssert manifest.catalogueLayout["suppressedStages"][0].getStr ==
      (if initialSilent: "explore" elif searchSilent: "after_search" else: "after_read")
    doAssert manifest.catalogueLayout["sectionEstimatedTokens"].getInt == 0
    var readSeen = false
    for msg in messages:
      if msg.role == Role.Tool and msg.toolName == "read_context_fragment":
        readSeen = true
    if not initialSilent and not searchSilent: doAssert readSeen
    if searchSilent:
      doAssert messages.anyIt(it.role == Role.Tool and it.toolName == "searchDiscovery")
    p.features.add(newJNull())
  else:
    doAssert count == 1
    if p.active != nil:
      let manifest = p.active.lastContextManifest.get
      p.features.add(manifest.catalogueRows[0]["forecast_features"])
  inc p.calls
  case p.calls
  of 1:
    return assistantMsg("", @[ToolCall(id:"cycle-search",name:"searchDiscovery",
      arguments: """{"mode":"symbol","query":"calibrateTurbine"}""")])
  of 2:
    var handle = ""
    for msg in messages:
      if msg.role == Role.Tool and msg.toolName == "searchDiscovery":
        let hit = parseJson(msg.content)["hits"][0]
        handle = hit["readRef"].getStr
    doAssert handle.len > 0
    return assistantMsg("", @[ToolCall(id:"cycle-read",name:"read_context_fragment",
      arguments: $(%*{"fragmentId":handle,"startLine":1,"maxLines":1}))])
  of 3:
    return assistantMsg("", @[ToolCall(id:"cycle-refusal",name:"read_context_fragment",
      arguments: """{"fragmentId":"not-used","startLine":0,"maxLines":"invalid"}""")])
  else: return assistantMsg("Done")

type SearchSequence = ref object of LLMProvider
  calls: int
  visible: seq[bool]
method resolvedModel(p: SearchSequence): string = "fixture-search-sequence"
method knownContextTokens(p: SearchSequence): int = 32768
method generate(p: SearchSequence, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  p.visible.add(messages.anyIt("[HOST CATALOGUE" in it.content))
  inc p.calls
  if p.calls in [7,9]: return assistantMsg("Done")
  let search = ToolCall(id:"locate-" & $p.calls,name:"searchDiscovery",
    arguments: """{"mode":"symbol","query":"calibrateTurbine"}""")
  if p.calls == 2:
    let response = messages.filterIt(it.role == Role.Tool and it.toolName == "searchDiscovery")[0]
    let handle = parseJson(response.content)["hits"][0]["readRef"].getStr
    let read = ToolCall(id:"read",name:"read_context_fragment",
      arguments: $(%*{"fragmentId":handle,"startLine":1,"maxLines":1}))
    return assistantMsg("", @[read,search])
  if p.calls == 5:
    return assistantMsg("", @[ToolCall(id:"bad",name:"searchDiscovery",arguments:"{}")])
  return assistantMsg("", @[search])

type StrategyFixture = ref object of LLMProvider
  active: Agent
  goalId: string
  features: seq[JsonNode]
method resolvedModel(p: StrategyFixture): string = "fixture-strategy"
method knownContextTokens(p: StrategyFixture): int = 32768
method generate(p: StrategyFixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  p.features.add(p.active.lastContextManifest.get.catalogueRows[0]["forecast_features"])
  if p.features.len == 1:
    return assistantMsg("",@[ToolCall(id:"revise-objective",name:ReviseStrategyToolName,
      arguments: $(%*{"goalId":p.goalId,"planSummary":"Try clamp verification",
        "nextAction":"verifyClamp"}))])
  return assistantMsg("Done")

suite "Generic assistants and role composition":
  test "built-in role YAML config uses the generic constructor, without permissions":
    let cfg = roleConfig(role = coder)
    let a = newAgent(offline = true, config = cfg)
    check a.controlRole("show").startsWith("coder ")
    check a.config.maxSteps == 24
    check a.config.maxProviderSends == 80
    check not a.tools.hasTool("workEdit")
    check not a.tools.hasTool("scopeReadFile")
    check defaultConfig().maxSteps == 10
    expect ValueError: discard roleConfigFromYaml("id: \"coder\"\npermissions: all")
    expect ValueError: discard roleConfigFromYaml("id: \"coder\"\nid: \"researcher\"")
  test "bounded and explicit, with no automatic provider or tools":
    let p = RecipeFixture(options: defaultGenerationOptions())
    let a = newAssistant(p)
    check a.provider == p
    check a.config.maxSteps == 12
    check a.config.maxProviderSends == 40
    check a.config.maxProviderPosts == 80
    check not a.tools.hasTool("workEdit")
    check not a.tools.hasTool("scopeReadFile")
    expect ValueError: discard newAssistant(nil)
    expect ValueError: discard newAssistant(p, tools = [Tool(name: "implicit")])
    expect ValueError: discard assistantConfig(maxPosts = 0)
    let offline = newOfflineAssistant()
    check offline.offline and offline.provider == nil
  when NimAgentPlatformLinux:
    test "read-only project recipe installs discovery without a model":
      let root = createTempDir("nimagent-recipe-", "")
      defer: removeDir(root)
      writeFile(root / "module.nim", "proc hello*() = discard\n")
      let cfg = roleConfig(RoleProfile(id: "researcher", instructions: "Inspect the project."),
        config = assistantConfig(), modules = [workspaceModule(root)])
      let a = newOfflineAssistant(config = cfg)
      check a.controlRole("show").startsWith("researcher ")
      expect ValueError: discard a.controlRole("select", "coder")
      check a.offline
      check a.tools.hasTool("scopeReadFile")
      check a.tools.hasTool("searchDiscovery")
      check a.tools.hasTool("searchRelevantPassages")
      check not a.tools.hasTool("scopeEditFile")
      check not a.tools.hasTool("scopeCreateFile")
      check not a.tools.hasTool("workCommand")
      check a.hasContributors
      # Real external writes, no model or manual prepare between the calls.
      proc lookup(query: string): JsonNode =
        let reply = waitFor a.dispatchToolCall(ToolCall(id: query,
          name: "searchDiscovery", arguments: $(%*{"mode": "symbol", "query": query})),
          "inspect", a.journal.newRunId())
        parseJson(reply.rawOutput)
      let found = lookup("hello")["hits"]
      check found.len == 1
      let searchHandle = found[0]["readRef"].getStr
      check searchHandle.startsWith(CatalogueReferencePrefix)
      proc catalogueHandle(): string =
        var request = contextRequest(newAutonomousContextStore(), "project", 8192)
        a.collectContributions(request)
        request.conversation = BuiltContext(messages: @[userMsg("Inspect project")])
        let projected = prepareContext(request, session = a.session)
        doAssert projected.ok and projected.manifest.catalogueLayout["admittedReports"].getInt == 1
        doAssert projected.manifest.catalogueLayout["effectivePlacement"].getStr == "before_history"
        for line in projected.messages[1].content.splitLines:
          if line.startsWith("ref="): return parseJson(line[4 .. ^1]).getStr
      proc readHandle(handle: string): JsonNode =
        let reply = waitFor a.dispatchToolCall(ToolCall(id: a.journal.newRunId(),
          name: "read_context_fragment", arguments: $(%*{"fragmentId": handle,
          "startLine": 1, "maxLines": 1})), "inspect", a.journal.newRunId())
        parseJson(reply.rawOutput)
      # Discovery-only navigation works before a catalogue is ever admitted.
      check "proc hello" in readHandle(searchHandle)["content"].getStr
      let relative = waitFor a.dispatchToolCall(ToolCall(id: "relative",
        name: "scopeReadFile", arguments: $(%*{"path":"module.nim"})),
        "inspect", a.journal.newRunId())
      check relative.state == asDenied
      check relative.errorKind == ekValidation and not relative.denial.denied
      check a.journal.events[^1].attributes["denialStage"].getStr == "argument_contract"
      check projectDiagnosticAttributes(a.journal.events[^1].attributes)["contractCategories"] == %*["path_representation"]
      let wrongRef = waitFor a.dispatchToolCall(ToolCall(id: "ref-not-path",
        name: "scopeReadFile", arguments: $(%*{"path":searchHandle})),
        "inspect", a.journal.newRunId())
      check wrongRef.state == asDenied and wrongRef.errorKind == ekValidation
      for bad in ["../module.nim", ".git/config", "/etc/passwd"]:
        let denied = waitFor a.dispatchToolCall(ToolCall(id: a.journal.newRunId(),
          name: "scopeReadFile", arguments: $(%*{"path":bad})), "inspect", a.journal.newRunId())
        check denied.state == asDenied and denied.errorKind == ekSecurity
        check denied.denial.denied
      let proper = waitFor a.dispatchToolCall(ToolCall(id: "absolute",
        name: "scopeReadFile", arguments: $(%*{"path":root / "module.nim"})),
        "inspect", a.journal.newRunId())
      check proper.state == asCompleted
      check "proc hello" in proper.rawOutput
      check not projectDiagnosticAttributes(%*{"denialStage": "private text"}).hasKey("denialStage")
      let pathHit = waitFor a.dispatchToolCall(ToolCall(id: "path-only",
        name: "searchDiscovery", arguments: $(%*{"mode":"path","query":"module.nim"})),
        "inspect", a.journal.newRunId())
      let pathHits = parseJson(pathHit.rawOutput)["hits"]
      check pathHits.len == 1
      check not pathHits[0].hasKey("readRef")
      let literal = waitFor a.dispatchToolCall(ToolCall(id: "literal",
        name: "searchDiscovery", arguments: $(%*{"mode":"contentLiteral","query":"discard"})),
        "inspect", a.journal.newRunId())
      check parseJson(literal.rawOutput)["hits"][0]["readRef"].getStr == searchHandle
      when NimAgentWithSecurity:
        let originalPaths = a.validator.forbiddenPaths
        a.validator.forbiddenPaths = originalPaths & @[root]
        let blocked = waitFor a.dispatchToolCall(ToolCall(id: "blocked",
          name: "scopeReadFile", arguments: $(%*{"path":root / "module.nim"})),
          "inspect", a.journal.newRunId())
        check blocked.state == asDenied
        check a.journal.events[^1].attributes["denialStage"].getStr == "technical_validator"
        a.validator.forbiddenPaths = originalPaths
      let oldHandle = catalogueHandle()
      check oldHandle == searchHandle
      check oldHandle.startsWith(CatalogueReferencePrefix)
      check catalogueHandle() == oldHandle
      check "proc hello" in readHandle(oldHandle)["content"].getStr
      writeFile(root / "module.nim", "proc world*() = discard\n")
      let changed = lookup("world")["hits"]
      check changed.len == 1
      let changedHandle = changed[0]["readRef"].getStr
      check lookup("hello")["hits"].len == 0
      let newHandle = catalogueHandle()
      check newHandle != oldHandle and newHandle.startsWith(CatalogueReferencePrefix)
      check newHandle == changedHandle
      check not readHandle(oldHandle)["ok"].getBool
      check "proc world" in readHandle(newHandle)["content"].getStr
      writeFile(root / "new.nim", "proc additional*() = discard\n")
      check lookup("additional")["hits"].len == 1
      removeFile(root / "new.nim")
      check lookup("additional")["hits"].len == 0
      expect ValueError:
        discard newOfflineAssistant(config = roleConfig(RoleProfile(id: "reader"),
          modules = [workspaceModule("")]))
      expect ValueError: discard workModule(root, @[])
      let namedCoder = newOfflineAssistant(config = roleConfig(RoleProfile(id: "coder")))
      check not namedCoder.tools.hasTool("workEdit")
      check not namedCoder.tools.hasTool("scopeReadFile")

  when NimAgentPlatformLinux:
    test "lexical forecast ranks authorized files before the catalogue cap":
      let root = createTempDir("nimagent-code-catalogue-pressure-", "")
      defer: removeDir(root)
      for i in 0..<72:
        writeFile(root / ("a" & align($i,2,'0') & ".nim"),"proc ordinaryDispatch*() = discard\n")
      writeFile(root / "zz_turbine.nim","proc calibrateTurbine*() = discard\n")
      proc report(mode: CatalogueRankingMode): ContextManifest =
        let cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
          config=assistantConfig(),modules=[workspaceModule(root,
            catalogueRanking=CatalogueRanking(mode:mode))])
        let a = newOfflineAssistant(config=cfg)
        discard a.session.appendMessage(userMsg("locate calibrateTurbine"))
        var req = contextRequest(newAutonomousContextStore(),"locate calibrateTurbine",16384)
        a.collectContributions(req)
        req.conversation = BuiltContext(messages: @[userMsg("locate calibrateTurbine")])
        let projection = prepareContext(req,session=a.session)
        doAssert projection.ok
        projection.manifest
      let stable = report(crmStable)
      let lexical = report(crmLexical)
      check stable.catalogueRows.len > 0 and lexical.catalogueRows.len > 0
      check lexical.catalogueRows[0]["forecast_features"]["baseline_rank"].getInt == 73
      check lexical.catalogueRows[0]["forecast_features"]["overlap"].getInt == 2
      check lexical.catalogueRows[0]["forecast_features"]["mode"].getStr == "lexical"
      for row in stable.catalogueRows:
        check row["forecast_features"]["baseline_rank"].getInt != 73

  when NimAgentPlatformLinux:
    test "coverage ranks distinct code targets through the ordinary workspace module":
      let root = createTempDir("nimagent-code-catalogue-coverage-", "")
      defer: removeDir(root)
      writeFile(root / "a.nim","proc calibrate*() = discard\n")
      writeFile(root / "b.nim","proc calibrate*() = discard\n")
      writeFile(root / "z.nim","proc turbine*() = discard\n")
      proc project(mode: CatalogueRankingMode): ContextManifest =
        let mission = "calibrate turbine"
        let cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
          config=assistantConfig(),modules=[workspaceModule(root,
            catalogueRanking=CatalogueRanking(mode:mode))])
        let a = newOfflineAssistant(config=cfg)
        discard a.session.appendMessage(userMsg(mission))
        var req = contextRequest(newAutonomousContextStore(),mission,16384)
        a.collectContributions(req)
        req.conversation = BuiltContext(messages: @[userMsg(mission)])
        let projection = prepareContext(req,session=a.session)
        doAssert projection.ok
        projection.manifest
      let baseline = project(crmObjectiveAdaptive)
      let covered = project(crmCoverage)
      require baseline.catalogueRows.len == 3 and covered.catalogueRows.len == 3
      check baseline.catalogueRows[0]["path_sha256"].getStr == sha256Hex("a.nim")
      check covered.catalogueRows[0]["path_sha256"].getStr == sha256Hex("z.nim")
      check covered.catalogueRows[1]["path_sha256"].getStr == sha256Hex("a.nim")
      check covered.catalogueRows[0]["forecast_features"]["coverage_mission_terms"].getInt == 1

  when NimAgentPlatformLinux:
    test "reactive catalogue prioritizes a late declaration inside a busy file":
      let root = createTempDir("nimagent-reactive-symbols-", "")
      defer: removeDir(root)
      var source = ""
      for i in 0..<32:
        source.add("proc ordinary" & align($i,2,'0') & "*() = discard\n")
      source.add("proc zTurbineCalibration*() = discard\n")
      writeFile(root / "busy.nim",source)
      proc project(mode: CatalogueRankingMode): ContextManifest =
        let mission = "locate turbine calibration"
        let cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
          config=assistantConfig(),modules=[workspaceModule(root,
            catalogueRanking=CatalogueRanking(mode:mode))])
        let a = newOfflineAssistant(config=cfg)
        discard a.session.appendMessage(userMsg(mission))
        var req = contextRequest(newAutonomousContextStore(),mission,16384)
        a.collectContributions(req)
        req.conversation = BuiltContext(messages: @[userMsg(mission)])
        let projection = prepareContext(req,session=a.session)
        doAssert projection.ok
        projection.manifest
      let stable = project(crmStable)
      let reactive = project(crmReactive)
      check stable.catalogueRows.len > 0
      check reactive.catalogueRows.len > 0
      check reactive.catalogueRows[0]["start_line"].getInt == 33
      check stable.catalogueRows[0]["start_line"].getInt == 1
      for row in stable.catalogueRows:
        check row["start_line"].getInt != 33
      check reactive.catalogueRows[0]["forecast_features"]["mode"].getStr == "reactive"

  when NimAgentPlatformLinux:
    test "progressive ranking finds a late symbol beyond a file's feature prefix":
      let root = createTempDir("nimagent-inventory-symbols-", "")
      defer: removeDir(root)
      writeFile(root / "a_noise.nim","proc unrelated*() = discard\n")
      var source = ""
      for i in 0..<80:
        source.add("proc ordinary" & align($i,2,'0') & repeat("LongDeclarationName",4) & "*() = discard\n")
      source.add("proc zCalibrateTurbine*() = discard\n")
      writeFile(root / "z_busy.nim",source)
      proc project(mode: CatalogueRankingMode): ContextManifest =
        let mission = "locate calibrate turbine"
        let cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
          config=assistantConfig(),modules=[workspaceModule(root,
            catalogueRanking=CatalogueRanking(mode:mode))])
        let a = newOfflineAssistant(config=cfg)
        discard a.session.appendMessage(userMsg(mission))
        var req = contextRequest(newAutonomousContextStore(),mission,16384)
        a.collectContributions(req)
        req.conversation = BuiltContext(messages: @[userMsg(mission)])
        let projection = prepareContext(req,session=a.session)
        doAssert projection.ok
        projection.manifest
      let reactive = project(crmReactive)
      let advanced = project(crmProgressive)
      require reactive.catalogueRows.len > 0 and advanced.catalogueRows.len > 0
      check reactive.catalogueRows[0]["forecast_features"]["baseline_rank"].getInt == 1
      let row = advanced.catalogueRows[0]
      check row["forecast_features"]["baseline_rank"].getInt == 2
      check row["forecast_features"]["mission_overlap"].getInt == 0
      check row["forecast_features"]["inventory_mission_overlap"].getInt == 2
      check row["start_line"].getInt == 81
      check row["declaration_features"]["baseline_rank"].getInt == 81
      check row["declaration_features"]["mission_overlap"].getInt == 2
      check "CalibrateTurbine" notin $row["declaration_features"]

  when NimAgentPlatformLinux:
    test "relational catalogue selects signature neighbors without extra reads or history":
      let root = createTempDir("nimagent-relational-projection-", "")
      defer: removeDir(root)
      for i in 0..<24:
        writeFile(root / ("noise" & align($i,2,'0') & ".nim"),"proc ordinary" & $i & "*() = discard\n")
      writeFile(root / "zz_sensor.nim","type SensorReading* = object\n  value*: int\n")
      writeFile(root / "zz_anchor.nim","import zz_sensor\nproc calibrateTurbine*(value: SensorReading): int = value.value\n")
      writeFile(root / "zz_unrelated.nim","proc unrelated*(): int = 0\n")
      writeFile(root / "zz_comment.nim","proc unrelatedDocument*(): int = 0\n  ## calibrateTurbine is mentioned in docs\n")
      writeFile(root / "test_contract.nim","proc checkCalibrateTurbine*(): bool = true\nproc checkCalibrateTurbineExtra*(): bool = false\n")
      proc project(mode: CatalogueRankingMode): ContextManifest =
        let mission = "locate calibrate turbine"
        let cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
          config=assistantConfig(),modules=[workspaceModule(root,
            catalogueRanking=CatalogueRanking(mode:mode))])
        let a = newOfflineAssistant(config=cfg)
        discard a.session.appendMessage(userMsg(mission))
        var req = contextRequest(newAutonomousContextStore(),mission,16384)
        a.collectContributions(req)
        req.conversation = BuiltContext(messages: @[userMsg(mission)])
        let projection = prepareContext(req,session=a.session)
        doAssert projection.ok
        projection.manifest
      proc count(m: ContextManifest, path, key: string): int =
        for row in m.catalogueRows:
          if row["path_sha256"].getStr == sha256Hex(path):
            result = max(result,row{"declaration_features"}{key}.getInt)
      let baseline = project(crmObjectiveAdaptive)
      let relational = project(crmRelational)
      check count(baseline,"zz_sensor.nim","signature_relations") == 0
      check count(relational,"zz_sensor.nim","signature_relations") == 1
      check count(relational,"test_contract.nim","verification_relations") == 1
      check count(relational,"zz_comment.nim","signature_relations") == 0
      check count(relational,"zz_unrelated.nim","signature_relations") == 0
      for row in relational.catalogueRows:
        if row["path_sha256"].getStr == sha256Hex("test_contract.nim") and row["start_line"].getInt == 2:
          check row["declaration_features"]["verification_relations"].getInt == 0
      # An ambiguous type name must not create a signature edge. Rebuilding
      # from the new authorized edition must not retain old associations.
      writeFile(root / "zz_duplicate.nim","type SensorReading* = object\n  other*: int\n")
      check count(project(crmRelational),"zz_sensor.nim","signature_relations") == 0
      removeFile(root / "zz_duplicate.nim")
      writeFile(root / "zz_anchor.nim","proc calibrateTurbine*(value: int): int = value\n")
      check count(project(crmRelational),"zz_sensor.nim","signature_relations") == 0

  when NimAgentPlatformLinux:
    test "real search feedback changes only the opt-in ranking at the next inference":
      let root = createTempDir("nimagent-reactive-pressure-", "")
      defer: removeDir(root)
      for i in 0..<72:
        writeFile(root / ("a" & align($i,2,'0') & ".nim"),"proc ordinaryDispatch*() = discard\n")
      writeFile(root / "zz_turbine.nim","proc calibrateTurbine*() = discard\n")
      proc observe(mode: CatalogueRankingMode): ContextManifest =
        let p = FeedbackFixture(options: defaultGenerationOptions())
        let cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
          config=assistantConfig(),modules=[workspaceModule(root,
            catalogueRanking=CatalogueRanking(mode:mode))])
        let a = newAgent(provider=p, config=cfg)
        let res = a.runSync("Inspect the project")
        doAssert res.status == rsCompleted
        doAssert p.calls == 2
        a.lastContextManifest.get
      let lexical = observe(crmLexical)
      let reactive = observe(crmReactive)
      check reactive.catalogueRows.len > 0
      let data = reactive.catalogueRows[0]["forecast_features"]
      check data["baseline_rank"].getInt == 73
      check data["search_rank"].getInt == 1
      check data["phase"].getStr == "after_search"
      check data["mode"].getStr == "reactive"
      for row in lexical.catalogueRows:
        check row["forecast_features"]["baseline_rank"].getInt != 73

  when NimAgentPlatformLinux:
    test "cycle projection adapts search, read and recovery without storing catalogue turns":
      let root = createTempDir("nimagent-cycle-projection-", "")
      defer: removeDir(root)
      for i in 0..<24:
        writeFile(root / ("a" & align($i,2,'0') & ".nim"),"proc ordinaryDispatch*() = discard\n")
      writeFile(root / "zz_turbine.nim","proc calibrateTurbine*() = discard\n")
      for placement in [catBeforeHistory,catBeforeLatestUser]:
        let p = CycleFixture(options: defaultGenerationOptions())
        var cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
          config=assistantConfig(),modules=[workspaceModule(root,
            catalogueRanking=CatalogueRanking(mode:crmCycle))])
        cfg.contextBudget.cataloguePlacement = placement
        let a = newAgent(provider=p, config=cfg)
        check a.runSync("Inspect turbine calibration").status == rsCompleted
        require p.sections.len == 4
        proc rows(section: string): int = section.count("\n- ")
        check rows(p.sections[0]) == 16
        check rows(p.sections[1]) == 8
        check rows(p.sections[2]) == 6
        check rows(p.sections[3]) == 16
        let mf = a.lastContextManifest.get
        check mf.catalogueLayout["effectivePlacement"].getStr == $placement
        check mf.catalogueRows[0]["forecast_features"]["cycle_stage"].getStr == "recovery"
        check a.runSync("New mission: inspect turbine").status == rsCompleted
        check p.sections.len == 5
        check rows(p.sections[4]) == 16
        let final = a.lastContextManifest.get
        check final.catalogueLayout["effectivePlacement"].getStr == $placement
        check final.catalogueRows[0]["forecast_features"]["cycle_stage"].getStr == "explore"
        for entry in a.session.entries:
          check "[HOST CATALOGUE" notin entry.message.content

  when NimAgentPlatformLinux:
    test "objective projection follows completed search and read, then forgets refused and previous-run objectives":
      let root = createTempDir("nimagent-objective-projection-", "")
      defer: removeDir(root)
      writeFile(root / "test_dispatch.nim","proc checkDispatch*(): bool = true\n")
      writeFile(root / "zz_turbine.nim","proc calibrateTurbine*(value: int): int = value\n")
      for i in 0..<18:
        writeFile(root / ("noise" & $i & ".nim"),"proc ordinaryDispatch*() = discard\n")
      for mode in [crmObjective,crmObjectiveAdaptive,crmRelational,crmCoverage,crmHandoff]:
        let p = CycleFixture(options: defaultGenerationOptions())
        var cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
          config=assistantConfig(),modules=[workspaceModule(root,
            catalogueRanking=CatalogueRanking(mode:mode))])
        cfg.contextBudget.cataloguePlacement = catBeforeHistory
        let a = newAgent(provider=p, config=cfg)
        p.active = a
        check a.runSync("Inspect dispatch system").status == rsCompleted
        require p.sections.len == 4 and p.features.len == 4
        check p.features[0]["objective_origin"].getStr == "none"
        check p.features[1]["objective_origin"].getStr == "search"
        check p.features[1]["objective_overlap"].getInt > 0
        check p.features[2]["objective_origin"].getStr == "read"
        check p.features[2]["objective_focused"].getBool
        if mode in {crmObjectiveAdaptive,crmRelational,crmCoverage,crmHandoff}:
          check "signature=" in p.sections[2]
        else:
          check "signature=" notin p.sections[2]
        if mode == crmHandoff:
          check p.sections[2].count("\n- ") <= 3
          check p.sections[3].count("\n- ") > p.sections[2].count("\n- ")
        check p.features[3]["objective_origin"].getStr == "none"
        check p.features[3]["cycle_stage"].getStr == "recovery"
        check a.runSync("New mission: ordinary dispatch").status == rsCompleted
        check p.features[4]["objective_origin"].getStr == "none"
        check a.lastContextManifest.get.catalogueLayout["effectivePlacement"].getStr == "before_history"
        for entry in a.session.entries:
          check "[HOST CATALOGUE" notin entry.message.content
        p.active = nil

  when NimAgentPlatformLinux:
    test "a mixed decision, refusal and new mission each reset the search streak":
      let root = createTempDir("nimagent-search-handoff-", "")
      defer: removeDir(root)
      writeFile(root / "turbine.nim","proc calibrateTurbine*(value: int): int = value\n")
      let p = SearchSequence(options:defaultGenerationOptions())
      let cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
        config=assistantConfig(), modules=[workspaceModule(root,
          catalogueRanking=CatalogueRanking(mode:crmSearchHandoff))])
      let a = newAgent(provider=p, config=cfg)
      check a.runSync("Inspect turbine calibration").status == rsCompleted
      # Search, mixed, search, search, denied search, search, done.
      # Only the handoff and recovery views can appear.
      check p.visible == @[false,false,false,false,true,true,false]
      check a.runSync("Inspect turbine again").status == rsCompleted
      check p.visible[7..^1] == @[false,false]
      for entry in a.session.entries:
        check "[HOST CATALOGUE" notin entry.message.content

  when NimAgentPlatformLinux:
    test "stage-silent catalogue is truly absent after a read and resumes at fixed placement":
      let root = createTempDir("nimagent-stage-silent-", "")
      defer: removeDir(root)
      writeFile(root / "zz_turbine.nim","proc calibrateTurbine*(value: int): int = value\n")
      for i in 0..<18:
        writeFile(root / ("noise" & $i & ".nim"),"proc ordinaryDispatch*() = discard\n")
      for ranking in [CatalogueRanking(mode:crmActionSilent), CatalogueRanking(mode:crmSearchGated),
                      CatalogueRanking(mode:crmRecoveryOnly),
                      CatalogueRanking(mode:crmCoverage, silentStages:ActionSilentStages)]:
        for placement in [catBeforeHistory,catBeforeLatestUser]:
          let p = CycleFixture(options: defaultGenerationOptions(), silenceRead:true,
            silenceInitial:ranking.mode in {crmSearchGated,crmRecoveryOnly},
            silenceSearch:ranking.mode == crmRecoveryOnly)
          var cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
            config=assistantConfig(),modules=[workspaceModule(root,catalogueRanking=ranking)])
          cfg.contextBudget.cataloguePlacement = placement
          let a = newAgent(provider=p, config=cfg)
          p.active = a
          check a.runSync("Inspect turbine calibration").status == rsCompleted
          require p.sections.len == 4 and p.features.len == 4
          if p.silenceInitial:
            check p.sections[0].len == 0
            check p.features[0].kind == JNull
            if p.silenceSearch:
              check p.sections[1].len == 0
              check p.features[1].kind == JNull
            else:
              check p.features[1]["cycle_stage"].getStr == "after_search"
          check p.sections[2].len == 0
          check p.features[2].kind == JNull
          check p.features[3]["cycle_stage"].getStr == "recovery"
          check a.lastContextManifest.get.catalogueLayout["effectivePlacement"].getStr == $placement
          check a.runSync("New mission: ordinary dispatch").status == rsCompleted
          if p.silenceInitial:
            check p.features[4].kind == JNull
            check a.lastContextManifest.get.catalogueLayout["status"].getStr == "stage_suppressed"
          else:
            check p.features[4]["cycle_stage"].getStr == "explore"
            check a.lastContextManifest.get.catalogueLayout["effectivePlacement"].getStr == $placement
          for entry in a.session.entries:
            check "[HOST CATALOGUE" notin entry.message.content
          p.active = nil

  when NimAgentPlatformLinux:
    test "active goal strategy seeds and revises objective without changing requested mission":
      let root = createTempDir("nimagent-objective-strategy-", "")
      defer: removeDir(root)
      writeFile(root / "a.nim","proc ordinaryDispatch*() = discard\n")
      writeFile(root / "b.nim","proc calibrateTurbine*() = discard\n")
      writeFile(root / "c.nim","proc verifyClamp*() = discard\n")
      let p = StrategyFixture(options: defaultGenerationOptions())
      let cfg = roleConfig(RoleProfile(id:"researcher",instructions:"Inspect project."),
        config=assistantConfig(),modules=[workspaceModule(root,
          catalogueRanking=CatalogueRanking(mode:crmObjective))])
      let a = newAgent(provider=p, config=cfg)
      installMissionModelTools(a)
      var options = defaultGoalStartOptions()
      options.enableModelMissionTools = true
      let g = a.startGoal("Inspect dispatch system",options)
      discard reviseStrategy(g,"Locate the relevant routine","calibrateTurbine")
      var board = loadGoalBoard(a.session)
      board.goals[g.id] = g
      saveGoalBoard(a.session,board)
      p.active = a
      p.goalId = g.id
      discard a.advanceGoalSync(g.id)
      require p.features.len == 2
      check p.features[0]["objective_origin"].getStr == "strategy"
      check p.features[0]["baseline_rank"].getInt == 2
      check p.features[1]["objective_origin"].getStr == "strategy"
      check p.features[1]["baseline_rank"].getInt == 3
      check a.getGoal(g.id).get.requested == "Inspect dispatch system"
      p.active = nil

suite "Declared frontier capacity":
  test "isolated model and full output reservation are used by the real run loop":
    let p = FrontierFixture(options: defaultGenerationOptions())
    let a = newFrontierAssistant(p, 128000, 65536, "fixture model contract")
    check a.provider != p
    check p.options.maxTokens.get() == 2048
    check a.provider.options.maxTokens.get() == 65536
    check a.provider.lockProvider and a.provider.lockModel
    check a.provider.boundedContextWindow(a.config.maxContextTokens,
      a.config.useDeclaredContextWindow) == 128000
    check effectiveReservedOutputTokens(a.provider, 128000, a.config.contextBudget) == 65536
    check computeUsableInputBudget(a.provider, 128000, a.config.contextBudget) == 62464
    let response = a.runSync("Say hello")
    check response.status == rsCompleted
    check FrontierFixture(a.provider).calls == 1
    check FrontierFixture(a.provider).receivedCap == 65536
    check a.lastContextManifest.get().reservedOutputTokens == 65536
    check a.lastContextManifest.get().usableInputBudget == 62464
    check not a.canConfigure(cfgModel)
    var tooLarge = a.provider.options
    tooLarge.maxTokens = some(65537)
    expect ValueError: discard a.sessionRequestOptions(tooLarge)
    tooLarge.maxTokens = none(int)
    expect ValueError: discard a.sessionRequestOptions(tooLarge)
    expect ValueError: discard newFrontierAssistant(p, 8192, 8192, "fixture")
    expect ValueError: discard newFrontierAssistant(p, 128000, 32768, "")
    expect ValueError: discard newFrontierAssistant(p, 128000, 32768, "fixture", reasoningEffort = "high")
  test "full reserve can leave zero input; legacy behavior is unchanged":
    let p = FrontierFixture(options: defaultGenerationOptions())
    p.options.maxTokens = some(65536)
    var cfg = defaultContextBudgetConfig()
    check effectiveReservedOutputTokens(p, 128000, cfg) == 32000
    cfg.fullOutputReservation = true
    cfg.reservedOutputTokens = 65536
    check computeUsableInputBudget(p, 32768, cfg) == 0
    check computeUsableInputBudget(p, 128000, cfg) == 62464
  test "oversized indispensable prompt never invokes the model":
    let p = FrontierFixture(options: defaultGenerationOptions())
    let a = newFrontierAssistant(p, 8192, 8000, "fixture")
    let response = a.runSync("large evidence ".repeat(600))
    check response.status == rsSuspended
    check FrontierFixture(a.provider).calls == 0

suite "Filesystem event hints":
  test "nested edit, creation and deletion trigger native dirty hints":
    let dir = createTempDir("nimagent-watch-", "")
    defer: removeDir(dir)
    createDir(dir / "nested")
    let watch = newChangeWatch(fallbackMillis = 60000)
    defer: watch.close()
    watch.watchDirectory(dir)
    watch.watchDirectory(dir / "nested")
    discard watch.refreshNeeded()
    watch.markScanned()
    if watch.nativeWatchActive:
      check not watch.refreshNeeded()
      writeFile(dir / "nested" / "new.txt", "a")
      check watch.refreshNeeded()
      watch.markScanned()
      writeFile(dir / "nested" / "new.txt", "b")
      check watch.refreshNeeded()
      watch.markScanned()
      removeFile(dir / "nested" / "new.txt")
      check watch.refreshNeeded()
    else:
      check watch.refreshNeeded()
    watch.close()
    check watch.refreshNeeded()
  test "directory budget failure falls back to scans":
    let dir = createTempDir("nimagent-watch-limit-", "")
    defer: removeDir(dir)
    createDir(dir / "nested")
    let watch = newChangeWatch(maxDirectories = 1)
    defer: watch.close()
    watch.watchDirectory(dir)
    watch.watchDirectory(dir / "nested")
    check not watch.nativeWatchActive
    check watch.refreshNeeded()
