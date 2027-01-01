## One challenge and one call per connection. No redirects, retries or negotiation.
import ../core/features
import ../utils/platform
when NimAgentNoNetwork:
  {.error: "Remote interfaces require a network profile".}
import std/[asyncdispatch, asyncnet, net, json, strutils, sysrand, unicode, monotimes, times]
import ../utils/digest
import ../experimental/console_contract
import ./crypto
export crypto, console_contract, Port

const nimagentDirection* {.strdefine.} = "both"
when nimagentDirection notin ["both", "controller", "agent"]:
  {.error: "nimagentDirection expects both, agent or controller".}

type
  Direction* = enum automatic = "auto", fromAgent = "agent", fromController = "controller"
  Transport* = enum viaHttp = "http", viaSocket = "socket"
  RemoteKind* = enum rkControl = "control", rkTelemetry = "telemetry", rkInference = "inference"
  RemotePeer* = object
    id: string
    kind: RemoteKind
    transport: Transport
    host, token: string
    port: Port
    crypto: RemoteCrypto
  Listener* = ref object
    peer: RemotePeer
    endpoint: ConsoleEndpoint
    handler: proc(s: AsyncSocket): Future[void] {.closure.}
    socket: AsyncSocket
    clients: seq[AsyncSocket]
    serving, clock: Future[void]
    closed: bool

const
  MaxCall = 65_536
  MaxResult = 2_097_152
  TimeoutMs = 5000
  MaxHeader = 4096
  MaxClients = 16

proc refused() {.noreturn.} =
  raise newException(ValueError, "Remote exchange refused")

proc defaultPort*(kind: RemoteKind, transport: Transport): Port =
  if kind == rkInference: Port(9415 + ord(transport))
  else: Port(9411 + ord(kind) + 2 * ord(transport))

proc resolveDirection*(direction: Direction, port: int): Direction =
  # Port zero is an explicit request for a local ephemeral listener.
  result = direction
  if result == automatic:
    result = if nimagentDirection == "controller" or port == 0: fromController else: fromAgent
  if (nimagentDirection != "both" and $result != nimagentDirection) or
      (port == 0 and result == fromAgent):
    raise newException(ValueError, "Direction unavailable or missing destination port")

proc parseAddress*(address: string, transport: Transport, fallbackPort: int): tuple[host: string, port: int] =
  ## A numeric address or root HTTP URL. Never follow redirects, paths or userinfo.
  var value = address
  if transport == viaHttp and value.startsWith("http://"):
    value.removePrefix("http://")
    value.removeSuffix("/")
  let fields = value.split(':')
  if fields.len notin 1..2 or fields[0].len notin 7..15 or
      not fields[0].allCharsInSet(Digits + {'.'}) or parseIpAddress(fields[0]).family != IpAddressFamily.IPv4 or
      $parseIpAddress(fields[0]) != fields[0]: refused()
  result = (fields[0], fallbackPort)
  if fields.len == 2:
    if fields[1].len notin 1..5 or not fields[1].allCharsInSet(Digits): refused()
    result.port = parseInt(fields[1])
    if result.port notin 1..65535: refused()

proc remotePeer*(id: string, kind: RemoteKind, transport: Transport, token: string,
    host = "127.0.0.1", port = -1, crypto = RemoteCrypto()): RemotePeer =
  ## Numeric IPv4 only. Zero is reserved for an ephemeral listening port.
  if id.len notin 1..48 or not id.allCharsInSet(IdentChars + {'-'}) or
      token.len notin 32..256 or not token.allCharsInSet({'!'..'~'}) or
      port notin -1..65535 or parseIpAddress(host).family != IpAddressFamily.IPv4:
    raise newException(ValueError, "Check agent id, IPv4, port and 32–256 character token")
  if host != "127.0.0.1" and (crypto.incoming == nil or crypto.outgoing == nil):
    raise newException(ValueError, "Both directions require pinned encryption outside loopback")
  RemotePeer(id: id, kind: kind, transport: transport, token: token, host: host,
    port: (if port < 0: defaultPort(kind, transport) else: Port(port)), crypto: crypto)

