## Fleet adapter. The browser never supplies a network address or a peer key.
import std/[json, os, strutils, asyncdispatch]
import ../experimental/browser_console
from "../interface/identity" import Crest, Vista, inlineSvg, symbolSvg, themeCss
import ./[transport, preferences]
export browser_console

const nimagentConsole* {.strdefine.} = "both"
when nimagentConsole notin ["both", "control", "telemetry"]:
  {.error: "nimagentConsole expects both, control or telemetry".}

when defined(nimagentRelay) and nimagentConsole != "telemetry":
  import ./relay_host

proc invalid() {.noreturn.} =
  raise newException(ValueError, "Invalid remote fleet definition")

proc fields(n: JsonNode, allowed: openArray[string]) =
  if n == nil or n.kind != JObject: invalid()
  for name in n.keys:
    if name notin allowed: invalid()

proc stringField(n: JsonNode, key: string, fallback = ""): string =
  if not n.hasKey(key): return fallback
  if n[key].kind != JString or n[key].getStr.len == 0: invalid()
  n[key].getStr

proc envName(n: JsonNode, field: string, fallback = ""): string =
  result = n.stringField(field, fallback)
  if result.len notin 1..128 or not result.allCharsInSet(IdentChars): invalid()

proc keys(spec: JsonNode, sodium: AsymmetricTransfer): PeerKeys =
  spec.fields(["privateEnv", "peerEnv"])
  peerKeysFromEnv(sodium, spec.envName("privateEnv"), spec.envName("peerEnv"))

proc bridge(spec: JsonNode, id, label, location, profile: string, kind: RemoteKind,
    protocol: Transport, index: int, token: string, crypto: RemoteCrypto,
    host: string, port: int): ConsoleEndpoint =
  let display = if kind == rkControl: "control" else: "trace"
  let suffix = if index == 0: "" else: "-" & $(index+1)
  let configured = case spec.stringField("direction", "auto")
    of "auto": automatic
    of "agent": fromAgent
    of "controller": fromController
    else: invalid()
  var direction = configured.resolveDirection(port)
  var addresses: seq[string]
  var peers: seq[RemotePeer]
  proc addAddress(value: string) =
    let target = parseAddress(value, protocol, port)
    let name = (if protocol == viaHttp: "http://" else: "") & target.host & ":" & $target.port
    if name in addresses: invalid()
    addresses.add(name)
    peers.add(remotePeer(id, kind, protocol, token, target.host, target.port, crypto))
  addAddress(host)
  if spec.hasKey("addresses"):
    let entries = spec["addresses"]
    if entries.kind != JArray or entries.len > 15: invalid()
    for entry in entries: addAddress(entry.getStr())
  var current, calls: int
  var inbox: Inbox
  var open = false
  let choices = if configured == automatic and nimagentDirection == "both":
                  @["agent","controller"] else: @[$direction]
  proc network(): JsonNode =
    %*{"direction": $direction, "directions": choices, "address": addresses[current],
      "addresses": addresses, "profile": profile}
  proc start() =
    when nimagentDirection != "controller":
      if direction == fromAgent: inbox = listenForAgent(peers[current])
    open = true
  proc close() =
    if inbox != nil: inbox.close()
    inbox = nil
    open = false
  proc change(payload: JsonNode) =
    payload.fields(["direction", "address"])
    let next = addresses.find(payload.stringField("address"))
    let mode = payload.stringField("direction")
    if not open or calls > 0 or mode notin choices or next < 0: invalid()
    if current == next and $direction == mode: return
    var replacement: Inbox
    when nimagentDirection != "controller":
      if mode == "agent": replacement = listenForAgent(peers[next])
    if inbox != nil: inbox.close()
    inbox = replacement
    current = next
    direction = if mode == "agent": fromAgent else: fromController
  result = ConsoleEndpoint(id: id & "-" & display & suffix, kind: display, label: label, agentId: id,
    routeIndex: index, transport: $protocol, start: start, detach: close,
    invokeAsync: proc(action: string, payload: JsonNode): Future[JsonNode] {.async.} =
      # Local console preferences. No browser-supplied destination or key.
      if action == "network" and payload.len == 0: return network()
      if action == "configure":
        change(payload)
        return network()
      inc calls
      defer: dec calls
      when nimagentDirection == "agent":
        result = await inbox.call(action, payload)
      elif nimagentDirection == "controller":
        result = await peers[current].call(action, payload)
      else:
        if direction == fromAgent: result = await inbox.call(action, payload)
        else: result = await peers[current].call(action, payload)
      if action == "status":
        result["location"] = %location
        result["profile"] = %profile
        result["incoming"] = %(crypto.incoming != nil)
        result["outgoing"] = %(crypto.outgoing != nil)
        result["network"] = network())

