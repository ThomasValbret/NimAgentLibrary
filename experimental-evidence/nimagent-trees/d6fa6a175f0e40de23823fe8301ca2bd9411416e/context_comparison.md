# Context composer comparison

This opt-in experiment compares two admission policies on substantial source
corpora through the existing SDK, agent loop, context assembler, context reader,
journal and provider gateway. It adds no production agent or retrieval engine.
It is a matched pilot, not evidence that a composer improves quality or cost.

## Frozen design

| Dimension | Values |
|---|---|
| Experiment | `context-comparison/1`, `--campaign-version context` |
| Corpus sizes | 16,384 and 65,536 nominal tokens, estimated from UTF-8 bytes / 4 |
| Architecture | `react` in both policies |
| Admission policies | `full`; `composer` using native `useContext` with 32 candidate documents |
| Host context window | 98,304 estimated tokens, including an explicit output reservation |
| Questions | Initial question, another dossier using the same corpus, then a source revision |
| Model panel | The same four OpenAI/Ollama profiles as the preceding campaign |
| Repetitions | Two, with policy order reversed for each model/corpus pair |
| Planned work | 32 trajectories, three questions each, at most 384 physical POSTs |

The two sizes increase **competing documentary material at fixed required facts**.
The fixture uses a registry, policy, addendum, jurisdiction, delegation and a
contradictory draft. Seven facts must be assembled across five required sources;
the third question changes one fact through a replacement revision. Sources are
spread across the corpus. Case hashes bind the questions, oracle version,
initial and revised corpus and candidate limit.

This is the `selection-load` axis. It does not yet test increasing indispensable
evidence, diverse real repositories, an adaptive policy or amortized procedural
learning. Those need separate cases and frozen experimental identities.

### What differs between the two policies

`full` uses exact source ranges and the SDK's `requireComplete` contribution.
If the whole corpus cannot be admitted, the trajectory is explicitly blocked
with `context_limit` before sending an incomplete reference as though it were
complete. This requirement is checked after SDK rendering, not only before it.

`composer` uses the ordinary SDK query and ranking with a fixed
`searchQuery.limit = 32`. No expected answers, mandatory-source IDs or oracle
scores guide selection. The limit is recorded in the catalogue, job identity and
receipt. The default unbounded admission can retain almost the entire 16k corpus
when a 98k host window is available; this experiment therefore names its policy
explicitly and makes no assertion that the default SDK automatically saves input.

Both policies receive the same documents, questions, tools, rights, model profile,
context/output limits and loop limits. Both can call `read_context_fragment` for
a source missing from the current prompt. Each has its own three-question
session, and the same public source is replaced before its third question.
Tool reads and all additional requests count toward the trajectory cost.

## Quality and economic observations

The host-only oracle evaluates factual values, the requested JSON schema,
coverage of required source IDs, completion and allowed tool use. None of these
verdicts depends on token counts or prices. A correct answer with missing source
coverage fails the citation dimension; fewer input tokens do not turn an
incorrect answer into a pass.

The citation check is source coverage: all five required sources, no invented
IDs or duplicates. It does not yet evaluate per-claim attribution or citation
precision, and it accepts additional known sources. The fixture's diversity and
two repetitions do not support statistical quality-equivalence claims.

`context-comparison.json` reports each trajectory and matched pair:

- Successful quality on both policies, only full, only composer, neither, or
  incomparable because of blocked/uncertain/invalid infrastructure outcomes.
- Input savings only for pairs in which both complete trajectories succeed and
  physical usage is settled. A negative saving remains negative.
- Physical input/output totals, cache/reasoning counters when reported, and
  conservative accounted amounts separate from cache-adjusted cost estimates.
- Per-question SDK inference metrics and manifests, with partial attribution
  identified if auxiliary activity cannot be assigned to these inference IDs.

The SQLite gateway ledger includes every physical POST, including retries or
auxiliary calls if any occur. Its trajectory totals are authoritative for
accounting. The SDK journal supplies the stage attribution. Missing optional
provider counters are `null`; reported zero remains zero.

Available source size, selected source estimates, actual provider input tokens,
system overhead and tool schemas are distinct fields. Public manifests contain
hashes, ranges, counts and completeness flags. Raw sources, prompts, answers,
private paths and HTTP bodies remain outside the public projection.

