# Procedural learning (lot 09, development main)

Use `nimagent/memory/procedural` for an explicit, non-parametric skill library. Inspired by AWM, MemP and state-grounded recall, it learns a bounded common contiguous sequence of native tool actions from two separately verified goal runs. The host supplies the subtask family, environment revision, state conditions and meaningful postcondition. It learns a candidate, not executable generated code.

```nim
import nimagent
import nimagent/memory/procedural

let library = openProceduralMemory("procedure-library", projectMemoryScope("my-project"))
# Host supplies a currentContext callback returning ProcedureContext.
# applicationConfig(modules = [proceduralLearningModule(library, currentContext)])
```

Capture via `captureProcedureEpisode` after the final verified ReAct goal run, persist each receipt via `recordProcedureEpisode` and reopen via `loadProcedureEpisode` if needed, then `induceProcedure`. Qualify on held-out cases with a trusted host evaluator using both baseline and candidate, plus inapplicable negative controls. Promote only after a measured benefit without measured regression; use exact revisions to withdraw. The model may discover promoted metadata with procedureFind and fetch an exact compatible body with procedureRead. No raw arguments or outputs are copied from episodes. The host must authorize the dedicated library and current state. No implicit training or LLM spend.

See [contract](../contracts/procedural_learning.md) for precise limitations and [QA protocol](../qa/procedural_learning.md) for evaluation.

## Generalization (09b)

`captureProcedureEpisode` optionally accepts a host allowlist `argumentFields = @[("locate", "object"), ("inspect", "object")]`. With three successful runs over different objects, `induceProcedure([first, second, third], description, postcondition, inferSharedFacts=true)` can learn that both tool fields refer to the same abstract parameter. It never saves the object values or asserts that the relationship is causal. An ambiguous alignment abstains. Explicit `allowRecoveredReadFailures=true` permits settled read failures in otherwise verified goals as structural negative experience, not as instructions to retry. Use `recoveredReadFailures` for host inspection.

## Semantic induction and contrasts (09b2)

Add `outputFields = @[("locate", "found")]` to capture if the host authorizes that scalar output field. A later input matching the earlier output uniquely in every aligned episode becomes an advisory output binding. Use `captureNegativeProcedureEpisode` after a failed independent goal verification, never as positive evidence. An explicit host invocation `await library.induceSemanticProcedure(agent, @[first, second], "Lookup a document", @[failed])` proposes a description, postcondition and observed precondition subset with the active provider. It sends a structural dossier, not raw history or values. The host controls disclosure and still must qualify/promote the candidate using the existing API. No provider is instantiated or called merely by mounting procedural learning.

## Utility and curation (09c1)

After an independently verified ReAct goal, pass the exact `procedureRead` action ID and a trusted actual-use decision to `recordProcedureFeedback`. An observed successful tool chain is required for actual-use credit; lookup alone is only consultation. An optional comparable independently verified baseline allows paired cost/outcome comparison. `procedureUtility` summarizes evidence per exact revision. The module automatically suppresses review-needed revisions from discovery and reading according to `ProcedureUtilityPolicy`; it never deletes them. `reviseProcedure` creates a new candidate revision requiring fresh qualification; `proposeProcedureConsolidation` reinduces a candidate over the combined evidence of exact parent revisions. `revokeProcedureFeedback` removes invalidated evidence, and `withdrawUnderperformingProcedure` is a host-only explicit retirement operation.

## Optional plasticity (09c2a)

Import `nimagent/memory/plasticity` independently for a pure assessment of timestamped evidence. Set `utility.plasticity = some(defaultPlasticityPolicy())` when assembling the procedural module to opt in (import std/options). Configure fast/slow horizons separately; set a half-life to zero to disable that decay. The original policy remains the default. Signals are available in `procedureUtility(...).plasticity` for future lifecycle controllers. No state transition is performed by this module. If adaptive evidence is unavailable, the agent receives no learned procedure instead of being forced to rely on unverifiable advice.

## Event-triggered acquisition (09c2b)

Import `nimagent/memory/procedural_events` and assemble `proceduralEventLearningModule(library, describe)` independently from `proceduralLearningModule`. The trusted `describe(agent,event)` callback returns an optional `ProcedureLearningSpec` describing the task family, environment, initial facts and authorized field observations. Return none to skip a task. With the default policy, three compatible independently verified positive experiences can produce a candidate automatically, while negative verified attempts are recorded as contrast. The module does not expose recall tools, start an agent, invoke a model, or promote a candidate. Configure the per-instance cap, batch bound, cadence and cohort in `ProcedureLearningEventPolicy`; an optional outcome observer receives a typed result. Hosts with their own event source may call `learnFromSettlement` explicitly. Normal agents without this module incur no learning work.

## Compiling a learned routine (11a)

Import `nimagent/memory/procedural_compiler` explicitly. Supply a promoted procedure ID/revision, trusted task context and `CompilationContract` with independent step and final oracles. `compileProcedureCandidate` derives a typed parameter interface (`compiledInputs`); optionally use observed output links, checked against actual verified replies. `qualifyCompiledProcedure` runs the real deterministic TaskRuntime on host-provided fresh offline fixture agents with positive/negative cases and comparable baseline receipts. The resulting in-memory qualification permits explicit `runQualifiedCompiledProcedure` calls with fresh input and a host context reader. Refusals and suspensions do not initiate an automatic model call. No changes to normal ReAct, no generated Nim code or write-capable compiler in this increment.

## Guarded flow (11b)

`compileGuardedFlow(candidate, FlowSpec(...))` builds an explicit control sketch over the learned candidate's numbered action templates. Declare edges from each template to another or terminal 0, with an optional typed predicate on a verified reply field. Supply an action ceiling and independently qualified path-aware final oracle. `qualifyCompiledFlow` executes positive, refused and stopped cases and requires every edge to be covered on successful paths. `runQualifiedCompiledFlow` exposes the actual transitions and structured stop. A loop consumes a new invocation slot and the same native budget at every iteration; it does not reuse a completed action as a new effect. There is no implicit model fallback.

## Durable qualification (11c1)

Create an explicit `openCompilationRegistry(dir, scope)` with the same scope as the procedural library. After actual qualification, `registry.publishCompilationQualification(qualified)` returns a content-addressed receipt reference and binds the handle to that receipt. After reopening, rebuild the exact candidate with the same host oracle contract and call `registry.restoreCompilationQualification(candidate, reference)`. Both linear and guarded-flow variants are supported. `qualificationReference(qualified)` reports the reference, or an empty string for an unpublished handle. `revokeCompilationQualification(reference, reason)` invalidates that receipt; restored/published handles will refuse or stop at the next admission boundary. No LLM is used for publication or restoration. Keep the registry and oracle implementation under host control. This is not a continuation of an interrupted execution.

## Controlled pause and resume (11c2)

With a published qualification and an fsync file-backed agent session, pass `control=CompiledRunControl(executionId:"job-1",stopAfterActions:1)` to the ordinary qualified linear or flow execution API. Reopen the same session and restore the exact qualification, supply the same inputs and context reader, then pass `control=CompiledRunControl(executionId:"job-1",resume:true)`. The action ceiling and already consumed budget remain unchanged; flow resumes reconstruct the prior path. A new absolute stop count greater than the verified prefix can request another pause. Refused continuations do not restart the routine. Only controlled stops are supported; arbitrary interrupted effects and crashes require independent reconciliation. The zero-control API still executes ordinary fresh ephemeral runs.
