## Declarative input for the ordinary Agent constructor. No terminal imports.
## Parts are resolved per construction. Settings never contain agent instances.
import std/[algorithm, json, options, strutils, tables]
import ./agent
import "./interface/tui_port"
import ./controls/declarations
import ./utils/async_compat
export DetailLevel, SettingInfo, settingList, asSetting, detailLevel
export HostSetting, hostSetting, operatorChannels, value

type
  Strategy* = enum
    answerOnly = "direct", actWithTools = "react", planFirst = "plan"
  LocalTerminal* = proc(a: Agent, stream, autoRun: bool): Future[void] {.closure.}
  EmbeddedTerminal* = proc(a: Agent, port: TuiPort): Future[void] {.closure.}
  LocalWindow* = proc(a: Agent): Future[void] {.closure.}
  LocalArguments* = proc(a: Agent, terminal: LocalTerminal): int {.closure.}
  RemoteExtension* = ref object of ControlBinding
    ## Explicit, trusted remote commands supplied by the host.
    label*: string
    workspacePaths*: seq[string]
    inference*: InferenceResolver
    inferenceControl*: ControlDeclaration
  RemoteInterface* = ref object of ControlBinding
    ## Transport-independent declaration. Only a controller enables cmRemote.
    remoteControl*, remoteSettings*: bool
    remoteLabel*: string
    terminalSettings*: seq[ControlDeclaration]
    remoteCatalogue*: proc(providers: seq[NamedProvider]): ControlDeclaration {.closure.}
  LocalInterface = ref object of ControlBinding
    channel: ControlMode
    settings: bool
    level: DetailLevel
    terminal: LocalTerminal
    embedded: EmbeddedTerminal
    arguments: LocalArguments
    window: LocalWindow
    attachInterface: proc(a: Agent) {.closure.}
  Assembly = object
    options: AgentOptions
    policy: ControlPolicy
    adjustable: set[ControlMode]
    labels: seq[string]
    openStorage: proc(): StorageBackend {.closure.}
    projectRoot: string
    finish: seq[proc(a: Agent) {.closure.}]
  Part = ref object of ControlBinding
    key: string
    prerequisite: bool
    prepare: proc(plan: var Assembly) {.closure.}

method install(binding: LocalInterface, a: Agent): seq[ControlDeclaration] =
  a.requireControl(binding.channel)
  if binding.attachInterface != nil: binding.attachInterface(a)
  @[]

method install(binding: Part, a: Agent): seq[ControlDeclaration] =
  raise newException(ValueError, "Use newAgent(modules = [...]) for " & binding.key)

proc localInterface*(settings: bool, level: DetailLevel,
    terminal: LocalTerminal = nil, arguments: LocalArguments = nil,
    embedded: EmbeddedTerminal = nil, attach: proc(a: Agent) {.closure.} = nil): ControlModule =
  ## Entry point for trusted terminal adapters. Registration never reads argv or stdin.
  if (terminal == nil) == (arguments == nil):
    raise newException(ValueError, "Choose one local interface")
  let channel = if terminal == nil: cmArguments else: cmInteractive
  ControlModule(binding: LocalInterface(channel: channel, terminal: terminal, embedded: embedded,
    arguments: arguments, settings: settings, level: level, attachInterface: attach))

proc localWindowInterface*(settings: bool, level: DetailLevel, window: LocalWindow,
    attach: proc(a: Agent) {.closure.} = nil, embedded: EmbeddedTerminal = nil): ControlModule =
  ## The optional native adapter owns its toolkit. Construction opens no window.
  if window == nil: raise newException(ValueError, "Missing local window")
  ControlModule(binding: LocalInterface(channel: cmGraphical, window: window, attachInterface: attach, embedded: embedded,
    settings: settings, level: level))

proc embeddedTerminal*(a: Agent): EmbeddedTerminal =
  if not a.allowsControl(cmGraphical) or not a.allowsControl(cmInteractive) or
      a.config.control.isNone or not a.hasConstructionControl(a.config.control.get): return
  for m in a.config.control.get.modules:
    if m.binding of LocalInterface:
      let local = LocalInterface(m.binding)
      if local.channel == cmInteractive: return local.embedded
      if local.channel == cmGraphical: result = local.embedded

