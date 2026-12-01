## Pure selection and replay contract; does not import a runtime or a workspace.
import std/[json, jsonutils, strutils]
import ./profiles
import ./suitability
export profiles, suitability

const AdaptationVersion* = "nimagent/adaptation/2"

type
  PolicyMode* = enum pmFixed, pmModel, pmModelTask, pmReactive
  Qualification* = object
    identityKey*, domain*, technique*, evidenceId*: string
    validated*: bool ## Host qualification on independent data.
    conditions*: seq[TaskFact]
  AdaptivePolicy* = object
    mode*: PolicyMode
    allowExperimental*: bool
    qualifications*: seq[Qualification]
    overrideTechnique*: string
    minimalFeedback*: bool ## Suppress optional corrective hints only.
    instructions*: string ## Optional host replacement for the generated instruction.
  Selection* = object
    version*, technique*, rule*, identityKey*, domain*, evidenceId*: string
    mode*: PolicyMode
    usedFacts*: seq[TaskFact]
    usedCapabilities*: seq[CapabilityFact]
    excluded*: seq[string]
    tools*: seq[string]
    minimalFeedback*: bool
    requiredAction*, instruction*: string
    contextLimit*: int ## Zero leaves existing context budgets untouched.
  ObservationKind* = enum obProgress, obFormatRefusal, obDenied, obUnknown, obFinalMissingAction
  Reaction* = enum arContinue, arRemind, arSuspend

proc react*(mode: PolicyMode, observation: ObservationKind, repeated = false,
            reminderUsed = false): Reaction =
  if mode != pmReactive: return arContinue
  case observation
  of obFinalMissingAction: (if reminderUsed: arSuspend else: arRemind)
  of obFormatRefusal: (if repeated: arSuspend else: arContinue)
  of obDenied, obUnknown: arSuspend
  of obProgress: arContinue

proc selectBehavior*(policy: AdaptivePolicy, model: ModelProfile, task: TaskProfile,
                     available: openArray[string], fallback = "standard",
                     minContextTokens = 0, unsupervisedJobs = false): Selection =
  ## available is the host/mandate intersection; selection never creates a capability.
  ## Suitability preflight is fail-fast (0 tokens) before any technique choice.
  result = Selection(version: AdaptationVersion, identityKey: model.identity.identityKey,
    mode: policy.mode, minimalFeedback:policy.minimalFeedback, domain: task.domain, tools: task.relevantTools, requiredAction: task.requiredAction)
  requireModelSuitability(model, SuitabilityRequirement(
    requireToolCalling: result.requiredAction.len > 0,
    minContextTokens: minContextTokens,
    unsupervisedJobs: unsupervisedJobs))
  if result.requiredAction.len > 0:
    if model.capability("toolCalling", csTested) == "false":
      raise newException(ValueError, "Required tool protocol failed qualification")
    if result.tools.len > 0 and result.requiredAction notin result.tools:
      raise newException(ValueError, "Required action missing from selected tools")

  if policy.instructions.len > 0: result.instruction = policy.instructions
  if policy.mode != pmFixed:
    let ctx = model.capability("contextTokens", csTested)
    if ctx.len > 0:
      for fact in model.facts:
        if fact.name == "contextTokens" and fact.source == csTested and fact.value == ctx:
          result.usedCapabilities.add(fact)
      result.contextLimit = parseInt(ctx)
      if result.contextLimit <= 0: raise newException(ValueError, "Invalid confirmed context limit")
  if policy.overrideTechnique.len > 0:
    result.technique = policy.overrideTechnique
    result.rule = "host_override"
  else:
    result.technique = fallback
    result.rule = "compatibility_default"
    var eligible: seq[Qualification]
    for q in policy.qualifications:
      if policy.mode == pmFixed or q.identityKey != result.identityKey or q.domain != task.domain or
          q.technique notin available or q.evidenceId.len == 0 or
          (not q.validated and not policy.allowExperimental) or
          model.identity.endpoint.len == 0 or model.identity.snapshot.len == 0 or
          model.identity.protocol.len == 0 or model.identity.model.len == 0 or model.identity.provider.len == 0:
        result.excluded.add(q.technique & "/ineligible")
        continue
      var matches = true
      for condition in q.conditions:
        if policy.mode == pmModel or condition notin task.facts or condition.source == tsHeuristic:
          matches = false
      if matches: eligible.add(q)
      else: result.excluded.add(q.technique & "/task_mismatch")
    if eligible.len == 1:
      let q = eligible[0]
      result.technique = q.technique
      result.rule = if q.validated: "host_qualified" else: "experimental_opt_in"
      result.usedFacts = q.conditions
      result.evidenceId = q.evidenceId
    elif eligible.len > 1:
      result.rule = "conflicting_evidence_default"
  if result.technique notin available:
    raise newException(ValueError, "Selected technique unavailable under host constraints")
  for candidate in available:
    if candidate != result.technique: result.excluded.add(candidate & "/not_selected")

proc decisionJson*(selection: Selection): JsonNode = toJson(selection)
