## Public API only. Deterministic fixtures demonstrate revision after contradiction.
## Compile/run: nim c -r -d:nimagentProfile=offline example_procedure_resume.nim
import nimagent

llmTool "Suggest a cause from the first diagnostic observation":
  proc diagnose(): string = "cache"
llmTool "Check the suspected cause against an independent observation":
  proc verifyDiagnosis(suspected: string): string = "backend"
llmTool "Confirm the newly selected backend diagnosis":
  proc checkBackend(): string = "confirmed"

proc newDiagnosticProcedure*(): Procedure =
  newProcedure("revisable-diagnosis", "Verify a diagnosis before accepting it", @[
    newProcedureStep("diagnose", "Form the initial hypothesis", referencedTools = @["diagnose"],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("diagnose"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "diagnose", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "cache":
          passOutcome("hypothesis recorded", observations = %*{"suspected": "cache"})
        else: failCheckOutcome("missing diagnostic observation")),
    newProcedureStep("verify", "Check the hypothesis", referencedTools = @["verifyDiagnosis"],
      isApplicable = proc(v: TaskStateView): bool = v.isStepVerified("diagnose"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "verifyDiagnosis", arguments: %*{"suspected": v.getObservationStr("suspected")}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput in ["cache", "backend"]:
          passOutcome("independent observation recorded", observations = %*{
            "observed": a.get.rawOutput, "contradiction": a.get.rawOutput != v.getObservationStr("suspected")})
        else: failCheckOutcome("verification produced no admissible observation")),
    newProcedureStep("check_backend", "Follow the contradictory observation", referencedTools = @["checkBackend"],
      isApplicable = proc(v: TaskStateView): bool =
        v.isStepVerified("verify") and v.getObservationBool("contradiction"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "checkBackend", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "confirmed": passOutcome("backend independently confirmed")
        else: failCheckOutcome("backend not confirmed"))
  ], globalVerify = proc(v: TaskStateView): StepCheckOutcome =
    if v.isStepVerified("verify") and
        (not v.getObservationBool("contradiction") or v.isStepVerified("check_backend")):
      passOutcome("diagnosis verified", businessPassed = some(true))
    else: failCheckOutcome("diagnosis still unverified"))

when isMainModule:
  let agent = newAgent(offline = true, tools = [diagnoseTool(), verifyDiagnosisTool(), checkBackendTool()])
  let result = waitFor agent.runProcedure(newDiagnosticProcedure())
  doAssert result.status == tosCompleted and result.businessStatus == bcsPassed
  echo result.state.verifiedSteps # diagnose, verify, check_backend