### Cache interpretation

The stages are named `initial`, `reuse` and `update`. They are not forced cold or
warm cache states. Provider counters establish observed cache use; an identical
stable-prefix hash does not establish a cache hit. In the current SDK layout,
question/history changes can occur before the corpus, so a change in cached
tokens cannot be attributed solely to the document revision.

C05 adds a first diagnostic to each stage of the public report:
`context_stability` counts transitions between adjacent recorded SDK inferences
in the same trajectory, attributed to the later question. It compares the
manifest's system-prefix and tool-schema SHA-256 digests separately and jointly.
Each comparison is classified as `same`, `changed` or `unknown`; no transition
is inferred before the first observed call. Missing/ambiguous manifests,
invalid hashes, failed or unresolved calls, and discontinuous call indices
remain unknown. No source text or new prompt hash is published.

This is a stability diagnostic, not a measured wire-prefix length, cache hit
rate, or cost saving. Provider-reported cache counters and all physical
attempts remain authoritative for observed usage and accounting. Auxiliary
requests and retries may be absent from the SDK journal sequence. This first
C05 increment changes no production prompt, admission rule or budget.

Whole trajectory order is counterbalanced; question order stays intact.
Shared caches can still affect later policies or rounds. The report does not
claim isolated cache causality or extrapolate two observations to production.
See [OpenAI prompt caching](https://developers.openai.com/api/docs/guides/prompt-caching).

## Provider profile and budget continuation

New GPT-5.4 mini plans retain the non-tool effort profile and explicitly set
`openai_tool_reasoning_effort=none` for Chat Completions requests containing
tools. The gateway and SDK agree on that option. Historical plans are unchanged.
See [Chat Completions migration guidance](https://developers.openai.com/api/docs/guides/migrate-to-responses).

One HTTP 400, 404 or 422 stops that model lane; it does not produce a sequence of
repeated configuration rejections. Other lanes can continue. HTTP 401/403 stop
the provider. A configuration refusal is distinct from a model quality failure.
Only allowlisted error type/code/parameter values are retained, never the raw
provider error message. Unknown financial outcomes keep their reservation.

By default, the existing USD 4 OpenAI / USD 8 Ollama allowance is **continued**, not renewed.
`--carry-budget-from` reads a completed predecessor's real ledger, verifies its
plan, authorization and summary, and carries its conservative accounted amount
into the new plan. Unresolved old holds remain included. After exact-plan
authorization, one successor claims the remainder; a sibling cannot spend the
same remainder again. Continue a completed successor to form the next link.

Full provider-context reservations remain conservative. A small remainder can
block a lane even when an expected request looks cheaper. No approximate
tokenizer is presented as a guaranteed financial bound. Old HTTP-400 holds are
not automatically refunded and a reported token cost is not a provider invoice.

### Explicit available allowance authorized on 13 December 2026

After checking the account balance, the operator explicitly authorized **EUR 5
available for the next OpenAI trials**, keeping past accounting separate. Opt in
with `--budget-allowance openai-eur5-2026-12-13`. The fixed ECB reference of
11 December, 1 EUR = 1.0820 USD, gives **USD 5.41 available**. This is a reference
conversion for the API allowance, not a bank or tax invoice.

The new cumulative OpenAI cap is the verified inherited debit plus USD 5.41.
For the preceding campaign's USD 3.770809 accounted amount, it is USD 9.180809;
the new remaining amount is exactly USD 5.41. Nothing is refunded, subtracted
twice or credited to Ollama. The frozen plan records the named authorization,
conversion, former cap and revised cap. The default preset remains unchanged.

This authorization can be applied **once per lineage**. Repeating the same
command against the same parent resumes the same plan and does not add money.
A later successor inherits the authorized cumulative cap and deducts its new
usage; omit `--budget-allowance` when continuing that successor. Reapplying the
same named authorization to a descendant is refused. A predecessor already
claimed by another campaign must still be continued through that campaign;
never delete its succession marker to obtain another allowance.

An explicit `--provider-budget-usd` remains a cumulative cap, not an available
amount. On a continuation it may retain or reduce the parent's recorded cap;
it cannot authorize an arbitrary increase or combine with an allowance for the
same provider. No existing plan, receipt or ledger is edited in place.

Optional cached input prices are frozen from the model references: [GPT-4.1
mini](https://developers.openai.com/api/docs/models/gpt-4.1-mini) and [GPT-5.4
mini](https://developers.openai.com/api/docs/models/gpt-5.4-mini). Estimates using
these prices require reported cache counts. They do not relax budget admission.

## Prepare on the VPS

Use a clean checkout of this lot. Keep the original campaign evidence and SDK
checkout in place. The command below uses the already known predecessor path;
it does not read `.yek` or call any provider during preparation.

```bash
python3 scripts/qa/campaign.py \
  --campaign-version context \
  --prepare \
  --budget-allowance openai-eur5-2026-12-13 \
  --carry-budget-from /root/.local/state/nimagent/campaigns/live-e14d995a336d-637c77f4a098 \
  --reuse-offline-from /root/.local/state/nimagent/campaigns/live-e14d995a336d-637c77f4a098 \
  --request-seconds 120 \
  --allow-shared-key-file
```

`--plan` can replace `--prepare` to freeze and inspect the catalogue only.
The named allowance in this command applies the explicit EUR 5 authorization;
omit it to retain only the previous remainder.
To execute an approved plan, replace only `--prepare` with `--live`, retaining
the other options and checkout. Exact-plan authorization is recorded once.
Repeating that same command resumes recorded work; do not use `--new` to retry
an uncertain request, publication or a predecessor remainder already claimed.

If an unrecoverable harness error leaves this new context campaign incomplete,
close its unstarted work explicitly without spending or refunding anything:

```bash
python3 scripts/qa/campaign.py --close-incomplete --output /absolute/context-campaign
```

The operator verifies the frozen checkout, plan and receipts and refuses a live
worker. Existing terminal outcomes and holds remain intact; never-started jobs
receive `blocked/operator_closed` and attempts lacking an outcome remain
indeterminate. A corrected campaign can then continue this completed ledger.
Closing does not convert an execution failure into a successful benchmark.

Readable shared `.yek` files are accepted without changing permissions or
ownership. The historical `--allow-shared-key-file` option remains compatible
but is no longer required. Exact project selection,
blank lines, literal parsing, ordinary OS readability and regular-file/no-symlink
checks remain. No key is printed, copied to Git or sent to the worker.

### Reuse existing qualification

`--reuse-offline-from` accepts a completed offline directory or a live directory
containing `offline`. It verifies all 148 historical receipts and log hashes,
the old clean checkout, recorded Nim/Nimble and host identity, identical native
command inventory and a narrowly permitted Git diff. SDK sources, native tests,
dependency configuration or compiler settings cannot change under this reuse.
Only the separate campaign infrastructure, documentation and isolated code
oracle may differ; `nimagent.nimble` may change only in its campaign task.

The new gate executes the current Python campaign controls and both new Nim
context-control suites, plus the existing worker controls. Its derived receipt
records 147 native commands reused, zero native inventory commands rerun, and
new controls executed separately. It never rewrites the old receipts or claims
that 148 commands were executed again. The context catalogue has no code case,
so this reuse does not qualify the independent Docker code oracle.

A mismatch is explained and stops. It does not silently launch another full
suite. Omitting the reuse option deliberately selects ordinary full offline
qualification. The old protocol records Nim/Nimble and OS/architecture, not a
complete inventory of installed system libraries; reuse has that explicit limit.

## Local implementation checks

The regression suites use simulated providers, recorded synthetic answers and
loopback HTTP. They verify actual SDK requests, source completeness/revision,
tool dispatch, usage presence, budget carryover, rejected-lane stopping and
strict publication projection. They establish the bench mechanics, not real
model performance. No paid result is implied by a green control suite.

```bash
python3 -m unittest discover -s tests -p 'test_campaign*.py'
nim c -d:ssl --path:src -o:build/context-fixture-controls -r tests/campaigns/test_self_service_context_fixture.nim
nim c -d:ssl --path:src -o:build/context-worker-controls -r tests/campaigns/test_self_service_context_worker.nim
```

See the [campaign operator](self_service_campaign.md) for private evidence,
publication retry and source-worktree preservation.
