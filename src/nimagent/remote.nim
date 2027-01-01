## Optional agent-side modules. No browser, embedded console or automatic listener.
import std/[asyncdispatch, options, os, json]
import ./agent
import ./composition
import ./controls/declarations
import ./remote/transport
import ./experimental/[operator_link, console_control, console_trace]
import ./runtime/trace_feed
export transport, OperatorGrant, RemoteApprovalGate

type
  Service = object
    endpoint: ConsoleEndpoint
    stop: proc() {.closure.}
    join: proc(): Future[void] {.closure.}
  RemoteModule = ref object of RemoteInterface
    when defined(nimagentBundle):
      companion: string
    kind: RemoteKind
    transport: Transport
    host, id, tokenEnv: string
    port: int
    crypto: RemoteCrypto
    create: proc(a: Agent): Service {.closure.}
  RemoteServer* = ref object
    services: seq[Service]
    listeners: array[RemoteKind, Listener]
    closed: bool
    release: proc() {.closure.}

method install(binding: RemoteModule, a: Agent): seq[ControlDeclaration] =
  if binding.kind == rkControl: a.requireControl(cmRemote)
  @[]

proc interactiveGrant*(): OperatorGrant =
  ## Explicit opt-in to model calls, projected output and cooperative interruption.
  OperatorGrant(allowTurn: true, allowCancel: true, allowIntervention: true, allowText: true)

proc modelSelector(providers: seq[NamedProvider]): ControlDeclaration =
  ## Only a public host alias crosses this boundary. The runtime validates the
  ## underlying provider choice again against the immutable selection policy.
  var names: seq[string]
  for entry in providers: names.add(entry.name)
  proc current(a: Agent): string =
    for entry in providers:
      if entry.provider == a.provider: return entry.name
  var item = declareControl[string]("model-choice", "Modèle autorisé", {cmRemote},
    proc(a: Agent, name: string, channel: ControlMode): Future[string] {.async.} =
      let selected = providers[names.find(name)].provider
      a.prepareSetting(channel, "model-choice", current(a), name)
      a.applyRuntimeConfig(%*{"provider": {"kind": selected.providerKind(),
        "model": selected.resolvedModel()}}, channel)
      return "Modèle actif = " & current(a),
    accepts = proc(name: string): bool = name in names,
    permitted = proc(a: Agent): bool = a.canConfigure(cfgProvider))
  item.choices = names
  item.asSetting(dlDetailed, current, handlerRecordsReceipt = true, liveRemote = true)

proc control(transport: Transport, id, host, tokenEnv: string, port: int,
    crypto: RemoteCrypto, settings: bool, grant: OperatorGrant, leaseMs: int): ControlModule =
  let m = RemoteModule(kind: rkControl, remoteControl: true, remoteSettings: settings,
    transport: transport, host: host, port: port, id: id, tokenEnv: tokenEnv, crypto: crypto,
    remoteLabel: "Contrôle " & $transport, remoteCatalogue: modelSelector)
  when defined(nimagentBundle): m.companion = "nimagent:companion:v1:control"
  m.create = proc(a: Agent): Service =
    var permissions = grant
    if settings:
      # Only the built-in composition declarations, never an arbitrary module command.
      for item in a.config.control.get.commands:
        if cmRemote in item.channels and (item.isRemoteSetting or item.id in ["settings", "activity"]):
          if item.id notin permissions.controls: permissions.controls.add(item.id)
    let link = newOperatorLink(a, permissions)
    let endpoint = controlConsoleEndpoint(id, a.name, link, leaseMs)
    result.endpoint = endpoint
    result.endpoint.invoke = proc(action: string, payload: JsonNode): JsonNode =
      result = endpoint.invoke(action, payload)
      if action in ["connect", "poll"] and settings and permissions.allowText and
          result{"activeRequest"}.getBiggestInt == 0:
        result["level"] = %($a.detailLevel)
        result["settings"] = newJArray()
        for row in a.settingList(cmRemote, dlExpert, liveOnly = true):
          if row.id in permissions.controls:
            result["settings"].add(%*{"id": row.id, "level": $row.level,
              "hint": row.hint, "value": row.value})
    result.stop = proc() = link.close()
    result.join = proc(): Future[void] = link.waitIdle()
  ControlModule(binding: m)

