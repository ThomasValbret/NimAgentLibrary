# Execution, durability and automation

## Interpret outcomes

| `RunStatus` | Meaning |
|---|---|
| rsCompleted | Final response received. Validate the object and check actions separately |
| rsPartial | Output truncated by the provider |
| rsBlocked | Inference refused before sending |
| rsSuspended | Recoverable stop (budget, step limit, send registry) |
| rsFailed | Missing/unavailable provider or provider failure |

With a response schema, consume `finalObject.text` only for `rsCompleted` and `finalObject.status in {fosValidated, fosNormalized}`. A completed run can carry `fosRefused`. [Executable cases](../../tests/test_sdk_paths.nim).

An unresolved action can remain after a run. Inspect action receipts, storage and verification results independently. A procedural `TaskRunResult` and a goal attainment are separate contracts. [Source](../../src/nimagent/core/run_result.nim) · [Explicit execution](../explicit_execution.md).

## Compose a durable mission

- Select an execution mode, finite budgets, and a goal or procedure when business success needs a verifier.
- Use `FileStorageBackend` with durable sync and one writer when restart matters. The agent's session and execution journal belong to that storage. Recover the exact owner and mission, not a similar conversation.
- Persist effect intent before mutation and reconcile unknown outcomes through independent observation. Do not replay blindly. A model-supplied proposal is not host authorization.
- Opt in to schedules and bounded delegation, with explicit child permissions, quotas, cancellation and ownership. Scheduling requires a host invocation or service; it is not an always-running daemon by merely importing the SDK.
- Inspect traces/artifacts, usage counters and context manifests. Missing usage is unknown, not zero; token counts are not an automatic monetary budget.

[Goals](../autonomy_goals.md) · [Procedures](../procedure_recipe.md) · [Durable scheduler](../durable_scheduler.md) · [Background jobs](../background_jobs.md) · [Delegation](../bounded_delegation.md) · [Mission trace](../mission_trace.md) · [Runtime hooks](../runtime_hooks.md).

Durable resource cleanup and effect reconciliation are independent. See [contracts](../contracts/README.md), [candidate recovery](../contracts/candidate.md) and [historical resume proof](../qa/emblematic_resume_proof.md).