proc channel(p: RemotePeer): string =
  "nimagent/v1/" & p.id & "/" & $p.kind & "/" & $p.transport

proc checkAction(p: RemotePeer, action: string, payload: JsonNode) =
  if payload == nil or payload.kind != JObject: refused()
  if action == "status" and payload.len == 0 and p.kind != rkInference: return
  case p.kind
  of rkControl:
    if action notin ["connect", "submit", "poll", "disconnect"]: refused()
  of rkInference:
    if action == "profile":
      if payload.len != 1 or not payload.hasKey("name") or payload["name"].kind != JString: refused()
    elif action != "generate": refused()
  of rkTelemetry:
    if action != "read" or payload.len != 1 or not payload.hasKey("after"): refused()

proc fresh(): string =
  var bytes: array[24, byte]
  if not urandom(bytes): refused()
  for b in bytes: result.add(toHex(b, 2))

proc checkId(s: string) =
  if s.len != 48 or not s.allCharsInSet(HexDigits): refused()

proc jsonObject(data: string): JsonNode =
  if not shallowJson(data) or validateUtf8(data) >= 0: refused()
  result = parseJson(data)
  if result.kind != JObject: refused()

proc startLine(phase: string, reply: bool): string =
  if reply: "HTTP/1.1 200 OK"
  else: "POST /v1/" & phase & " HTTP/1.1"

proc sendPacket(s: AsyncSocket, p: RemotePeer, phase, data: string,
    reply = false): Future[void] {.async.} =
  let n = data.len
  if n notin 1..(if phase == "result" or (reply and phase != "wait"): MaxResult else: MaxCall): refused()
  var header = ""
  case p.transport
  of viaSocket:
    for shift in [24, 16, 8, 0]: header.add(char((n shr shift) and 255))
  of viaHttp:
    header = startLine(phase, reply) & "\r\n"
    if not reply: header.add("Host: " & p.host & ":" & $p.port.int & "\r\n")
    header.add("Content-Type: application/octet-stream\r\nContent-Length: " & $n &
      "\r\nCache-Control: no-store\r\nConnection: " &
      (if phase in ["challenge", "offer", "wait"]: "keep-alive" else: "close") & "\r\n\r\n")
  await s.send(header & data)

proc receive(s: AsyncSocket, p: RemotePeer, phase: string, limit: int,
    reply = false): Future[string] {.async.} =
  ## Deliberately narrow HTTP/1.1 subset. Bound headers and body before parsing.
  var buf = ""
  var n = 0
  case p.transport
  of viaSocket:
    while buf.len < 4:
      let chunk = await s.recv(4 - buf.len)
      if chunk.len == 0: refused()
      buf.add(chunk)
    for ch in buf:
      if n > limit shr 8: refused()
      n = (n shl 8) or ord(ch)
    buf.setLen(0)
  of viaHttp:
    var stop = -1
    while stop < 0:
      let chunk = await s.recv(MaxHeader - buf.len)
      if chunk.len == 0: refused()
      buf.add(chunk)
      stop = buf.find("\r\n\r\n")
      if stop < 0 and buf.len >= MaxHeader: refused()
    let lines = buf[0..<stop].split("\r\n")
    if lines[0] != startLine(phase, reply): refused()
    var seen: seq[string]
    for i in 1..<lines.len:
      let colon = lines[i].find(':')
      if colon < 1: refused()
      let field = lines[i][0..<colon].toLowerAscii()
      let value = strutils.strip(lines[i][colon+1..^1])
      if field in seen or not field.allCharsInSet(IdentChars + {'-'}): refused()
      seen.add(field)
      case field
      of "content-length":
        if value.len notin 1..8 or not value.allCharsInSet(Digits): refused()
        n = parseInt(value)
      of "content-type":
        if value != "application/octet-stream": refused()
      of "host", "connection", "cache-control", "user-agent", "accept", "accept-encoding": discard
      else: refused()
    if "content-type" notin seen or (not reply and "host" notin seen): refused()
    buf = buf[stop+4..^1]
  if n notin 1..limit or buf.len > n: refused()
  while buf.len < n:
    let chunk = await s.recv(min(n - buf.len, 16384))
    if chunk.len == 0: refused()
    buf.add(chunk)
  return buf