proc startLocal(a: Agent, graphical: bool): int =
  a.requireModuleIdle()
  if a.config.control.isNone or not a.hasConstructionControl(a.config.control.get):
    raise newException(ValueError, "Missing or modified interface declaration")
  var terminal: LocalTerminal
  var arguments: LocalArguments
  var window: LocalWindow
  for m in a.config.control.get.modules:
    if m.binding of LocalInterface:
      let entry = LocalInterface(m.binding)
      if entry.channel == cmArguments: arguments = entry.arguments
      elif entry.channel == cmGraphical: window = entry.window
      else: terminal = entry.terminal
  let release = a.claimOperator()
  defer: release()
  if graphical or (window != nil and arguments == nil):
    if window == nil: raise newException(ValueError, "Declare gui() before starting a window")
    a.requireControl(cmGraphical)
    waitFor window(a)
    return 0
  if arguments != nil: return arguments(a, terminal)
  if terminal != nil:
    waitFor terminal(a, false, false)
    return 0
  raise newException(ValueError, "Declare cli(), tui() or gui() to start a local interface")

proc start*(a: Agent): int {.discardable.} =
  ## An explicit CLI owns argv. Otherwise a graphical agent opens its own panel.
  a.startLocal(false)

proc startGui*(a: Agent): int {.discardable.} =
  ## Explicit selection for a mixed host. Never reads command-line arguments.
  a.startLocal(true)

proc part(key: string, prepare: proc(plan: var Assembly) {.closure.}, prerequisite = false): ControlModule =
  ControlModule(binding: Part(key: key, prepare: prepare, prerequisite: prerequisite))

proc settingsText(a: Agent, ch: ControlMode, labels: seq[string]): string =
  let prefix = if ch == cmArguments: "--" else: "/"
  result = "Modules · " & labels.join(" + ")
  if a.provider != nil: result.add("\nModèle · " & a.provider.resolvedModel())
  if a.activeRoleId.len > 0: result.add("\nRôle · " & a.activeRoleId)
  result.add("\nRéglages · " & $a.detailLevel)
  for item in a.settingList(ch, a.detailLevel, liveOnly = ch == cmRemote):
    result.add("\n" & prefix & item.id & "  " & item.label & " = " & item.value)
    if item.choices.len > 0: result.add("  [" & item.choices.join(" | ") & "]")
    if item.hint.len > 0: result.add("  " & item.hint)
  if a.detailLevel >= dlDetailed:
    var names: seq[string]
    for name in a.tools.tools.keys:
      names.add(name & (if a.toolPaused(name): " (pause)" else: ""))
    names.sort()
    result.add("\nOutils enregistrés · " & (if names.len == 0: "aucun" else: names.join(", ")))
  if a.detailLevel == dlExpert:
    result.add("\nSession · " & a.session.sessionId & " · " & $a.session.entries.len & " messages")
    result.add("\nLimites par session (0 = illimité) · inférences " &
      $a.config.maxProviderSends & " · POST " & $a.config.maxProviderPosts)

proc recentActivity(a: Agent): string =
  ## Read metadata only. Never return arguments, message text, outputs or secrets.
  var lines: seq[string]
  for i in countdown(a.journal.events.high, 0):
    let ev = a.journal.events[i]
    if ev.kind notin {jekConfigUpdated, jekRunStarted, jekRunCompleted, jekRunFailed,
        jekToolStarted, jekToolCompleted, jekToolDenied, jekToolFailed, jekActionReconciled,
        jekToolEffectConfirmed, jekApprovalDecided, jekCheckpointSaved, jekTaskSuspended}: continue
    var line = ev.eventId & "  " & ($ev.kind)[3..^1]
    if ev.runId.len > 0: line.add("  " & ev.runId)
    if ev.actionId.len > 0: line.add("  " & ev.actionId)
    if ev.kind == jekConfigUpdated and ev.attributes{"event"}.getStr == "setting.v1":
      line.add("  " & ev.attributes{"control"}.getStr & "  (préparé)")
    lines.add(line)
    if lines.len == 12: break
  lines.reverse()
  result = "Journal · " & $lines.len & " événements récents"
  if lines.len > 0: result.add("\n" & lines.join("\n"))

proc builtInSetting(item: ControlDeclaration, level: DetailLevel,
    current: proc(a: Agent): string {.closure.}, hint = ""): ControlDeclaration =
  ## These handlers record the validated canonical value themselves.
  item.asSetting(level, current, hint, handlerRecordsReceipt = true,
    liveRemote = cmRemote in item.channels)

