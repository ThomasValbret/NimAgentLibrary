## Pure policy vocabulary. A backend supplies codes and typed effects, never executable actions.
type
  ObservationFamily* = enum ofUnknown, ofContract, ofState, ofSecurity, ofBusiness, ofExecution
  EffectKnowledge* = enum efUnknown, efNone, efObserved, efApplied
  ObservationSource* = enum osTool, osDispatch, osVerifier, osRuntime
  Correction* = enum ccReconcile, ccContinue, ccFixFormat, ccRead, ccRefresh, ccClarify,
    ccVerify, ccRevise, ccStop, ccReportLimit, ccComplete, ccSuggestSwitch, ccUseInterface
  Diagnosis* = object
    family*: ObservationFamily
    code*: string
    effect*: EffectKnowledge
    source*: ObservationSource
    correction*: Correction
    evidence*: string ## Private evidence key; only its digest is journaled.
  DiagnosticHook* = proc(tool, output: string): Diagnosis {.closure.}
  CorrectionContext* = object
    identicalRefusals*, failuresWithoutProgress*: int
    remainingSends*: int = -1
    remainingTools*: int = -1
  CorrectiveDecision* = object
    action*: Correction
    reason*: string
    suspend*: bool
    context*: CorrectionContext

proc observation*(family: ObservationFamily, code: string, effect: EffectKnowledge,
    correction: Correction, source = osTool, evidence = ""): Diagnosis =
  Diagnosis(family:family, code:code, effect:effect, correction:correction, source:source, evidence:evidence)

proc decideCorrection*(d: Diagnosis, state: CorrectionContext): CorrectiveDecision =
  result = CorrectiveDecision(action:d.correction, reason:d.code, context:state)
  if d.family == ofUnknown or d.effect == efUnknown or d.correction == ccReconcile:
    result.action = ccReconcile
    result.suspend = true
  elif d.family == ofSecurity:
    result.action = ccStop
    result.suspend = true
  elif d.correction in {ccStop, ccReportLimit}:
    result.suspend = true
  elif d.correction == ccComplete and d.source != osVerifier:
    result.action = ccVerify
  elif d.correction in {ccFixFormat, ccRead, ccRefresh, ccClarify, ccRevise, ccUseInterface}:
    if state.remainingSends == 0 or state.remainingTools == 0:
      result.action = ccReportLimit
      result.reason = if state.remainingSends == 0: "provider_send_registry_exhausted" else: "tool_call_budget_exhausted"
      result.suspend = true
    elif state.identicalRefusals >= 2 or state.failuresWithoutProgress >= 5:
      result.action = ccSuggestSwitch
      result.reason = "stagnation"
      result.suspend = true

proc correctiveHint*(decision: CorrectiveDecision): string =
  ## All model-facing strings are fixed, short and independent of tool content.
  case decision.action
  of ccFixFormat:
    case decision.reason
    of "missing_trailing_newline": "End the proposed diff with LF."
    of "hunk_line_count_mismatch": "Recount the old and new lines in each hunk."
    of "missing_git_diff_header", "missing_unified_file_headers": "Include the required unified diff headers."
    of "patch_unapplicable": "Check the hunk context against the current file."
    else: "Correct the proposal against the active tool schema and its validation result."
  of ccRead: "Read the target again and use its exact returned anchors."
  of ccRefresh: "Read the current revision before proposing another change."
  of ccClarify: "Identify the intended target or ask for clarification."
  of ccVerify: "Check the requested outcome against independent evidence."
  of ccRevise: "Revise the result using the failed verification."
  of ccUseInterface: "Use the required structured tool if permitted, or report the blocker."
  else: ""

proc verificationDiagnosis*(passed, verifiable: bool, partial = false): Diagnosis =
  if not verifiable:
    observation(ofBusiness,"unverifiable",efObserved,ccClarify,osVerifier)
  elif passed:
    observation(ofBusiness,"verification_passed",efObserved,ccComplete,osVerifier)
  else:
    observation(ofBusiness,(if partial: "partial_result" else: "verification_failed"),
      efObserved,ccRevise,osVerifier)

proc executionDiagnosis*(code: string): Diagnosis =
  case code
  of "output_truncated": observation(ofExecution,code,efNone,ccStop,osRuntime)
  of "timeout","provider_error": observation(ofExecution,code,efUnknown,ccReconcile,osRuntime)
  of "max_steps_reached","provider_send_registry_exhausted","indispensable_context_exceeds_budget","tool_call_budget_exhausted":
    observation(ofExecution,code,efNone,ccReportLimit,osRuntime)
  else: observation(ofUnknown,"unknown_outcome",efUnknown,ccReconcile,osRuntime)

proc resumeCondition*(action: Correction): string =
  case action
  of ccReconcile: "Reconcile the outstanding effect with the host before resuming."
  of ccReportLimit: "Review the exhausted allowance before resuming."
  of ccSuggestSwitch: "Review the repeated refusal at an idle boundary before another attempt."
  of ccClarify: "Clarify the missing input or action with the host."
  else: "Host review of the recorded refusal is required."

proc lookupObservation*(ambiguous: bool, evidence: string): Diagnosis =
  ## A domain tool can report an ambiguous lookup or a stable reference to an observed resource.
  if ambiguous: observation(ofContract,"ambiguous_target",efNone,ccClarify)
  elif evidence.len > 0: observation(ofState,"resource_observed",efObserved,ccContinue,evidence=evidence)
  else: observation(ofBusiness,"unverifiable",efNone,ccVerify)
