## Identical program and behavior in every profile; adapters unused here may be eliminated.
import nimagent
llmTool "Adds two integers":
  proc add(a, b: int): int = a + b
let agent = newAgent(offline = true, tools = [addTool()], config = AgentConfig(enableTracing: false))
let procedure = newProcedure("local-add", "calculate 42", @[
  newProcedureStep("add", "calculate", referencedTools = @["add"],
    isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("add"),
    proposeAction = proc(v: TaskStateView): ProposedToolAction =
      ProposedToolAction(stepName: "add", toolName: "add", arguments: %*{"a": 20, "b": 22}),
    verify = proc(v: TaskStateView, attempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if attempt.isSome and attempt.get().rawOutput == "42": passOutcome("42")
      else: failCheckOutcome("expected 42")
  )])
let result = waitFor agent.runProcedure(procedure)
doAssert result.status == tosCompleted, $result.status
echo "LOCAL 42"