type MissingTokenReader* = proc(agent, channel, variable: string): string {.closure.}

proc fleetEndpoints*(config: JsonNode, sodium: AsymmetricTransfer = nil,
    missingToken: MissingTokenReader = nil): seq[ConsoleEndpoint] =
  ## Read only secrets belonging to the selected build profile.
  proc credential(id, channel, variable: string): string =
    result = getEnv(variable)
    if result.len == 0 and missingToken != nil:
      result = missingToken(id, channel, variable)
  config.fields(["agents"])
  let agents = config{"agents"}
  if agents == nil or agents.kind != JArray or agents.len notin 1..32: invalid()
  var ids, tokens: seq[string]
  for entry in agents:
    entry.fields(["id", "label", "location", "control", "telemetry", "relay"])
    let id = entry.stringField("id")
    let label = entry.stringField("label", id)
    if id in ids or id.len notin 1..48 or not id.allCharsInSet(IdentChars + {'-'}) or
        label.len notin 1..128 or not (entry.hasKey("control") or entry.hasKey("telemetry")): invalid()
    ids.add(id)
    let first = result.len
    for kind in [rkControl, rkTelemetry]:
      if nimagentConsole != "both" and $kind != nimagentConsole: continue
      if not entry.hasKey($kind): continue
      let item = entry[$kind]
      let routes = if item.kind == JArray: item else: %*[item]
      if routes.len notin 1..4: invalid()
      for i in 0..<routes.len:
        let spec = routes[i]
        spec.fields(["profile", "transport", "host", "port", "direction", "addresses", "tokenEnv", "incoming", "outgoing"])
        let protocol = case spec.stringField("transport", "http")
          of "http": viaHttp
          of "socket": viaSocket
          else: invalid()
        let host = spec.stringField("host", "127.0.0.1")
        let port = if spec.hasKey("port"): spec.consoleInteger("port") else: defaultPort(kind, protocol).int64
        if port notin 1..65535: invalid()
        let token = credential(id, $kind, spec.envName("tokenEnv", "NIMAGENT_" & ($kind).toUpperAscii() & "_TOKEN"))
        for previous in tokens:
          if tokenEquals(previous, token): invalid()
        tokens.add(token)
        var crypto: RemoteCrypto
        if spec.hasKey("incoming"): crypto.incoming = keys(spec["incoming"], sodium)
        if spec.hasKey("outgoing"): crypto.outgoing = keys(spec["outgoing"], sodium)
        let location = entry.stringField("location", if host == "127.0.0.1": "Boucle locale" else: "Distant")
        let profile = spec.stringField("profile", if protocol == viaHttp: "HTTP" else: "Socket TCP")
        if profile.len > 64 or location.len > 128: invalid()
        result.add(bridge(spec, id, label, location, profile, kind, protocol, i,
          token, crypto, host, port.int))
    when nimagentConsole != "telemetry":
      if entry.hasKey("relay"):
        when defined(nimagentRelay):
          if not entry.hasKey("control"): invalid()
          let spec = entry["relay"]
          spec.fields(["transport", "host", "port", "tokenEnv", "incoming", "outgoing", "vault", "providers"])
          let protocol = case spec.stringField("transport", "http")
            of "http": viaHttp
            of "socket": viaSocket
            else: invalid()
          let token = credential(id, "relay", spec.envName("tokenEnv", "NIMAGENT_RELAY_TOKEN"))
          for previous in tokens:
            if tokenEquals(previous, token): invalid()
          tokens.add(token)
          var crypto: RemoteCrypto
          if spec.hasKey("incoming"): crypto.incoming = keys(spec["incoming"], sodium)
          if spec.hasKey("outgoing"): crypto.outgoing = keys(spec["outgoing"], sodium)
          let port = if spec.hasKey("port"): spec.consoleInteger("port") else: defaultPort(rkInference, protocol).int64
          if port notin 1..65535: invalid()
          let target = parseAddress(spec.stringField("host", "127.0.0.1"), protocol, port.int)
          let peer = remotePeer(id, rkInference, protocol, token, target.host, target.port, crypto)
          result[first] = withRelay(result[first], spec, peer)
        else:
          raise newException(ValueError, "Build the companion with --relay or omit relay configuration")
  if result.len notin 1..32: invalid()

