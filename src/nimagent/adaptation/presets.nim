## Optional suggestions driven by task and tested protocol facts, independent of vendor.
import std/options
import ../adaptation
import ../normalization
import ../core/runtime
import ../memory/session
export adaptation

type
  BehaviorPreset* = enum bpConversation, bpStructured, bpGuided
  PresetDecision* = object
    preset*: BehaviorPreset
    reason*: string

proc choosePreset*(model: ModelProfile, task: TaskProfile,
                   forced = none(BehaviorPreset)): PresetDecision =
  if forced.isSome: return PresetDecision(preset:forced.get, reason:"host")
  if task.requiredAction.len == 0 and task.relevantTools.len == 0:
    return PresetDecision(preset:bpConversation,reason:"text_task")
  if model.capability("toolCalling",csTested) == "true" and
      model.capability("formatRefusals",csInferred) != "true":
    return PresetDecision(preset:bpStructured,reason:"qualified_protocol")
  PresetDecision(preset:bpGuided,reason:"unqualified_or_format_refusals")

proc configurePreset*(agent: Agent, task: TaskProfile, model: ModelProfile,
    forced = none(BehaviorPreset), policy = AdaptivePolicy(mode: pmReactive)): PresetDecision {.discardable.} =
  result = choosePreset(model,task,forced)
  var selected = policy
  if result.preset == bpGuided and selected.instructions.len == 0:
    selected.instructions = "Use structured tool calls with the displayed argument schema."
  agent.configureBehavior(selected,task,model)
  if result.preset == bpGuided and agent.normalizeArguments == nil and
      agent.session.getFact("_nimagent.normalization") == "":
    agent.enableNormalization()
