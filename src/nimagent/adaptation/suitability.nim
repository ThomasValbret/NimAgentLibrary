## Pure deterministic model suitability preflight (fail-fast, 0 tokens).
## ================================================================
## Adapts heritage assistant gates to ModelProfile facts. Never calls a
## provider. Raises ModelSuitabilityError when the model is unfit.

import std/strutils
import ./profiles
import ../runtime/errors

type
  SuitabilityRequirement* = object
    requireToolCalling*: bool ## Structured tool protocol required
    minContextTokens*: int ## 0 disables the window check
    unsupervisedJobs*: bool ## Background / unattended jobs need stronger guarantees

  SuitabilityVerdict* = object
    ok*: bool
    reason*: string
    detail*: string

proc evaluateModelSuitability*(
  model: ModelProfile,
  req: SuitabilityRequirement
): SuitabilityVerdict =
  ## Deterministic checks against declared/tested facts only.
  result = SuitabilityVerdict(ok: true, reason: "allow", detail: "")
  if req.requireToolCalling or req.unsupervisedJobs:
    let tool = model.capability("toolCalling", csDeclared)
    # Undeclared toolCalling stays open for host qualification; only an explicit
    # negative declaration is a hard preflight refusal (fail-fast, 0 tokens).
    if req.requireToolCalling and tool == "false":
      return SuitabilityVerdict(ok: false, reason: "tool_calling",
        detail: "Model lacks usable tool-calling capability")
    let tested = model.capability("toolCalling", csTested)
    if req.unsupervisedJobs and (tested == "false" or (tested.len == 0 and tool != "true")):
      return SuitabilityVerdict(ok: false, reason: "unsupervised_jobs",
        detail: "Unsupervised jobs require tested tool calling")
  if req.minContextTokens > 0:
    let ctx = model.capability("contextTokens", csDeclared)
    if ctx.len == 0:
      return SuitabilityVerdict(ok: false, reason: "context_window",
        detail: "Missing contextTokens capability")
    let tokens = parseInt(ctx)
    if tokens < req.minContextTokens:
      return SuitabilityVerdict(ok: false, reason: "context_window",
        detail: "contextTokens " & ctx & " < " & $req.minContextTokens)

proc requireModelSuitability*(
  model: ModelProfile,
  req: SuitabilityRequirement
) =
  ## Fail-fast gate used by selection; raises typed ModelSuitabilityError.
  let verdict = evaluateModelSuitability(model, req)
  if not verdict.ok:
    var err = newException(ModelSuitabilityError, verdict.detail)
    err.reason = verdict.reason
    raise err
