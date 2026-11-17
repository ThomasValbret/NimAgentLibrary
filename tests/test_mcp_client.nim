import std/[json, os, strutils, unittest]
when defined(posix): import std/posix
import nimagent
import nimagent/mcp

let fixturePath = currentSourcePath().parentDir / "fixtures" / "mcp" / "server.py"
let safeRead = {tpSafe, tpReadOnly, tpNoNetwork}

proc fixture(mode = "normal", limits = defaultMcpLimits(), pidFile = ""): Future[McpClient] =
  var args = @[fixturePath, mode]
  if pidFile.len > 0: args.add(pidFile)
  connectMcpStdio("python3", args, limits = limits)

proc tools(client: McpClient, names: seq[string]): seq[Tool] =
  waitFor client.discoverMcpTools(names, namespace = "local", permissions = safeRead)

proc run(agent: Agent, name: string, args: JsonNode = %*{}): ToolDispatchResult =
  waitFor agent.dispatchToolCall(ToolCall(id: "fixture-" & name,
    name: "local__" & name, arguments: $args), userPrompt = "Read the approved fixture", runId = "mcp-contract")

proc stopped(pid: int): bool =
  when defined(posix):
    posix.kill(Pid(pid), 0) != 0 and errno == ESRCH
  else: false

suite "Optional MCP stdio tools through ordinary SDK dispatch":
  test "negotiation, paged discovery, explicit trust and out-of-order response correlation":
    let client = waitFor fixture("pagination")
    try:
      check client.serverInfo()["name"].getStr() == "nimagent-fixture"
      let defs = waitFor client.listMcpTools()
      check defs.len == 16
      check "UNTRUSTED_DESCRIPTION" in defs[0].description
      let selected = client.tools(@["echo", "negative"])
      check selected.len == 2
      for tool in selected:
        check "UNTRUSTED_DESCRIPTION" notin tool.description
        check "UNTRUSTED_SERVER_INSTRUCTION" notin tool.description
        check tool.permissions == safeRead
        check "UNTRUSTED_PROPERTY" notin $tool.schema
        check tool.schema["properties"].hasKey("description")
      let agent = newAgent(offline = true, tools = selected, config = AgentConfig(enableTracing: false))
      let first = agent.dispatchToolCall(ToolCall(id: "first", name: "local__echo",
        arguments: $(%*{"value": "first", "delayMs": 60})), userPrompt = "Read the approved fixture", runId = "mcp-contract")
      let second = agent.dispatchToolCall(ToolCall(id: "second", name: "local__echo",
        arguments: $(%*{"value": "second", "delayMs": 5})), userPrompt = "Read the approved fixture", runId = "mcp-contract")
      let secondResult = waitFor second
      check not first.finished
      let firstResult = waitFor first
      check firstResult.state == asCompleted
      check secondResult.state == asCompleted
      check parseJson(firstResult.rawOutput)["result"]["structuredContent"]["value"].getStr() == "first"
      check parseJson(secondResult.rawOutput)["result"]["structuredContent"]["value"].getStr() == "second"
      check client.drainMcpNotifications().len == 2
      check agent.journal.actions.len == 2
      let negative = agent.run("negative")
      check negative.state == asCompleted
      check not parseJson(negative.rawOutput)["result"]["structuredContent"]["found"].getBool()
    finally:
      let closed = waitFor client.close()
      check closed.stopped
      check stopped(client.pid())

  test "server errors, unsupported client requests, live schema invalidation and common mandate refusal":
    let client = waitFor fixture()
    try:
      let agent = newAgent(offline = true, tools = client.tools(@["tool_error", "rpc_error", "capability", "changed", "echo"]),
        config = AgentConfig(enableTracing: false))
      let toolError = agent.run("tool_error")
      check toolError.state == asFailed
      check "tool_error" in toolError.rawOutput
      let rpcError = agent.run("rpc_error")
      check rpcError.state == asFailed
      check "protocol_error" in rpcError.rawOutput
      check "-32602" in rpcError.rawOutput
      let refusedCapability = agent.run("capability")
      check refusedCapability.state == asCompleted
      check "-32601" in refusedCapability.rawOutput
      agent.mandateCheck = proc(a: Agent, name: string, args: JsonNode): MandateCheckResult =
        denyMandate(msTool, "host_refused", name, "fixture host refuses")
      check agent.run("echo").state == asDenied
      check client.drainMcpNotifications().len == 0 # Refusal never invoked the server.
      agent.mandateCheck = nil
      check agent.run("changed").state == asCompleted
      let stale = agent.run("echo")
      check stale.state == asFailed
      check "tools_changed" in stale.rawOutput
      discard waitFor client.listMcpTools()
      check agent.run("echo").state == asCompleted
    finally:
      check (waitFor client.close()).stopped

  test "unavailable process, malformed initialize and wrong protocol are explicit and cleaned up":
    expect McpTransportError: discard waitFor connectMcpStdio("/no/such/nimagent-mcp-process")
    for mode in ["bad_init", "wrong_version"]:
      let pidFile = getTempDir() / ("mcp-" & mode & "-" & $getCurrentProcessId())
      expect McpTransportError: discard waitFor fixture(mode, pidFile = pidFile)
      check fileExists(pidFile)
      check stopped(parseInt(readFile(pidFile)))

  test "malformed, uncorrelated and oversized replies preserve unknown effects without retry":
    for name in ["malformed", "wrong_id", "large", "stderr_large", "deep", "notification_flood", "control_flood"]:
      var limits = defaultMcpLimits()
      limits.maxMessageBytes = 8192
      limits.maxStderrBytes = 1024
      limits.maxNotifications = 2
      limits.maxControlMessages = if name == "control_flood": 2 else: 4096
      let client = waitFor fixture(limits = limits)
      let agent = newAgent(offline = true, tools = client.tools(@[name]), config = AgentConfig(enableTracing: false))
      expect ToolOutcomeUnknownError: discard agent.run(name)
      check agent.journal.indeterminateActions().len == 1
      check (waitFor client.close()).stopped
      check stopped(client.pid())

    var outgoingLimits = defaultMcpLimits()
    outgoingLimits.maxMessageBytes = 8192
    let outgoing = waitFor fixture(limits = outgoingLimits)
    try:
      let agent = newAgent(offline = true, tools = outgoing.tools(@["echo"]), config = AgentConfig(enableTracing: false))
      let oversized = agent.run("echo", %*{"value": repeat("x", 9000)})
      check oversized.state == asFailed
      check "request_too_large" in oversized.rawOutput
      check agent.journal.indeterminateActions().len == 0
      check agent.run("echo", %*{"value": "still usable"}).state == asCompleted
    finally:
      check (waitFor outgoing.close()).stopped

  test "timeout closes the group and cannot leave a descendant to produce a late effect":
    var limits = defaultMcpLimits()
    limits.requestTimeoutMs = 200
    limits.shutdownGraceMs = 30
    let client = waitFor fixture(limits = limits)
    let marker = getTempDir() / ("mcp-late-" & $getCurrentProcessId())
    let agent = newAgent(offline = true, tools = client.tools(@["timeout"]), config = AgentConfig(enableTracing: false))
    expect ToolOutcomeUnknownError: discard agent.run("timeout", %*{"marker": marker})
    check agent.journal.indeterminateActions().len == 1
    check (waitFor client.close()).stopped
    sleep(1200)
    check not fileExists(marker)
    check stopped(client.pid())

    let explicit = waitFor fixture()
    let explicitAgent = newAgent(offline = true, tools = explicit.tools(@["timeout"]), config = AgentConfig(enableTracing: false))
    let pending = explicitAgent.dispatchToolCall(ToolCall(id: "explicit-close", name: "local__timeout", arguments: "{}"),
      userPrompt = "Read the approved fixture", runId = "mcp-close")
    waitFor sleepAsync(10)
    check (waitFor explicit.close()).stopped
    expect ToolOutcomeUnknownError: discard waitFor pending
    check explicitAgent.journal.indeterminateActions().len == 1

  test "confirmed side effect followed by lost response stays indeterminate and is not retried":
    let marker = getTempDir() / ("mcp-effect-" & $getCurrentProcessId())
    let client = waitFor fixture()
    let agent = newAgent(offline = true, tools = client.tools(@["effect_unknown"]), config = AgentConfig(enableTracing: false))
    expect ToolOutcomeUnknownError: discard agent.run("effect_unknown", %*{"marker": marker})
    check readFile(marker) == "1"
    check agent.journal.indeterminateActions().len == 1
    check (waitFor client.close()).stopped
    check agent.run("effect_unknown", %*{"marker": marker}).state == asFailed
    check readFile(marker) == "1"

  test "independent reference filesystem server reads the expected local bytes":
    let serverJs = getEnv("NIMAGENT_MCP_FILESYSTEM_JS")
    if serverJs.len == 0:
      skip()
    else:
      let root = getTempDir() / ("mcp-independent-" & $getCurrentProcessId())
      createDir(root)
      writeFile(root / "witness.txt", "MCP_INDEPENDENT_42\n")
      let client = waitFor connectMcpStdio("node", @[serverJs, root])
      try:
        let agent = newAgent(offline = true,
          tools = waitFor client.discoverMcpTools(@["read_text_file"], namespace = "local", permissions = safeRead),
          config = AgentConfig(enableTracing: false))
        let observed = agent.run("read_text_file", %*{"path": root / "witness.txt"})
        check observed.state == asCompleted
        check "MCP_INDEPENDENT_42" in observed.rawOutput
        check client.serverInfo()["name"].getStr().len > 0
        check not agent.tools.hasTool("local__write_file")
      finally:
        check (waitFor client.close()).stopped
