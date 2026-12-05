# Runtime, authority and outcome contract

**Applies to the common agent dispatcher and native/host attachments.** This index consolidates existing behavior; it does not introduce a new protocol.

| Stage | Required meaning |
|---|---|
| Construction | Host selects provider/offline, storage, tools and optional modules; an unavailable requested feature is not permission to fall back |
| Tool dispatch | Arguments and policy are checked; confirmation where required; permission metadata is not isolation of native code |
| Effect admission | Durable effect policies and registered contracts govern intent, preparation and independent observation |
| Result | Typed run outcome is separate from individual tool action state, process result and business verification |
| Uncertain action | Reconcile against independently observed destination or other contract evidence before an operation requiring resolved effects |
| Cancellation | Request is not confirmed termination; unknown group/job cleanup remains unknown |
| Persistence | Durable recovery uses the owning session/backend and record identities; no automatic replay of ambiguous effects |
| Publication | Exact verified candidate and authorized destination ref are necessary; publication itself has independent durable recovery |

Source: [registry](../../src/nimagent/tools/registry.nim), [execution](../../src/nimagent/core/execution.nim), [RunResult](../../src/nimagent/core/run_result.nim), [journal](../../src/nimagent/runtime/journal.nim), [storage](../../src/nimagent/storage/backend.nim). See [explicit execution](../explicit_execution.md), [candidate](candidate.md), [durable scheduler](durable_scheduler.md) and [security](../../SECURITY.md). Qualification: [QA index](../qa/README.md).

The host supplies truthful oracles, trusted executables and policies. Neither a model assertion nor a returned zero exit code proves the business effect. The SDK cannot protect against a hostile host process or a malicious provider beyond the explicit contract boundary.
