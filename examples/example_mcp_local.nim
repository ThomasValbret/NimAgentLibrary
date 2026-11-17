## Compile with only the public agent facade and optional MCP namespace.
## Run: example_mcp_local /absolute/path/server-filesystem/dist/index.js /allowed/dir
import std/[os, json]
import nimagent
import nimagent/mcp

proc main() {.async.} =
  if paramCount() != 2:
    echo "Usage: example_mcp_local SERVER_JS ALLOWED_DIRECTORY"
    return
  let client = await connectMcpStdio("node", @[paramStr(1), paramStr(2)])
  try:
    let approved = await client.discoverMcpTools(@["read_text_file"], namespace = "files",
      permissions = {tpSafe, tpReadOnly, tpNoNetwork})
    let agent = newAgent(offline = true, tools = approved)
    # A normal agent model/policy may select the same registered tool. This local
    # example dispatches explicitly and makes no inference or remote API call.
    let observation = await agent.dispatchToolCall(ToolCall(id: "read-local",
      name: "files__read_text_file", arguments: $(%*{"path": paramStr(2) / "witness.txt"})),
      userPrompt = "Read the approved local witness", runId = "mcp-example")
    echo observation.rawOutput
  finally:
    let shutdown = await client.close()
    if not shutdown.stopped:
      raise newException(IOError, "MCP process-group stop could not be confirmed")

waitFor main()
