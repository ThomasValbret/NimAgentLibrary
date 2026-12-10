# Procedural learning (lot 09, development main)

Use `nimagent/memory/procedural` for an explicit, non-parametric skill library. Inspired by AWM, MemP and state-grounded recall, it learns a bounded common contiguous sequence of native tool actions from two separately verified goal runs. The host supplies the subtask family, environment revision, state conditions and meaningful postcondition. It learns a candidate, not executable generated code.

```nim
import nimagent
import nimagent/memory/procedural

let library = openProceduralMemory("procedure-library", projectMemoryScope("my-project"))
# Host supplies a currentContext callback returning ProcedureContext.
# buildConfig(modules = [proceduralLearningModule(library, currentContext)])
```

Capture via `captureProcedureEpisode` after the final verified ReAct goal run, persist each receipt via `recordProcedureEpisode` and reopen via `loadProcedureEpisode` if needed, then `induceProcedure`. Qualify on held-out cases with a trusted host evaluator using both baseline and candidate, plus inapplicable negative controls. Promote only after a measured benefit without measured regression; use exact revisions to withdraw. The model may discover promoted metadata with procedureFind and fetch an exact compatible body with procedureRead. No raw arguments or outputs are copied from episodes. The host must authorize the dedicated library and current state. No implicit training or LLM spend.

See [contract](../contracts/procedural_learning.md) for precise limitations and [QA protocol](../qa/procedural_learning.md) for evaluation.

## Generalization (09b)

`captureProcedureEpisode` optionally accepts a host allowlist `argumentFields = @[("locate", "object"), ("inspect", "object")]`. With three successful runs over different objects, `induceProcedure([first, second, third], description, postcondition, inferSharedFacts=true)` can learn that both tool fields refer to the same abstract parameter. It never saves the object values or asserts that the relationship is causal. An ambiguous alignment abstains. Explicit `allowRecoveredReadFailures=true` permits settled read failures in otherwise verified goals as structural negative experience, not as instructions to retry. Use `recoveredReadFailures` for host inspection.