proc settingsControls(channels: set[ControlMode], labels: seq[string]): seq[ControlDeclaration] =
  result.add declareControl[DetailLevel]("level", "Niveau de détail", channels,
    proc(a: Agent, level: DetailLevel, ch: ControlMode): Future[string] {.async.} =
      a.prepareSetting(ch, "level", $a.detailLevel, $level)
      a.setLocalPreference("composition.level", $level)
      return a.settingsText(ch, labels),
    startupSetting = true).builtInSetting(dlSimple, proc(a: Agent): string = $a.detailLevel)
  result.add declareCommand("settings", "Afficher les modules et leurs réglages", channels,
    proc(a: Agent, ch: ControlMode): Future[string] {.async.} =
      return a.settingsText(ch, labels))
  result.add declareQuery("activity", "Consulter le journal récent", channels, recentActivity)
  if cmInteractive in channels: result.add settingsMenu()

proc boundedSetting(id, label: string, level: DetailLevel, channels: set[ControlMode],
    ceiling: int, read: proc(a: Agent): int {.closure.},
    write: proc(a: Agent, n: int) {.closure.}, minimum = 1): ControlDeclaration =
  declareControl[int](id, label, channels,
    proc(a: Agent, n: int, ch: ControlMode): Future[string] {.async.} =
      a.prepareSetting(ch, id, $read(a), $n)
      write(a, n)
      return label & " = " & $read(a),
    accepts = proc(n: int): bool = n in minimum..ceiling,
    startupSetting = true).builtInSetting(level, proc(a: Agent): string = $read(a),
      $minimum & ".." & $ceiling)

proc setting*[T](preference: HostSetting[T], level = dlDetailed, hint = ""): ControlModule =
  ## A reusable typed preference. The host consumes preference.value(agent).
  let descriptor = preference.publicSetting(level, operatorChannels, hint)
  if descriptor.binding == nil:
    raise newException(ValueError, "A menu setting requires a common read and write channel")
  part("setting-" & descriptor.id, proc(plan: var Assembly) =
    let entry = preference.publicSetting(level, plan.adjustable, hint)
    if entry.binding != nil: plan.policy.commands.add(entry))

proc memory*(recentTurns = 8, adjustable = true): ControlModule =
  ## Keep full history in the session. Limit only the preferred recent context.
  if recentTurns <= 0: raise newException(ValueError, "Expected a positive history window")
  part("memory", proc(plan: var Assembly) =
    plan.labels.add("Mémoire en session")
    plan.options.config.contextBudget.preferredRecentTurns = recentTurns
    if adjustable and plan.adjustable != {}:
      plan.policy.commands.add boundedSetting("recent", "Tours récents en contexte",
        dlDetailed, plan.adjustable, recentTurns,
        proc(a: Agent): int = a.config.contextBudget.preferredRecentTurns,
        proc(a: Agent, n: int) = a.config.contextBudget.preferredRecentTurns = n))

proc persistentMemory*(path = "./.nimagent", sessionId = "main", recentTurns = 8,
    adjustable = true, syncPolicy = sspFsync): ControlModule =
  ## Reopen this exact session with one writer. Close agent.storage after use.
  if path.strip.len == 0 or sessionId.len notin 1..100 or
      not sessionId.allCharsInSet(IdentChars + {'-'}):
    raise newException(ValueError, "Choose a directory and a simple session id")
  let base = Part(memory(recentTurns, adjustable).binding)
  part("memory", proc(plan: var Assembly) =
    base.prepare(plan)
    plan.labels[^1] = "Mémoire persistante"
    plan.openStorage = proc(): StorageBackend = newFileStorageBackend(path, sessionId, syncPolicy))

proc tracing*(path = "", console = true, sinks: seq[JournalSink] = @[]): ControlModule =
  ## Export optional diagnostics. The execution journal is always active.
  part("tracing", proc(plan: var Assembly) =
    plan.labels.add("Traces")
    plan.options.config.enableTracing = console
    plan.options.config.diagnosticJsonlPath = path
    plan.options.sinks = sinks)

proc safeguards*(verified = true, durable = true,
    confirmation: ConfirmationCallback = nil): ControlModule =
  ## Tighten effect dispatch. No implicit approval or fall back to weaker storage.
  part("safeguards", proc(plan: var Assembly) =
    plan.labels.add("Garanties sur les effets")
    plan.options.config.requireVerifiedEffects = verified
    plan.options.config.requireDurableEffects = durable
    plan.options.confirmationHandler = confirmation)

