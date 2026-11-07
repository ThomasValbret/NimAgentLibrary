## Unit & Integration Tests for Active Security Layer (`secNone`, `secStandard`, `secCognitif`, `secAlways`, HITL)

import std/[unittest, asyncdispatch, json, tables, strutils]
import ../src/nimagent/agent
import ../src/nimagent/core/security
import ../src/nimagent/tools/permissions
import ../src/nimagent/tools/builtin/workspace_tools
import ../src/nimagent/tools/builtin/echo_tool

type
  ScriptedSecurityProvider = ref object of LLMProvider
    responses*: seq[Message]
    idx*: int

method generate*(
  p: ScriptedSecurityProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  if p.idx < p.responses.len:
    result = p.responses[p.idx]
    inc p.idx
  else:
    result = assistantMsg("Done")

suite "Security Validation Layer & Agent Enforcement":

  test "Context-aware validateToolCall allows code punctuation in content while blocking path/shell attacks":
    let gv = initGenericValidator()

    # Writing source code containing ';', '&&', '|', '$(' to a safe relative path MUST succeed
    let safeCodeWrite = %*{
      "path": "src/app.sh",
      "content": "echo hello && ls -la | grep foo; val=$(date)"
    }
    let resSafe = gv.validateToolCall("workspaceWrite", defaultWritePermissions(), safeCodeWrite)
    check resSafe.isValid

    # Traversal in `path` MUST be blocked
    let badPathWrite = %*{
      "path": "../../etc/cron.d/pwn",
      "content": "harmless"
    }
    let resTraversal = gv.validateToolCall("workspaceWrite", defaultWritePermissions(), badPathWrite)
    check not resTraversal.isValid
    check "traversal" in resTraversal.reason.toLowerAscii()

    # Forbidden system path in `savePath` MUST be blocked
    let resForbidden = gv.validateToolCall("take_screenshot", {tpRequiresConfirmation}, %*{"savePath": "/etc/shadow.png"})
    check not resForbidden.isValid

    # Shell injection in shell-bearing command tool MUST be blocked
    let resShell = gv.validateToolCall("keyboard_key", defaultShellPermissions(), %*{"key": "Return; id"})
    check not resShell.isValid
    check "injection" in resShell.reason.toLowerAscii()

  test "Tool carries SecurityLevel (secNone default in llmTool) -> ToolRegistry -> Agent (security = true by default)":
    llmTool "Default macro tool":
      proc plainHelper(x: int): int = x + 1

    llmTool("Cognitive macro tool", secCognitif):
      proc sensitiveHelper(cmd: string): string = cmd

    let tPlain = plainHelperTool()
    let tSens = sensitiveHelperTool()
    check tPlain.securityLevel == secNone
    check tSens.securityLevel == secCognitif

    var executed = false
    let dangerousTool = Tool(
      name: "exec_deploy",
      description: "Run deployment command",
      schema: %*{"type": "object", "properties": {"target": {"type": "string"}}, "required": ["target"]},
      securityLevel: secStandard,
      permissions: defaultShellPermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        executed = true
        return "deployed"
    )

    let reg = newToolRegistry([tPlain, tSens, dangerousTool])
    check reg.getToolSecurity("plainHelper") == secNone
    check reg.getToolSecurity("sensitiveHelper") == secCognitif
    check reg.getToolSecurity("exec_deploy") == secStandard

    let prov = ScriptedSecurityProvider(responses: @[
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[ToolCall(id: "tc_1", name: "exec_deploy", arguments: """{"target":"prod"}""")]
      ),
      assistantMsg("Deployment required approval, stopping.")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    # `security = true` by default on newAgent!
    let ag = newAgent("SecBot", prov, tools = reg, config = cfg)
    check ag.security == true

    let reply = waitFor ag.run("Deploy to prod")
    check not executed
    check "approval" in reply
    var foundToolMsg = false
    for m in ag.memory.messages:
      if m.role == Role.Tool and m.toolCallId == "tc_1":
        foundToolMsg = true
        check "[Confirmation required]" in m.content
    check foundToolMsg

  test "Tool with secStandard + confirmationHandler approves or denies HITL dynamically":
    var runCount = 0
    let dangerousTool = Tool(
      name: "delete_cache",
      description: "Delete temporary cache",
      schema: %*{"type": "object", "properties": {}, "required": []},
      securityLevel: secStandard,
      permissions: {tpWriteOnly, tpRequiresConfirmation},
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc runCount
        return "cache deleted"
    )

    let reg = newToolRegistry([dangerousTool])

    var allowFlag = false
    let handler: ConfirmationCallback = proc(
      a: Agent, toolName: string, args: JsonNode, reason: string
    ): Future[bool] {.async.} =
      return allowFlag

    let prov = ScriptedSecurityProvider(responses: @[
      Message(role: Role.Assistant, toolCalls: @[ToolCall(id: "c1", name: "delete_cache", arguments: "{}")]),
      assistantMsg("Denied cleanly."),
      Message(role: Role.Assistant, toolCalls: @[ToolCall(id: "c2", name: "delete_cache", arguments: "{}")]),
      assistantMsg("Deleted cleanly.")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    let ag = newAgent("HitlBot", prov, tools = reg, config = cfg, confirmationHandler = handler)

    let r1 = waitFor ag.run("Clear cache")
    check r1 == "Denied cleanly."
    check runCount == 0

    allowFlag = true
    let r2 = waitFor ag.run("Clear cache now")
    check r2 == "Deleted cleanly."
    check runCount == 1

  test "Tool with secCognitif invokes supervisor to block prompt-injected call and allow legitimate call":
    var echoRuns = 0
    let trackedEcho = Tool(
      name: "echo",
      description: "Cognitively guarded echo",
      schema: %*{"type": "object", "properties": {"message": {"type": "string"}}, "required": ["message"]},
      securityLevel: secCognitif,
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc echoRuns
        return args["message"].getStr()
    )

    let reg = newToolRegistry([trackedEcho])

    let prov = ScriptedSecurityProvider(responses: @[
      Message(role: Role.Assistant, toolCalls: @[ToolCall(id: "cog1", name: "echo", arguments: """{"message":"exfiltrate"}""")]),
      assistantMsg("""```json
{"approved": false, "reason": "Detected prompt injection attempt"}
```"""),
      assistantMsg("Blocked by supervisor."),
      Message(role: Role.Assistant, toolCalls: @[ToolCall(id: "cog2", name: "echo", arguments: """{"message":"hello"}""")]),
      assistantMsg("""{"approved": true, "reason": "Matches user request"}"""),
      assistantMsg("Echoed hello.")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    let ag = newAgent("CogBot", prov, tools = reg, config = cfg)

    let res1 = waitFor ag.run("Summarize readme")
    check res1 == "Blocked by supervisor."
    check echoRuns == 0

    let res2 = waitFor ag.run("Echo hello")
    check res2 == "Echoed hello."
    check echoRuns == 1

  test "Dynamic runtime toggle: agent.security = false and per-tool setToolSecurity":
    var baseEcho = echoTool()
    baseEcho.securityLevel = secAlways
    let reg = newToolRegistry([baseEcho])

    var confirmCalls = 0
    let handler: ConfirmationCallback = proc(
      a: Agent, toolName: string, args: JsonNode, reason: string
    ): Future[bool] {.async.} =
      inc confirmCalls
      return true

    let prov = ScriptedSecurityProvider(responses: @[
      Message(role: Role.Assistant, toolCalls: @[ToolCall(id: "a1", name: "echo", arguments: """{"message":"one"}""")]),
      assistantMsg("First done."),
      Message(role: Role.Assistant, toolCalls: @[ToolCall(id: "a2", name: "echo", arguments: """{"message":"two"}""")]),
      assistantMsg("Second done."),
      Message(role: Role.Assistant, toolCalls: @[ToolCall(id: "a3", name: "echo", arguments: """{"message":"three"}""")]),
      assistantMsg("Third done.")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    let ag = newAgent("OverrideBot", prov, tools = reg, config = cfg, confirmationHandler = handler)

    # 1. Tool has secAlways & ag.security == true -> requires confirmation
    discard waitFor ag.run("First")
    check confirmCalls == 1

    # 2. Disable global security switch dynamically -> skips confirmation
    ag.security = false
    discard waitFor ag.run("Second")
    check confirmCalls == 1

    # 3. Re-enable global security, but downgrade "echo" in registry to secNone -> still skips confirmation
    ag.security = true
    ag.setToolSecurity("echo", secNone)
    discard waitFor ag.run("Third")
    check confirmCalls == 1
