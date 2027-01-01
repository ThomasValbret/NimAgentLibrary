# SDK capabilities

Current map reviewed against [development `c8d8b77f`](https://github.com/ThomasValbret/NimAgentLibrary/commit/c8d8b77fdd780eebfc0602bf0c2736f2fc9257ba). [French navigation](sdk_capabilities.fr.md) · [Source inventory](reference/module-index.md) · [API map](reference/api.md).

Availability is not activation or qualification. Many capabilities require explicit imports, host attachment, configuration or a provisioned operating system. Compare actual file revisions in the inventory; the published v0.5.1 tag predates the confinement work on main. The earlier detailed, dated capability matrix and its measurement history are preserved at [Original at `c8d8b77f`](https://github.com/ThomasValbret/NimAgentLibrary/blob/c8d8b77fdd780eebfc0602bf0c2736f2fc9257ba/docs/sdk_capabilities.md).

| Area | Module family | Composition | Guide |
|---|---|---|---|
| Remote control and telemetry | `nimagent/remote` | Independent HTTP and TCP endpoints, bounded journal feed, fleet console | [Guide](guides/remote.fr.md) |
| Local testing | `nimagent/testing` | newScriptedProvider, calls, toolReplies | [SDK manual](guides/sdk.md) |
| Project search and editing | `nimagent/workspace/modules` | projectSearchModule, projectEditModule | [Grants](work_tools.md) |
| Construction, execution and typed outcomes | `nimagent` | newAgent, buildAgent, runSync, runResult | [Read](guides/agents.md) |
| Providers and model controls | `nimagent/providers` | adapter/profile selection, host locks | [Read](provider_setup.md) |
| Tool registry, schema, permission and confirmation | `nimagent` | ToolRegistry, llmTool, dispatch | [Read](tools.md) |
| Roles, declared controls and hooks | `nimagent/roles; controls; runtime` | explicit attachment, no authority from role | [Read](compiled_control.md) |
| Context budget, manifests, compaction | `nimagent/context` | builder, task assembler, selection | [Read](context_selection.md) |
| Source evidence and citations | `nimagent/context` | corpus, citable snapshot, documentary ingestion | [Read](contracts/citable_snapshot.md) |
| Discovery and retrieval | `nimagent/discovery; nimagent/retrieval` | scoped discovery, lexical/hybrid passages | [Read](targeted_context_recipe.md) |
| Durable and editable memory | `nimagent/storage/backend; nimagent/memory` | session, editable scopes, candidates, write gate | [Read](editable_memory.md) |
| Vector memory and embeddings | `nimagent/memory/vector_memory` | optional profile/provider; cost and availability depend on host | [Read](guides/context-memory.md) |
| Optional multimodel deliberation (main) | `nimagent/cognition/deliberation` | governed advisory tool, named providers | [Read](guides/deliberation.md) |
| Optional state machines (main) | `nimagent/state_machine` | pure hierarchical and orthogonal regions, plan/commit and snapshot codec | [Read](guides/state_machines.md) |
| Optional procedural learning (main) | `nimagent/memory/procedural` | verified episodes, candidate induction, held-out promotion and recall | [Read](guides/procedural_learning.md) |
| Goals, procedures, budgets | `nimagent` | startGoal, advanceGoal, runTask | [Read](autonomy_goals.md) |
| Background jobs and schedules | `nimagent/jobs; nimagent/scheduler` | durable host-driven scheduling and leases | [Read](durable_scheduler.md) |
| Bounded delegation and specialist | `nimagent/delegation` | explicit child scope, budget, cancellation | [Read](bounded_delegation.md) |
| MCP and document workers | `nimagent/mcp; nimagent/docworkers` | host-owned external transports and worker contract | [Read](contracts/external_hosts.md) |
| Project tools and local Git | `nimagent/tools/work_tools; nimagent/workspace` | revision/scope-aware operations | [Read](work_tools.md) |
| Independent candidate publication | `nimagent/workspace/candidate` | verifyCandidate, publishCandidate; host-controlled ref | [Read](contracts/candidate.md) |
| Optional native confinement (main) | `nimagent/tools/confinement` | Linux kernel/namespace/cgroup; Windows AppContainer/LPAC | [Read](confinement.md) |
| Windows process and resource recovery (main) | `nimagent/workspace/windows_process; windows_workspace` | durable lease, guardian, bounded bundle and local Git candidate | [Read](qa/windows_sandbox.md) |
| Trace, inspection and usage | `nimagent/runtime; nimagent/mission_trace` | journal, artifacts, replay/compare and observations | [Read](mission_trace.md) |
| Frozen legacy integrations | `nimagent/optional_tools` | not a default import or future integration hub | [Read](optional_tools.md) |

## Availability and proofs

See [profiles and platforms](reference/platforms.md) and [QA](qa/README.md). The source inventory records code presence and release comparison, not capability maturity. The native qualification campaign distinguishes compiled, observed, failed and not qualified cases. Real provider behavior requires independent model-specific evidence. Historical test counts and imports at earlier snapshots remain historical.
