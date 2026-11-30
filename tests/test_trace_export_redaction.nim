import std/[unittest, json]
import ../src/nimagent/mission_trace

suite "Trace Export Redaction":
  test "redacts secrets":
    check redactTrace("API_KEY=sk-test-secret") == "[REDACTED]"
    check redactTrace("password=abcdef") == "[REDACTED]"
    check redactTrace("ordinary output") == "ordinary output"

  test "redacts sandbox paths":
    check redactTrace("/tmp/nimagent_sandbox_12345/foo.nim") == "[REDACTED]"

  test "redactTraceNode walks objects":
    let raw = %*{
      "missionId": "m1",
      "note": "API_KEY=sk-leak",
      "nested": {"path": "/tmp/nimagent_sandbox_9/x.nim"}
    }
    let clean = redactTraceNode(raw)
    check clean["note"].getStr() == "[REDACTED]"
    check clean["nested"]["path"].getStr() == "[REDACTED]"
    check clean["missionId"].getStr() == "m1"

  test "projectMissionTraceSummary preserves RAG absence":
    let nested = %*{
      "missionId": "m1",
      "rag": {"usedAsHint": true}
    }
    let summary = projectMissionTraceSummary(nested)
    check summary.hasKey("ragUsedAsHint")
    check not summary.hasKey("ragUsedAsEvidence")
    check getTriBool(summary, "ragUsedAsEvidence") == tbAbsent