proc lifecycle*(maxSteps = 10, goals = false, adjustable = true,
    maxProviderSends = 0, maxProviderPosts = 0, repeatedReads = 0): ControlModule =
  ## Positive session budgets can only tighten a role's original limits.
  if maxSteps <= 0 or maxProviderSends < 0 or maxProviderPosts < 0:
    raise newException(ValueError, "Invalid lifecycle limits")
  if repeatedReads != 0 and repeatedReads notin 2..32:
    raise newException(ValueError, "Choose 2..32 repeated reads or omit the limit")
  proc tighter(limit, requested: int): int =
    if requested == 0: limit
    elif limit > 0: min(limit, requested)
    else: requested
  part("lifecycle", proc(plan: var Assembly) =
    plan.labels.add("Cycle de vie")
    plan.policy.allowGoals = goals
    var cfg = plan.options.config
    cfg.maxSteps = if plan.policy.roles.inspect: min(cfg.maxSteps, maxSteps) else: maxSteps
    cfg.maxRepeatedReadTurns = repeatedReads
    cfg.maxProviderSends = tighter(cfg.maxProviderSends, maxProviderSends)
    cfg.maxProviderPosts = tighter(cfg.maxProviderPosts, maxProviderPosts)
    plan.options.config = cfg
    if adjustable and plan.adjustable != {}:
      plan.policy.commands.add boundedSetting("steps", "Étapes par exécution", dlSimple,
        plan.adjustable, cfg.maxSteps,
        proc(a: Agent): int = a.config.maxSteps,
        proc(a: Agent, n: int) = a.config.maxSteps = n)
      if repeatedReads > 2:
        plan.policy.commands.add boundedSetting("repeats", "Tours de lecture identiques",
          dlExpert, plan.adjustable, repeatedReads,
          proc(a: Agent): int = a.config.maxRepeatedReadTurns,
          proc(a: Agent, n: int) = a.config.maxRepeatedReadTurns = n,
          minimum = 2))

proc execution(strategy: Strategy): ExecutionMode =
  case strategy
  of answerOnly: emDirect
  of actWithTools: emReAct
  of planFirst: emPlanAndExecute

proc strategyName(a: Agent): string =
  for value in Strategy:
    if execution(value) == a.executionMode: return $value
  "personnalisée"

proc planning*(initial = planFirst, allowed = {answerOnly, actWithTools, planFirst}): ControlModule =
  ## The host fixes the entire choice set. A singleton locks the strategy.
  if initial notin allowed: raise newException(ValueError, "Initial strategy unavailable")
  part("planning", proc(plan: var Assembly) =
    plan.labels.add("Planification")
    plan.options.executionMode = execution(initial)
    if allowed.card > 1 and plan.adjustable != {}:
      plan.policy.commands.add declareControl[Strategy]("strategy", "Méthode de travail",
        plan.adjustable, proc(a: Agent, v: Strategy, ch: ControlMode): Future[string] {.async.} =
          a.prepareSetting(ch, "strategy", a.strategyName, $v)
          a.executionMode = execution(v)
          return "Méthode de travail = " & $v,
        accepts = proc(v: Strategy): bool = v in allowed, startupSetting = true
      ).builtInSetting(dlSimple, strategyName))

proc toolSwitch(name: string, channels: set[ControlMode]): ControlDeclaration =
  let id = "tool-" & name.toLowerAscii().replace("_", "-")
  declareControl[bool](id, "Activer " & name, channels,
    proc(a: Agent, enabled: bool, ch: ControlMode): Future[string] {.async.} =
      if not a.tools.hasTool(name): raise newException(ValueError, "Unknown tool")
      a.prepareSetting(ch, id, $(not a.toolPaused(name)), $enabled, tool = name)
      a.session.setFact(toolPauseKey(name), $(not enabled))
      return name & " = " & $enabled, startupSetting = true
  ).builtInSetting(dlDetailed, proc(a: Agent): string = $(not a.toolPaused(name)))

proc switchableTools*(names: openArray[string]): ControlModule =
  ## Only these explicitly named tools may be paused or resumed by the operator.
  let selected = @names
  if selected.len == 0: raise newException(ValueError, "Select at least one tool")
  part("switches", proc(plan: var Assembly) =
    plan.labels.add("Outils réglables")
    for name in selected:
      if name.len == 0 or not name.allCharsInSet(IdentChars + {'-'}):
        raise newException(ValueError, "Tool switch needs an identifier")
      if plan.adjustable != {}: plan.policy.commands.add toolSwitch(name, plan.adjustable)
    plan.finish.add(proc(a: Agent) =
      for name in selected:
        if not a.tools.hasTool(name): raise newException(ValueError, "Missing tool " & name)))

