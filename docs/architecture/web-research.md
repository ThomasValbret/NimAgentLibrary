# Optional governed web investigation

Import `nimagent/discovery/web_research` and explicitly assemble `researchModule`
in the agent's ControlPolicy. It is not a new network client, a Python process,
or a replacement for the existing corpus research engine. It installs the
existing webSearch/webAcquire tools and uses normal Agent dispatch, including
security, confirmation, journal and effect policy. No implicit search service,
credentials or LLM calls. A host-selected SearXNG backend can perform actual web
search; HTTP acquisition reuses the bounded public reader and existing SSRF
policy. The module refuses a cognitive-supervisor security level rather than
silently initiating an inference or weakening it. Host-supplied lifecycle hooks
retain their own policy.

## Use

```nim
import std/options
import nimagent
import nimagent/discovery/web_research
import nimagent/tools/web_search

let search = searxngWebSearchBackend("https://search.example.org/search")
let acquire = httpWebAcquireBackend(maxBytes=262_144, timeoutMs=15_000)
let research = researchModule(search, acquire)
var cfg = baseConfig()
cfg.control = some(ControlPolicy(modes: {cmInteractive, cmEmbedded},
  modules: @[research]))
# Create the agent with cfg and an explicit acquisition confirmation handler.
# Use its existing durable storage for cross-process resume.
# The same module works with no terminal and cmEmbedded alone.
```

- /research QUESTION: candidate discovery only; snippets are not evidence.
- /research-collect QUESTION: bounded evidence dossier, successive queries and
  acquisitions, exact citation verification and checkpoints.
- /research-status: inspect the dossier and recheck citation freshness.
- /research-resume: resume a cancelled/running checkpoint within its original
  limits and deadline, or inspect a terminal result without replay.
  Separate hyphenated names avoid the existing ambiguous-prefix control rule.

Search-only assembly declares only /research. Acquisition remains subject to
ordinary mandatory confirmation; disabling security does not authorize it.
Use a dedicated session/store scope, with trusted application-owned backends.
No implicit third-party service or paid model. Scope and budgets are fixed at
assembly and must match when reopening. The module does not claim that URL
canonicalization proves independence: it ignores fragments, normalizes scheme,
host and default port, and retains query/path semantics. Identical content
digests count once; mirrors are retained as separately attributed receipts.

## Investigation contract

Each attempted search is classified as searched, empty or failed. Candidates
are not evidence. Acquisition stores a revisioned snapshot via the existing
ContextFragmentStore; the report checks scope, latest revision, digest, exact
excerpt and returned line bounds against that store. Duplicate content is
not counted twice. Contradictory passages remain present, not silently merged.
The default refiner adds primary-source and counterevidence queries when
appropriate. A trusted host can supply ResearchRefiner, which receives the
dossier as untrusted data and proposes additional queries. The module bounds
and deduplicates all proposals; no proposal grants authority.

The collector's dossier is an acquisition/verification result, NOT a semantic
conclusion. It reports semanticConclusion=not_assessed and acquisition_only
coverage. The separate optional cognitive mode below performs semantic assessment;
no collection-only command invokes it implicitly.

Query and acquisition counts, candidates per query, maximum retained bytes
per source and conservative total source-byte reservation are bounded.
Every acquisition attempt reserves its full per-source allowance, even on
failure or denial. HTTP transport must also be configured with a suitable
per-request byte/time bound; the retained-body check is not a guarantee of
pre-allocation limits for an arbitrary host callback. Deadline and cancellation
are checked between stages, not claimed to abort arbitrary in-flight callbacks.
No implicit inference; a trusted refiner is synchronous and must itself be
bounded and non-effectful.

Checkpoint state uses the existing hidden session working-memory fact and the
existing durable backend (no parallel journal). Pending is written before
dispatch. The receipt and cleared pending marker are saved together.
On ambiguous interruption, do not replay automatically; inspect/reconcile
the existing journal. A pending checkpoint cannot be overwritten by starting
another investigation. Reopening rebuilds the existing fragment catalog.
Terminal dossiers are revalidated on inspection; stale citations are flagged,
not presented as current evidence. The first implementation does not
automatically re-acquire stale/withdrawn sources or reconcile an ambiguous
operation. Durable restart requires actual durable storage; RAM is not durable.

## Qualification

tests/test_web_research.nim contains deterministic multi-source fixtures,
including URL/fragment duplicates, content mirrors, opposing evidence,
missing acquisitions, host confirmation denial, bounded bytes, follow-up
queries, close/reopen persistence and stale citations. The ambiguous pending
checkpoint case is simulated, not a process-kill test. No live internet or paid
model calls in this test. Registered in Nimble and cross-platform CI.