const FleetAssets = ConsoleAssets(
    html: staticRead("console/index.html")
      .replace("<!--crest-->",inlineSvg(Crest)).replace("<!--vista-->",inlineSvg(Vista))
      .replace("<!--pulse-->",symbolSvg(1)).replace("<!--layers-->",symbolSvg(2))
      .replace("<!--sheet-->",symbolSvg(3)).replace("<!--tests-->",symbolSvg(4))
      .replace("<!--terminal-->",symbolSvg(6)),
    css: themeCss() & staticRead("console/style.css"),
    js: staticRead("console/app.js") & "\n" & staticRead("console/fleet.js") & "\n" &
      staticRead("console/telemetry.js") & "\n" & staticRead("console/tests.js") & "\n" & staticRead("console/connections.js"))

proc startFleet*(path: string, port = Port(0), sodium: AsymmetricTransfer = nil,
    missingToken: MissingTokenReader = nil): BrowserConsole =
  if getFileSize(path) notin 1..131_072: invalid()
  let raw = readFile(path)
  if not shallowJson(raw): invalid()
  var endpoints = fleetEndpoints(parseJson(raw), sodium, missingToken)
  for ep in endpoints.mitems: ep = ep.withPreferences(path)
  startBrowserConsole(endpoints, port, FleetAssets)

when isMainModule:
  when not defined(nimagentGuiOnly):
    import ./terminal
  proc main() =
    var pathArg = 1
    when not defined(nimagentGuiOnly):
      if paramCount() == 2 and paramStr(1) == "--tui":
        pathArg = 2
        if paramStr(2).startsWith("http://"):
          runRemoteTerminal((paramStr(2), ""))
          return
    if paramCount() != pathArg or paramStr(pathArg) == "--tui":
      when defined(nimagentGuiOnly): quit("Usage: console fleet.json", 2)
      else: quit("Usage: console [--tui] fleet.json | console --tui http://127.0.0.1:PORT", 2)
    var sodium: AsymmetricTransfer
    let path = getEnv("NIMAGENT_SODIUM")
    if path.len > 0: sodium = openAsymmetricTransfer(path)
    defer: sodium.close()
    let console = startFleet(paramStr(pathArg), sodium = sodium)
    defer: console.close()
    when not defined(nimagentGuiOnly):
      if pathArg == 2:
        when compileOption("threads"):
          var operator: Thread[TerminalLogin]
          createThread(operator, runRemoteTerminal, (console.consoleUrl(), console.accessToken()))
          while operator.running: poll(100)
          operator.joinThread()
          return
        else: quit("Enable threads or attach to a running console with --tui URL", 2)
    echo console.consoleUrl()
    echo console.accessToken()
    flushFile(stdout)
    while true: poll(1000)
  try:
    main()
  except CatchableError:
    quit("Console indisponible. Vérifiez le fichier de flotte, les jetons et les clés.", 1)