proc exchange(s: AsyncSocket, p: RemotePeer, action: string,
    payload: JsonNode): Future[JsonNode] {.async.} =
  await s.connect(p.host, p.port)
  await s.sendPacket(p, "challenge", p.channel)
  let nonce = await s.receive(p, "challenge", 48, true)
  checkId(nonce)
  let request = fresh()
  let ctx = p.channel & "/" & nonce
  let body = $(%*{"id": request, "token": p.token, "action": action, "payload": payload})
  await s.sendPacket(p, "call", p.crypto.outgoing.protect(ctx & "/request", body))
  let reply = await s.receive(p, "call", MaxResult, true)
  let response = jsonObject(p.crypto.incoming.unprotect(ctx & "/response/" & request, reply))
  if response{"id"}.getStr != request or response{"data"}.isNil or
      response["data"].kind != JObject: refused()
  return response["data"]

proc call*(p: RemotePeer, action: string, payload: JsonNode): Future[JsonNode] {.async.} =
  if p.id.len == 0 or p.port == Port(0): refused()
  p.checkAction(action, payload)
  let s = newAsyncSocket(buffered = false)
  defer: s.close()
  let work = s.exchange(p, action, payload)
  if not await work.withTimeout(if p.kind == rkInference: 125000 else: TimeoutMs): refused()
  return work.read()

proc handle(l: Listener, s: AsyncSocket): Future[void] {.async.} =
  let p = l.peer
  if (await s.receive(p, "challenge", 128)) != p.channel: refused()
  let nonce = fresh()
  await s.sendPacket(p, "challenge", nonce, true)
  let ctx = p.channel & "/" & nonce
  let raw = await s.receive(p, "call", MaxCall)
  let body = jsonObject(p.crypto.incoming.unprotect(ctx & "/request", raw))
  if l.closed or s.isClosed or body.len != 4 or
      not tokenEquals(body{"token"}.getStr, p.token): refused()
  let request = body{"id"}.getStr
  checkId(request)
  let action = body{"action"}.getStr
  p.checkAction(action, body{"payload"})
  let data = if p.kind == rkInference:
               await l.endpoint.invokeAsync(action, body["payload"])
             else: l.endpoint.invoke(action, body["payload"])
  let reply = $(%*{"id": request, "data": data})
  await s.sendPacket(p, "call", p.crypto.outgoing.protect(ctx & "/response/" & request, reply), true)

proc clientLoop(l: Listener, s: AsyncSocket) {.async.} =
  try:
    let work = if l.handler != nil: l.handler(s) else: l.handle(s)
    discard await work.withTimeout(if l.peer.kind == rkInference: 125000 else: TimeoutMs)
  except CatchableError:
    # Never echo keys, frames or handler exceptions to an untrusted peer.
    discard
  finally:
    s.close()
    l.clients.del(l.clients.find(s))

proc acceptLoop(l: Listener) {.async.} =
  while not l.closed:
    try:
      let s = await l.socket.accept()
      if l.closed or l.clients.len >= MaxClients: s.close()
      else:
        l.clients.add(s)
        asyncCheck l.clientLoop(s)
    except CatchableError:
      if not l.closed: raise

proc tickLoop(l: Listener) {.async.} =
  while not l.closed:
    if l.endpoint.tick != nil: l.endpoint.tick()
    await sleepAsync(250)

