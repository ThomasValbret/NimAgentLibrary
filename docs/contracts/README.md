# SDK contracts

Contracts describe the behavior at a pinned source revision: inputs, ownership, prerequisites, admissibility, success evidence, failure and reconciliation. Guides may be abbreviated; the corresponding implementation and contract govern actual behavior.

| Domain | Contract |
|---|---|
| Message/transport representation | [Message codec](message_codec.md) · [Divergence registry](divergences.json) |
| External host integration | [External hosts](external_hosts.md) |
| Memory and source evidence | [Editable memory](editable_memory.md) · [Memory candidates](memory_candidates.md) · [Citable snapshot](citable_snapshot.md) · [Document ingestion](documentary_ingestion.md) |
| Durable orchestration | [Background jobs](background_jobs.md) · [Scheduler](durable_scheduler.md) · [Delegation](delegation.md) · [Mission trace](mission_trace.md) |
| External execution | [MCP](mcp.md) · [Document workers](docworkers.md) · [Frozen optional tools](optional_tools.md) |
| Workspace mutation and publication | [Candidate workspace](candidate.md) · [Work tools](../work_tools.md) |
| Native confinement | [Common plan](../confinement.md) · [Linux](../qa/disposable_shell.md) · [Windows](../qa/windows_sandbox.md) |
| State machines | [State machine contract](state_machines.md) |
| Procedural learning | [Procedural memory](procedural_learning.md) |
| Advisory cognition | [Multimodel deliberation](deliberation.md) |
| Cross-cutting | [Authority and outcomes](runtime.md) · [Security policy](../../SECURITY.md) |

When changing a contract: identify the old/new public shape, migration, ownership and failure states; add a positive and negative test at the relevant boundary; record the revision and evidence. Do not silently relax permission, durability or isolation invariants.
