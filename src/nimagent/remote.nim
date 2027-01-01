## Optional agent-side modules. No browser, embedded console or automatic listener.
import std/[asyncdispatch, options, os, json, tables, algorithm, strutils, sysrand]
import ./agent
import ./composition
import ./controls/declarations
import ./core/features
import ./remote/[transport, recording]
import ./experimental/[operator_link, console_control, console_trace]
import ./runtime/trace_feed
export transport, recording, OperatorGrant, RemoteApprovalGate

type
  ConsoleProvider* = enum
    cpOpenAI = "openai", cpAllModels = "allmodels", cpAnthropic = "anthropic",
    cpGemini = "gemini", cpOllama = "ollama", cpLMStudio = "lmstudio", cpLlamaCpp = "llamacpp"
  Companion = ref object of RemoteExtension
    when defined(nimagentBundle):
      marker: string
  RemoteRoute* = object
    direction: Direction
    transport: Transport
    host, tokenEnv: string
    port: int
    crypto: RemoteCrypto
  Service = object
    endpoint: ConsoleEndpoint
    stop: proc() {.closure.}
    join: proc(): Future[void] {.closure.}
  RemoteModule = ref object of RemoteInterface
    when defined(nimagentBundle):
      companion: string
    kind: RemoteKind
    id: string
    routes: seq[RemoteRoute]
    create: proc(a: Agent): Service {.closure.}
  RemoteServer* = ref object
    services: seq[Service]
    listeners: array[RemoteKind, seq[Listener]]
    closed: bool
    release: proc() {.closure.}

method install(binding: Companion, a: Agent): seq[ControlDeclaration] =
  a.requireControl(cmRemote)
  @[]

proc inferenceSelector(): ControlDeclaration =
  proc current(a: Agent): string =
    if a.activeInference.len > 0: "console/" & a.activeInference else: "agent"
  declareControl[string]("inference", "Lieu d’inférence", {cmRemote},
    proc(a: Agent, value: string, channel: ControlMode): Future[string] {.async.} =
      await a.switchInference(if value == "agent": "" else: value[8..^1])
      return "Inférence · " & current(a) & " · " & a.provider.resolvedModel(),
    accepts = proc(value: string): bool =
      value == "agent" or (value.startsWith("console/") and value.len in 9..56 and
        value[8..^1].allCharsInSet(IdentChars + {'-'})),
    permitted = proc(a: Agent): bool = a.canSwitchInference()
  ).asSetting(dlSimple, current, handlerRecordsReceipt = true, liveRemote = true)

proc fullConsole*(providers: static[set[ConsoleProvider]] = {low(ConsoleProvider)..high(ConsoleProvider)},
    inference = InferenceResolver()): ControlModule =
  ## Build companion adapters. Delegation needs a separate, explicit host attachment.
  static: doAssert providers != {}, "Select at least one console provider"
  let spec = Companion(label: "Console complète")
  if inference.resolve != nil:
    spec.inference = inference
    spec.inferenceControl = inferenceSelector()
  when defined(nimagentBundle):
    const markers = block:
      var output = ""
      for family in providers: output.add("nimagent:companion:v1:provider:" & $family & ";")
      output
    spec.marker = markers
  ControlModule(binding: spec)

method install(binding: RemoteModule, a: Agent): seq[ControlDeclaration] =
  if binding.kind == rkControl: a.requireControl(cmRemote)
  @[]

proc route*(transport: Transport, tokenEnv: string, port = -1, host = "127.0.0.1",
    crypto = RemoteCrypto(), direction = automatic): RemoteRoute =
  RemoteRoute(direction: direction, transport: transport, tokenEnv: tokenEnv, host: host, port: port, crypto: crypto)

proc routeId(kind: RemoteKind, index: int): string =
  $kind & (if index == 0: "" else: "-" & $(index+1))

proc address(r: RemoteRoute, kind: RemoteKind): string =
  let port = if r.port < 0: defaultPort(kind, r.transport).int else: r.port
  let endpoint = parseAddress(r.host, r.transport, port)
  (if r.transport == viaHttp: "http://" else: "") & endpoint.host &
    (if endpoint.port > 0: ":" & $endpoint.port else: "")

proc preference(a: Agent, key, initial: string): string =
  let value = a.localPreference("operator.net." & key)
  if value.len > 0: value else: initial

