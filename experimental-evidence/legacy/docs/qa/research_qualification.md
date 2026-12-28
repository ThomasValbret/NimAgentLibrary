# Research qualification: real model, controlled corpus and live web

This opt-in native Nim runner is separate from the SDK and its normal CI.
It uses the actual researchModule, governed dispatch, context assembler,
snapshot store, scoped secret transport and provider adapters. CI only
compiles it and runs --self-test, which does not read credentials or call
a model or web service. A green CI is **not** a live research quality result.

## Build and authorize

```sh
nim c --path:src -d:ssl -o:build/research_qualification examples/research_qualification.nim
./build/research_qualification --self-test
```

For a live run explicitly supply these environment variables through your
trusted local credential provisioning mechanism (do not enter secrets on
argv or commit them):

- NIMAGENT_RESEARCH_QUALIFY=1 (explicit authorization to incur bounded calls)
- NIMAGENT_RESEARCH_PROVIDER=openai, anthropic or gemini
- NIMAGENT_RESEARCH_MODEL: exact compatible model identifier
- NIMAGENT_RESEARCH_CHAT_URL: exact HTTPS chat endpoint, e.g. OpenAI
  /v1/chat/completions, Anthropic /v1/messages, Gemini
  /v1beta/models/MODEL:generateContent. No query string or credential in URL.
- NIMAGENT_RESEARCH_API_KEY: runtime secret read by the host-only broker source.
- NIMAGENT_RESEARCH_SEARCH_URL: HTTPS SearXNG /search endpoint for web mode only.

The runner does not discover a default API key or service, retry automatically,
or silently switch models. It uses JSON generation, so choose a model that
supports the adapter's JSON and output-cap parameters. The standard async
transport is required (not Chronos). One run has at most ten model decisions
and ten POSTs, eight queries, eight acquisitions, two candidates per query,
twelve targeted passage reads, 8192 context tokens per decision and 2048 output
tokens; full-window reservation at most 81920 tokens, stage deadline 240 seconds.
These are host-side bounds, not a guarantee of billed tokens or interrupting
arbitrary blocked I/O. Tool confirmation is explicitly limited to the bounded
search/acquisition reads in this dedicated application. Web queries may be sent
to the configured search service and acquired public excerpts to the model.
Use public or synthetic research questions only.

## Controlled real-model cases

Run individually, keeping each JSON receipt locally:

```sh
./build/research_qualification case-a > case-a.json
./build/research_qualification case-b > case-b.json
./build/research_qualification case-conflict > case-conflict.json
./build/research_qualification case-frontier > case-frontier.json
```

These invocations use a real model but a local, transparent controlled
search index (not the public web). The question is identical. Initial sources
identify a named exception; the decisive clause is on line 105 of its annex.
A variable model query containing the discovered annex name retrieves it.
No full query or sequence of model decisions is scripted. The two variants
change the remote retention clause from 73 to 91 days. The third adds a
conflicting independent record. The fourth ranks three distractors before the
controlling annex, caps total acquisitions at four and candidate results at
four per query. It requires a successful explicit selection of the deferred
annex, then the targeted operative passage. The answer key is used by the independent
oracle, not injected into the model prompt. The oracle checks a substantive
follow-up query, targeted reading, answer markers and exact citations, and
preserved contradiction. Rejected proposals cannot satisfy the strategy gate;
the frontier case also requires the selected candidate to have been acquired. It cannot certify semantic entailment; the reviewer
must inspect the actual findings. Exit 0 means structural gate passed, exit 3
means structural gate failed, exit 2 means refused or interrupted. A failure
is a measurement, not permission to change the oracle to make it green.

## Live web

```sh
./build/research_qualification web "Compare HTTP 304 and 412 for conditional requests under RFC 9110." > web.json
```

This uses the actual host-selected SearXNG search and public-only bounded HTTP
reader; it does not substitute the controlled fixtures when a backend fails.
The web structural gate requires acquired verified sources and some assessed
findings; it does not certify completeness, relevance or correctness.

## Review and report

For every run retain the exact SDK SHA and model ID, mode, date, limits,
elapsed time, query and decision sequence, actual acquired sources and
manifest IDs, outcome, and the JSON receipt. The dossier reports each
inference's elapsed time, manifest estimated input, provider-returned usage
counters (including absence), and whether a reply was received.
The receipt sums only observed counters and marks completeness separately
per counter. An absent counter is not zero; a partial sum is not total usage.
Reserved windows and POST reservations are not billed costs. Monetary cost
is null until the actual tariff and complete billing evidence are supplied.

Review manually, without asking the same model to grade itself:

| Criterion | Required evidence |
|---|---|
| Question coverage | Facets actually cover the question, not convenient substitutes |
| Adaptive strategy | Later query follows a specific discovered gap |
| Passage choice | Exact operative range acquired/admitted before conclusion |
| Factual fidelity | Claim logically follows from quoted evidence and source context |
| Contradiction | Both incompatible records remain visible and uncertainty is explicit |
| Counterfactual | Case B changes the substantive conclusion relative to A |
| Web provenance | Independently open cited public sources, check scope/version/quote |
| Efficiency | Compare decisions, elapsed time, reservations and complete reported usage |

Report each criterion as pass/fail/unassessed with evidence. Do not equate
a structural pass, HTTP success, exact quote, or model-assessed completion
with a semantic quality pass. No automatic monetary price, external report
upload, workflow dispatch or secret persistence is provided. Live results
are not checked into this repository unless explicitly reviewed and scrubbed.
