## Lot E1: one segment-order test across two consecutive turns of the same mission.
## Nothing else.
import std/[json, strutils, unittest]
import nimagent

proc shaOf(s: string): string =
  computeContentSha256(s)

suite "E1 cache-aware prompt layout":
  test "segment order stable across two consecutive mission turns":
    let briefing = MissionBriefing(
      goalId: "goal_e1",
      requested: "Keep the prompt prefix cacheable",
      successCriteria: "identical system+briefing across turns",
      constraints: @["no paid LLM", "offline only"],
      strategy: GoalStrategy(
        revision: 1,
        planSummary: "Invariant prefix then mutable suffix",
        nextAction: "assert_two_turns"
      ),
      budget: MissionBriefingBudget(
        maxStrategyRevisions: DefaultMaxStrategyRevisions,
        revisionsUsed: 1,
        maxContextTokens: 4096,
        maxSteps: 4
      )
    )
    let briefingText = renderMissionBriefing(briefing)
    check briefingText.len > 0

    let tools = %*[
      {
        "type": "function",
        "function": {
          "name": "noop",
          "description": "no-op tool for schema stability",
          "parameters": {"type": "object", "properties": newJObject()}
        }
      }
    ]

    proc baseReq(conversation: BuiltContext): DecisionContextRequest =
      DecisionContextRequest(
        purpose: "mission_turn",
        mode: dcmExplore,
        stepName: "decide",
        systemRoleInstruction: "You are a coding agent under host mandate.",
        missionBriefing: briefingText,
        continuity: TaskContinuitySlice(
          taskId: "task_e1",
          goal: briefing.requested,
          mandateSummary: "Read-only fixture mission"
        ),
        relevantToolNames: @["noop"],
        maxContextTokens: 4096,
        conversation: conversation
      )

    # Turn 1: first user message only.
    let turn1Conv = BuiltContext(
      messages: @[userMsg("Inspect the layout on turn one.")]
    )
    let out1 = assembleDecisionContext(baseReq(turn1Conv), nil, nil, tools)
    check out1.ok
    check out1.messages.len >= 2
    check out1.messages[0].role == Role.System
    check "[MISSION BRIEFING]" in out1.messages[0].content
    check briefing.requested in out1.messages[0].content
    check out1.messages[^1].role == Role.User
    check "[IMMEDIATE DECISION PURPOSE]" in out1.messages[^1].content
    # Order: system → conversation… → decision user (mutable last).
    check out1.messages.len == 3
    check out1.messages[1].role == Role.User
    check out1.messages[1].content == "Inspect the layout on turn one."
    check out1.manifest.stablePrefixSha256 == shaOf(out1.messages[0].content)
    check out1.manifest.toolSchemaSha256 == shaOf($out1.toolsSchema)

    # Turn 2: same mission briefing + tools; conversation grew by one assistant reply.
    let turn2Conv = BuiltContext(
      messages: @[
        userMsg("Inspect the layout on turn one."),
        assistantMsg("Acknowledged turn one."),
        userMsg("Continue on turn two.")
      ]
    )
    let out2 = assembleDecisionContext(baseReq(turn2Conv), nil, nil, tools)
    check out2.ok
    check out2.messages[0].role == Role.System
    check out2.messages[^1].role == Role.User
    check "[IMMEDIATE DECISION PURPOSE]" in out2.messages[^1].content
    # Growing conversation sits between invariant system and mutable decision suffix.
    check out2.messages.len == 5
    check out2.messages[1].content == "Inspect the layout on turn one."
    check out2.messages[2].role == Role.Assistant
    check out2.messages[3].content == "Continue on turn two."

    # Invariant prefix identical across the two consecutive turns.
    check out2.messages[0].content == out1.messages[0].content
    check out2.manifest.stablePrefixSha256 == out1.manifest.stablePrefixSha256
    check out2.manifest.toolSchemaSha256 == out1.manifest.toolSchemaSha256
    check out2.toolsSchema == out1.toolsSchema
