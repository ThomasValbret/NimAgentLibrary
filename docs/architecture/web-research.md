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
var cfg = defaultConfig()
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

The dossier is an acquisition/verification result, NOT a semantic conclusion.
The name /research-deep is deliberately reserved: do not expose it for a collector.
It explicitly reports semanticConclusion=not_assessed and acquisition_only
coverage. It does not infer that a claim is true, decide which contradictory
source is authoritative, or call a model to write a synthesis. A future
semantic stage should consume verified passages through the existing context
assembler, with explicit provider choice and shared budgets. This is the first
web research increment, not a fully qualified Deep Research product.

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
