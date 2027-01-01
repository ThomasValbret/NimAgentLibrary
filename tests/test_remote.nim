import std/[asyncdispatch, json, os, strutils, unittest]
import nimagent
import nimagent/remote
import "nimagent/interface/terminal"
import nimagent/controls/declarations
import nimagent/remote/controller

const
  tokenA = repeat("a", 48)
  tokenB = repeat("b", 48)
  varA = "NIMAGENT_TEST_REMOTE_CONTROL"
  varB = "NIMAGENT_TEST_REMOTE_TELEMETRY"

proc setTokens() =
  putEnv(varA, tokenA)
  putEnv(varB, tokenB)

proc controlFrame(hello: JsonNode, id, value: string, request = 1): JsonNode =
  let conn = hello["connection"]
  %*{"connection": conn, "frame": {"version": 1, "session": hello["session"],
    "connection": conn, "request": request, "kind": "control", "control": id, "text": value}}

proc exercise(ct, tt: Transport, serverKeys = RemoteCrypto(), clientKeys = RemoteCrypto()) =
  setTokens()
  let c = if ct == viaHttp: httpControl(port = 0, tokenEnv = varA, crypto = serverKeys)
          else: socketControl(port = 0, tokenEnv = varA, crypto = serverKeys)
  let t = if tt == viaHttp: httpTelemetry(port = 0, tokenEnv = varB, crypto = serverKeys)
          else: socketTelemetry(port = 0, tokenEnv = varB, crypto = serverKeys)
  let a = newAgent(modules = [t, memory(6), lifecycle(8), planning(), c], offline = true)
  let server = a.startRemote()
  defer:
    server.close()
    waitFor server.waitClosed()
  expect ValueError: discard a.startRemote()
  let ctl = remotePeer("agent", rkControl, ct, tokenA, port = server.port(rkControl).int, crypto = clientKeys)
  let tel = remotePeer("agent", rkTelemetry, tt, tokenB, port = server.port(rkTelemetry).int, crypto = clientKeys)
  expect CatchableError:
    discard waitFor remotePeer("agent", rkControl, ct, tokenB, port = server.port(rkControl).int,
      crypto = clientKeys).call("connect", newJObject())
  expect CatchableError:
    discard waitFor tel.call("connect", newJObject())
  expect CatchableError:
    discard waitFor remotePeer("agent", rkControl, tt, tokenB, port = server.port(rkTelemetry).int,
      crypto = clientKeys).call("connect", newJObject())
  if clientKeys.outgoing != nil:
    expect CatchableError:
      discard waitFor remotePeer("agent", rkControl, ct, tokenA, port = server.port(rkControl).int,
        crypto = duplex(clientKeys.incoming)).call("connect", newJObject())
  expect CatchableError:
    discard waitFor ctl.call("read", %*{"after": 0})
  let hello = waitFor ctl.call("connect", newJObject())
  check hello["capabilities"]["turn"].getBool == false
  check hello["level"].getStr == "simple"
  check hello["settings"].len == 4
  let change = controlFrame(hello, "steps", "3")
  let ack = waitFor ctl.call("submit", change)
  check ack["kind"].getStr == "ack"
  check a.config.maxSteps == 3
  check (waitFor ctl.call("submit", change))["code"].getStr == "request_sequence"
  let conn = hello["connection"]
  let state = waitFor ctl.call("poll", %*{"connection": conn, "after": 0})
  check state["lastReceipt"]["status"].getStr == "returned"
  check (waitFor ctl.call("submit", controlFrame(hello, "steps", "9", 2)))["kind"].getStr == "ack"
  check (waitFor ctl.call("poll", %*{"connection": conn, "after": 0}))["lastReceipt"]["status"].getStr == "exception"
  check a.config.maxSteps == 3
  check (waitFor ctl.call("submit", controlFrame(hello, "shell", "never", 3)))["code"].getStr == "control_refused"
  discard a.journal.emitEvent(jekRunStarted, message = "private-prompt")
  let trace = waitFor tel.call("read", %*{"after": 0})
  check trace["records"].len == 2
  check "private-prompt" notin $trace
  check a.journal.events[^2].attributes["channel"].getStr == "cmRemote"
  check (waitFor tel.call("read", %*{"after": 2}))["records"].len == 0
  discard waitFor ctl.call("disconnect", %*{"connection": conn})
  expect CatchableError:
    discard waitFor ctl.call("poll", %*{"connection": conn, "after": 0})

