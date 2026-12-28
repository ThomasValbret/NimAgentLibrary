# Durable tool effects: intent, receipt, confirmation

Development candidate. Based on 951b2c3d13f0584c38800a9d49e47634c5f4257d. No second journal or LLM-mediated recovery.

The existing started event is the durable intent. Every native started event has a
persisted random per-run invocation trace namespace; the key is SHA-256 of the
JSON pair [trace, original storage sequence encoded as a string]. Reopening the
journal derives the same key, independent of provider-generated tool-call IDs.
Legacy ToolAction cannot receive the key directly; contextualAction receives a
ToolInvocationContext separate from model arguments. Raw host invocations are not
governed dispatch and cannot invoke contextual tools. Metatool children have their
own native invocation keys; the wrapper is a composition, not a destination.

An effectful tool opts in with an explicit versioned effectContractId, a
contextualAction, and a bounded read-only effectProbe. The callback must query
independent destination evidence, not trust returned text. The tool implementer
must actually forward/honor the key where a destination supports deduplication.
This is not distributed two-phase commit or an exactly-once guarantee.
Fsync durable storage and a matching journal are required. The result receipt
is persisted before the confirmation event. A raised exception after intent
remains indeterminate. An absent/unknown probe never authorizes replay.

On ordinary run entry the runtime probes pending protocol effects before model
inference and blocks until host progress reconciliation. On procedure resume it
probes before the existing step-specific reconciliation; both the external effect
and the business step must be confirmed. Explicit host probe leaves progress
pending; only the existing reconciliation API may commit it once the host has
correlated progress. An effect-confirmed record is not a verified procedure step.
A recovered positive observation without a native result records evidence instead
of inventing a native response. No automatic retry of absent effects in this lot.
No remote probes run during construction. Callback authority and deadlines are
host responsibilities; no model can select or edit a probe or key.

`AgentConfig.requireEffectProtocol = true` refuses legacy non-read-only,
inferred, shell or dangerous tools lacking the contract. Default false preserves
existing deployments; legacy tools are not retroactively made idempotent.
Workspace editing, shell, MCP and frozen external tools need individual adapter
qualification and migration; old paths retain their existing contracts.
Checkpoint fields are additive. Operational arguments and evidence are private
full-fidelity records; diagnostic sinks retain their metadata allowlist.
Tests cover normal order, ambiguous post-effect exception + reopen, refusal,
stable key, recovered proof and no replay. Real crash boundary F9 remains a
separate existing proof; this new suite uses an injected lost response and
real on-disk files, not process-kill qualification. No paid calls.
