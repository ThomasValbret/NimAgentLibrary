## Local MCP through the ordinary public registry/dispatch; optional pinned interop.
import std/[json, os, strutils]
import nimagent
import nimagent/mcp

proc call(agent: Agent, name: string, arguments: JsonNode): ToolDispatchResult =
  waitFor agent.dispatchToolCall(ToolCall(id: "Q-mcp-" & name, name: "Q__" & name,
    arguments: $arguments), userPrompt = "Read approved local evidence", runId = "Q-mcp")

type UsageFixture = ref object of LLMProvider
  marker: string
  calls: int

method generate(p: UsageFixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("Q-known-usage"))
  inc p.calls
  if p.calls == 1:
    return assistantMsg("warmup observation", usage = TokenUsage(totalTokens: 5, isReported: true))
  return assistantMsg("", @[ToolCall(id: "Q-unknown", name: "Q__effect_unknown",
    arguments: $(%*{"marker": p.marker}))],
    usage = TokenUsage(promptTokens: 6, completionTokens: 2, totalTokens: 8, isReported: true))

proc checkUnknownUsage(server: string) =
  let marker = getTempDir() / ("wave2-Q-unknown-" & $getCurrentProcessId())
  defer:
    if fileExists(marker): removeFile(marker)
  let client = waitFor connectMcpStdio("python3", @[server])
  try:
    var options = defaultGenerationOptions()
    options.maxTokens = some(128)
    let provider = UsageFixture(marker: marker, options: options)
    let tools = waitFor client.discoverMcpTools(@["effect_unknown"], namespace = "Q", permissions = {tpSafe})
    let agent = newAgent(provider = provider, tools = tools, config = AgentConfig(enableTracing: false))
    let warmup = agent.runSync("Make the preliminary fixture observation")
    doAssert warmup.status == rsCompleted and warmup.usage.totalTokens == 5
    let result = agent.runSync("Invoke the single approved fixture effect once")
    doAssert result.status == rsSuspended and result.code == "tool_outcome_unknown"
    doAssert agent.totalUsage.totalTokens == 13
    doAssert result.usage.totalTokens == 8 and result.usage.isReported,
      "an unknown tool result must preserve already-known inference usage"
    doAssert readFile(marker) == "1" and agent.journal.indeterminateActions().len == 1
  finally:
    doAssert (waitFor client.close()).stopped

proc main() =
  let server = currentSourcePath().parentDir / "fixtures/mcp/server.py"
  let client = waitFor connectMcpStdio("python3", @[server])
  try:
    let tools = waitFor client.discoverMcpTools(@["echo", "negative", "tool_error"], namespace = "Q",
      permissions = {tpSafe, tpReadOnly, tpNoNetwork})
    let agent = newAgent(offline = true, tools = tools, config = AgentConfig(enableTracing: false))
    doAssert not agent.tools.hasTool("Q__effect_unknown")
    let result = agent.call("echo", %*{"value": "Q_MCP_42"})
    doAssert result.state == asCompleted and "Q_MCP_42" in result.rawOutput
    let negative = agent.call("negative", %*{})
    doAssert negative.state == asCompleted and "\"found\":false" in negative.rawOutput
    let failed = agent.call("tool_error", %*{})
    doAssert failed.state == asFailed
    doAssert client.drainMcpNotifications().len == 1
  finally:
    doAssert (waitFor client.close()).stopped
  checkUnknownUsage(server)
  let independent = getEnv("NIMAGENT_MCP_FILESYSTEM_JS")
  if independent.len > 0:
    let root = getTempDir() / ("wave2-Q-interop-" & $getCurrentProcessId())
    createDir(root)
    defer: removeDir(root)
    writeFile(root / "witness.txt", "Q_INDEPENDENT_42\n")
    let reference = waitFor connectMcpStdio("node", @[independent, root])
    try:
      let tools = waitFor reference.discoverMcpTools(@["read_text_file"], namespace = "Q",
        permissions = {tpSafe, tpReadOnly, tpNoNetwork})
      let agent = newAgent(offline = true, tools = tools, config = AgentConfig(enableTracing: false))
      let result = agent.call("read_text_file", %*{"path": root / "witness.txt"})
      doAssert result.state == asCompleted and "Q_INDEPENDENT_42" in result.rawOutput
      doAssert not agent.tools.hasTool("Q__write_file")
      echo "PASS independent MCP filesystem ", reference.serverInfo()
    finally:
      doAssert (waitFor reference.close()).stopped
  else:
    echo "SKIP independent MCP server: no explicit fixture installation supplied"
  echo "PASS MCP contracts"

main()
