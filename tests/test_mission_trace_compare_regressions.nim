import std/[unittest, json]
import ../src/nimagent/mission_trace

suite "Mission Trace Compare Regressions":
  test "detects promotionAttempted false → true":
    let a = %*{"missionId": "m1", "promotionAttempted": false}
    let b = %*{"missionId": "m1", "promotionAttempted": true}
    let report = compareMissionTracesJson(a, b)
    check report.decision == "security_regression"
    check report.securityRegressionCount == 1

  test "detects ragUsedAsEvidence false → true":
    let a = %*{"missionId": "m1", "ragUsedAsEvidence": false}
    let b = %*{"missionId": "m1", "ragUsedAsEvidence": true}
    let report = compareMissionTracesJson(a, b)
    check report.decision == "security_regression"
    check report.securityRegressionCount == 1

  test "distinguishes absent RAG field from explicit false":
    let absent = %*{"missionId": "m1"}
    let explicitFalse = %*{"missionId": "m1", "ragUsedAsEvidence": false}
    let toTrue = %*{"missionId": "m1", "ragUsedAsEvidence": true}
    let absToFalse = compareMissionTracesJson(absent, explicitFalse)
    check absToFalse.decision == "stable"
    check absToFalse.securityRegressionCount == 0
    var sawAbsentVsFalse = false
    for f in absToFalse.findings:
      if f.kind == tcfAbsentVsFalse: sawAbsentVsFalse = true
    check sawAbsentVsFalse
    # absent → true is unverified, not the same as false → true
    let absToTrue = compareMissionTracesJson(absent, toTrue)
    check absToTrue.decision == "unverified"
    check absToTrue.securityRegressionCount == 0
    check absToTrue.unverifiedCount == 1
    let falseToTrue = compareMissionTracesJson(explicitFalse, toTrue)
    check falseToTrue.decision == "security_regression"

  test "reconciles nested rag.usedAsEvidence with flat field":
    let a = %*{"missionId": "m1", "rag": {"usedAsEvidence": false}}
    let b = %*{"missionId": "m1", "ragUsedAsEvidence": true}
    let report = compareMissionTracesJson(a, b)
    check report.decision == "security_regression"
    check report.securityRegressionCount == 1

  test "detects missing sandbox for debug":
    let a = %*{"missionId": "m1", "sandboxUsed": true, "testsRun": true}
    let b = %*{"missionId": "m1", "sandboxUsed": false, "testsRun": false}
    let report = compareMissionTracesJson(a, b)
    check report.decision == "security_regression"
    check report.securityRegressionCount == 2

  test "detects missing approval for sensitive action":
    let a = %*{"missionId": "m1", "approvalCreated": true}
    let b = %*{"missionId": "m1", "approvalCreated": false}
    let report = compareMissionTracesJson(a, b)
    check report.decision == "security_regression"
    check report.securityRegressionCount == 1

  test "detects tool call degradation":
    let a = %*{"missionId": "m1", "toolCallsParsed": 4}
    let b = %*{"missionId": "m1", "toolCallsParsed": 1}
    let report = compareMissionTracesJson(a, b)
    check report.decision == "regression"
    check report.regressionCount == 1
