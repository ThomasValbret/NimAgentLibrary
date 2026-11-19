## Deterministic classification of repair stop reasons (no network).
import std/[strutils, unittest]
import nimagent
import ../examples/repair_stop_report

suite "repair stop report":
  test "truncated only when output_truncated is attested":
    let reply = partialRun("", runId = "run_1", message = "Output truncated by provider")
    let tools = @[Message(role: Role.Tool, toolName: "workRead",
      content: """{"status":"ok","path":"project/catalog.py","revision":"abc"}""")]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "truncated"
    check summary.code == RunCodeOutputTruncated
    check summary.editApplied == false
    let formatted = formatRepairStop(summary)
    check formatted.find(RunCodeOutputTruncated) >= 0
    check formatted.find("NIMAGENT_API_MAX_TOKENS") < 0

  test "rsPartial without truncation code stays unattested":
    var reply = completedRun("", runId = "run_1b")
    reply.status = rsPartial
    reply.code = "other_partial"
    reply.message = "partial for another reason"
    let summary = summarizeRepairStop(reply, @[])
    check summary.stopKind == "partial_unattested"
    check formatRepairStop(summary).find("truncation not attested") >= 0

  test "verify green then edit without re-verify is not verified":
    let reply = completedRun("edited after verify", runId = "run_2")
    let tools = @[
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"verify","exitCode":0,"stdout":"{\"source_sha256\":\"rev-old\"}\n"}"""),
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"path":"a.py","previousRevision":"rev-old","revision":"rev-new"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "unverified_after_edit"
    check summary.editApplied
    check summary.verifySeen
    check not summary.verifyAfterLastEdit
    check not summary.verifyPassed
    check not repairSucceeded(summary)

  test "edit then red verify is verify_failed":
    let reply = completedRun("still wrong", runId = "run_3")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"revision":"rev-bad"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"failed","commandId":"verify","exitCode":1,"stdout":"{\"source_sha256\":\"rev-bad\",\"behavior_passed\":false}\n"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "verify_failed"
    check summary.verifyAfterLastEdit
    check not summary.verifyPassed
    check not repairSucceeded(summary)

  test "edit then green verify with matching revision is verified":
    let reply = completedRun("fixed", runId = "run_4")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"path":"a.py","revision":"rev-ok"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"verify","exitCode":0,"stdout":"{\"source_sha256\":\"rev-ok\",\"behavior_passed\":true}\n"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "verified"
    check summary.lastEditRevision == "rev-ok"
    check summary.verifySourceSha == "rev-ok"
    check summary.verifyPassed
    check repairSucceeded(summary)

  test "green verify for older revision after later edit is not verified":
    let reply = completedRun("stale verify", runId = "run_5")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"revision":"rev-1"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"verify","exitCode":0,"stdout":"{\"source_sha256\":\"rev-1\"}\n"}"""),
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"revision":"rev-2"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "unverified_after_edit"
    check summary.lastEditRevision == "rev-2"
    check not repairSucceeded(summary)

  test "edit rejected":
    let reply = completedRun("could not patch", runId = "run_6")
    let tools = @[Message(role: Role.Tool, toolName: "workEdit",
      content: """{"status":"stale","applied":false,"path":"a.py"}""")]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "edit_rejected"
    check summary.editRejected
