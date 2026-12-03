# Runtime composition: organization, transmission, result, observation

> **Language.** This is the English translation. The French text in [`runtime_composition.fr.md`](runtime_composition.fr.md) is the reference if the two diverge.

## Four independent dimensions

| Dimension | Choice | Primary control |
| --- | --- | --- |
| Work organization | Direct, ReAct, plan then execute, procedures/tasks | `agent.executionMode` / `runProcedure` |
| Content transmission | full reply or progressive fragments | `onChunk` / `ContentTransmission` |
| Result shape | text or structured/typed | `runStructured[T]`, `emStructured`, `forceJson` |
| Observation | execution events (+ optional fragments) | `observe` → `ObservationSubscription` |

Adding an observer or a fragment callback **no longer replaces** the chosen organization. An agent in `emPlanAndExecute` keeps its planning phase when an `onChunk` is supplied.

## Compatibility of older entries

| Historical entry | Translation |
| --- | --- |
| `emStream` | ReAct + progressive transmission |
| `emStructured` | ReAct + structured shape |
| `runStream` | progressive ReAct (historical contract) |
| `runResult(..., onChunk=...)` | keeps `executionMode`; only enables progressive transmission |
| `runStructured[T]` | honors `executionMode` and `onChunk`; typed success logged after typed validation, with usage/manifest/checkpoint from the real `RunResult` |
| `runStructuredRaw` | same organization; terminal cycle logged including on success |

If `emStream` and `onChunk` are combined, organization remains ReAct. An impossible configuration (adaptation on Direct, OpenAI `chatAccounting` with streaming) is refused **before** the first provider call.

## Observation

```nim
let sub = agent.observe(proc(ev: JournalEvent) =
  echo ev.kind, " ", ev.attributes{"phase"})
# ...
sub.close()  # n’annule pas le run
```

- Default projection `opPresentation`: free text omitted, structured attributes (including `phase`) kept.
- `opFull` on explicit host choice.
- Listeners receive a copy of the attributes: a mutation does not alter the durable journal.
- Display error = best-effort. Sink `jsmStrict` / mandatory storage = fail-closed.
- Closing a subscription does not cancel the run, including when detaching from the callback.
- Semantics of adding during a notification: the added subscription is not invoked for the current event (snapshot); later events may deliver it.

The structured run keeps the session until publication ends. Save and checkpoint precede the terminal. On the typed path, conversion happens before success. The terminal carries the same run identifier, the manifest, the available checkpoint, and the usage declared by the result. An incomplete progressive turn raises a `ValueError` carrying `incomplete_stream`. The journal then records `outcome=partial`.

The journal writes the event to storage, updates its in-memory view, then calls sinks and observers. If a strict sink raises an exception, the caller receives it and the lock is released. The already-written event remains readable. Later sinks may not have received it. Typed validation and delivery have distinct failure causes.

## Plan then execute

Planning goes through the common path: budgeted context, presentation, `beforeInference`, reservation, journal. It uses the **effective** tools (not the masked registry), without a final `responseSchema` or `forceJson`, and without the textual JSON instruction of the structured result.

The assembler includes the directive and the list of tools presented in the system block before computing the indispensable cost, selecting turns, and publishing the plan manifest. That cost uses the provider’s estimator. It does not replace `session.systemPrompt` and is not persisted as a system entry `turnId=0`. The host system prompt therefore remains active during the plan, execution, and later runs (including after reopen).

It is not a missed edit: the `requiredAction` adaptation is not invoked on this phase.

## Streaming and protocol completeness

Each adapter establishes completeness according to its protocol; the runtime refuses the tool effect and definitive success while the progressive turn is incomplete:

| Protocol | Incompleteness marker | End criterion |
| --- | --- | --- |
| OpenAI Chat Completions SSE | `openai_sse_incomplete` | non-empty `finish_reason` |
| Anthropic Messages SSE | `anthropic_sse_incomplete` | `stop_reason` + `message_stop` + closed blocks |
| Gemini `streamGenerateContent` | `gemini_sse_incomplete` | non-empty candidate `finishReason` |

Transport EOF ≠ end of turn. Direct and ReAct (and therefore PlanAndExecute in the execution phase) apply the same barrier. Custom / non-streamed providers are not forced under an “OpenAI only” rule.

## `Option[enum]` schemas

`schemaForType[Option[enum]]` produces a union `type` including `null` **and** adds `null` to `enum`. `enum` validation is again strict: an explicit schema `type=["string","null"], enum=["safe"]` refuses `null`.

## Daemon heartbeat (`runHeartbeat`)

`AgentConfig.heartbeatMs` is the interval between daemon ticks in milliseconds.

- `0` disables **automatic** background checking. It is not a silent busy loop.
- An explicit `runHeartbeat` call with `heartbeatMs == 0` requires `maxTicks > 0`
  (bounded wait-free passes). Unbounded zero-delay entry raises `ValueError`.
- With a positive interval, ticks sleep `heartbeatMs` between passes; pass a
  positive `maxTicks` (or call `stopRuntime` from the tick) to bound the run.

## Timeouts

On the **standard** HTTP backend:

- `timeoutMs` is a total budget per POST attempt (connection + reads + error body).
- There is no longer a silent 120 s floor.
- With retries, each attempt has its own budget; the timeout **does not bound** the whole cumulative inference (attempts + backoff). Documented and covered by the timeout tests.

Reservation of an inference and of a POST have distinct counters. JSON adapters using `postWithRetry` reserve each attempt before send. If the registry refuses the retry after a 5xx, the raised cause is `ProviderSendExhaustedError`. Capture keeps the HTTP response already received. A custom provider can apply this contract with `requestOptions.sendRegistry` and `raiseIfNotReservable`.

With the standard HTTP transport and a POST registry, configure the provider’s final URL. In JSON as in SSE, a redirect is returned to the adapter as an HTTP response. That prevents the HTTP client from issuing a second POST under the same reservation.

Session storage restores POST reservations. The offline procedure can resume from its portable checkpoint. That format excludes the POST ledger and export refuses incompatible configurations with a finite ceiling.

**Chronos 4.4.1 is excluded from this version at compile time.** Use the standard dispatcher. The following points describe the limits of the historical code:

- SSE reservation before transport is applied.
- Fragments remain buffered after the complete body (no incremental delivery on the wire).
- `timeoutMs` is accepted for API parity but **is not consumed** by Chronos `send` / `getBodyBytes`: no wall-clock deadline is guaranteed on this backend. This is not an equivalence with the standard client.

## Short matrix

See [docs/qa/runtime_composition_matrix.md](qa/runtime_composition_matrix.md).
