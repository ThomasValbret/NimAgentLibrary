import std/[asyncdispatch, json, options, os, strutils, tempfiles, unittest]
import nimagent
import nimagent/remote
import "nimagent/interface/terminal"
import nimagent/controls/declarations
import nimagent/remote/[controller, locations, relay]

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

type Probe = ref object of LLMProvider
  requests: seq[GenerationOptions]

method providerKind(p: Probe): string = "Probe"
method resolvedModel(p: Probe): string = "fixture"
method knownContextTokens(p: Probe): int = 8192
method supportsProgressiveTransmission(p: Probe): bool = false
method generate(p: Probe, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  p.requests.add(requestOptions)
  return assistantMsg("measured")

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
    test "console switching uses explicit authority and preserves local configuration and locks":
      setTokens()
      var calls = 0
      let resolve = proc(profile: string): Future[LLMProvider] {.async.} =
        inc calls
        if profile != "work": raise newException(ValueError, "Unknown profile")
        return relayModel("beta", tokenEnv = varB)
      let remote = httpControl(port = 0, tokenEnv = varA, grant = interactiveGrant())
      let companion = fullConsole(inference = InferenceResolver(resolve: resolve))
      let direct = ollama("alpha")
      let a = newAgent(model = direct, modules = [tui(), remote, companion])
      expect ValueError: a.applyRuntimeConfig(%*{"model": "outside"}, cmRemote)
      expect ValueError: discard waitFor a.invokeControl("inference", "console/http://elsewhere", cmRemote)
      check a.session.tryAcquireSessionRun("running")
      expect ValueError: discard waitFor a.invokeControl("inference", "console/work", cmRemote)
      a.session.releaseSessionRun("running")
      check calls == 0
      discard waitFor a.invokeControl("inference", "console/work", cmRemote)
      check a.provider.providerKind() == "ConsoleRelay" and a.activeInference == "work"
      check a.journal.events[^1].attributes{"toProfile"}.getStr == "work"
      expect ValueError: discard waitFor a.invokeControl("inference", "console/unknown", cmRemote)
      check a.activeInference == "work" and a.localInference == direct
      discard waitFor a.invokeControl("inference", "agent", cmRemote)
      check a.provider == direct and a.activeInference == "" and calls == 2
      check a.journal.events[^1].attributes{"fromProfile"}.getStr == "work"
      let fixed = newAgent(model = direct, modules = [remote, fullConsole()])
      check not fixed.canSwitchInference()
      let disabled = newAgent(model = direct, modules = [httpControl(settings = false), companion, tui()])
      check not disabled.canSwitchInference()
      let offline = newAgent(offline = true, modules = [remote, companion])
      check not offline.canSwitchInference()
      direct.lockProvider = true
      expect ValueError: discard waitFor a.invokeControl("inference", "console/work", cmRemote)
      check not a.canSwitchInference() and calls == 2 and a.provider == direct

    test "socket inference fetches only approved metadata and holds the session guard":
      setTokens()
      var metadata = 0
      let gate = newFuture[void]("metadata")
      let listener = listenForInference(remotePeer("agent", rkInference, viaSocket, tokenB, port = 0),
        proc(action: string, payload: JsonNode): Future[JsonNode] {.async.} =
          check action == "profile" and payload == %*{"name": "local"}
          inc metadata
          await gate
          return %*{"name": "local", "model": "beta", "family": "ollama",
            "contextTokens": 8192, "maxTokens": 512})
      defer:
        listener.close()
        waitFor listener.waitClosed()
      let resolver = consoleInference(transport = viaSocket, port = listener.port.int,
        tokenEnv = varB, profiles = @["local"])
      let direct = ollama("alpha")
      let a = newAgent(model = direct, modules = [socketControl(port = 0, tokenEnv = varA),
        fullConsole({cpOllama}, inference = resolver)])
      expect ValueError: waitFor a.switchInference("unknown")
      check metadata == 0
      let pending = a.switchInference("local")
      check a.session.isSessionRunBusy and a.provider == direct
      expect ValueError: waitFor a.switchInference("")
      gate.complete()
      waitFor pending
      check metadata == 1 and a.provider.resolvedModel() == "beta"
      check a.provider.options.maxTokens == some(512)
      waitFor a.switchInference("")
      check a.provider == direct and not a.session.isSessionRunBusy

    test "provider lock keeps allowed same-endpoint model selection":
      let first = ollama("alpha")
      first.lockProvider = true
      let a = newAgent(modules = [httpControl(port = 0, tokenEnv = varA)],
        providers = [(name: "small", provider: first), (name: "large", provider: ollama("beta"))],
        providerName = "small")
      discard waitFor a.invokeControl("model-choice", "large", cmRemote)
      check a.provider.resolvedModel() == "beta" and not a.canConfigure(cfgProvider)
      a.provider.lockModel = true
      expect ValueError: discard waitFor a.invokeControl("model-choice", "small", cmRemote)
      check a.provider.resolvedModel() == "beta"

    test "named relay round trip does not set permanent locks":
      setTokens()
      let local = ollama("alpha")
      let remote: LLMProvider = relayModel("beta", tokenEnv = varB)
      let a = newAgent(modules = [httpControl(port = 0, tokenEnv = varA)],
        providers = [(name: "local", provider: local), (name: "remote", provider: remote)], providerName = "local")
      discard waitFor a.invokeControl("model-choice", "remote", cmRemote)
      check a.provider == remote
      discard waitFor a.invokeControl("model-choice", "local", cmRemote)
      check a.provider == local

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

  test "passive fleet discovery, shared route identity and exclusive control owner":
    setTokens()
    let a = newAgent(modules = [httpControl(port = 0, tokenEnv = varA,
      alternatives = @[route(viaSocket, varB, port = 0)]), lifecycle()], offline = true)
    let server = a.startRemote()
    defer:
      server.close()
      waitFor server.waitClosed()
    let peers = fleetEndpoints(%*{"agents": [{"id": "agent", "location": "Atelier",
      "control": [{"direction": "controller", "transport": "http", "port": server.port(rkControl).int, "tokenEnv": varA},
        {"direction": "controller", "profile": "Local", "transport": "socket", "port": server.port(rkControl, 1).int,
         "tokenEnv": varB}]}]})
    check peers.len == 2 and peers[0].id != peers[1].id
    let first = waitFor peers[0].invokeAsync("connect", newJObject())
    let status = waitFor peers[1].invokeAsync("status", newJObject())
    check status["instance"] == first["instance"]
    check status["location"].getStr == "Atelier" and status["profile"].getStr == "Local"
    check not status["incoming"].getBool and not status["outgoing"].getBool
    check tokenB notin $status and not status["calibration"].getBool
    let change = controlFrame(first, "steps", "2")
    expect CatchableError: discard waitFor peers[1].invokeAsync("submit", change)
    check (waitFor peers[0].invokeAsync("submit", change))["kind"].getStr == "ack"
    let second = waitFor peers[1].invokeAsync("connect", newJObject())
    check first["connection"] != second["connection"]
    let newChange = controlFrame(second, "steps", "3", 2)
    expect CatchableError: discard waitFor peers[0].invokeAsync("submit", newChange)
    check (waitFor peers[1].invokeAsync("submit", newChange))["kind"].getStr == "ack"
    check a.config.maxSteps == 3

  test "agent-initiated control and separate collection server, with per-channel TUI settings":
    setTokens()
    for control in [viaHttp, viaSocket]:
      let trace = if control == viaHttp: viaSocket else: viaHttp
      let collector = listenForAgent(remotePeer("agent", rkTelemetry, trace, tokenB, port = 0))
      let console = listenForAgent(remotePeer("agent", rkControl, control, tokenA, port = 0))
      let a = newAgent(modules = [tui(), lifecycle(10),
        (if control == viaHttp: httpControl(tokenEnv = varA) else: socketControl(tokenEnv = varA)),
        (if trace == viaHttp: httpTelemetry(tokenEnv = varB) else: socketTelemetry(tokenEnv = varB))],
        offline = true)
      let hostname = if control == viaHttp: "http://127.0.0.1:" else: "127.0.0.1:"
      expect ValueError: discard waitFor a.invokeControl("control-address", "http://127.0.0.1/private", cmInteractive)
      expect ValueError: discard waitFor a.invokeControl("control-address", "192.0.2.2:90", cmInteractive)
      discard waitFor a.invokeControl("control-direction", "agent", cmInteractive)
      discard waitFor a.invokeControl("control-address", hostname & $console.port.int, cmInteractive)
      discard waitFor a.invokeControl("telemetry-address", "127.0.0.1:" & $collector.port.int, cmInteractive)
      let server = a.startRemote()
      try:
        let hello = waitFor console.call("connect", newJObject())
        let status = waitFor collector.call("status", newJObject())
        check status["instance"] == hello["instance"]
        expect ValueError: discard waitFor collector.call("connect", newJObject())
        let change = controlFrame(hello, "steps", "4")
        check (waitFor console.call("submit", change))["kind"].getStr == "ack"
        check (waitFor console.call("submit", change))["code"].getStr == "request_sequence"
        check a.config.maxSteps == 4
        let events = waitFor collector.call("read", %*{"after": 0})
        check events["records"].len > 0
        collector.close()
        check (waitFor console.call("status", newJObject()))["instance"] == hello["instance"]
      finally:
        server.close()
        console.close()
        collector.close()
        waitFor server.waitClosed()

  test "calibration bounds apply to one request and anonymous recording preserves the journal":
    setTokens()
    let model = Probe(options: defaultGenerationOptions())
    model.options.temperature = some(0.9)
    model.options.maxTokens = some(512)
    let a = newAgent(model = model, modules = [planning(answerOnly), recording(),
      httpControl(port = 0, tokenEnv = varA, grant = interactiveGrant(calibration = true)),
      socketTelemetry(port = 0, tokenEnv = varB)])
    let server = a.startRemote()
    defer:
      server.close()
      waitFor server.waitClosed()
    let ctl = remotePeer("agent", rkControl, viaHttp, tokenA, port = server.port(rkControl).int)
    let tel = remotePeer("agent", rkTelemetry, viaSocket, tokenB, port = server.port(rkTelemetry).int)
    let hello = waitFor ctl.call("connect", newJObject())
    check hello["capabilities"]["calibration"].getBool
    check hello["sampling"]["maxTokens"].getInt == 512
    let conn = hello["connection"]
    var seqNo = 0
    proc turn(samples: JsonNode): JsonNode =
      inc seqNo
      var frame = %*{"version": 1, "session": hello["session"], "connection": conn,
        "request": seqNo, "kind": "turn", "text": "test"}
      if samples != nil:
        frame["kind"] = %"test"
        frame["sampling"] = samples
      waitFor ctl.call("submit", %*{"connection": conn, "frame": frame})
    proc receipt(): JsonNode =
      for attempt in 0..50:
        let state = waitFor ctl.call("poll", %*{"connection": conn, "after": 0})
        if state["activeRequest"].getInt == 0: return state["lastReceipt"]
        waitFor sleepAsync(5)
      raise newException(ValueError, "Missing receipt")
    for bad in [%*{"temperature": -1}, %*{"topP": 0}, %*{"maxTokens": 513},
        %*{"effort": "unknown"}, %*{"timeoutMs": 0}, %*{"maxRetries": 99}, %*{"other": true}]:
      check turn(bad)["code"].getStr == "calibration_refused"
    check model.requests.len == 0
    inc seqNo
    discard waitFor ctl.call("submit", controlFrame(hello, "recording", "anonymous", seqNo))
    check receipt()["status"].getStr == "returned"
    let before = waitFor tel.call("read", %*{"after": 0})
    let count = a.journal.events.len
    let samples = %*{"temperature": 0.25, "topP": 0.8, "maxTokens": 200, "maxRetries": 0}
    check turn(samples)["kind"].getStr == "ack"
    let measured = receipt()
    check measured["sampling"] == samples
    check measured["status"].getStr == "rsCompleted" and measured["text"].getStr == "measured"
    check model.requests.len == 1
    check model.requests[0].temperature == some(0.25)
    check model.requests[0].topP == some(0.8)
    check model.requests[0].maxTokens == some(200) and model.requests[0].maxRetries == 0
    check a.journal.events.len > count
    check (waitFor tel.call("read", %*{"after": before["latestSeq"]}))["records"].len == 0
    inc seqNo
    discard waitFor ctl.call("submit", controlFrame(hello, "recording", "summary", seqNo))
    check receipt()["status"].getStr == "returned"
    check turn(nil)["kind"].getStr == "ack"
    check receipt()["status"].getStr == "rsCompleted"
    check model.requests[^1].temperature == some(0.9) and model.options.temperature == some(0.9)
    let summary = waitFor tel.call("read", %*{"after": before["latestSeq"]})
    check summary["records"].len == 2
    for row in summary["records"]:
      check row["event"]["kind"].getStr in ["jekRunStarted", "jekRunCompleted"]

  test "only declared folders, optional logs and a readable native session copy":
    setTokens()
    let root = expandFilename(createTempDir("nimagent-remote-", ""))
    defer: removeDir(root)
    for name in ["project", "logs", "copies"]: createDir(root / name)
    let dirs = remoteFolders(workspaces = @[("Project", root / "project")],
      traces = @[("Logs", root / "logs")], backups = @[("Archive", root / "copies")])
    expect ValueError: discard newAgent(modules = [dirs], offline = true)
    let a = newAgent(modules = [recording(), dirs, httpControl(port = 0, tokenEnv = varA)], offline = true)
    let server = a.startRemote()
    defer:
      server.close()
      waitFor server.waitClosed()
    let ctl = remotePeer("agent", rkControl, viaHttp, tokenA, port = server.port(rkControl).int)
    let hello = waitFor ctl.call("connect", newJObject())
    check root notin $hello
    var seqNo = 0
    proc change(id, value: string): string =
      inc seqNo
      discard waitFor ctl.call("submit", controlFrame(hello, id, value, seqNo))
      let state = waitFor ctl.call("poll", %*{"connection": hello["connection"], "after": 0})
      check state["lastReceipt"]["request"].getInt == seqNo
      state["lastReceipt"]["status"].getStr
    check change("workspace-folder", root) == "exception"
    expect ValueError: a.applyRuntimeConfig(%*{"workspace": root}, cmRemote)
    check change("workspace-folder", "Project") == "returned"
    check a.getWorkspaceRoot() == root / "project"
    check change("trace-folder", "Logs") == "returned"
    check change("backup-folder", "Archive") == "returned"
    let session = a.session.sessionId
    let meta = a.storage.putArtifact(session, "run", "action", "fixture", "private-blob", "ok")
    a.session.artifactIds.add(meta.artifactId)
    check change("backup-now", "") == "returned"
    var saved = false
    for path in walkDirs(root / "copies" / "session-*"):
      check readFile(path / "COMPLETE").strip == session
      let reopened = newFileStorageBackend(path, session)
      check reopened.getArtifactRaw(meta.artifactId) == "private-blob"
      check reopened.listRecords.len > 0
      reopened.close()
      saved = true
    check saved
    check change("recording", "anonymous") == "returned"
    check change("backup-now", "") == "exception"
    var logged = false
    for path in walkFiles(root / "logs" / "*.jsonl"):
      let previous = readFile(path)
      check "jekConfigUpdated" in previous and "private-blob" notin previous
      discard a.journal.emitEvent(jekRunStarted)
      check readFile(path) == previous
      logged = true
    check logged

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
      for transport in [viaHttp, viaSocket]:
        let console = listenForAgent(remotePeer("agent", rkControl, transport, tokenA, port = 0, crypto = client))
        let agent = newAgent(modules = [
          (if transport == viaHttp: httpControl(port = console.port.int, tokenEnv = varA, crypto = server)
           else: socketControl(port = console.port.int, tokenEnv = varA, crypto = server))
        ], offline = true)
        let service = agent.startRemote()
        try:
          let state = waitFor console.call("status", newJObject())
          check state["instance"].getStr.len > 0
        finally:
          service.close()
          console.close()
          waitFor service.waitClosed()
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
      let route = %*{"id": "agent", "control": {"direction": "controller", "transport": "socket", "tokenEnv": varA,
        "port": host.port(rkControl).int,
        "incoming": {"privateEnv": "TEST_RX_PRIVATE", "peerEnv": "TEST_TX_PUBLIC"},
        "outgoing": {"privateEnv": "TEST_TX_PRIVATE", "peerEnv": "TEST_RX_PUBLIC"}}}
      let bridge = fleetEndpoints(%*{"agents": [route]}, sodium)[0]
      let profile = waitFor bridge.invokeAsync("status", newJObject())
      check profile["incoming"].getBool and profile["outgoing"].getBool
      let hello = waitFor bridge.invokeAsync("connect", newJObject())
      check hello["capabilities"]["controls"].len >= 1
      expect CatchableError:
        discard server.incoming.unprotect("control", client.outgoing.protect("telemetry", "payload"))