proc assemble(modules: openArray[ControlModule], name: string, model: LLMProvider,
    offline: bool, tools: openArray[Tool], config: AgentConfig,
    providers: openArray[NamedProvider], providerName: string): Agent =
  if offline and (model != nil or providers.len > 0):
    raise newException(ValueError, "Offline mode excludes provider selection")
  var plan = Assembly(options: AgentOptions(provider: model, offline: offline,
    tools: @tools, config: config), policy: config.control.get(ControlPolicy(modes: {cmEmbedded})))
  plan.options.config.workspaceTools = false
  plan.options.config.enableTracing = false
  plan.options.config.providerName = providerName
  for entry in providers:
    plan.policy.selections.add(entry.provider)
    plan.policy.selectionNames.add(entry.name)
  if providers.len > 1:
    plan.policy.features = {cfgProvider, cfgModel}
  var keys: seq[string]
  var level = dlSimple
  for m in modules:
    if m.binding of LocalInterface:
      let entry = LocalInterface(m.binding)
      if entry.channel in plan.policy.modes: raise newException(ValueError, "Duplicate interface")
      plan.policy.modes.incl entry.channel
      if entry.channel != cmGraphical: plan.policy.localConfirmation = true
      if entry.channel == cmInteractive:
        plan.options.runtimeMode = rtInteractive
        plan.policy.terminalInterrupt = true
        plan.labels.add "TUI"
      elif entry.channel == cmGraphical: plan.labels.add "GUI"
      else: plan.labels.add "CLI"
      if not entry.settings: plan.policy.fixedSelectionModes.incl entry.channel
      if entry.settings:
        plan.adjustable.incl entry.channel
        if entry.channel == cmInteractive or (cmInteractive notin plan.adjustable and
            (entry.channel == cmGraphical or cmGraphical notin plan.adjustable)):
          level = entry.level
    elif m.binding of RemoteInterface:
      let entry = RemoteInterface(m.binding)
      let key = if entry.remoteControl: "remote-control" else: "remote-telemetry"
      if key in keys: raise newException(ValueError, "Duplicate module " & key)
      keys.add(key)
      if entry.remoteControl:
        plan.policy.modes.incl cmRemote
        if not entry.remoteSettings: plan.policy.fixedSelectionModes.incl cmRemote
        if entry.remoteSettings:
          plan.adjustable.incl cmRemote
          if providers.len > 1 and entry.remoteCatalogue != nil:
            plan.policy.commands.add(entry.remoteCatalogue(@providers))
      plan.labels.add(entry.remoteLabel)
    elif m.binding of Part:
      let key = Part(m.binding).key
      if key in keys: raise newException(ValueError, "Duplicate module " & key)
      keys.add(key)
  if cmInteractive notin plan.policy.modes:
    # A bundled TUI has the same typed settings, lifecycle and guards as tui().
    # An explicitly declared tui() keeps its own policy and takes precedence.
    for m in modules:
      if m.binding of LocalInterface:
        let entry = LocalInterface(m.binding)
        if entry.channel == cmGraphical and entry.embedded != nil:
          plan.policy.modes.incl cmInteractive
          plan.policy.localConfirmation = true
          plan.policy.terminalInterrupt = true
          plan.options.runtimeMode = rtInteractive
          plan.labels.add "TUI"
          if entry.settings: plan.adjustable.incl cmInteractive
          else: plan.policy.fixedSelectionModes.incl cmInteractive
  if not offline and model != nil and providers.len == 0 and availableProviders().len > 0 and
      plan.adjustable * operatorChannels != {}:
    plan.policy.allowCompiledProviderSelection = true
    plan.policy.features.incl cfgProvider
    plan.policy.features.incl cfgModel
  for m in modules:
    if m.binding of RemoteInterface and cmInteractive in plan.adjustable:
      plan.policy.commands.add(RemoteInterface(m.binding).terminalSettings)
    if m.binding of RemoteExtension:
      if "remote-control" notin keys:
        raise newException(ValueError, "Remote extension needs a control interface")
      let extension = RemoteExtension(m.binding)
      if extension.inference.resolve != nil and cmRemote in plan.adjustable and not offline:
        if plan.policy.inference.resolve != nil:
          raise newException(ValueError, "Duplicate inference resolver")
        plan.policy.inference = extension.inference
        plan.policy.commands.add(extension.inferenceControl)
        plan.policy.features.incl cfgProvider
        plan.policy.features.incl cfgModel
      let allowed = extension.workspacePaths
      if allowed.len > 0:
        if cfgWorkspace in plan.policy.features:
          raise newException(ValueError, "Conflicting workspace policies")
        plan.policy.features.incl cfgWorkspace
        let previous = plan.policy.acceptsValue
        plan.policy.acceptsValue = proc(field: string, value: JsonNode): bool =
          (field != "workspace" or value.getStr in allowed) and
            (previous == nil or previous(field, value))
  # Collect interfaces first, then roots and role contracts before their dependents.
  for m in modules:
    if m.binding of Part and Part(m.binding).prerequisite:
      Part(m.binding).prepare(plan)
  for m in modules:
    if m.binding of Part:
      let spec = Part(m.binding)
      # amMeta already includes review after observation. Keep one cognition owner.
      if spec.key == "verification" and "reflection" in keys:
        plan.labels.add("Relecture")
        continue
      if not spec.prerequisite: spec.prepare(plan)
    else:
      plan.policy.modules.add(m)
      if m.binding of RemoteExtension:
        plan.labels.add(RemoteExtension(m.binding).label)
      elif not (m.binding of LocalInterface or m.binding of RemoteInterface):
        plan.labels.add(if m.kind == cmkCustom: "Extension" else: ($m.kind)[3..^1])
  if plan.adjustable != {}:
    plan.policy.commands = settingsControls(plan.adjustable, plan.labels) & plan.policy.commands
  plan.options.config.control = some(plan.policy)
  if plan.openStorage != nil: plan.options.storage = plan.openStorage()
  try:
    result = buildAgent(name, plan.options)
    if "remote-control" in keys:
      result.setLocalPreference("composition.modules", $(%plan.labels))
    if level != dlSimple: result.setLocalPreference("composition.level", $level)
    for check in plan.finish: check(result)
    if plan.policy.modes * (operatorChannels + {cmRemote}) != {}: result.traceInitialModel()
  except:
    if plan.options.storage != nil: plan.options.storage.close()
    raise

