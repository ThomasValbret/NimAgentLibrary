## Fleet adapter. The browser never supplies a network address or a peer key.
import std/[json, os, strutils, asyncdispatch]
import ../experimental/browser_console
import ./transport
export browser_console

const nimagentConsole* {.strdefine.} = "both"
when nimagentConsole notin ["both", "control", "telemetry"]:
  {.error: "nimagentConsole expects both, control or telemetry".}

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

proc bridge(peer: RemotePeer, id, label: string, kind: RemoteKind, protocol: Transport): ConsoleEndpoint =
  let display = if kind == rkControl: "control" else: "trace"
  ConsoleEndpoint(id: id & "-" & display, kind: display, label: label, agentId: id,
    transport: $protocol, invokeAsync: proc(action: string, payload: JsonNode): Future[JsonNode] =
      peer.call(action, payload))

proc fleetEndpoints*(config: JsonNode, sodium: AsymmetricTransfer = nil): seq[ConsoleEndpoint] =
  ## Read only secrets belonging to the selected build profile.
  config.fields(["agents"])
  let agents = config{"agents"}
  if agents == nil or agents.kind != JArray or agents.len notin 1..32: invalid()
  var ids: seq[string]
  for entry in agents:
    entry.fields(["id", "label", "control", "telemetry"])
    let id = entry.stringField("id")
    let label = entry.stringField("label", id)
    if id in ids or id.len notin 1..48 or not id.allCharsInSet(IdentChars + {'-'}) or
        label.len notin 1..128 or not (entry.hasKey("control") or entry.hasKey("telemetry")): invalid()
    ids.add(id)
    var previousToken: string
    for kind in RemoteKind:
      if nimagentConsole != "both" and $kind != nimagentConsole: continue
      if not entry.hasKey($kind): continue
      let spec = entry[$kind]
      spec.fields(["transport", "host", "port", "tokenEnv", "incoming", "outgoing"])
      let protocol = case spec.stringField("transport", "http")
        of "http": viaHttp
        of "socket": viaSocket
        else: invalid()
      let host = spec.stringField("host", "127.0.0.1")
      let port = if spec.hasKey("port"): spec.consoleInteger("port") else: defaultPort(kind, protocol).int64
      if port notin 1..65535: invalid()
      let token = getEnv(spec.envName("tokenEnv", "NIMAGENT_" & ($kind).toUpperAscii() & "_TOKEN"))
      if tokenEquals(previousToken, token): invalid()
      previousToken = token
      var crypto: RemoteCrypto
      if spec.hasKey("incoming"): crypto.incoming = keys(spec["incoming"], sodium)
      if spec.hasKey("outgoing"): crypto.outgoing = keys(spec["outgoing"], sodium)
      let peer = remotePeer(id, kind, protocol, token, host, port.int, crypto)
      result.add(bridge(peer, id, label, kind, protocol))
  if result.len notin 1..32: invalid()

proc startFleet*(path: string, port = Port(0), sodium: AsymmetricTransfer = nil): BrowserConsole =
  if getFileSize(path) notin 1..131_072: invalid()
  let raw = readFile(path)
  if not shallowJson(raw): invalid()
  startBrowserConsole(fleetEndpoints(parseJson(raw), sodium), port)

when isMainModule:
  proc main() =
    if paramCount() != 1: quit("Usage: console fleet.json", 2)
    var sodium: AsymmetricTransfer
    let path = getEnv("NIMAGENT_SODIUM")
    if path.len > 0: sodium = openAsymmetricTransfer(path)
    defer: sodium.close()
    let console = startFleet(paramStr(1), sodium = sodium)
    defer: console.close()
    echo console.consoleUrl()
    echo console.accessToken()
    flushFile(stdout)
    while true: poll(1000)
  try:
    main()
  except CatchableError:
    quit("Console indisponible. Vérifiez le fichier de flotte, les jetons et les clés.", 1)
