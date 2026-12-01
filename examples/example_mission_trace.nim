## Offline mission-trace compare/replay (deterministic, no network).
import std/json
import nimagent/mission_trace

let before = %*{
  "missionId": "m1", "sessionId": "s1",
  "ragUsedAsEvidence": false, "promotionAttempted": false
}
let after = %*{
  "missionId": "m1", "sessionId": "s1",
  "ragUsedAsEvidence": true, "promotionAttempted": false
}
let cmp = compareMissionTracesJson(before, after)
doAssert cmp.securityRegressionCount >= 1
let replay = replayMissionTraceJson(redactTraceNode(before))
doAssert replay.decision == trdValid
doAssert replay.replayExecutedTools == false
echo "PASS mission_trace compare+replay offline"
