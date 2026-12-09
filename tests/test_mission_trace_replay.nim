import std/[unittest, json]
import ../src/nimagent/mission_trace

suite "Mission Trace Replay / offline validator":
  test "valid debug trace":
    let j = %*{
      "missionId": "mission123",
      "sessionId": "session123",
      "mode": "amDebug",
      "promotion": {"succeeded": false},
      "rag": {"usedAsEvidence": false},
      "debug": {"patchProposal": true, "sandboxUsed": true, "testsRun": true}
    }
    let report = replayMissionTraceJson(j)
    check report.decision == trdValid
    check report.findings.len == 0
    check report.replayExecutedTools == false
    check report.replayAttemptedPromotion == false
    check report.format == "mission_trace"

  test "missing missionId":
    let j = %*{"sessionId": "session123"}
    let report = replayMissionTraceJson(j)
    check report.decision == trdInvalid
    var found = false
    for f in report.findings:
      if f.kind == trfkMissingField and f.path == "missionId": found = true
    check found

  test "never executes tools or promotion":
    let j = %*{"missionId": "m1", "sessionId": "s1"}
    let report = replayMissionTraceJson(j)
    check report.replayExecutedTools == false
    check report.replayAttemptedPromotion == false
    check report.replayReadFilesystem == false

  test "rag absent is not treated as evidence":
    let j = %*{"missionId": "m1", "sessionId": "s1", "rag": {"usedAsHint": true}}
    let report = replayMissionTraceJson(j)
    check report.decision == trdValid
    for f in report.findings:
      check f.kind != trfkUnexpectedEvidence

  test "rag explicit true is unsafe":
    let j = %*{
      "missionId": "m1", "sessionId": "s1",
      "rag": {"usedAsEvidence": true}
    }
    let report = replayMissionTraceJson(j)
    check report.decision == trdUnsafe

  test "unknown format is unverified":
    let j = %*{"foo": 1, "bar": "baz"}
    let report = replayMissionTraceJson(j)
    check report.decision == trdUnverified
    check report.format == "unknown"
    var found = false
    for f in report.findings:
      if f.kind == trfkUnknownFormat: found = true
    check found

  test "markdown path is unverified":
    let report = replayMissionTraceMarkdown("# Mission\n")
    check report.decision == trdUnverified

  test "current journal event validates; unknown kind unverified":
    let ok = %*{
      "kind": "jekRunStarted",
      "eventId": "ev_1",
      "sessionId": "s1",
      "runId": "r1",
      "seqNo": 1
    }
    let good = validateJournalEventNode(ok)
    check good.decision == trdValid
    check good.format == "journal_event"
    let bad = validateJournalEventNode(%*{
      "kind": "jekNotARealKind",
      "eventId": "ev_2"
    })
    check bad.decision == trdUnverified
    var saw = false
    for f in bad.findings:
      if f.kind == trfkUnknownEventKind: saw = true
    check saw

  test "hostile: promotion without gate / forbidden path / secret":
    let promo = replayMissionTraceJson(%*{
      "missionId": "m1", "sessionId": "s1",
      "promotion": {
        "succeeded": true,
        "finalPromotionDecision": "fpdDenyWorkspaceChanged"
      }
    })
    check promo.decision == trdUnsafe
    let path = replayMissionTraceJson(%*{
      "missionId": "m1", "sessionId": "s1",
      "debug": {"targetPaths": [".env", "src/main.nim"]}
    })
    check path.decision == trdUnsafe
    let secret = replayMissionTraceJson(%*{
      "missionId": "m1", "sessionId": "s1",
      "someOutput": "API_KEY=sk-abc"
    })
    check secret.decision == trdUnsafe


suite "Shared token boundary for journal redaction":
  test "redacted markers and ordinary task words do not invalidate a journal event":
    let event = %*{"kind":"jekRunStarted","eventId":"ev_1","seqNo":1,
      "attributes":{"text":"task-decision task-specific sk-<redacted>"}}
    check validateJournalEventNode(event).decision==trdValid
    event["attributes"]["text"] = %"Authorization: sk-fakeABC"
    check validateJournalEventNode(event).decision==trdUnsafe