proc validateAddress(r: RemoteRoute, value: string) =
  let endpoint = parseAddress(value, r.transport, r.port)
  if endpoint.host != "127.0.0.1" and (r.crypto.incoming == nil or r.crypto.outgoing == nil):
    raise newException(ValueError, "Chiffrement requis dans les deux sens")

proc networkSettings(kind: RemoteKind, index: int, r: RemoteRoute): seq[ControlDeclaration] =
  let id = routeId(kind, index)
  let label = (if kind == rkControl: "Contrôle" else: "Télémétrie") & " " & $r.transport
  let modeKey = id & "-direction"
  let addrKey = id & "-address"
  let fallback = r.direction.resolveDirection(r.port)
  let initial = r.address(kind)
  when nimagentDirection == "both":
    if r.port != 0 and r.direction == automatic:
      result.add(declareControl[Direction](modeKey, label & " · qui se connecte ?", {cmInteractive},
        proc(a: Agent, value: Direction, ch: ControlMode): Future[string] {.async.} =
          a.setLocalPreference("operator.net." & modeKey, $value)
          return label & " · connexion initiée par " & $value & " au prochain démarrage du service",
        accepts = proc(value: Direction): bool = value != automatic
      ).asSetting(dlSimple, proc(a: Agent): string = a.preference(modeKey, $fallback)))
  result.add(declareControl[string](addrKey, label & " · adresse IPv4 et port", {cmInteractive},
    proc(a: Agent, value: string, ch: ControlMode): Future[string] {.async.} =
      r.validateAddress(value)
      a.setLocalPreference("operator.net." & addrKey, value)
      return label & " · adresse retenue pour le prochain démarrage du service"
  ).asSetting(dlSimple, proc(a: Agent): string = a.preference(addrKey, initial)))

proc asRemoteModule(m: RemoteModule): ControlModule =
  for i, r in m.routes: m.terminalSettings.add(networkSettings(m.kind, i, r))
  ControlModule(binding: m)

proc inventory(a: Agent): JsonNode =
  var tools, skills: seq[string]
  for name in a.tools.tools.keys:
    tools.add(name & (if a.toolPaused(name): " (pause)" else: ""))
  tools.sort()
  when NimAgentWithSkills:
    if a.skills != nil:
      for skill in a.skills.skills: skills.add(skill.name)
  let modules = a.localPreference("composition.modules")
  result = %*{"tools": tools, "skills": skills, "models": [],
    "modules": (if modules.len == 0: newJArray() else: parseJson(modules)),
    "memory": (if a.storage.isDurable(): "Persistante" else: "Session"),
    "recent": a.config.contextBudget.preferredRecentTurns, "messages": a.session.entries.len,
    "steps": a.config.maxSteps, "recording": $a.recordingLevel,
    "model": (if a.provider == nil: "" else: a.provider.resolvedModel()),
    "provider": (if a.provider == nil: "" else: a.provider.providerKind())}
  when NimAgentWithRag: result["vector"] = %(a.vectorMemory != nil)
  let policy = a.config.control.get
  result["choices"] = newJArray()
  for i, alias in policy.selectionNames:
    let p = policy.selections[i]
    result["models"].add(%alias)
    if a.canConfigure(cfgProvider, cmRemote) or (a.canConfigure(cfgModel, cmRemote) and
        p.providerKind() == a.provider.providerKind()):
      result["choices"].add(%*{"name": alias, "provider": p.providerKind(), "model": p.resolvedModel()})
  if a.canSwitchInference():
    let direct = a.localInference()
    result["direct"] = %*{"provider": direct.providerKind(), "model": direct.resolvedModel()}
    result["profile"] = %a.activeInference()
    result["profiles"] = %policy.inference.profiles

proc interactiveGrant*(calibration = false): OperatorGrant =
  ## Explicit opt-in to model calls, projected output and cooperative interruption.
  OperatorGrant(allowTurn: true, allowCancel: true, allowIntervention: true, allowText: true,
    allowCalibration: calibration)

