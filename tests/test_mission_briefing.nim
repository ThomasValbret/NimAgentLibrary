## Lot D2: one reconstruction test from a fixture session. Nothing else.
import std/[json, strutils, unittest]
import nimagent

proc cfg(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.maxSteps = 6
  result.maxContextTokens = 2048

suite "D2 mission briefing":
  test "reconstructs bounded briefing from fixture session fact":
    let agent = newAgent(offline = true, config = cfg())
    # Fixture: seed `_nimagent.goals` directly (no second journal / persistence).
    let goalId = "goal_fixture_d2"
    let board = %*{
      "schemaVersion": GoalBoardSchemaVersion,
      "activeGoalId": goalId,
      "goals": {
        goalId: {
          "id": goalId,
          "requested": "Ship the D2 briefing capacity",
          "origin": $goUserExplicit,
          "successCriteria": "reconstruct from session fact",
          "constraints": ["no second journal", "no paid LLM"],
          "phase": $gpActive,
          "transitionReason": "fixture",
          "strategy": {
            "revision": 2,
            "planSummary": "Project GoalRecord into MissionBriefing",
            "nextAction": "assert_reconstruction",
            "hypotheses": [
              {"id": "hyp_0", "text": "TokenEstimator bounds size", "valid": true, "invalidatedBy": ""}
            ]
          },
          "observations": [
            {
              "id": "obs_tool",
              "kind": "jekToolCompleted",
              "summary": "unrelated tool noise",
              "proofRefs": [],
              "atMs": 1,
              "supersedes": []
            },
            {
              "id": "obs_info_old",
              "kind": HostInformationKind,
              "summary": "repo root is /tmp/fixture",
              "proofRefs": [],
              "atMs": 2,
              "supersedes": []
            },
            {
              "id": "obs_info_new",
              "kind": HostInformationKind,
              "summary": "CI runs Nim 2.4.x",
              "proofRefs": [],
              "atMs": 3,
              "supersedes": []
            }
          ],
          "openDependencies": [],
          "resumeCondition": "",
          "procedureId": "",
          "taskId": "",
          "journalRefs": [],
          "createdAtMs": 1000,
          "updatedAtMs": 2000,
          "maxStrategyRevisions": 8,
          "revisionsUsed": 2,
          "active": true,
          "enableModelMissionTools": false
        }
      }
    }
    agent.session.setFact(GoalsFact, $board)

    let briefing = reconstructMissionBriefing(agent, goalId)
    check briefing.goalId == goalId
    check briefing.requested == "Ship the D2 briefing capacity"
    check briefing.successCriteria == "reconstruct from session fact"
    check briefing.constraints == @["no second journal", "no paid LLM"]
    check briefing.strategy.revision == 2
    check briefing.strategy.planSummary == "Project GoalRecord into MissionBriefing"
    check briefing.strategy.nextAction == "assert_reconstruction"
    check briefing.strategy.hypotheses.len == 1
    check briefing.budget.maxStrategyRevisions == DefaultMaxStrategyRevisions
    check briefing.budget.revisionsUsed == 2
    check briefing.budget.maxContextTokens == 2048
    check briefing.budget.maxSteps == 6
    check briefing.suppliedInformation.len == 2
    check briefing.suppliedInformation[0].summary == "repo root is /tmp/fixture"
    check briefing.suppliedInformation[1].summary == "CI runs Nim 2.4.x"
    check not briefing.truncated
    check briefing.estimatedTokens > 0
    check briefing.estimatedTokens ==
      defaultTokenEstimator().estimateString(renderMissionBriefing(briefing))

    # Size bound via C2: a tight ceiling must drop oldest supplied info first.
    let tight = reconstructMissionBriefing(
      agent.session,
      goalId,
      estimator = defaultTokenEstimator(),
      maxBriefingTokens = 1,
      maxContextTokens = 2048,
      maxSteps = 6
    )
    check tight.requested == "Ship the D2 briefing capacity"
    check tight.truncated
    check tight.suppliedInformation.len == 0
    check tight.estimatedTokens <=
      defaultTokenEstimator().estimateString(renderMissionBriefing(briefing))
