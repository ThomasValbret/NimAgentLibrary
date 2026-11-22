## Optional bridge to the sole registered workEdit implementation.
import std/[json, strutils]
import ../adaptation
import ../worktools
import ../core/runtime
export adaptation, worktools

proc classifyEdit*(output: string): ObservationKind =
  try:
    let body = parseJson(output)
    case body{"status"}.getStr
    of "ok":
      if body{"applied"}.getBool: obProgress else: obFormatRefusal
    of "invalid_edit", "stale_revision": obFormatRefusal
    of "limit_exceeded", "denied": obDenied
    else: obUnknown
  except ValueError: obUnknown

proc configureEditing*(agent: Agent, editor: WorkEditor, policy: AdaptivePolicy,
    task: TaskProfile, profile = ModelProfile(),
    permitted = {esExact, esPatch, esHashline}): Selection {.discardable.} =
  if task.requiredAction != WorkEditToolName: raise newException(ValueError, "Editing requires workEdit")
  let previous = agent.behavior
  let previousContract = agent.session.getFact(BehaviorFact)
  var available: seq[string]
  for strategy in permitted: available.add(($strategy)[2..^1].toLowerAscii())
  let chosen = configureBehavior(agent, policy, task, profile,
    available, "exact", classifyEdit)
  try:
    editor.selectEditStrategy(agent, parseEnum[EditStrategy]("es" & chosen.technique.capitalizeAscii))
  except:
    agent.session.setFact(BehaviorFact, previousContract)
    agent.behavior = previous
    raise
  chosen