proc modelSelector(providers: seq[NamedProvider]): ControlDeclaration =
  ## Only a public host alias crosses this boundary. The runtime validates the
  ## underlying provider choice again against the immutable selection policy.
  var names: seq[string]
  for entry in providers: names.add(entry.name)
  proc current(a: Agent): string =
    for entry in providers:
      if entry.provider == a.provider or entry.provider.sameModelSelection(a.provider): return entry.name
  var item = declareControl[string]("model-choice", "Modèle autorisé", {cmRemote},
    proc(a: Agent, name: string, channel: ControlMode): Future[string] {.async.} =
      let selected = providers[names.find(name)].provider
      a.prepareSetting(channel, "model-choice", current(a), name)
      if a.canConfigure(cfgProvider, channel):
        a.applyRuntimeConfig(%*{"provider": {"kind": selected.providerKind(),
          "model": selected.resolvedModel()}}, channel)
      elif selected.providerKind() == a.provider.providerKind():
        a.applyRuntimeConfig(%*{"model": selected.resolvedModel()}, channel)
      else:
        raise newException(ValueError, "Provider is locked")
      return "Modèle actif = " & current(a),
    accepts = proc(name: string): bool = name in names,
    permitted = proc(a: Agent): bool = a.canConfigure(cfgProvider, cmRemote) or a.canConfigure(cfgModel, cmRemote))
  item.choices = names
  item.asSetting(dlDetailed, current, handlerRecordsReceipt = true, liveRemote = true)

proc control(transport: Transport, id, host, tokenEnv: string, port: int,
    crypto: RemoteCrypto, settings: bool, grant: OperatorGrant, leaseMs: int,
    alternatives: seq[RemoteRoute], direction: Direction): ControlModule =
  let m = RemoteModule(kind: rkControl, remoteControl: true, remoteSettings: settings,
    id: id, routes: @[route(transport, tokenEnv, port, host, crypto, direction)] & alternatives,
    remoteLabel: "Contrôle distant", remoteCatalogue: modelSelector)
  when defined(nimagentBundle): m.companion = "nimagent:companion:v1:control"
  m.create = proc(a: Agent): Service =
    var permissions = grant
    if settings:
      # Only the built-in composition declarations, never an arbitrary module command.
      for item in a.config.control.get.commands:
        if cmRemote in item.channels and (item.isRemoteSetting or item.id in ["settings", "activity"]):
          if item.id notin permissions.controls: permissions.controls.add(item.id)
    for module in a.config.control.get.modules:
      if module.binding of RemoteExtension:
        for declaration in module.commands:
          if declaration.id notin permissions.controls: permissions.controls.add(declaration.id)
    let link = newOperatorLink(a, permissions)
    let endpoint = controlConsoleEndpoint(id, a.name, link, leaseMs)
    result.endpoint = endpoint
    result.endpoint.invoke = proc(action: string, payload: JsonNode): JsonNode =
      if action == "status":
        result = endpoint.invoke(action, payload)
        if permissions.allowText:
          result["inventory"] = a.inventory()
          result["options"] = newJArray()
          for declaration in a.declaredControls(cmRemote):
            if declaration.id in permissions.controls and declaration.isRemoteSetting and
                declaration.id in ["workspace-folder", "trace-folder", "backup-folder", "recording"]:
              result["options"].add(%*{"id": declaration.id, "description": declaration.description,
                "choices": declaration.choices, "value": a.localPreference("operator." & declaration.id)})
        result["turn"] = %permissions.allowTurn
        result["calibration"] = %permissions.allowCalibration
        return
      result = endpoint.invoke(action, payload)
      if action in ["connect", "poll"] and permissions.allowText and
          result{"activeRequest"}.getBiggestInt == 0:
        result["inventory"] = a.inventory()
        if permissions.allowCalibration: result["sampling"] = a.calibrationLimits()
        if not settings and permissions.controls.len == 0: return
        result["level"] = %($a.detailLevel)
        result["settings"] = newJArray()
        for row in a.settingList(cmRemote, dlExpert, liveOnly = true):
          if row.id in permissions.controls:
            result["settings"].add(%*{"id": row.id, "level": $row.level,
              "hint": row.hint, "value": row.value})
    result.stop = proc() = link.close()
    result.join = proc(): Future[void] = link.waitIdle()
  m.asRemoteModule()