proc newAgent*(modules: openArray[ControlModule], name = "NimAgent", model: LLMProvider = nil,
    offline = false, tools: openArray[Tool] = [], providers: openArray[NamedProvider] = [],
    providerName = ""): Agent =
  ## Start from explicit capabilities. No automatic workspace tools or terminal.
  assemble(modules, name, model, offline, tools, baseConfig(), providers, providerName)

when defined(withComposition) or (not defined(nimagentMinimal) and NimAgentProfile in ["standard", "cli"]):
  import ./roles/profiles
  import ./cognition
  import ./delegation
  export BuiltinRole

  proc reviewer*(tools: seq[string] = @[], maxToolCalls = 12, maxChildInferences = 2,
      name = "reviewer", description = "Review a question using only the supplied evidence"): ControlModule =
    ## The ordinary bounded subagent. No implicit access to the parent conversation.
    if maxToolCalls <= 0 or maxChildInferences <= 0:
      raise newException(ValueError, "A reviewer requires positive limits")
    part("reviewer-" & name, proc(plan: var Assembly) =
      plan.labels.add("Sous-agent " & name)
      plan.policy.modules.add subagentModule(name, description, tools, maxToolCalls,
        maxChildInferences, maxChildToolCalls = (if tools.len == 0: 0 else: 1))
      plan.finish.add(proc(a: Agent) =
        for id in tools:
          if not a.tools.hasTool(id) or not a.tools.getTool(id).canDelegateRead or
              a.getToolSecurity(id) == secCognitif:
            raise newException(ValueError, "Reviewer needs an explicit local read tool: " & id)))

  proc newAgent*(role: BuiltinRole, modules: openArray[ControlModule],
      name = "NimAgent", model: LLMProvider = nil, offline = false,
      tools: openArray[Tool] = [], providers: openArray[NamedProvider] = [],
      providerName = ""): Agent =
    assemble(modules, name, model, offline, tools, roleConfig(role), providers, providerName)

  include ./composition/roles

  proc reflection*(): ControlModule =
    part("reflection", proc(plan: var Assembly) =
      plan.labels.add("Réflexion")
      plan.policy.modules.add cognitionModule(amMeta))

  proc verification*(): ControlModule =
    part("verification", proc(plan: var Assembly) =
      plan.labels.add("Relecture")
      plan.policy.modules.add cognitionModule(amReview))

  when NimAgentWithWorkspace:
    include ./composition/projects

when NimAgentWithOllama:
  import ./providers/ollama as localModel
  proc ollama*(model = "llama3.2"): LLMProvider =
    newOllamaProvider(model = model)