## Acceptance gate for the actual deep research capability

Do not expose /research-deep merely because the collection loop can run more
than one query. A semantic investigation must plan distinct facets, assess
verified passages against each facet, record competing interpretations and
missing evidence, then use those findings to select new queries or targeted
passages. The user question and scope stay invariant; an explicit host budget
bounds provider sends, tokens, queries, acquisitions and elapsed time. The
analysis and synthesis must use the existing context admission and conclusion
contracts, not treat snippets or model output as evidence. Stop with partial
findings when coverage cannot be improved or budgets expire. Every material
claim must link to admitted, exact, current evidence or be marked uncertain;
contradictions must be presented rather than settled by source count. A
missing source must not prevent investigation of alternatives when no write
occurred. A genuinely uncertain write must stop further dispatch.

Qualification must demonstrate a multi-facet task where the initial sources
are insufficient, the next query is driven by an observed substantive gap
(not a fixed suffix), decisive evidence is found outside the initial passage,
and the final synthesis changes when a key source is replaced or withdrawn.
Include a controlled real web qualification separately from offline fixtures.


## Explicit evidence-driven cognitive mode

Pass `cognition=researchCognition(provider)` to `researchModule(search, acquire, ...)`
to declare /research-deep. The host chooses the actual provider; no default
paid model, search service, or new tool authority is introduced. Use a provider
with a stable modelSelectionId and per-request options support. Its context
capacity and research decision/token/passage limits are fixed at assembly.
The simple search and collection controls are still available without invoking
the cognitive provider.

The model first decomposes the invariant question into bounded facets and
specific initial queries. Then it sees only acquired, scoped, current excerpts
admitted by the normal decision-context assembler. Each assessment covers all
facets with supported, contested or unknown findings; the next action is a
new query tied to an observed gap, a bounded line range of an already acquired
document, selection of an offered deferred candidate, or finish. The host validates the proposed action and keeps all
search and acquisition on the existing governed dispatch path. A model cannot
invoke a tool directly, expand permissions, or set budgets. Targeted reading
uses the existing fragment store and does not fetch again.

Deep mode eagerly acquires at most two new candidates per query, sharing
initial acquisition capacity across planned queries and preserving one slot
for later decisions when at least two slots are available. Capacity is the
minimum of the count and remaining byte reservations. Other candidates remain
in the durable frontier, with up to eight deferred entries offered at each
assessment. The model may propose `next.kind=acquire` with a facet and an
integer candidate index from that assessment. The host resolves the exact
known URL, checks remaining capacity and dispatches through the same governed
acquisition path. Failed or refused sources are not retried. Candidate titles
and URLs are unverified selection hints, not evidence. Initial deep reads
admit at most 12 lines per source, while the full bounded snapshot is retained
for targeted passages. Collection-only mode is unchanged.

Query receipts report new and duplicate candidate counts, and the number
scheduled for eager acquisition. A duplicate/invalid query, exhausted action
budget, invalid/repeated passage or unoffered candidate gets a bounded
rejection receipt. The next assessment receives the reason and may choose a
different action, within the original decision, time, token and I/O budgets.
Two consecutive rejected proposals stop with `strategy_stalled`, preserving
validated findings. Invalid citations and truncated model responses remain
fail-closed; they are not accepted as findings. Accepted proposals are not
proof of successful I/O; inspect source receipts. This is bounded adaptation,
not a guarantee that a model chooses the most relevant source.

A supported or contested finding must cite a literal quote within an exact
line range admitted to that very inference, with matching fragment identity,
scope and current revision. Contested findings require two different content
digests. The evidence ledger records dependencies and open contradictions;
these checks establish provenance, not semantic entailment or truth. Markdown
is rendered from the validated facet findings, without a separate free-form
report that could invent citations. Unknown facets remain explicit gaps.
A terminal dossier is revalidated at inspection; a changed source causes
dependent findings to be withheld, not silently rewritten. Starting a new
investigation is needed for renewed semantic assessment of changed sources.

Every model decision conservatively reserves its full configured context
window against the research token allowance before inference. The existing
session inference and POST ceilings also apply; zero retries, bounded output
and timeout are passed per request. These are admission/reservation bounds,
not a promise that an arbitrary provider obeys them. The deadline and
cancellation are checked between operations. Missing evidence, invalid model
output, repeated proposals, exhausted budgets and unresolved effects result
in explicit partial outcomes. Durable checkpoints include model identity,
facets, findings, decisions, proposed next actions, counters and pending
operation. Pending inference/effect is not automatically replayed.