proc telemetry(transport: Transport, id, host, tokenEnv: string, port: int,
    crypto: RemoteCrypto, capacity: int, kinds, fullKinds: set[JournalEventKind],
    alternatives: seq[RemoteRoute], direction: Direction): ControlModule =
  let m = RemoteModule(kind: rkTelemetry, id: id,
    routes: @[route(transport, tokenEnv, port, host, crypto, direction)] & alternatives, remoteLabel: "Télémétrie")
  when defined(nimagentBundle): m.companion = "nimagent:companion:v1:telemetry"
  m.create = proc(a: Agent): Service =
    let feed = newTraceFeed(a.journal, a.session.sessionId, kinds = kinds,
      fullKinds = fullKinds, capacity = capacity,
      accept = proc(kind: JournalEventKind): bool = a.recordingLevel.records(kind))
    let source = traceConsoleEndpoint(id, a.name, feed)
    result.endpoint = source
    result.endpoint.invoke = proc(action: string, payload: JsonNode): JsonNode =
      if action == "status":
        return %*{"latestSeq": feed.latestSequence, "recording": $a.recordingLevel}
      result = source.invoke(action, payload)
      result["recording"] = %($a.recordingLevel)
    result.stop = proc() = feed.close()
  m.asRemoteModule()

proc httpControl*(id = "agent", port = -1, host = "127.0.0.1",
    tokenEnv = "NIMAGENT_CONTROL_TOKEN", crypto = RemoteCrypto(), settings = true,
    grant = OperatorGrant(allowText: true), leaseMs = 30_000,
    alternatives: seq[RemoteRoute] = @[], direction = automatic): ControlModule =
  ## Public settings only by default. Supply interactiveGrant() for turns.
  control(viaHttp, id, host, tokenEnv, port, crypto, settings, grant, leaseMs, alternatives, direction)

proc socketControl*(id = "agent", port = -1, host = "127.0.0.1",
    tokenEnv = "NIMAGENT_CONTROL_TOKEN", crypto = RemoteCrypto(), settings = true,
    grant = OperatorGrant(allowText: true), leaseMs = 30_000,
    alternatives: seq[RemoteRoute] = @[], direction = automatic): ControlModule =
  control(viaSocket, id, host, tokenEnv, port, crypto, settings, grant, leaseMs, alternatives, direction)

proc httpTelemetry*(id = "agent", port = -1, host = "127.0.0.1",
    tokenEnv = "NIMAGENT_TELEMETRY_TOKEN", crypto = RemoteCrypto(), capacity = 128,
    kinds: set[JournalEventKind] = {}, fullKinds: set[JournalEventKind] = {},
    alternatives: seq[RemoteRoute] = @[], direction = automatic): ControlModule =
  ## Future journal events. Metadata only unless the host names fullKinds.
  telemetry(viaHttp, id, host, tokenEnv, port, crypto, capacity, kinds, fullKinds, alternatives, direction)

proc socketTelemetry*(id = "agent", port = -1, host = "127.0.0.1",
    tokenEnv = "NIMAGENT_TELEMETRY_TOKEN", crypto = RemoteCrypto(), capacity = 128,
    kinds: set[JournalEventKind] = {}, fullKinds: set[JournalEventKind] = {},
    alternatives: seq[RemoteRoute] = @[], direction = automatic): ControlModule =
  telemetry(viaSocket, id, host, tokenEnv, port, crypto, capacity, kinds, fullKinds, alternatives, direction)

proc close*(server: RemoteServer) =
  if server == nil or server.closed: return
  server.closed = true
  for group in server.listeners:
    for listener in group: listener.close()
  for service in server.services: service.stop()

proc waitClosed*(server: RemoteServer) {.async.} =
  if not server.closed: raise newException(ValueError, "Close the remote server before joining")
  for group in server.listeners:
    for listener in group: await listener.waitClosed()
  for service in server.services:
    if service.join != nil: await service.join()
  if server.release != nil: server.release()

proc port*(server: RemoteServer, kind: RemoteKind, index = 0): Port =
  if index notin 0..<server.listeners[kind].len: raise newException(ValueError, "Module absent")
  server.listeners[kind][index].port

type RouteOwner = ref object
  index: int

proc linked(source: ConsoleEndpoint, a: Agent, instance: string, owner: RouteOwner,
    index: int): ConsoleEndpoint =
  # All declared routes share a feed or a link. A second route must explicitly
  # acquire an epoch before it may submit, poll or disconnect.
  result = source
  result.invoke = proc(action: string, payload: JsonNode): JsonNode =
    if action in ["poll", "submit", "disconnect"] and index != owner.index:
      raise newException(ValueError, "Inactive control route")
    result = source.invoke(action, payload)
    if action == "connect": owner.index = index
    if action in ["status", "connect", "read"]:
      result["instance"] = %instance
    if action == "status":
      result["name"] = %a.name
      result["role"] = %a.activeRoleId
      result["session"] = %a.session.sessionId

