# Limits, authority and continuity

| Authority | Meaning |
| --- | --- |
| `AgentConfig.maxSteps` | ReAct turns. Default 10, zero unlimited. Direct uses one inference. PlanAndExecute adds a planning inference before the execution loop. A procedure or goal can have its own finite task, iteration or transition budget. |
| `maxProviderSends` | Session inference reservations, including planning, cognitive checks and model-based compaction. Zero requests no new ceiling. Transport retries are separate. |
| `maxProviderPosts` | Reservations for transport attempts made through the session registry by participating adapters. Zero requests no new ceiling. A host adapter has to honor its request options. An adapter-wide parent or delegation allocation can refuse an attempt independently. Unknown attempts remain charged. |
| `maxContextTokens` | Zero requests automatic adapter sizing. Positive values limit the context. A locally known adapter window further bounds input assembly and explicit compaction. An adapter-reported or estimated window can differ from actual server configuration. For a server with no reliably known window, supply its confirmed capacity. Estimates include indispensable instructions, tools and output reserve; optional data can be omitted. |
| Output and compaction | Provider generation options constrain output; compaction has its own threshold, reserved output and maximum summary input. An additional compaction inference consumes an inference reservation. Those settings serve technical admission; they are not prices. |
| Spend | No default currency, monetary ledger or price lookup. Token usage, when returned, remains available whether or not the host attaches usage/cost observation. Missing counters remain unknown. The optional usage-cost receiver does not enforce a spend ceiling. |
| Time and cancellation | The standard HTTP timeout applies per attempt, and retries and backoff can extend an inference. A host can request cooperative cancellation; there is no mandatory whole-run deadline. This release rejects `-d:useChronos` at compile time. |

## Optional spend ceiling

For a fixed tariff and an enforceable worst-case amount per POST, a host can use the existing durable POST ceiling. In the same integer currency unit, compute `budget div worstCasePerPost`, refuse construction when the divisor is nonpositive or the quotient is zero, and set `maxProviderPosts` to the quotient or a tighter existing ceiling. Lock all selections for which the bound was established. Include billable input, output and retries in the bound and reserve before each transport attempt. Retain unverifiable charges. If a bound cannot be established, decline the paid attempt. This is conservative admission by count. Variable-price monetary accounting, global assignment of tariffs and a shared currency ledger across unrelated stores are outside this contract. Local models need none of these settings.

A fresh unlimited session still records reservations. An existing ledger can tighten its ceiling. Reopening with zero or a larger number preserves the earlier finite ceiling and consumed slots. A finite ceiling on a legacy session whose consumption is unknown is refused. The system has no ordinary API to silently reset or raise an engaged allowance. A procedure's portable checkpoint has its own admission restrictions and does not carry the session POST ledger.

## Parallelism, recovery and presentation

Parallel calls are opt-in. A batch may overlap only for tools with explicit read-only metadata, compatible security, no interactive confirmation and no competing action hooks or mandate. Mixed batches and writes run in proposal order. The runtime waits for every launched read and retains session ownership if one fails. Host metadata is a contract: an arbitrary native procedure can perform effects despite declaring a read. Cancellation cannot preempt arbitrary host code.

Reopening a session restores retained messages, actions, ledgers and journal. A procedure can resume from a supported checkpoint. A new ReAct request starts a new run. There is no exact replay of a lost provider response or automatic replay of an indeterminate effect. Reconcile uncertain actions explicitly. The optional behavior binding can diagnose selected failures or suspend a run. Repeated observations are legitimate for polling. No universal same-arguments loop detector is enabled. Roles provide mechanisms, and the host supplies the actual instructions. Working-memory mutations and experience policies are host choices.

The session-scoped artifact reader appears in the effective tool schema after an artifact exists. The shared registry stays unchanged. This changes the wire schema even when the system message is identical. The existing setting `autoArtifactRead = false` disables automatic exposure; the host then chooses how an artifact is read. Stable exposure before authorization would change the visible action space. No provider cache hit rate is inferred. [Context and cache limits](local_agent_modules.md)

Optional contracts and consumers are listed in the [SDK capability map](sdk_capabilities.md). Behavior binding and experience mechanisms are qualified for their documented fixture paths. Mandates enforce host checks at the effect boundary. None of these contracts promises autonomous progress on arbitrary input.

## Concurrent agents

Each default construction owns its session, journal, tools and ledgers. Distinct agents may run concurrently on one event loop. When sharing an adapter, use its per-request options overload and keep its configuration fixed during overlapping requests. An explicitly shared adapter POST registry acts as a common parent: both session registries charge it before transport. Reservation admission is locked. Host callbacks, sinks and stores have their own contracts. An injected session has a single-run lock. Opening two independent writers on the same durable store is not a substitute for sharing that session. This qualification covers asynchronous overlap on one thread.

The historical raw-provider capture hook and its run/session correlation are thread-local. Install it only for a serialized capture scope. Overlapping runs on the same thread must leave raw capture disabled to avoid ambiguous attribution. Agent journals and explicitly attached per-agent observers provide run-scoped records.