The offline orchestration fixture chooses follow-up queries and targeted
passages based on actual admitted text, rejects invented quotes, tests a
decision ceiling and checks source revision invalidation after reopening.
Additional fixtures exercise a decisive fourth-ranked source with only three
acquisitions, duplicate-query recovery, refused candidate indices, repeated
strategy refusal and a parseable but truncated cognitive response.
This is not a measurement of a live model's research quality. Live web and
provider qualification remains a separate controlled acceptance step.

## Live qualification entry point

See [research qualification](../qa/research_qualification.md). The optional
native runner exercises real model calls on paired controlled cases and real
web search in a separate mode, with an independent structural oracle and
per-decision usage receipts. It is not executed against live services by CI.
Previous assessments are supplied as bounded provisional continuity data;
source excerpts still require fresh admission. Additional passages from the
same source are not classified as mirrors. Stable model identity is checked
before each cognitive decision.


## Model-callable investigation (explicit opt-in)

`researchModule(search, acquire, cognition = researchCognition(provider),
agentCallable = true)` exposes `researchDeep({"question": "..."})` to the ordinary
ReAct agent, even without an interface. The flag defaults to false. It requires
both an explicit acquisition backend and cognitive provider. If generic cognition
is installed, its policy must allow research. The cognitive research provider
remains host-selected, not chosen by the model.

The public tool is a governed composition, not a nested run or a raw call to
the acquisition backend. Its native owner is an approval gate with mandatory
confirmation; the existing dispatcher checks it before any research inference.
All search/acquisition children use the same parent dispatch, including
presentation/mandate restrictions, confirmations, tool-call ceiling and
effect journaling. No implicit cognitive security supervisor is invoked.
One started investigation is allowed per ordinary ReAct run. Procedural
TaskPolicy calls and direct/unowned invocations are refused because their
separate inference budget is not composed here. No new tool is installed
without the flag.

The same investigator owns the durable checkpoint, invariant question, scoped
sources, adaptive facets, deferred candidates, targeted passages and citation
checks. A prior unresolved or cancelled checkpoint requires host intervention;
unknown effects are not converted to successful tool results. The outer tool
returns a dossier with explicit researchOutcome and coverage (completion of
the tool does not mean completeness of the investigation). Large dossiers
use existing artifact projection; inspect `/research-status` for current
citation validity. No model-facing resume or automatic retry is granted.

Nested decisions consume the same session inference and HTTP reservation
registries and the original research token/decision/deadline limits. A finite
session ceiling leaves one available reservation for the enclosing response
when checked before each research inference. This is not a guarantee of final
delivery or of provider-specific HTTP behavior. Reported nested inference
usage is included in the enclosing ReAct RunResult without double counting
agent.totalUsage. Unknown usage remains unknown; inspect the per-decision
receipts for coverage. The deterministic ReAct fixture exercises actual
dispatch and the same research engine; it does not qualify a real model or
internet search. Live qualification remains a separate campaign.


### Standard composition

```nim
let cfg = applicationConfig(providers = [("main", LLMProvider(mainProvider))],
  modules = [deepResearchModule()])
let agent = newAgent(config = cfg)

let custom = applicationConfig(providers = [
    ("main", LLMProvider(mainProvider)),
    ("research", LLMProvider(otherProvider))],
  providerName = "main",
  modules = [deepResearchModule(providerName = "research")])
```

Defaults: active agent provider at each new investigation (or resume, which
must match the saved model identity), SearXNG at http://127.0.0.1:8080/search,
bounded public-only HTTP acquisition, ordinary confirmation requirements.
The search service must exist and enable JSON results; construction does not
install or launch it. NIMAGENT_SEARCH_ENDPOINT overrides the fixed endpoint
at assembly; only literal HTTP IPv4 loopback receives the local private
network exception. A different backend can be supplied explicitly. No
fallback to an arbitrary public service, no global provider state, no probe
or inference at construction. A named override resolves the existing host
provider catalog; unknown names and simultaneous direct/named overrides are
refused. An offline main agent must supply an explicit research provider
or a named research override. Default context window is 8192 tokens,
reduced to known provider capacity if necessary; output is at most 1536
and half the window. Explicit nonzero overrides retain existing validation.
Model-callable is true by default, operator-only is `agentCallable = false`.
Generic cognition remains independent. The granular researchModule is unchanged.
