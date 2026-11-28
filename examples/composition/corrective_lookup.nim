## The application owns the catalogue and its independent acceptance criterion.
import nimagent
import nimagent/adaptation/behavior

llmTool "Look up a station by its unique catalogue name":
  proc station(name: string): string =
    if name == "Central North": "CN-42" else: "ambiguous"

proc findStation*(provider: LLMProvider): GoalProgress =
  let agent = newAgent(provider, tools = [stationTool()])
  agent.configureBehavior(AdaptivePolicy(mode: pmReactive),
    TaskProfile(domain:"catalogue",requiredAction:"station"),
    diagnose=proc(tool, output: string): Diagnosis =
      lookupObservation(output == "ambiguous", output))
  let goal = agent.startGoal("Look up the catalogue code for the northern Central station.")
  agent.advanceGoalSync(goal.id, GoalAdvanceOptions(verifier:
    proc(g: GoalRecord, a: Agent): GoalCheckOutcome =
      for entry in a.session.entries:
        if entry.message.toolName == "station" and entry.message.content == "CN-42":
          return GoalCheckOutcome(passed:true,proofRefs: @[entry.messageId])))
