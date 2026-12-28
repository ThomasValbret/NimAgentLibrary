## F8 offline helper: reconstruct pre-send estimatedPromptTokens for a D3-aligned
## stubbed path (3 missions → 7 provider calls). Zero network. Not a nimble test.
## Emits one JSON object on stdout.

import std/[asyncdispatch, json, os, strutils]
import nimagent

const
  FixtureRoot = "tests/fixtures/d3_qualification"
  ExampleRepo = FixtureRoot / "example_repo"
  TargetRel = "src" / "target.nim"
  MarkerNeedle = "MARKER* = \"d3-ok\""

type
  ScriptedProvider = ref object of LLMProvider
    calls*: int
    scripts*: seq[Message]
    lastMessages*: seq[Message]
    messageSnapshots*: seq[seq[Message]]

method generate(p: ScriptedProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  discard toolsSchema
  discard forceJson
  p.lastMessages = messages
  p.messageSnapshots.add(messages)
  inc p.calls
  if p.scripts.len == 0:
    return assistantMsg("empty-script")
  let idx = min(p.calls - 1, p.scripts.len - 1)
  return p.scripts[idx]

method generateStream(p: ScriptedProvider, messages: seq[Message],
    onChunk: StreamCallback, toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  let m = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil: await onChunk(m.content)
  return m

method getMaxContextTokens(p: ScriptedProvider): Future[int] {.async.} =
  return 2048

proc cfg(maxSteps = 8, maxContextTokens = 2048): AgentConfig =
  result = defaultConfig()
  # Journal still records; disable console sink so stdout stays pure JSON.
  result.enableTracing = false
  result.maxSteps = maxSteps
  result.maxContextTokens = maxContextTokens

proc fixtureTargetPath(): string =
  absolutePath(ExampleRepo / TargetRel)

proc inspectRepoTool(): Tool =
  let path = fixtureTargetPath()
  Tool(
    name: "inspectRepo",
    description: "Read the D3 example-repo target file",
    schema: %*{"type": "object", "properties": {}, "additionalProperties": false},
    securityLevel: secStandard,
    permissions: {tpSafe, tpReadOnly, tpNoNetwork},
    action: proc(args: JsonNode): Future[string] {.async.} =
      discard args
      return readFile(path)
  )

proc collectEstimates(agent: Agent): seq[JsonNode] =
  result = @[]
  if agent.journal == nil: return
  for ev in agent.journal.events:
    if ev.kind != jekInferenceStarted: continue
    let attrs = ev.attributes
    result.add(%*{
      "estimatedPromptTokens": attrs{"estimatedPromptTokens"}.getInt(0),
      "messageContentBytes": attrs{"messageContentBytes"}.getInt(0),
      "schemaBytes": attrs{"schemaBytes"}.getInt(0),
      "estimatorId": ContentClassEstimatorId
    })

proc contentSamples(provider: ScriptedProvider): seq[JsonNode] =
  result = @[]
  for snap in provider.messageSnapshots:
    var parts: seq[string] = @[]
    var bytes = 0
    for msg in snap:
      parts.add(msg.content)
      bytes += msg.content.len
      for tc in msg.toolCalls:
        parts.add(tc.name)
        parts.add(tc.arguments)
        bytes += tc.name.len + tc.arguments.len
    result.add(%*{
      "messageCount": snap.len,
      "contentBytes": bytes,
      "joinedPreview": parts.join("\n")[0 ..< min(parts.join("\n").len, 400)]
    })

proc startOptInGoal(agent: Agent, requested: string): GoalRecord =
  var opts = defaultGoalStartOptions()
  opts.enableModelMissionTools = true
  opts.successCriteria = "verifier sees MARKER=d3-ok via inspectRepo proof"
  opts.constraints = @["offline only", "no paid LLM", "F8 reconstruct"]
  agent.startGoal(requested, opts)

proc markerVerifier(): GoalVerifier =
  proc(goal: GoalRecord, a: Agent): GoalCheckOutcome =
    for observation in goal.observations:
      if observation.kind == $jekToolCompleted and
          ("inspectRepo" in observation.summary or MarkerNeedle in observation.summary):
        if MarkerNeedle in readFile(fixtureTargetPath()):
          return GoalCheckOutcome(
            passed: true,
            detail: "inspectRepo completed against fixture marker",
            proofRefs: observation.proofRefs
          )
    GoalCheckOutcome(detail: "marker not yet observed")

proc runMission(name: string, requested: string, scripts: seq[Message],
    maxSteps = 8): JsonNode =
  let provider = ScriptedProvider(options: defaultGenerationOptions(), scripts: scripts)
  let agent = newAgent(provider, tools = [inspectRepoTool()], config = cfg(maxSteps = maxSteps))
  installMissionModelTools(agent)
  let g = startOptInGoal(agent, requested)
  var opts = defaultGoalStartOptions()
  opts.enableModelMissionTools = true
  opts.verifier = markerVerifier()
  var progress = agent.advanceGoalSync(g.id, GoalAdvanceOptions(verifier: opts.verifier))
  var guard = 0
  while progress.attainment notin {gaVerifiedSuccess, gaSuspended, gaFailed} and
      guard < scripts.len + 2:
    progress = agent.advanceGoalSync(g.id, GoalAdvanceOptions(verifier: opts.verifier))
    inc guard
  let estimates = collectEstimates(agent)
  var briefingTokens = 0
  var briefingTrunc = false
  try:
    let briefing = reconstructMissionBriefing(agent, g.id)
    briefingTokens = briefing.estimatedTokens
    briefingTrunc = briefing.truncated
  except CatchableError:
    discard
  %*{
    "name": name,
    "attainment": $progress.attainment,
    "providerCalls": provider.calls,
    "estimates": estimates,
    "contentSamples": contentSamples(provider),
    "briefingEstimatedTokens": briefingTokens,
    "briefingTruncated": briefingTrunc,
    "estimatorId": ContentClassEstimatorId
  }

proc missionMaxStepsBound(): JsonNode =
  let provider = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[
    assistantMsg("", @[ToolCall(id: "loop", name: "inspectRepo", arguments: "{}")])
  ])
  let agent = newAgent(provider, tools = [inspectRepoTool()], config = cfg(maxSteps = 1))
  installMissionModelTools(agent)
  var opts = defaultGoalStartOptions()
  opts.enableModelMissionTools = true
  let progress = agent.runTowardGoalSync("Bounded inspection", opts)
  %*{
    "name": "max_steps_bound",
    "attainment": $progress.attainment,
    "runCode": $progress.run.code,
    "providerCalls": provider.calls,
    "estimates": collectEstimates(agent),
    "contentSamples": contentSamples(provider),
    "estimatorId": ContentClassEstimatorId
  }

proc main() =
  if not fileExists(fixtureTargetPath()):
    stderr.writeLine("missing fixture: " & fixtureTargetPath())
    quit(2)

  # Mission shapes aligned on campaign call counts: 2 + 4 + 1 = 7.
  let m1 = runMission(
    "verified_success",
    "Confirm MARKER=d3-ok in the example repo target by calling inspectRepo. You may reviseStrategy / recordContradiction as needed. Then answer briefly.",
    @[
      assistantMsg("", @[ToolCall(id: "d3-inspect", name: "inspectRepo", arguments: "{}")]),
      assistantMsg("MARKER confirmed as d3-ok in example_repo/src/target.nim")
    ]
  )

  # Four-turn awaiting_info / supply / inspect / answer path.
  let provider2 = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[
    assistantMsg("I need the MARKER value from the example repo.")
  ])
  let agent2 = newAgent(provider2, tools = [inspectRepoTool()], config = cfg())
  installMissionModelTools(agent2)
  let g2 = startOptInGoal(agent2, "Report the example-repo marker after host supply")
  let waiting = agent2.advanceGoalSync(g2.id, GoalAdvanceOptions(
    verifier: proc(goal: GoalRecord, a: Agent): GoalCheckOutcome =
      GoalCheckOutcome(needsInformation: "MARKER value from example repo")
  ))
  doAssert waiting.goal.phase == gpAwaitingInfo
  discard waitFor agent2.dispatchToolCall(
    ToolCall(
      id: "d3-supply",
      name: SupplyGoalInformationToolName,
      arguments: $(%*{
        "goalId": g2.id,
        "observation": "fixture MARKER=d3-ok at example_repo/src/target.nim"
      })
    ),
    "d3",
    agent2.journal.newRunId()
  )
  doAssert agent2.getGoal(g2.id).get.phase == gpAwaitingInfo
  discard agent2.supplyGoalInformation(g2.id,"fixture MARKER=d3-ok at example_repo/src/target.nim")
  # Reset scripted replies for the resumed loop (3 more provider turns).
  provider2.scripts = @[
    assistantMsg("I need the MARKER value from the example repo."),
    assistantMsg("", @[ToolCall(id: "d3-inspect2", name: "inspectRepo", arguments: "{}")]),
    assistantMsg("", @[ToolCall(
      id: "d3-contradict",
      name: RecordContradictionToolName,
      arguments: $(%*{
        "goalId": g2.id,
        "hypothesisIdOrText": "marker unknown",
        "observationSummary": "inspectRepo returned MARKER=d3-ok",
        "nextAction": "answer"
      })
    )]),
    assistantMsg("MARKER=d3-ok confirmed after supply")
  ]
  provider2.calls = 1  # keep the first awaiting_info call counted
  # Rebuild snapshots list but keep first snapshot already recorded.
  var progress2 = agent2.advanceGoalSync(g2.id, GoalAdvanceOptions(verifier: markerVerifier()))
  var guard = 0
  while progress2.attainment notin {gaVerifiedSuccess, gaSuspended, gaFailed} and guard < 6:
    progress2 = agent2.advanceGoalSync(g2.id, GoalAdvanceOptions(verifier: markerVerifier()))
    inc guard
  let m2 = %*{
    "name": "awaiting_info_supply",
    "attainment": $progress2.attainment,
    "providerCalls": provider2.calls,
    "estimates": collectEstimates(agent2),
    "contentSamples": contentSamples(provider2),
    "estimatorId": ContentClassEstimatorId
  }

  let m3 = missionMaxStepsBound()

  var all: seq[JsonNode] = @[]
  for m in [m1, m2, m3]:
    for e in m["estimates"]:
      all.add(e)
  var sumEst = 0
  for e in all:
    sumEst += e["estimatedPromptTokens"].getInt
  let mean =
    if all.len > 0: sumEst.float / all.len.float
    else: 0.0
  echo pretty(%*{
    "lot": "F8",
    "purpose": "offline_d3_estimate_reconstruction",
    "estimatorId": ContentClassEstimatorId,
    "network": "none",
    "missions": [m1, m2, m3],
    "estimateCount": all.len,
    "estimateSum": sumEst,
    "estimateMean": mean,
    "estimates": all
  })

main()