suite "Governed agent transports":
  test "HTTP control + socket telemetry, then the reverse":
    exercise(viaHttp, viaSocket)
    exercise(viaSocket, viaHttp)

  test "telemetry alone grants no control":
    setTokens()
    let a = newAgent(modules = [httpTelemetry(port = 0, tokenEnv = varB)], offline = true)
    check not a.allowsControl(cmRemote)
    let server = a.startRemote()
    defer:
      server.close()
      waitFor server.waitClosed()
    let telemetry = remotePeer("agent", rkTelemetry, viaHttp, tokenB, port = server.port(rkTelemetry).int)
    check (waitFor telemetry.call("read", %*{"after": 0}))["records"].len == 0
    expect ValueError: discard server.port(rkControl)

  test "missing tokens, duplicate capabilities, shared secrets and unsafe routes fail closed":
    setTokens()
    let a = newAgent(modules = [httpControl(port = 0, tokenEnv = varA),
      socketTelemetry(port = 0, tokenEnv = varA)], offline = true)
    expect ValueError: discard a.startRemote()
    delEnv(varA)
    expect ValueError: discard a.startRemote()
    expect ValueError: discard newAgent(modules = [httpControl(), socketControl()], offline = true)
    expect ValueError: discard remotePeer("agent", rkTelemetry, viaSocket, tokenA, "192.0.2.1")
    expect ValueError: discard remotePeer("agent", rkControl, viaHttp, tokenA, "0.0.0.0")
    expect ValueError: discard remotePeer("agent", rkControl, viaHttp, "short")

  test "local and remote operators share settings but only one can start":
    setTokens()
    let a = newAgent(modules = [tui(), cli(), memory(7), lifecycle(9),
      httpControl(port = 0, tokenEnv = varA)], offline = true)
    discard waitFor a.invokeControl("steps", "4", cmArguments)
    let server = a.startRemote()
    expect ValueError: discard a.start()
    let ctl = remotePeer("agent", rkControl, viaHttp, tokenA, port = server.port(rkControl).int)
    let hello = waitFor ctl.call("connect", newJObject())
    var steps = ""
    for entry in hello["settings"]:
      if entry["id"].getStr == "steps": steps = entry["value"].getStr
    check steps == "4"
    discard waitFor ctl.call("submit", controlFrame(hello, "recent", "2"))
    server.close()
    waitFor server.waitClosed()
    check a.config.contextBudget.preferredRecentTurns == 2
    check "Tours récents en contexte = 2" in (waitFor a.invokeControl("level", "expert", cmInteractive))
    let next = a.startRemote()
    next.close()
    waitFor next.waitClosed()

  test "unrecognized fleet fields and duplicate ids never become targets":
    setTokens()
    let spec = %*{"id": "test", "control": {"tokenEnv": varA, "url": "not-allowed"}}
    expect ValueError: discard fleetEndpoints(%*{"agents": [spec]})
    spec["control"].delete("url")
    expect ValueError: discard fleetEndpoints(%*{"agents": [spec, spec]})
    spec["control"]["transport"] = %"unsupported"
    expect ValueError: discard fleetEndpoints(%*{"agents": [spec]})

  test "live settings can be disabled independently":
    setTokens()
    let a = newAgent(modules = [lifecycle(), socketControl(port = 0, tokenEnv = varA,
      settings = false)], offline = true)
    let server = a.startRemote()
    defer:
      server.close()
      waitFor server.waitClosed()
    let ctl = remotePeer("agent", rkControl, viaSocket, tokenA, port = server.port(rkControl).int)
    let hello = waitFor ctl.call("connect", newJObject())
    check hello["capabilities"]["controls"].len == 0
    check not hello.hasKey("settings")
    check (waitFor ctl.call("submit", controlFrame(hello, "steps", "3")))["kind"].getStr == "reject"

  when NimAgentWithOllama:
    test "only configured provider aliases can be selected":
      setTokens()
      let a = newAgent(modules = [httpControl(port = 0, tokenEnv = varA)],
        providers = [(name: "small", provider: ollama("alpha")),
          (name: "large", provider: ollama("beta"))], providerName = "small")
      let server = a.startRemote()
      defer:
        server.close()
        waitFor server.waitClosed()
      let peer = remotePeer("agent", rkControl, viaHttp, tokenA, port = server.port(rkControl).int)
      let hello = waitFor peer.call("connect", newJObject())
      discard waitFor peer.call("submit", controlFrame(hello, "model-choice", "large"))
      check a.provider.resolvedModel() == "beta"
      discard waitFor peer.call("submit", controlFrame(hello, "model-choice", "unknown", 2))
      check a.provider.resolvedModel() == "beta"

  test "authenticated encryption with separate keys per direction":
    let path = getEnv("NIMAGENT_TEST_SODIUM_PATH")
    if path.len == 0: skip()
    else:
      let sodium = openAsymmetricTransfer(path)
      defer: sodium.close()
      let a = sodium.generateTransferKeyPair()
      let b = sodium.generateTransferKeyPair()
      let c = sodium.generateTransferKeyPair()
      let d = sodium.generateTransferKeyPair()
      let server = RemoteCrypto(incoming: peerKeys(sodium, a.privateKey, b.publicKey),
        outgoing: peerKeys(sodium, c.privateKey, d.publicKey))
      let client = RemoteCrypto(incoming: peerKeys(sodium, d.privateKey, c.publicKey),
        outgoing: peerKeys(sodium, b.privateKey, a.publicKey))
      exercise(viaHttp, viaHttp, server, client)
      exercise(viaSocket, viaSocket, server, client)
      proc asHex(bytes: array[32, byte]): string =
        for value in bytes: result.add(toHex(value, 2))
      putEnv("TEST_RX_PRIVATE", asHex(cast[TransferPublicKey](d.privateKey)))
      putEnv("TEST_TX_PRIVATE", asHex(cast[TransferPublicKey](b.privateKey)))
      putEnv("TEST_RX_PUBLIC", asHex(a.publicKey))
      putEnv("TEST_TX_PUBLIC", asHex(c.publicKey))
      let agent = newAgent(modules = [socketControl(tokenEnv = varA, port = 0, crypto = server)],
        offline = true)
      let host = agent.startRemote()
      defer:
        host.close()
        waitFor host.waitClosed()
      let route = %*{"id": "agent", "control": {"transport": "socket", "tokenEnv": varA,
        "port": host.port(rkControl).int,
        "incoming": {"privateEnv": "TEST_RX_PRIVATE", "peerEnv": "TEST_TX_PUBLIC"},
        "outgoing": {"privateEnv": "TEST_TX_PRIVATE", "peerEnv": "TEST_RX_PUBLIC"}}}
      let bridge = fleetEndpoints(%*{"agents": [route]}, sodium)[0]
      let hello = waitFor bridge.invokeAsync("connect", newJObject())
      check hello["capabilities"]["controls"].len >= 1
      expect CatchableError:
        discard server.incoming.unprotect("control", client.outgoing.protect("telemetry", "payload"))
