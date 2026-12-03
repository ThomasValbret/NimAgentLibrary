# Short, verifiable, and revisable procedures

> **Language.** This is the English translation. The French text in [`procedure_recipe.fr.md`](procedure_recipe.fr.md) is the reference if the two diverge.

The F3 path uses only `import nimagent`. The `Procedure`,
`ProcedureStep`, `TaskState` contracts, policies, budgets, and checkpoints are
**already implemented and public**. This lot adds a shorter recipe and its
proofs; it adds neither an import, nor a runtime, nor storage, nor a DSL.

The [complete example](../examples/example_procedure_resume.nim) defines three tools
and a procedure: “cache” hypothesis, independent “backend” observation, then
backend confirmation. Creating and running the agent takes two lines:

```nim
let agent = newAgent(offline = true, tools = [diagnoseTool(), verifyDiagnosisTool(), checkBackendTool()])
let result = waitFor agent.runProcedure(newDiagnosticProcedure())
```

The tools and `newDiagnosticProcedure` are functions of this user example,
not new SDK symbols. Copying the example into a consumer project is enough:

```sh
# Dans un projet extérieur, après installation Nimble du paquet :
nim c -r -d:nimagentProfile=offline example_procedure_resume.nim
```

No import of a Code Zero demonstrator, of Deep, of a vector engine, or of a
network adapter is required. The standard profile remains usable; the offline
profile removes unused adapters. Counting transitive modules is done
on the same program in the wave’s consumer recipe, not from the mere
number of `import` lines.

## Declare the procedure rules

`newProcedureStep` holds the three useful contracts:

- `isApplicable(view)` is a precondition on observations and verified steps.
- `proposeAction(view)` selects an already-registered tool and JSON arguments.
  The runtime uses the common dispatch: permissions, schema, budget, and journal.
  Omitting it allows a pure verification step.
- `verify(view, attempt)` produces `passOutcome`, `failCheckOutcome`, or
  `suspendCheckOutcome`, with the observations and proofs to keep. A tool
  reply is therefore not automatically treated as a business success.

The engine re-evaluates preconditions after every action and every verification.
In the example, `verify` records the contradictory observation and `check_backend`
becomes applicable. If the observation directly confirms the hypothesis, that branch
remains unused and the procedure ends after two tools. No planning
step or inference is imposed on the simple path.

Verifying the “hypothesis recorded” step does not prove that the hypothesis is true.
The `globalVerify` criterion accepts the diagnosis only after the direct verification
or confirmation of the contradictory branch. It also allows closure when
an optional branch does not need to be executed. The runtime keeps previous
observations instead of rewriting their history.

If the method must reopen an already-verified step, an existing policy or a
`TaskPolicy` subclass returns the appropriate `invalidatedSteps` in its
`PolicyDecision`. That mechanism remains explicit; a contradiction must not be
masked by automatic acceptance of an old result.

## Ask for a model decision only when needed

`runProcedure` accepts `policy`; `runTask` additionally accepts an initial `TaskState`.
A small consumer policy can call `LLMProcedurePolicy.decide` for
the uncertain step and `DeterministicPolicy.decide` for verifications. It
executes no tool itself. Both decisions join the same runtime and
share the same budget. `newHybridFallbackPolicy` also provides fallback
to a deterministic policy on identified provider unavailability.

To bound the mission, prepare a state with
`newTaskState(procedure, budget = initTaskBudget(maxSteps = ..., maxToolCalls = ...,
maxInferences = ..., maxTotalTokens = ...))`, then call
`agent.runTask(procedure, policy = policy, state = state)`. The
`inferenceAttempts` reservations count calls, including failures; `TokenUsage` keeps
reported usage. This lot does not claim to measure a real reasoning gain.

The targeted test uses a scripted provider: a single model diagnostic decision,
then three actions verified deterministically; ceiling of one inference and
20 tokens, reported usage of 14 tokens. No external service or paid call.

## Stop then resume

The public entry points are `runProcedure(..., stopAfterStep = "effect")`,
`exportTaskCheckpoint(state, checkpointPath)`, and
`resumeFromCheckpoint(checkpointPath, newProcedureRegistry([procedure]), resumeBaseDir)`.
The checkpoint keeps state, budget, observations, and action correlations; the
procedure and tools are supplied by the consumer to the resume process.
A confirmed step is not replayed. The procedure must keep a compatible identifier and
version, and `resumeBaseDir` must match the artifacts.

For effects that can be interrupted, use durable storage and the
same session. An action marked `asStartedIndeterminate` leads to
`tosNeedsReconciliation`. It does not implicitly become a retryable failure.
A step’s `reconcile` callback can reread an independent durable proof of
execution; return `none(StepCheckOutcome)` while that proof does not allow
a conclusion. A positive proof produces `some(passOutcome(...))` and the journal
marks the action reconciled without repeating it. Simply returning a checkpoint is
not a general “exactly once” guarantee for an external system.

Session ceilings are not contained in a portable Task v1 checkpoint:
reopen the same `FileStorageBackend` to preserve their ledger. The SDK refuses
resume combinations that would silently lose that ceiling.

## F3 proofs

`tests/test_simple_procedures.nim` reuses the example and the public APIs:

| Case | Contract verified |
|---|---|
| Direct confirmation | Two tools, no inference, no provider instantiated |
| Contradictory observation | The backend branch becomes the next admissible action, then business confirmation |
| Mixed policy | One scripted model decision, then deterministic verification under the same budget |
| Controlled stop/resume | Checkpoint exported, storage closed then reopened; confirmed effect always executed once |
| Real process crash | `_exit` after the effect and before confirmation; two resumes remain indeterminate; an explicit receipt read reconciles without a new effect |

The targeted crash suite requires POSIX, like the existing terminal/process
recipes. The other cases are deterministic. The historical detailed resume and
crash suites remain in `test_deterministic_runtime`; this lot does not duplicate them.

F3 verification obtained with Nim 2.4.0 under Linux: package installed in an
isolated Nimble directory, example and suite copied into an external project, then
compiled and run without `--path:src` or an internal SDK import. Both profiles
pass the five tests and the example:

| Installed example profile | Explicit SDK imports | SDK modules analyzed | Total modules |
|---|---:|---:|---:|
| offline (`-d:nimagentProfile=offline -u:ssl`) | 1 | 35 | 122 |
| standard (`-d:ssl`) | 1 | 54 | 155 |

The offline import inspection excludes HTTP/OpenSSL, `sql_store`, and
`vector_memory`. The counts include the stdlib and are measures of this
program, not a universal cost. The crash verifies process stop and
rereading a local receipt; it does not simulate a power cut.
