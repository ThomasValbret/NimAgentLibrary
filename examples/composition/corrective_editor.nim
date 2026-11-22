import std/strutils
import nimagent
import nimagent/adaptation/editing

proc editAndCheck*(provider: LLMProvider, root, path, objective: string,
    verifier: GoalVerifier, strategy = esExact): GoalProgress =
  let agent = newAgent(provider)
  let editor = agent.bindWorkTools(root, @[path])
  agent.configureEditing(editor, AdaptivePolicy(mode:pmReactive,overrideTechnique:($strategy)[2..^1].toLowerAscii),
    TaskProfile(domain:"editing",requiredAction:"workEdit",relevantTools: @["workRead","workEdit"]),
    permitted={strategy})
  agent.advanceGoalSync(agent.startGoal(objective).id, GoalAdvanceOptions(verifier:verifier))