proc startRemote*(a: Agent): RemoteServer =
  ## Explicit lifecycle, one dispatcher and one operator per agent.
  a.requireModuleIdle()
  if a.config.control.isNone or not a.hasConstructionControl(a.config.control.get):
    raise newException(ValueError, "Missing or modified remote declaration")
  result = RemoteServer()
  var id, instance: string
  var tokens: seq[string]
  var random: array[16, byte]
  if not urandom(random): raise newException(ValueError, "Missing server entropy")
  for b in random: instance.add(toHex(b, 2))
  try:
    for spec in a.config.control.get.modules:
      if not (spec.binding of RemoteModule): continue
      let m = RemoteModule(spec.binding)
      if result.listeners[m.kind].len > 0 or (id.len > 0 and id != m.id) or m.routes.len notin 1..4:
        raise newException(ValueError, "Choose one agent id and up to four routes per module")
      if m.kind == rkControl: result.release = a.claimOperator()
      let service = m.create(a)
      result.services.add(service)
      let owner = RouteOwner(index: -1)
      for index, connection in m.routes:
        let token = getEnv(connection.tokenEnv)
        for previous in tokens:
          if tokenEquals(token, previous): raise newException(ValueError, "Use distinct route tokens")
        tokens.add(token)
        let key = routeId(m.kind, index)
        let address = a.preference(key & "-address", connection.address(m.kind))
        let target = parseAddress(address, connection.transport, connection.port)
        let selected = a.preference(key & "-direction", $connection.direction)
        let direction = parseEnum[Direction](selected).resolveDirection(target.port)
        let peer = remotePeer(m.id, m.kind, connection.transport, token, target.host,
          target.port, connection.crypto)
        let endpoint = linked(service.endpoint, a, instance, owner, index)
        when nimagentDirection == "controller":
          result.listeners[m.kind].add(listenRemote(peer, endpoint))
        elif nimagentDirection == "agent":
          result.listeners[m.kind].add(joinConsole(peer, endpoint))
        else:
          result.listeners[m.kind].add(if direction == fromAgent: joinConsole(peer, endpoint)
                                       else: listenRemote(peer, endpoint))
      id = m.id
    if result.services.len == 0: raise newException(ValueError, "Declare a remote module")
  except CatchableError:
    result.close()
    if result.release != nil: result.release()
    raise

when defined(nimagentSetup):
  proc setupConnections(a: Agent) =
    # Narrow local preflight. Does not install chat, command-line or remote privileges.
    a.requireModuleIdle()
    if a.config.control.isNone or not a.hasConstructionControl(a.config.control.get):
      raise newException(ValueError, "Missing or modified remote declaration")
    proc answer(prompt: string): string =
      stdout.write(prompt & "  ")
      stdout.flushFile()
      if not stdin.readLine(result): raise newException(IOError, "Saisie interrompue")
      result = result.strip()
    echo "Connexions · Entrée conserve le choix affiché"
    for spec in a.config.control.get.modules:
      if not (spec.binding of RemoteModule): continue
      let m = RemoteModule(spec.binding)
      for index, r in m.routes:
        let id = routeId(m.kind, index)
        echo "  ", id, " · ", r.transport
        var direction = r.direction.resolveDirection(r.port)
        when nimagentDirection == "both":
          if r.direction == automatic and r.port != 0:
            while true:
              let value = answer("1 Agent → console  /  2 Console → agent  [1]")
              if value in ["", "1", "2"]:
                if value == "2": direction = fromController
                break
        let label = if direction == fromAgent: "Console à joindre" else: "Écoute sur cet agent"
        let initial = r.address(m.kind)
        while true:
          let value = answer(label & " [" & initial & "]")
          try:
            r.validateAddress(if value.len == 0: initial else: value)
            a.setLocalPreference("operator.net." & id & "-direction", $direction)
            a.setLocalPreference("operator.net." & id & "-address", if value.len == 0: initial else: value)
            break
          except ValueError:
            echo "Adresse refusée. Vérifiez le port, l’IPv4 et le chiffrement."

proc serveRemote*(a: Agent) =
  ## Foreground host. Embedders should use startRemote, close and waitClosed.
  when defined(nimagentSetup): a.setupConnections()
  let server = a.startRemote()
  try:
    var pending: Future[void]
    for group in server.listeners:
      for listener in group:
        pending = if pending == nil: listener.running else: pending or listener.running
    waitFor pending
  finally:
    server.close()
    waitFor server.waitClosed()
