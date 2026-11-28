## Optional suggestions driven by task and tested protocol facts, independent of vendor.
import std/options
import ./behavior
import ../normalization/normalizer
import ../core/runtime
import ../memory/session
export behavior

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

proc presetPolicy*(decision: PresetDecision, base = AdaptivePolicy(mode: pmReactive)): AdaptivePolicy =
  ## Can be passed to configureEditing or to another domain-specific B2 binding.
  result = base
  if decision.preset == bpGuided and result.instructions.len == 0:
    result.instructions = "Use structured tool calls with the displayed argument schema."

proc configurePreset*(agent: Agent, task: TaskProfile, model: ModelProfile,
    forced = none(BehaviorPreset), policy = AdaptivePolicy(mode: pmReactive)): PresetDecision {.discardable.} =
  result = choosePreset(model,task,forced)
  if agent.behavior != nil:
    raise newException(ValueError,"Use presetPolicy with the existing domain binding or explicitly detach it")
  agent.configureBehavior(result.presetPolicy(policy),task,model)
  if result.preset == bpGuided and agent.normalizeArguments == nil and
      agent.session.getFact("_nimagent.normalization") == "":
    agent.enableNormalization()