proc bindPeer(p: RemotePeer, e: ConsoleEndpoint, handler: proc(s: AsyncSocket): Future[void] {.closure.} = nil): Listener =
  let s = newAsyncSocket(buffered = false)
  try:
    when NimAgentPlatformPosix: s.setSockOpt(OptReuseAddr, true)
    s.bindAddr(p.port, p.host)
    s.listen()
    result = Listener(peer: p, endpoint: e, socket: s, handler: handler)
    result.peer.port = s.getLocalAddr()[1]
    result.serving = result.acceptLoop()
    result.clock = result.tickLoop()
  except CatchableError:
    s.close()
    raise

proc listenRemote*(p: RemotePeer, e: ConsoleEndpoint): Listener =
  if p.id.len == 0 or p.kind == rkInference or e.invoke == nil or e.id != p.id or
      e.kind != (if p.kind == rkControl: "control" else: "trace"): refused()
  bindPeer(p, e)

proc listenForInference*(p: RemotePeer, generate: proc(action: string, payload: JsonNode): Future[JsonNode] {.closure.}): Listener =
  if p.id.len == 0 or p.kind != rkInference or generate == nil: refused()
  bindPeer(p, ConsoleEndpoint(invokeAsync: generate))

proc port*(l: Listener): Port = l.peer.port
proc running*(l: Listener): Future[void] = l.serving

proc close*(l: Listener) =
  if l == nil or l.closed: return
  l.closed = true
  if l.socket != nil: l.socket.close()
  for client in l.clients: client.close()
  if l.endpoint.detach != nil: l.endpoint.detach()

proc waitClosed*(l: Listener) {.async.} =
  if not l.closed: refused()
  await l.serving
  await l.clock
  while l.clients.len > 0: await sleepAsync(10)

# Agent-initiated channel. The controller queues only local, authenticated
# browser calls. No command is removed until the agent proves its identity.
type
  Pending = ref object
    request: JsonNode
    answer: Future[JsonNode]
  Inbox* = ref object
    listener: Listener
    pending: seq[Pending]
    active: Pending

proc mac(key, data: string): string =
  ## RFC 2104 HMAC with the SDK's portable SHA-256. Separate wire contexts
  ## for each step. Bearer credentials never travel in this direction.
  let secret = if key.len > 64: parseHexStr(sha256Hex(key)) else: key
  var inner = repeat('\x36', 64)
  var outer = repeat('\x5c', 64)
  for i, c in secret:
    inner[i] = char(ord(inner[i]) xor ord(c))
    outer[i] = char(ord(outer[i]) xor ord(c))
  sha256Hex(outer & parseHexStr(sha256Hex(inner & data)))

proc seal(p: RemotePeer, context, data: string): string =
  let payload = p.crypto.outgoing.protect(context, data)
  mac(p.token, context & "\x00" & payload) & payload

proc unpack(p: RemotePeer, context, packet: string): string =
  if packet.len < 64: refused()
  let payload = packet[64..^1]
  if not tokenEquals(packet[0..<64], mac(p.token, context & "\x00" & payload)): refused()
  p.crypto.incoming.unprotect(context, payload)

proc handleOffer(box: Inbox, p: RemotePeer, s: AsyncSocket) {.async.} =
  let offer = await s.receive(p, "offer", 192)
  let prefix = p.channel & "/offer/"
  if not offer.startsWith(prefix): refused()
  checkId(offer[prefix.len..^1])
  let nonce = fresh()
  await s.sendPacket(p, "offer", nonce, true)
  let context = offer & "/" & nonce
  let proof = await s.receive(p, "wait", 4096)
  if p.unpack(context & "/agent", proof) != "ready": refused()
  let until = getMonoTime() + initDuration(milliseconds = 1500)
  while (box.pending.len == 0 or box.active != nil) and getMonoTime() < until:
    if s.isClosed or box.listener == nil: return
    await sleepAsync(20)
  if s.isClosed or box.listener == nil: return
  if box.pending.len == 0 or box.active != nil:
    await s.sendPacket(p, "wait", p.seal(context & "/command", "{}"), true)
    return
  let job = box.pending[0]
  box.pending.delete(0)
  box.active = job
  try:
    let request = job.request["id"].getStr
    await s.sendPacket(p, "wait", p.seal(context & "/command", $job.request), true)
    let packet = await s.receive(p, "result", MaxResult)
    let reply = jsonObject(p.unpack(context & "/result/" & request, packet))
    if reply{"id"}.getStr != request or reply{"data"} == nil or reply["data"].kind != JObject:
      refused()
    if not job.answer.finished: job.answer.complete(reply["data"])
    await s.sendPacket(p, "result", "ok", true)
  finally:
    if not job.answer.finished: job.answer.complete(nil)
    box.active = nil

