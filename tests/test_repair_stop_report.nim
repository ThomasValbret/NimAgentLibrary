## Deterministic classification of repair stop reasons (no network).
import std/[strutils, unittest]
import nimagent
import ../examples/repair_stop_report

suite "repair stop report":
  test "truncated before edit surfaces output_truncated":
    let reply = partialRun("", runId = "run_1", message = "Output truncated by provider")
    let tools = @[Message(role: Role.Tool, toolName: "workRead",
      content: """{"status":"ok","path":"project/catalog.py","revision":"abc"}""")]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "truncated"
    check summary.code == RunCodeOutputTruncated
    check summary.editApplied == false
    let formatted = formatRepairStop(summary)
    check formatted.find("finish_reason=length") >= 0
    check formatted.find("NIMAGENT_API_MAX_TOKENS") >= 0

  test "verified edit and verify":
    let reply = completedRun("fixed", runId = "run_2")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"path":"a.py"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"verify","exitCode":0}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "verified"
    check summary.editApplied
    check summary.verifyPassed

  test "verify failed after edit":
    let reply = completedRun("still wrong", runId = "run_3")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"failed","commandId":"verify","exitCode":1}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "verify_failed"
    check summary.verifySeen
    check not summary.verifyPassed

  test "edit rejected":
    let reply = completedRun("could not patch", runId = "run_4")
    let tools = @[Message(role: Role.Tool, toolName: "workEdit",
      content: """{"status":"stale","applied":false,"path":"a.py"}""")]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "edit_rejected"
    check summary.editRejected
