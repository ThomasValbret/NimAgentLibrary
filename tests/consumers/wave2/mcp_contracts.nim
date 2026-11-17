## Local MCP through the ordinary public registry/dispatch; optional pinned interop.
import std/[json, os, strutils]
import nimagent
import nimagent/mcp

proc call(agent: Agent, name: string, arguments: JsonNode): ToolDispatchResult =
  waitFor agent.dispatchToolCall(ToolCall(id: "Q-mcp-" & name, name: "Q__" & name,
    arguments: $arguments), userPrompt = "Read approved local evidence", runId = "Q-mcp")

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