proc listenForAgent*(p: RemotePeer): Inbox =
  if p.id.len == 0 or p.kind == rkInference: refused()
  let box = Inbox()
  box.listener = bindPeer(p, ConsoleEndpoint(), proc(s: AsyncSocket): Future[void] =
    handleOffer(box, p, s))
  box

proc port*(box: Inbox): Port = box.listener.port

proc close*(box: Inbox) =
  if box == nil or box.listener == nil: return
  box.listener.close()
  box.listener = nil
  if box.active != nil and not box.active.answer.finished: box.active.answer.complete(nil)
  for job in box.pending:
    if not job.answer.finished: job.answer.complete(nil)
  box.pending.setLen(0)

proc call*(box: Inbox, action: string, payload: JsonNode): Future[JsonNode] {.async.} =
  if box == nil or box.listener == nil or box.pending.len >= 8: refused()
  box.listener.peer.checkAction(action, payload)
  let job = Pending(request: %*{"id": fresh(), "action": action, "payload": payload},
    answer: newFuture[JsonNode]("agent.offer"))
  box.pending.add(job)
  if not await job.answer.withTimeout(TimeoutMs):
    let index = box.pending.find(job)
    if index >= 0: box.pending.delete(index)
    if not job.answer.finished: job.answer.complete(nil)
    refused()
  result = job.answer.read()
  if result == nil: refused()

proc offer(l: Listener, s: AsyncSocket) {.async.} =
  let p = l.peer
  await s.connect(p.host, p.port)
  let offer = p.channel & "/offer/" & fresh()
  await s.sendPacket(p, "offer", offer)
  let nonce = await s.receive(p, "offer", 48, true)
  checkId(nonce)
  let context = offer & "/" & nonce
  await s.sendPacket(p, "wait", p.seal(context & "/agent", "ready"))
  let packet = await s.receive(p, "wait", MaxCall, true)
  let body = jsonObject(p.unpack(context & "/command", packet))
  if body.len == 0: return
  if l.closed or s.isClosed or body.len != 3: refused()
  let request = body{"id"}.getStr
  checkId(request)
  let action = body{"action"}.getStr
  p.checkAction(action, body{"payload"})
  let data = l.endpoint.invoke(action, body["payload"])
  let reply = $(%*{"id": request, "data": data})
  await s.sendPacket(p, "result", p.seal(context & "/result/" & request, reply))
  discard await s.receive(p, "result", 8, true)

proc offerLoop(l: Listener) {.async.} =
  # Retry rendezvous only. A lost command or reply is never resubmitted.
  var backoff = 100
  while not l.closed:
    let s = newAsyncSocket(buffered = false)
    l.socket = s
    try:
      if not await l.offer(s).withTimeout(TimeoutMs): refused()
      backoff = 100
    except CatchableError:
      if not l.closed:
        await sleepAsync(backoff)
        backoff = min(1500, backoff * 2)
    finally:
      s.close()

proc joinConsole*(p: RemotePeer, e: ConsoleEndpoint): Listener =
  if p.id.len == 0 or p.kind == rkInference or p.port == Port(0) or e.id != p.id or e.invoke == nil or
      e.kind != (if p.kind == rkControl: "control" else: "trace"): refused()
  result = Listener(peer: p, endpoint: e)
  result.serving = result.offerLoop()
  result.clock = result.tickLoop()