proc telemetry(transport: Transport, id, host, tokenEnv: string, port: int,
    crypto: RemoteCrypto, capacity: int, kinds, fullKinds: set[JournalEventKind]): ControlModule =
  let m = RemoteModule(kind: rkTelemetry, transport: transport, host: host, port: port,
    id: id, tokenEnv: tokenEnv, crypto: crypto, remoteLabel: "Télémétrie " & $transport)
  when defined(nimagentBundle): m.companion = "nimagent:companion:v1:telemetry"
  m.create = proc(a: Agent): Service =
    let feed = newTraceFeed(a.journal, a.session.sessionId, kinds = kinds,
      fullKinds = fullKinds, capacity = capacity)
    result.endpoint = traceConsoleEndpoint(id, a.name, feed)
    result.stop = proc() = feed.close()
  ControlModule(binding: m)

proc httpControl*(id = "agent", port = -1, host = "127.0.0.1",
    tokenEnv = "NIMAGENT_CONTROL_TOKEN", crypto = RemoteCrypto(), settings = true,
    grant = OperatorGrant(allowText: true), leaseMs = 30_000): ControlModule =
  ## Public settings only by default. Supply interactiveGrant() for turns.
  control(viaHttp, id, host, tokenEnv, port, crypto, settings, grant, leaseMs)

proc socketControl*(id = "agent", port = -1, host = "127.0.0.1",
    tokenEnv = "NIMAGENT_CONTROL_TOKEN", crypto = RemoteCrypto(), settings = true,
    grant = OperatorGrant(allowText: true), leaseMs = 30_000): ControlModule =
  control(viaSocket, id, host, tokenEnv, port, crypto, settings, grant, leaseMs)

proc httpTelemetry*(id = "agent", port = -1, host = "127.0.0.1",
    tokenEnv = "NIMAGENT_TELEMETRY_TOKEN", crypto = RemoteCrypto(), capacity = 128,
    kinds: set[JournalEventKind] = {}, fullKinds: set[JournalEventKind] = {}): ControlModule =
  ## Future journal events. Metadata only unless the host names fullKinds.
  telemetry(viaHttp, id, host, tokenEnv, port, crypto, capacity, kinds, fullKinds)

proc socketTelemetry*(id = "agent", port = -1, host = "127.0.0.1",
    tokenEnv = "NIMAGENT_TELEMETRY_TOKEN", crypto = RemoteCrypto(), capacity = 128,
    kinds: set[JournalEventKind] = {}, fullKinds: set[JournalEventKind] = {}): ControlModule =
  telemetry(viaSocket, id, host, tokenEnv, port, crypto, capacity, kinds, fullKinds)

proc close*(server: RemoteServer) =
  if server == nil or server.closed: return
  server.closed = true
  for listener in server.listeners: listener.close()
  for service in server.services: service.stop()

proc waitClosed*(server: RemoteServer) {.async.} =
  if not server.closed: raise newException(ValueError, "Close the remote server before joining")
  for listener in server.listeners:
    if listener != nil: await listener.waitClosed()
  for service in server.services:
    if service.join != nil: await service.join()
  if server.release != nil: server.release()

proc port*(server: RemoteServer, kind: RemoteKind): Port =
  let listener = server.listeners[kind]
  if listener == nil: raise newException(ValueError, "Module absent")
  listener.port

proc startRemote*(a: Agent): RemoteServer =
  ## Explicit lifecycle, one dispatcher and one operator per agent.
  a.requireModuleIdle()
  if a.config.control.isNone or not a.hasConstructionControl(a.config.control.get):
    raise newException(ValueError, "Missing or modified remote declaration")
  result = RemoteServer()
  var id, previousToken: string
  try:
    for spec in a.config.control.get.modules:
      if not (spec.binding of RemoteModule): continue
      let m = RemoteModule(spec.binding)
      let token = getEnv(m.tokenEnv)
      if result.listeners[m.kind] != nil or (id.len > 0 and
          (id != m.id or tokenEquals(token, previousToken))):
        raise newException(ValueError, "Use a single agent id and distinct channels and tokens")
      let peer = remotePeer(m.id, m.kind, m.transport, token, m.host, m.port, m.crypto)
      if m.kind == rkControl: result.release = a.claimOperator()
      let service = m.create(a)
      result.services.add(service)
      result.listeners[m.kind] = listenRemote(peer, service.endpoint)
      id = m.id
      previousToken = token
    if result.services.len == 0: raise newException(ValueError, "Declare a remote module")
  except CatchableError:
    result.close()
    if result.release != nil: result.release()
    raise

proc serveRemote*(a: Agent) =
  ## Foreground host. Embedders should use startRemote, close and waitClosed.
  let server = a.startRemote()
  try:
    var pending: Future[void]
    for listener in server.listeners:
      if listener != nil:
        pending = if pending == nil: listener.running else: pending or listener.running
    waitFor pending
  finally:
    server.close()
    waitFor server.waitClosed()
