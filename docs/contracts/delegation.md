# Bounded delegation v1 contract

The optional entrypoint is `nimagent/delegation`. It composes the existing `Agent`,
`runResult`/`RunResult`, `Session`, `DecisionContextRequest`/`ContextManifest`,
`ProviderSendRegistry`, dispatch and execution journal. There is one level and at
most two children per call. No scheduler, bus, new backend or shared memory is
introduced. Memory editing and MCP are independent capabilities.

## Authority and projection

`newDelegator(parent, maxToolCalls)` requires finite positive parent
`maxProviderSends` and `maxProviderPosts`, plus a finite parent tool ceiling.
`startDelegation(controller, stableId, specs)` validates all specifications before
launch. A low-level child specification has an explicit provider, question, scoped `DecisionContextRequest`,
tool names and optional narrower `toolCheck`. No parent entries, facts or system
prompt are copied. The supplied `conversation` is cleared. The ordinary F2
assembler prepares each child inference and records its manifest. Store references
remain live for the next decision; prepared messages/manifests retain their old
revision. Persist the source store separately when its underlying evidence must
remain readable after a process restart.

The child gets a private agent/session/tool registry and a distinct workspace.
Only parent tools marked local read-only (`tpReadOnly`, `tpNoNetwork`, no write,
network, shell or dangerous permission) can be selected. Dispatch additionally
intersects the captured parent mandate, child allowlist and optional `toolCheck`.
The parent's technical-validator lists are copied and its confirmation handler
is retained (or confirmation is refused when absent). Tools requiring cognitive
approval are explicitly unsupported in v1: substituting the child's model for the
parent's approval would not prove the same authority constraint.
The child cannot change runtime configuration. Automatic artifactRead is disabled;
zero tool quota with a nonempty tool list is rejected. Existing child journals
carry an origin marker that prevents using them as a new delegation parent.
Host tools/providers remain trusted code: falsely labelling arbitrary host writes
as read-only is outside this authority contract, not an OS sandbox guarantee.

## Reservation and interruption

Before launch, whole child quotas are withdrawn from the existing parent inference,
POST and tool registries. Each batch is atomic in one registry. The three pools
are reserved in order; if a later pool cannot reserve, earlier allocations remain
charged and no child starts. There is deliberately no refund, including for known
unused quota. The parent and children therefore cannot spend the same allocation.
The parent ordinary dispatch shares the tool ceiling. Previous parent ToolStarted
records are charged when the tool ceiling is first installed. The registries are
shared across controllers using the same backend and persisted in the existing
private provider-budget fact.

Children have finite positive inference/POST/step/deadline limits. Their local
registries enforce their allocations. A zero tool quota is allowed only without
tools. Provider request options disable automatic retries, cap timeout and output
reserve, and preserve the session-owned POST registry. Historical providers that
cannot honour a finite per-request POST ceiling fail explicitly. Custom providers
must implement the existing budget-aware provider contract.

The cumulative envelope here is inference attempts, HTTP POSTs and tool starts.
There is no new total-token or monetary budget: the context counter is estimated,
outputs are capped by generation options, and each returned RunResult preserves
reported usage/its unknown flag. Missing usage never releases a reservation.

`awaitDelegation` returns promptly on its deadline or a child's deadline after
requesting cancellation. `dcCancellationRequested` is not a stopped assertion.
The shared runtime gates reject subsequent inferences and tool starts; an already
running read/provider Future may still finish. `awaitStopped` drains the actual
runtime Futures, then confirms `dcStoppedConfirmed`. It does not cancel a wrapper
Future and pretend the operation ended. It can wait for a host callback that
ignores timeouts. Detached host tasks outside the runtime are not controlled by
this API. Storage failures propagate; reservations are not freed.

## Results and resume

`DelegationChildResult` contains its original prompt and own id/session, ordinary `RunResult`, control
state, optional final context manifest, artifact references and limits.
`DelegationResult` correlates all results to the parent's session and stable id.
Any failed child yields a failed aggregate; partial/blocked/suspended children
cannot produce a completed aggregate. Pending/indeterminate children remain
suspended. `snapshot` returns a detached value.

The parent journal stores versioned policy events with complete private state.
Metadata diagnostic exports omit the nested state payload through the existing
journal projection. File-backed parents get independent file-backed child
sessions; memory-backed parents remain in-memory by design.

`resumeDelegation(controller, stableId)` only rehydrates those results. It never
sends a provider request, invokes an effect, or refunds quota. Confirmed completed
results remain completed. A running/cancellation-requested child without a confirmed
terminal record becomes `dcIndeterminate` with
`delegation_reconciliation_required`. Starting again with the same id is refused,
even with a different prompt. Reconciliation is an explicit host action outside
this initial API; fresh work requires a new stable id and fresh reserved quota.

## Host communication

`newSubagent` binds a reusable configuration to a parent session. The stable
assignment key includes the subagent name and caller request ID. The host fixes
model selection, scopes, tool allowlist and quotas. Only the question and ID
are parameters of an installed model tool. The tool uses ordinary dispatch and
is marked network-capable because the selected provider can send requests.
Reading the private outcome is a separate host API operation. A prefix that
fits the byte limit may still represent a partial model result; consumers must
inspect both the run status and the truncation flag.
