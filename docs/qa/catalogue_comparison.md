# C05g — catalogue placement and cloud-model comparison

**Status: executable campaign design, not measured provider results.**
This is separate from the historical native context-comparison request in
[Omnitest's manifest](../../.omnitest.json). It does not claim its financial
parent, modify its plan, reuse its allowance or alter Omnitest.

## Matched trials

Each block fixes the model, repetition, task, synthetic sources, SDK revision,
tool configuration, ReAct architecture, 32768-token SDK window, output reserve,
temperature and request/job limits. The five arms differ only in catalogue
placement: omit, before history, before latest user, before decision and decision
tail. The underlying read/search tools are available in all arms; omission
disables projection rather than removing retrieval capabilities. A fresh
session and workspace are used per trial; the three queries in each trial
share their own history. Absolute paths, handles and provider cache state
may differ between isolated trials. Rotation interleaves arm orders between
blocks; one repetition is a pilot, not statistical proof. Five repetitions
rotate all five positions for each model/task. The replicated qualification
uses 30 repetitions per model/task/placement (six complete rotations).
Repetition changes synthetic values and corpus hashes, not the underlying
two task templates; this is not a sample of 30 real-world projects.

- Code: 12 small Nim source files, locate an exported routine and a field of an
  exported object type, then reread the first routine after its value changes.
  Real workspaceModule/discovery/retrieval, not a separately written catalogue.
- Documents: 12 synthetic text registers, locate two current facts, then
  reread the first after the host changes the source. Real live documentary
  ingestion and catalogue. No personal data, secrets, or external corpus.
- Host-side strict JSON oracle checks exact value, relative source name and
  absolute one-based source line independently; duplicates or stale values
  cannot pass. Read-only authority and completion are separate checks.
- Physical ledger measures every admitted POST including auxiliary inference;
  SDK journal provides per-stage counts, tool reads/searches, estimated prompt
  tokens, catalogue preparation microseconds, section/prefix hashes,
  admission and effective placement. Actual provider usage stays separate.
  No explicit cached-token counter is exposed by the current Ollama native
  adapter, so cache counts stay null, never inferred from elapsed time or
  prefix hashes. Costs use conservative published peak rates, not an invoice.
- Report compares deltas against omit only for quality-passing, fully metered
  pairs. Failed, blocked, unexecuted and omitted catalogue trials remain
  visible; report flags whether the intended placement occurred in every
  layout. No winner is selected from failed/unknown pairs.

## Prolonged trajectory profile

The opt-in `--corpus-profile long` keeps the standard, pressure and varied
fixtures and their fingerprints unchanged. Each trial is one isolated session
with eight external questions over 60 synthetic files/registers: locate four
subjects, re-read the first after its source changes, revisit two previously
seen subjects, and finally recover the updated value again. Each answer has an
independent value/source/line oracle; the host checks source digests before and
after each turn. The model cannot obtain the oracle from the agent system
prompt. This is a sustained navigation and revision task, not a long code-writing
benchmark or evidence of a filled 131072-token context.

For the long profile the worker declares the normal structured response
contract and evaluates `RunResult.finalObject` from the default SDK
normalizer. Strict raw and runtime-normalized scores remain separate; no
incomplete or refused result gains credit. The private answer stores raw and
presented text separately; the public proof exposes typed status/labels, never
private text. Every planned stage (including unattempted ones) is retained in
the depth-3 trajectory; holdout folds use the rotated subject family, not the
individual turn. No neural model is installed or trained by the live campaign.

The 8 USD panel is intended to compare omission, before-history and
before-latest-user placements, pairing stable and lexical ranks at the latter
two. With all three declared cloud models, review and metacognition, and six
families per cell, this is 72 matched blocks, 360 trials, 2880 planned questions,
64 physical POSTs per trial and at most 23040 across the plan. The exact
budget ledger can stop the run sooner; completion and provider availability are
not promised. No cache-hit claim follows from a stable prefix alone.

## Cloud panel

The default real panel uses direct HTTPS Ollama Cloud, not localhost,
ollama pull, or an installed Ollama server:

| Model (API ID) | Published input / output USD per million | Reference |
|---|---:|---|
| gpt-oss:120b | 0.15 / 0.60 | [model](https://ollama.com/library/gpt-oss%3A120b-cloud) |
| deepseek-v4.1-flash:1017 | 0.30 / 1.20 | [model](https://registry.ollama.com/library/deepseek-v4.1-flash%3A1017-cloud) |
| gemma4:31b | 0.14 / 0.40 | [model](https://ollama.com/library/gemma4%3A31b-cloud) |

Published [Ollama pricing](https://ollama.com/pricing), checked 2026-12-19.
Exact account access, model catalogue identity and effective service behavior
are checked separately on the operator host. If a selected model is absent
or its reported digest changes, the campaign blocks; no fallback to another
model or local server. The worker uses the existing loopback credential-owning
gateway strictly as a transport to https://ollama.com/api/chat. It never has
the cloud key. Nonstreamed requests, no retries, token/post/deadline limits,
durable reservations before POST and scoped NimAgent key selection are reused.

The one fully crossed repetition is 30 trials, 90 questions, at most 360
physical POSTs (not an estimate of actual spend). Two repetitions: 60 trials,
180 questions, at most 720 POSTs. Thirty repetitions (supported maximum):
900 trials, 2700 questions, at most 10800 physical POSTs, with 30 trials
in every configuration. Card 502's pilot cost estimate of $0.124481 for
30 trials would scale to about $3.73; a proposed $6 ceiling for 900 trials
is a bound, not a guarantee of completion or an invoice. A trial allows four ReAct steps per question
and at most 12 physical posts and 12 tool calls cumulatively. USD budget is
mandatory and independently caps all lanes; full published model windows
bound reservations conservatively. A low budget can block a trial, in which
case the report must not pretend the matrix was completed. No automatic
renewal of historical credit.

## Prepare and launch from Omnitest

Linux, Nim >= 2.4, Python 3, Git, C compiler, OpenSSL and Omnitest 0.3+.
Use the exact reviewed, clean checkout registered as nimagent (or its existing
alias), **not the original operator path for a still-active historical native
campaign**. Use a separate existing checkout/alias if needed; do not move or
update a historical operator. Do not copy evidence or keys into Git.

From the registered clean NimAgent checkout:

```bash
OUT="$HOME/.local/state/nimagent/c05g-$(git rev-parse --short HEAD)-pilot"
python3 scripts/qa/campaign_catalogue.py --prepare \
  --output "$OUT" --budget-usd 3 --repetitions 1 --catalogue-tokens 2048
```

The example is a **proposed** $3 ceiling, not a charge or authorization.
Set your own ceiling. The preparation compiles the worker and runs controls
with a scripted in-process provider (no model, daemon, cloud credential or
network inference). It freezes the source, models, cases, binary hash, limits
and SHA-256 in the private output directory. To select a subset, append
--models followed by the exact API IDs. A different cap or repetition count
requires a new explicitly named output and a new authorization. The current
pilot uses small corpora; a subsequent larger-corpus qualification is needed
before selecting a universal size or placement.

After reviewing the printed SHA-256, deliberately approve that exact plan.
For Omnitest, emit a generic card to a temporary file first (do not create it
inside the checkout). Choose an unused card number in the registered project:

```bash
omnitest config nimagent
PLAN_SHA=EXACT_PRINTED_SHA256
python3 scripts/qa/catalogue_omnicard.py \
  --output "$OUT" --number 501 --authorize-plan "$PLAN_SHA" \
  --key-file /home/work/.sec/.yek > /tmp/omnicard-501.json
```

Inspect the card. Only when ready to authorize live cloud tests, install that
file next to the registered checkout in its project container (for example
/home/work/nimagentwork/omnicard-501.json if that is the actual parent of the
checkout; use its actual name/path). The card specifies the exact Git SHA,
stable registered test directory, a bounded argv command, Ollama provider and
no automatic redo. It contains only a key-file path, never a secret. Do not
install it where a scheduled run would start it before you intend to launch.

```bash
omnitest run nimagent --latest --wait
omnitest view nimagent --follow
```

If other higher-numbered cards exist, select an unused higher number for this
card before installation; verify with omnitest config. Existing Omnitest
project registration and classic card execution are unchanged; the historical
native .omnitest.json remains the default for omnitest nimagent. The numbered
card is an opt-in command recipe supervised by Omnitest/tmux, not a new native
campaign protocol. If interrupted, the same exact command and private output
resume only unscheduled trials after checking old receipts and the ledger;
a reserved/indeterminate job is never silently replayed. A completed plan
only re-verifies receipts. Omnitest card indexing may require a deliberate
redo of the same card after interruption; do not create a new output to bypass
the preserved ledger. A missing prior ledger blocks the campaign. The worker
and SDK checkout remain pinned. Use platform state protection and keep both
the registered checkout and private output intact.

Direct equivalent (only after approval):

```bash
python3 scripts/qa/campaign_catalogue.py --live \
  --output "$OUT" --budget-usd 3 --repetitions 1 --catalogue-tokens 2048 \
  --key-file /home/work/.sec/.yek --authorize-plan "$PLAN_SHA"
```

Do not put key values on the command line. The scoped key file must have the
exact NimAgent section and be readable by the operating system; alternatively the existing
NIMAGENT_OLLAMA_API_KEY or NIMAGENTLIBRARY_OLLAMA_API_KEY environment aliases
are supported. Generic provider keys are not silently selected.

## Results and CI

Read catalogue-comparison.json in the private output directory, summary.json,
and the existing typed physical ledger; Omnitest receives only sanitized
aggregate JSON/progress on stdout, and can publish its ordinary reports on its
configured results branch. All repetitions retain the detailed local report;
above five repetitions stdout emits a compact configuration summary instead
of the full per-trial JSON. It includes planned/passed/status counts, usage
coverage, costs, and sums and sample counts for quality-matched paired
deltas (null when no comparable observation). No raw answers, source excerpts, request bodies,
keys or private evidence archives are copied by this campaign to Git. The
runner returns 0 only for a qualified completed execution (models may have
failed the independent oracle; see quality counts), 1 for incomplete or
invalid execution and 2 for refusal. The card uses the same exit semantics.

Ordinary CI uses unit tests for the frozen panel, ledger/replay, quality gating,
missing cache counters, exact authorization, Omnitest card generation, and
the real SDK worker with scripted responses for all five placements and both
source families. These controls are not paid inference and do not establish
cloud-model quality. Do not report performance gains before a real run.


## Diagnose a blocked Omnitest plan without replay

A rejected live invocation returns exit 2. It now emits a fixed diagnostic
code and typed diagnostic state: phase, authorization, ledger, credentials,
availability, reserved physical POST count if verified, and HTTP status if
unambiguous. Omnitest supporting V2 includes these fields in error reports;
V1 collectors retain the code only. Unknown evidence is not zero. Neither
protocol publishes paths, key values, raw logs or exception messages.

For an existing run, use `omnitest config nimagent` to locate the exact
prepared plan's private `output` directory. From a reviewed checkout containing
this diagnostic (not by editing the frozen test checkout), run:

```bash
python3 scripts/qa/catalogue_status.py --output "$OUT"
```

This checks the frozen plan, authorization, stage statuses, saved availability
metadata and existing ledger identity in read-only mode; the number of
reserved physical POSTs is reported only if the ledger is verified.
Missing evidence is not reported as zero. It refuses to attach to an active
campaign and never loads credentials, compiles, creates a ledger or contacts
Ollama. Add `--check-key-file /absolute/private/project-key-file` for an
explicit local validation of that file under the **current** reader grammar
and OS read access, without using environment aliases or making network requests.
A successful present-day check is not proof of what credentials existed at
the time of an earlier run.

The recipe permits exact NimAgent sections in the documented Omnitest Markdown
key syntax, e.g. `## NimAgentLibrary :` with `ollama_key ...`, in addition to
`[nimagent]` and `OLLAMA_API_KEY=...`. Other project headers, including
`OtherProject=`, end the scope. Cross-project fallback, alias duplicates,
symlinks and non-regular files remain refused. A readable regular key file,
including a mode-0644 or group-readable file, is accepted without UID/mode
restrictions. The administrator owns that policy; neither runner modifies the
source file. Configure its path with `omnitest config nimagent key_file PATH`,
not its contents. Private campaign-owned evidence remains protected.

Preserve original receipts and any accounting reservations. An already
submitted blocked plan must not be deleted or silently recreated to evade its
budget. If the verified ledger has zero reservations, fix the configuration
and deliberately review a new numbered plan on the corrected source revision.
If prior reservations exist or the evidence is missing, reconcile the original
accounting before authorizing any additional budget. A new source revision
cannot resume an old frozen plan.

## C05g — architecture, normalization and evidence depth (next lot)

The frozen plan can cross all eight SDK harness configurations with the same
five placement arms and both synthetic task families. Default remains
`react` at 32768 context tokens for backward compatibility. Explicitly select
`--architectures react review methods metacognition compute finalization postures executive`
and a separate `--context-limit 65536` (8192, 16384, 32768, 65536, 131072 are
accepted within the recorded lane capacity). The window is a host envelope,
not a new provider-capacity measurement. Each architecture has its own paired
omit baseline. A 3-model × 2-case × 3-architecture × 5-placement × 10-repetition
panel has 900 trials and at most 10800 physical POSTs; the independently
authorized ledger ceiling can stop it earlier. Prepare/authorize a new plan;
do not reuse 503's allowance. No automatic offline Ollama fallback.

Strict oracle verdicts are unchanged. `recoverable_quality_success` is separate:
only a completed run with valid, exact JSON content and citation after bounded
presentation-only normalization can qualify, with runtime authority preserved.
The original answer stays unchanged. No malformed value, missing field,
duplicate key, ambiguity, extra prose or incorrect source is repaired.

Omnitest's generic proof depth:
- 1 (default): existing compact summary and structured error diagnostic.
- 2: explicitly publishable comparison and diagnostic JSON.
- 3: level 2 plus `catalogue-trajectories.jsonl.gz` (schema
  `nimagent.trace-observation/2`): terminal receipt and ordered journal event
  projection, policy symbols, per-inference manifests, trial-local versioned
  fragment aliases and current verified documentary read outcomes when observed.
  No raw prompts, source paths, answers, credentials, private archives, or
  arbitrary policy strings are copied. Unavailable traces are not invented.

Enable the depth in Omnitest, e.g. `omnitest config nimagent proof_depth 3`.
The exporter runs under the campaign lock on verified receipts and uses only
`OMNITEST_PROOF_DIR/<level>/`; without opt-in it does not write these artifacts.
A failed or interrupted run may have incomplete proof, with that absence
represented by receipt status/availability instead of fabricating observations.

Offline training (verify both files against the hashes and sizes in the
Omnitest evidence manifest first):
```bash
python3 scripts/qa/context_policy_learning.py catalogue-trajectories.jsonl.gz \
  --comparison catalogue-comparison.json
```
Legacy schema 1 needs explicit verified `--legacy-harness-sha` and
`--legacy-architecture`. The learner conditions on provider, model, case,
architecture, harness revision and effective configuration; validates by
repetition fold, not randomly split individual events. For placement and
ranking, the depth-2 comparison is required: the full planned matrix includes
cells that never ran. Without it, the tool abstains from placement learning
while still reporting next-action and reference prediction. It learns comparative reference features
when an actual verified current read can be matched to the preceding inference's
candidate set. Missing or unmatched reads are *not* fabricated as negatives.
This is experimental shadow output, not a deployed policy or universal optimum.
The old 503 projection has no per-fragment labels and only one architecture.

The SDK's optional `ReferenceForecastHint` input on `DecisionContextRequest`
(and `useContext(..., forecast=...)` or `attachLiveDocumentary(..., forecast=...)`) permits a trusted host to prepare a
bounded recommendation in advance or refresh it before each ReAct inference.
Hints match an exact fragment and revision, with at least five observations and
a probability over 50%; only already-discovered ordinary primary candidates or the live documentary
contributor’s own list are reordered. Pins, mandatory context, other contributor ranking, facet
fairness, scope, revision validity and budget remain authoritative. No new read,
effect, provider request or permission follows from a recommendation alone.
Catalogue-entry-level and code-read attribution needed further evidence in the preceding lot; that
lot does not infer a trained per-reference policy from campaign 503.

### Historical 503 shadow result (2026-12-19)

On the locally supplied expurgated schema-1 observation set (900 trials,
SHA-256 `fd974d4947f53997c5cc2e407370361b94150d95d82e06a42ff418d0498a6c63`,
tested ReAct revision `8f0f46f9c3dfa799edf0198e8f587e76809337a2`):
five grouped repetition folds, 180 held-out paired blocks. Placement chosen
using only the other four folds achieved 116/180 strict exact successes
(omit: 98/180) and 176/180 historical recoverable successes (omit: 130/180).
The latter uses the historical extractor’s representation-only labels, not
a fresh replay through the new Nim normalizer. Next-action prediction covered
4586/4807 labelled inference decisions, 3942/4586 correct vs 1997/4586 with
the training fold's global majority class. No reference-level fit was possible
from schema 1. This is retrospective evidence on repeated synthetic tasks,
not independent corpus validation. The learned policy is not the default.
## C05h / proposed Omnitest card 504 — verified catalogue navigation

This lot adds host-only per-row admission metadata (kind, hashed source and
edition, hashed locator, absolute source line interval, report-relative byte
offset and ordinal). No row is recorded for an omitted report or failed
projection; the generated prompt and token admission rules are unchanged.
The metadata is stored in the manifest, not in the provider request. On
publication at depth 3 the source, path, revision and handle digests become
trial-local aliases. Neither the digests nor raw locators are learning features.

A successful tool dispatch is not enough to label a read. The campaign checks
the actual action and session receipt, arguments, current corpus edition,
returned page bytes and complete line range. Code includes `scopeReadFile`;
document and code include `read_context_fragment` with compact references.
A compact read must match the handle actually presented by the parent
inference to count as a catalogue choice. Page overlap with several symbols
is ambiguous and excluded from single-choice training. A separate source-level
policy learns file/document selection even when the actual page lies outside a
displayed declaration range; this never labels a symbol. A verified navigation
choice is not proof of causal usefulness: oracle support is separately
measured and never a ranking feature. A document revision is an edition
identifier, not necessarily its content digest.

Fixed a composition defect: an authorized live documentary store returned
content_unavailable even for a completely unknown ID, preventing the existing
composite pager from delegating a catalogue handle. It now distinguishes
not-found from known stale bytes, while preserving scope denials and stale
revision refusals. Older 503 document failures may therefore include a
navigation defect; the old aggregate evidence does not establish how many.

The worker additionally executes the existing SDK state machine engine as a
read-only journal replay. It records exact selected transition IDs,
from/to leaves, event index, machine-definition digest, revision and
unhandled events. It does not control the agent, execute intentions or
claim that every experimental harness has the same installed runtime
automaton. The learner consumes these observations as a separate shadow
distribution, alongside held-out reference choices. No autonomous deployment
or policy promotion is part of this lot.

Recommended first 504 panel (exploratory, not a population-wide qualification):
three existing cloud models, two task families, three harness architectures
(react, review, metacognition), all five placements, ten repetitions per cell,
a 65536-token SDK window, eight steps per question. That is 900 trials,
2700 questions, at most 21600 cumulatively reserved physical POSTs and 24
tool calls per trial. The actual corpus is small: a larger window alone does
not measure long-document retrieval under context pressure. Follow with
separate matched 4/16-step or larger-corpus panels if budget and results merit
it. Ten repetitions allow whole-repetition held-out folds, but insufficient
evidence still produces no recommendation.

After this PR has passed CI and been merged, prepare an exact clean-source
plan with the following options (set an explicit **new** ceiling, not the
historical allowance):

```bash
OUT="$HOME/.local/state/nimagent/c05h-$(git rev-parse --short HEAD)-504"
python3 scripts/qa/campaign_catalogue.py --prepare --output "$OUT" \
  --budget-usd "$APPROVED_BUDGET_USD" --repetitions 10 \
  --architectures react review metacognition --context-limit 65536 \
  --max-steps 8 --catalogue-tokens 2048
```

Preparation is zero-cloud. Review plan identity, model availability and
budget before generating the numbered card using the exact plan hash as
above; set Omnitest proof depth 3. Do not start a live campaign from the PR
or reuse 503's allowance. The eight-step setting increases the private
worker timeout and cumulative POST/tool ceilings; the explicit USD ceiling
remains independent. The existing card generator carries this setting
through, without any Omnitest-specific changes. Long campaigns may require
an operator-supervised resume within the preserved ledger.

## C05i — anticipatory source ranking, qualification before activation

Card 505 repeats the proposed 504 panel from the exact C05h candidate. It
has a new positive number in the project's `omnicards` branch, with a
proposed 6 USD ceiling and mandatory Omnitest approval. Existing numbered
recipes are immutable; the Omnitest manual forbids automatic `redo` for
a recipe. A 6 USD ceiling can stop a 900-trial panel before completion.

The catalogue now computes bounded **pre-inference** source features from
the latest user objective, already-authorized source display names / symbol
identifiers / documentary TF-IDF tags, and completed read/search dispatches
in the current run. Unicode words and camel-case identifiers are split into
bounded local tokens. Only overlap (0–4), query term count, original source
rank, source kind and pre-inference phase are added to the manifest. No query
tokens, raw path, names or future tool outcomes are exported. The phase
describes completed dispatch, not verified evidence. A truncated journal
prefix produces no feature rather than borrowing a prior turn's result.

- **Stable (default):** identical report ordering and text, no change to
  the cache layout or existing admission precedence.
- **Lexical:** reorder the bounded already-authorized source candidates by
  lexical overlap, with stable ties. Code groups remain intact; symbols are
  not redefined. This mode is explicit because a changing report can reduce
  prefix-cache reuse and change which rows fit.
- **Learned:** choose an exact previously evaluated policy profile, scoped by
  training provider/model/edition, corpus family, effective harness and
  placement. On each projection it scores only known candidates using
  pre-inference features. Unknown model, missing query or insufficient
  support for any candidate falls back to the original stable order.
  No provider calls, reads, new authority, context-limit expansion or
  automatic online policy promotion result from a recommendation.

At publication depth 3 the new feature fields are allowlisted. The offline
learner uses only verified, single-source choices linked to the inference
which actually showed the source, only from the stable ranking arm.
It trains within exact profiles, holding out whole repetition folds. On
identical covered choice sets it reports learned, lexical and stable top-1
accuracy. The gate requires at least ten held-out predictions across at
least three folds, coverage >= 80%, and strict improvement over both
baselines. This gate is exploratory, not statistical proof of causal
task improvement. Historical proofs with missing features abstain.

```bash
python3 scripts/qa/context_policy_learning.py catalogue-trajectories.jsonl.gz
# Only a profile meeting the gate can be emitted:
python3 scripts/qa/context_policy_learning.py catalogue-trajectories.jsonl.gz \
  --forecast-profile EXACT_PROFILE_SHA256 > candidate-forecast.json
```

The host verifies the source artifact and selects the exact profile
for its current configuration; the loader refuses mismatched model/profile,
malformed or unsupported rules, or an unqualified held-out receipt.
A matching model **name alone is not evidence that the underlying model
edition or harness remained identical**. The host must revalidate those
identities before opting in. Example using the existing constructors:

```nim
import nimagent/recipes

let policy = loadCatalogueForecast(readFile("candidate-forecast.json"),
  expectedProfile = verifiedProfileSha, expectedModel = verifiedModelName)
let module = workspaceModule(root,
  catalogueRanking = CatalogueRanking(mode: crmLearned, policy: policy))
# Or use catalogueRanking = CatalogueRanking(mode: crmLexical).
# attachLiveDocumentary(..., catalogueRanking = ...) uses the same policy.
```

This changes only catalogue source ordering, not the existing ordinary
reference-forecast hints, mandatory context or tool permissions. It is not
speculative content prefetch, nor is the trained model yet installed by
default. A later real paired experiment must compare task success, physical
posts, cost, cache use and time, including candidates the capped report did
not show. Replay top-1 on shown choices cannot establish those effects.

To collect new training-compatible traces after this lot is merged, use
the same plan settings with the default stable ranking (omit the flag).
For a distinct matched lexical panel add `--catalogue-ranking lexical`.
The setting is frozen into the plan, worker ownership and proof fingerprint,
and is passed through the generic card generator. It needs a new numbered
recipe and approval; no learned mode is exposed to automatic cloud testing
before a qualified real policy exists. Tests exercise a late target among
73 code files and 64 documents within the existing report limits, and
actual scripted ReAct read/projection cycles. These are bounded inventory
pressure controls, **not** a qualification of 64k-token corpora.

## C05j — paired ranking intervention under catalogue pressure

C05i's source ranking is now testable as an intervention, not just as a
retrospective predictor. `--catalogue-ranking paired` creates one shared
`omit` control and two independent trials (stable and lexical) per selected
non-omit placement. All arms in a block share a model lane, architecture,
repetition, initial/updated corpus digests, context window and catalogue cap.
Job IDs bind the rank mode; order rotates across repetitions. The previous
single-mode plan is still supported. `--placements omit before_latest_user
decision_tail` selects a balanced subset without treating the omitted
placements as observed.

`--corpus-profile pressure` selects two new case IDs (code and documents)
with 12 task sources and 48 unrelated, deterministic indexable distractors.
The canonical corpus digest binds all 60 filenames and contents; the host
checks it before and after each question, including the updated edition.
Both families fit inside the catalogue's bounded 64-source inventory but
exceed its default rendered-report byte budget. The lexical control reads
the actual compact reference on the pressure corpus. This is **catalogue
selection pressure**, not a 64k-token source corpus or a realistic general
software/document benchmark. A configured 64k window is not proof of
saturation.

The first actual manifest of each question records the number of admitted
catalogue rows and the one-based ordinal of the first matching oracle
source (zero = absent, null = manifest unobserved). The coordinator
independently cross-checks these measurements against the hashed path rows
in the receipt; a later manifest/read cannot backfill a missing initial
target. The publication carries only ranks/counts, not raw source paths.
This measures source visibility, not that the model used the reference.

The comparison report groups rank modes separately and publishes
`ranking_pairs` plus `ranking_comparisons`. Failed and passed trial pairs
are counted as both pass, stable only, lexical only or neither; blocked,
invalid, indeterminate and not-run trials stay unobserved. Usage deltas
require both arms to pass with complete settled physical usage. A separate
matched-question denominator measures first-inference target admission
even when strict answer quality fails. No automatic policy activation or
claim of causal improvement without an adequate live experiment.

Proposed Omnitest card 506: 3 existing Ollama Cloud models, react and
metacognition architectures, both pressure cases, one omit and four
ranking/placement arms, 10 repetitions (600 trials, 1800 questions,
14400 maximum physical POSTs, SDK window 65536, 8 steps, 2048 catalogue
tokens); 6 USD ceiling requires new explicit approval. The 505 campaign
is independent and must not be interrupted or resumed with 506. Use
proof depth 3; do not activate learned policies based on these synthetic
results alone. A later plan can adapt placement or model coverage from
completed 505 evidence. The ceiling may stop 506 well before completion.

### C05k: variation and terminal diagnostics (proposed card 507)

The 505 publication exposed an important confound: the original fixtures
always queried the same subjects and absolute source positions. It also
recorded metacognitive suspensions without their typed cause in the public
trajectory. Do not infer that a refusal is a faulty stop merely because it
reduces the strict success rate. Authorization and unknown-effect stops
remain unchanged.

The optional `varied` corpus profile has two cases (code and documents),
each with 12 task sources and 48 unrelated distractors. Each repetition
rotates the queried subjects, the code object's field location, and the
permutation of filenames among all 60 sources. Values still change with
repetition and edition. The host and the independently compiled Nim worker
must agree on both edition digests for every supported case/repetition
before the first cloud request. The earlier standard and pressure fixtures
retain their original digests. Held-out folds group repetitions by target
subject family, including repetitions 1 and 13, rather than letting the
same family enter training and validation in different folds. These are
synthetic variations, not unseen repositories or long-window saturation.

Depth 2 now reports observed question counts, terminal statuses and
allowlisted motive codes, normalization outcomes, and separate raw and
normalized format/content/citation verdicts. Depth 3 includes those verdicts,
terminal status from the verified private answer, and typed metacognitive
reason, code and bounded recurrence count from the journal. Missing or
unknown fields remain unknown; no raw prompts, responses or arbitrary
provider diagnostics are added. Authority failure takes precedence in the
worker's top-level failure class. Normalization remains a counterfactual
quality measure, not a bypass of authorization or a semantic repair.

Proposed 507: 3 Ollama Cloud models, review and metacognition, 2 varied
cases, omit plus stable/lexical at before_latest_user and decision_tail,
12 repetitions per configuration (720 trials, 2160 questions, 17280 maximum
physical POSTs, 65536 SDK context tokens, 2048 catalogue tokens, 8 steps).
Six USD is a proposed ceiling, not a completion guarantee. Request proof
depth 3 and review completed 506 evidence before authorizing 507. No
automatic activation of learned weights is justified by these controls.


### C05l: plan-backed paired offline formateur (506 replay)

No worker, campaign recipe, proof publisher, or running campaign changes. The
depth-2 comparison (all scheduled cells) defines the competing
`(placement, catalogue_ranking)` arms, including the unique omit arm. It is
joined to depth-3 observations by plan digest, SDK revision and the hash of
the planned job identifier. The caller must verify both artifacts against
the evidence manifest; digest/identity checks inside the learner do not
authenticate an untrusted replacement of both artifacts.

The original effective harness fingerprint is checked against its descriptor.
For this experiment only, a separate pairing identity removes the ranker
field, leaving all other descriptor features, model edition (or frozen plan
when unknown), plan, lane, architecture, tool/step limits and context budgets
unchanged. The reference/next-action/forecast learning profiles keep their
original identity. An unresolved, absent or unmeasured arm excludes its
whole block from training and scoring. Reject conflicting identities,
duplicate cells/trials and inconsistent planned matrices. The learner never
reinterprets a missing arm as an intentionally smaller experiment.

Each held-out fold selects an arm using at least five **complete training
blocks**, disjoint from that fold (including the repeated subject families
in varied corpora). Compare the selected arm with omit and every fixed arm
on the same complete, predicted held-out blocks. Report strict and
presentation-recoverable exactness separately, with incomplete/abstained
counts and discordant outcomes. The arm is the assigned configuration; a
failure to actually admit the catalogue is part of that outcome, not proof
that the requested placement was delivered. Also report selected-minus-omit usage
deltas for quality-matched, settled pairs only, keeping missing counters
null. A recoverable label is a counterfactual, not observed normalization
in the real harnais. The full-fit recommendations are descriptive,
not a promotion receipt; the separate forecast gate is unchanged.

Reproduce with the [published 506 proof](https://github.com/ThomasValbret/Omnitest/tree/7ae3abb4913bbfcccbdd0c9e8be8eed0ce6ace06/runs/run-20261220T031440-029a24a12fc4275b)
and the command above. Source `c3891cdc6851614332ad67fb6266afcee9918ea5`,
plan `ac754fc4e319d2ab5ccdef4c6cca5eeec115eb817f1369725293808cf0d64b4d`.
The 120 planned blocks contain five arms each (three placements with
stable/lexical on the two non-omit positions). One indeterminate cell
excludes its entire block. All 119 remaining blocks have a held-out
prediction; strict: selected 70/119 vs omit 61/119; recoverable:
selected 111/119 vs omit 89/119, compared with best fixed arm 104/119. On the 87 settled, recoverable
quality-matched comparisons the selected arm added 407593 prompt tokens,
used 20 fewer physical POSTs and added 81025 accounted USD micros vs omit
(cache unknown); this estimates no general economy.
These are within-campaign held-out repetition results on fixed synthetic
pressure tasks, not transfer to unseen repositories, nor a causal
qualification of an active ranking policy. The report schema is now
`nimagent.context-shadow-policy/2` (arm-specific placement recommendations
and matched denominators); forecast candidate schema/gate is unchanged.
The 507 plan remains frozen at its previously authorized revision.

### C05p — campaign 510 replay and discovery-to-read navigation (card 511)

Source: [Omnitest run 510](https://github.com/ThomasValbret/Omnitest/tree/b35a2710faa7894e3d8b0b794ba53ed85f2c18f3/runs/run-20261220T080646-cff76c0add146e5d),
source revision `b4a618c5d55fa481d0d9f7fbf024cb052ffbb272`. Verified depth-2
comparison SHA-256 `19130808ed7c3a3a2859cc1af3646d39882adf26ade975e5869c612fe48c6a4a`
and depth-3 trajectory SHA-256 `f9ffed08774d175750692be3423336ea95044474fc27aca0f4f8d92f01060ae5`
against the published manifest. All 360 jobs returned a receipt; executor
status is not a quality label. Strict whole-trial success 121/360, recoverable
exact 225/360. 2073/2880 planned questions completed, 117 suspended/incomplete
attempts, 690 never attempted. 865 question-level presentation-only repairs.
4579 physical POSTs, 28,147,547 input tokens, 656,499 output tokens; 6,583,891
accounted USD micros (not provider invoice); cache counts unavailable.

| Model | Strict | Normalized exact |
| --- | ---: | ---: |
| gpt-oss:120b | 34/120 | 34/120 |
| deepseek-v4.1-flash:1017 | 87/120 | 90/120 |
| gemma4:31b | 0/120 | 101/120 |

| Arm | Strict | Normalized exact |
| --- | ---: | ---: |
| omit/stable | 20/72 | 38/72 |
| before_history/stable | 28/72 | 47/72 |
| before_history/lexical | 32/72 | 54/72 |
| before_latest_user/stable | 16/72 | 37/72 |
| before_latest_user/lexical | 25/72 | 49/72 |

Code: 33/180 strict, 77/180 normalized; documentation: 88/180 strict,
148/180 normalized. Review: 71/180 and 132/180; metacognition: 50/180 and
93/180. There were 60 terminal authority-denial suspensions (all metacognition
code), 37 step limits, 17 stagnation, 3 truncations. The old diagnostic codes
cannot discriminate generic path validation from host authorization or
presentation. Do not infer the exact forbidden path from redacted evidence.

An offline replay of the existing placement formateur gives 48 held-out
selections (24 abstentions): 18 strict/34 normalized, versus 14/25 omit and
20/34 best fixed respectively. On 25 selected/omit quality-matched normalized
pairs: -329354 input tokens, -48 POSTs, -47933 accounted micros. The observed
next-action classifier gets 1663/2153 versus 911/2153 majority; it does not
cover all decisions. The native NimML shadow tool, built against its pinned
dependency, extracted 290 attributable reference choices over 17 exact
profiles; 6 scored decisions, 284 abstentions; neural 5/6, frequency 5/6,
lexical 6/6, stable 0/6. No eligible profile, no learned promotion. These are
observational results, not causal estimates of a new runtime policy.

C05p closes the search-to-read gap: the workspace recipe shares its existing
edition-bound reference map with searchDiscovery. A verified symbol or literal
content hit may carry a readRef, resolvable even with the catalogue omitted.
Path-only hits do not mint aliases; the live scope/revision/hash check still
applies at read time. Tool descriptions distinguish absolute paths from
relative names and declarations from bodies. Denial stage is recorded where
known, propagated through metadata and depth-3 projection with a finite
allowlist; old or unknown stages remain absent/null. No permission is relaxed.

Proposed 511: same three cloud models, two architectures, long corpus,
131072 SDK context, 2048 catalogue cap, 8 steps, 8 USD hard ceiling. Focus
on omit plus both before_history ranking modes (10 repetitions per exact
configuration, 360 planned trials); later compare paired quality/cost before
expanding placement or promoting a learned policy. Better completion may
increase cost: the budget ledger remains authoritative and incomplete blocks
must remain labeled as such. No paid operation is part of this source change.

### C05q — ReAct feedback for catalogue ranking (proposed card 512)

During 511, preserve its frozen source, plan and receipts. C05p made
search results directly readable; C05q uses the actual completed search
and confirmed pager result in the next catalogue projection. The new
explicit `crmReactive` ranks already authorized sources by mission overlap,
exact search-hit rank and a small read-recency tie-break. The observation
uses only current-run journal and committed inline session receipts,
bounded to 512 journal events, 128 session entries per result, 64 KiB per
result and eight search hits. Unavailable, refused, projected,
externalized or uncommitted results do not contribute. A stale revision
cannot match the new live edition. No new provider calls or artifact
reads. No default-policy change or learned promotion.

The public projection adds only numeric mission overlap/count, search
rank and a boolean read signal, never underlying words or locators.
Existing statistical and neural v1 policies keep their feature and
training contracts; reactive-policy data will permit a future separate
feature version. The deterministic control finds a late file excluded by
lexical ranking on a generic mission, observes a real search and places
that file first at the next inference. Document controls exercise
receipt matching, a synthetic reminder, revision mismatch, refused and
uncommitted reads and the run boundary. These do not establish live
quality, cost or cache improvements.

Card 512 proposes `reactive_paired` with omission as baseline and
lexical/reactive paired at `before_history`: 3 Ollama Cloud models,
2 architectures, 2 long corpus cases, 10 repetitions per exact
configuration (360 trials/2880 planned questions, 23,040 maximum
physical POSTs, context 131072, catalogue cap 2048, 8 steps, 8 USD
ceiling). The comparison includes strict/normalized pair outcomes and
usage deltas only when both normalized answers are correct and usage is
complete. Incomplete pairs are unobserved, not losses. Placement replay
accepts the new arm, preserving exact harness identities and family
folds. The formula is a provisional intervention, not an inferred
optimal policy. Compare after 511 completes; no paid run in this lot.

### C05r — enriched prefix learner and intra-file navigation (proposed card 513)

The source ranker alone cannot expose a late declaration when a file contains
more symbols than the reporting ceiling. The explicit reactive arm now sorts
whole authorized declarations inside each selected file by mission-word
overlap, with stable alphabetical/range ties. This also applies to a
single-file inventory; the canonical source edition, locators, scope, complete
row limits, byte ceilings and default stable/lexical/learned arms are unchanged.
File-level feedback does not pretend to identify a specific symbol.

The optional NimML shadow learner now also accepts
`nimagent.catalogue-neural-dataset/2`: the original eight encoded inputs plus
eight bounded inputs (16 -> 8 tanh -> 1):

| Input | Meaning |
|---|---|
| 9 | Latest query term count / 64 |
| 10 | Mission overlap / 4 |
| 11 | Mission term count / 64 |
| 12 | Confirmed hit rank, encoded as (9 - rank) / 8, zero for no hit |
| 13 | Confirmed recent read (0/1) |
| 14 | Inference step, capped at 16 |
| 15 | SDK estimated prompt/context limit, quantized in tenths |
| 16 | SDK estimated catalogue/prompt, quantized in tenths |

All extra inputs are available before the attributed action. The last two
are SDK estimates, not measured provider/cache usage. Shared step and
occupancy features can interact with candidate features through the hidden
layer. No query text, identifiers, answers, costs or oracle labels become
features. Model edition, harness architecture and fingerprint, case and
placement remain separately conditioned exact profiles; no cross-profile
training or new dependency in the normal SDK. Missing or inconsistent v2
features exclude the entire choice group, never just one alternative, and
are not silently imputed. The v1 export remains unchanged.

```sh
python3 scripts/qa/catalogue_neural_dataset.py catalogue-trajectories.jsonl.gz --enriched
python3 scripts/qa/catalogue_neural_dataset.py catalogue-trajectories.jsonl.gz --enriched   --profile PROFILE_SHA256 > enriched.json
neural-catalogue-shadow enriched.json PROFILE_SHA256
```

On identical whole-family held-out groups and identical v1-support gate,
compare enriched and original networks trained on the same eligible cohort,
plus stable, lexical, frequency and reactive source-score baselines. This
is a feature ablation, **not** a production model or a causal estimate of
usefulness. The v2 review gate additionally requires beating the base network
and reactive heuristic; no automatic installation or training in a harness.
The task-success/cost objective and true semantic embeddings remain future work.

Card 513 proposes `all_rankings` at before_history, with one omit control and
stable/lexical/reactive admitted arms, 3 Cloud models, two architectures,
2 long cases and 10 repetitions per exact configuration. 480 planned trials,
3840 planned questions, 30,720 maximum physical POSTs and 8 USD ledger ceiling
(context 131072, catalogue cap 2048). The admitted stable arm is essential for
unintervened choice observations; the previous lexical/reactive panel alone
does not supply these. Retain the frozen 511 and 512 plans. Budget exhaustion or
incomplete arm pairs must stay unobserved, not negative labels. The crowded
single-file symbol regression is deterministic/local; the long cloud corpus
still tests the existing multi-file/document trajectories rather than a new
crowded-file oracle. No paid calls in this change.

### C05s — progressive catalogue and autonomous mission (card 514)

The published 511 run `run-20261220T184109-443a092a2a72b344` supplied 360
scheduled trials, 153 strict passes and 275 normalized passes. Gemma had
0 strict and 118 normalized passes out of 120 scheduled; gpt-oss had 77
on both measures; DeepSeek had 76 strict and 80 normalized passes, with
six blocked trials. Across admitted stable, lexical and omit arms, strict
counts were 42, 61 and 50; normalized counts were 82, 102 and 91. These
are observed counts, not a causal ranking. The run accounted for 7,806,462
micro-USD and 5,520 physical POSTs; measured cache benefit was unavailable.
Its compressed trajectories were retrieved from the Omnitest results
publication and verified against SHA-256
`2bb00a7337e12a183b50707d9007a7d98c7fe9369b1249db6ae766000bc83002`.
Offline replay of the v1 source-choice evidence scored only 33 of 342
choices: learned 25/33 versus lexical 26/33; 309 abstentions. No profile
qualified for promotion. The new v2 prefix features were absent, so this
run cannot train or validate the enriched model. No claim of neural gain.

The new opt-in progressive arm keeps exact edition-bound coverage from up
to 16 recent committed inline pager completions within the current run.
It demotes fully read sources and fully covered symbols, rather than
rewarding recent reads; gaps, truncated final lines, wrong revisions and
stale or uncommitted results do not count as coverage. Unread candidates
are not hard-pinned, and read references are not forbidden. The reactive
comparator and default ranking remain intact. This is a bounded heuristic,
not a trained model or proof of comprehension.

Existing long tasks are eight externally supplied stages with a shared
trajectory: useful for continuity, not sufficient to test autonomous
decomposition. The new mission profile issues one goal and a single
structured deliverable requiring four distinct source-grounded findings
among 60 files or documents. The agent must choose its actions itself
within 16 inference steps, using only the ordinary SDK harness and tools;
the host never supplies the intermediary goals or source locations.
Strict and SDK-normalized verdicts both require four distinct verified
read receipts covering the expected evidence lines. Correct-looking
answers without these reads fail. The observer remains outside the agent.
This tests autonomous multi-step read-only investigation, not autonomous
editing, build/test or other side effects. Existing frozen long fixtures
and their contracts are kept separate.

Card 514 pairs omit, reactive and progressive at before_history across
three cloud models, two architectures, two mission families and ten
repetitions per exact configuration. 360 trials, 360 user objectives,
1,440 expected findings and at most 5,760 physical POSTs, bounded by the
8 USD ledger ceiling (context 131072, catalogue cap 2048). Independently
count matched strict and normalized outcomes and their usage; incomplete
pairs remain unobserved. Depth two now includes a compact per-model/arm
summary, including normalized outcomes and coverage observations in the
trace projection. Full raw/normalized evidence remains available at
maximum depth; no new Omnitest-specific runtime code. No paid calls in
this change.

### C05t — autonomous repair and revision-aware work reads (card 515)

This profile reuses the ordinary `workspaceModule`, `workModule`,
`workRead`, `workEdit`, `workCommand`, and the selected SDK cognitive
architecture. The consumer composition is
[code_work.nim](../../examples/harnesses/code_work.nim), with only
`import nimagent`. The tester owns the corpus, mission, command declaration
and independent observer; the agent has no embedded recipe or intermediate
prompts. The local worktree is a dedicated synthetic Git checkout.

Each single objective repairs two faulty dispatch routines in a 61-file
workspace (60 code files and a policy). Across two case families, the
routines implement an affine computation or a capped affine computation.
The target subjects, relative paths and integer parameters rotate across
repetitions. Only the two target files are writable. The agent chooses
whether/how to discover, read, edit and test; successful results require
a completed run, exact repaired corpus, unchanged non-target files, actual
confirmed edits of both targets, and a successful approved `verify` command
bound to the final snapshot **after** the last applied edit. A correct
repair without an agent-initiated final verification is an observed
autonomy failure, not a harness failure. Final prose is not a structured
output target: normalized and strict quality are identical for this
artifact mission; `citations_pass` records verified action completion.

**Safety and scope:** the VPS may be running as root. The approved command
calls a host-owned verifier outside the mutable checkout. It never compiles
arbitrary candidate source, accepts no candidate argv/config/imports, checks
the entire restricted two-line routine grammar and immutable files, then
reconstructs the accepted arithmetic in a fresh host-owned temporary program
with bounded integer literals. Real Nim compilation and execution evaluate
the visible test examples; after the run the external observer independently
tests different inputs, including saturation, and the Python campaign
runner rechecks the final filesystem snapshot. This is equivalent for the
accepted grammar, but is deliberately not qualification of arbitrary Nim
projects, inter-module dependencies, or sandboxed general-purpose builds.
The exact expression form constrains the task and is disclosed in the
mission. No shell or general execution grant is added.

The original buggy seed is compiled and tested before inference. Scripted
controls demonstrate failing test → actual read/edit of both sources →
successful test → independent hidden pass, plus a negative control where
correct files and hidden pass do not excuse missing final agent verification.
The worker and host independently reproduce all 360 initial/updated corpus
identities (including the unchanged previous 300). The final expected digest
is called `updated_corpus_sha256` for the existing plan envelope; the host
does not overwrite sources during the mission.

Progressive catalogue coverage now also accepts committed inline
`workRead` receipts with a source-location digest bound to the workspace,
exact revision and complete line range. An edited revision becomes unread
again. The other catalogue modes retain their previous behavior.
The depth-two report separates actual final correctness from the agent's
own verification; the symbolic trajectory records read/edit/test ordering,
inference index and edition aliases, without raw source, patches, or
command output. Full private evidence is retained by the existing archive.
These observations enable later delayed-outcome analysis, not a trained or
causally validated policy.

Card 515 selects `repair` with omit/reactive/progressive matched arms
at before_history, review/metacognition, three Cloud models, two repair
families, 10 repetitions per configuration, 360 missions/720 target edits,
16 inference steps per mission, at most 5,760 physical POSTs, context
131072 and catalogue cap 2048. Budget ceiling 8 USD, not a predicted
charge or guarantee that all trials can complete. The previous 512–514
cards are unchanged. No paid calls in this change.

## C05u — delayed outcome supervision (offline, optional)

The next-choice learner imitates an observed navigation decision. That is not
a measure of whether a mission eventually succeeds. The existing depth-three
projection also supports a different training target for completed, single
objective missions (cards 514 and 515):

- join the verified tool receipt to the actual parent inference and its admitted
  catalogue manifest; use source/edition aliases (and the exact handle when
  supplied), never a guessed filename or a later context;
- predict the independently observed recoverable mission verdict, a direct
  evidence-chain credit, and the number of remaining inference starts. Mission
  credit means an oracle-supporting read on a successful documentary/code
  answer, or a read covering the faulty line before a final applied repair,
  with the independently passing final snapshot and agent-initiated test
  after both edits. It is not proof of causal contribution;
- retain explicitly observed unsuccessful, completed missions. Interrupted
  or unverified runs, omitted catalogues, absent manifests, unknown editions
  and unidentifiable observations do not become training negatives. The
  unchosen alternatives are never labeled;
- isolate provider, model edition (or frozen plan), case, architecture,
  harness identity/configuration, **SDK revision**, placement and ranking.
  Repetitions remain together by family. No text, source IDs, path aliases,
  final verdict, elapsed time or later observations enter the input tensor.

After obtaining the exact published digest of the depth-three
`catalogue-trajectories.jsonl.gz` file from Omnitest's evidence manifest:

```sh
python3 scripts/qa/catalogue_credit_dataset.py catalogue-trajectories.jsonl.gz --sha256 "$PUBLISHED_SHA256"
python3 scripts/qa/catalogue_credit_dataset.py catalogue-trajectories.jsonl.gz --sha256 "$PUBLISHED_SHA256" --profile "$PROFILE" > credit.json
nim c -d:release --path:src --path:/path/to/nimML/src -o:neural-credit tools/neural_catalogue_credit.nim
./neural-credit credit.json "$PROFILE"
```

The optional NimML observer reuses the established prefix encoding (16
numeric/one-hot inputs) and adds exact-edition full-read coverage and displayed
source ordinal (18 inputs total). A shared 8-unit hidden layer predicts three
outputs. It uses whole-family held-out folds, weighs each mission equally
regardless of read count, abstains on unsupported trials and compares Brier
losses for success/credit and squared error for remaining inferences with
training-only constant priors. Errors are null on zero scored trials. The
report does not export live weights or authorize deployment. Residual elapsed
milliseconds are retained in the dataset when observed, not learned from as
an input or substituted for provider charges.

For now the repair credit projection covers verified `workRead` receipts;
other reads without a joined repair evidence chain are not assigned a credit
label. The classification of a read as non-credited in a failed completed
mission is not a claim that the source was irrelevant. Cross-policy causal
effects, calibrated costs and generalization to arbitrary repositories require
further matched live evidence. The verified 511 archive has 360 older
multi-prompt trials and yields zero eligible missions under this schema.
No additional paid campaign is required to produce the offline report from the
already frozen cards 514/515; the runtime search change needs a later matched
live campaign. The current lot makes no live calls and does not change Omnitest.

## C05v — campaign 514 findings and explicit documentary navigation

Verified [Omnitest run 514](https://github.com/ThomasValbret/Omnitest/tree/4367a011a13e5380694b9f320eb81f10a1ac18ac/runs/run-20261220T215834-791118c31e77574b):
plan `6f43bd3ab5855bd738dd686ced5b621db68960444b44a0a9ae05c5eb20e62476`,
SDK `93bb6bf2d8bba7fba407484e19df5d9f9d17a6c6`. Both depth-three
trajectories and depth-two comparison were retrieved at that immutable
publication and matched its SHA-256 manifest. All 360 trials have settled
usage: 1,452 physical POSTs and 1,516,514 accounted USD micros (rate-based
accounting, not a provider invoice). Strict raw answers pass 11/360; SDK
recoverable presentation with independently verified content and citations
passes 56/360. The favorable Omnitest process status does not mean all
missions passed.

| Arm | Strict | Recoverable | Physical POSTs | Accounted USD micros |
| --- | ---: | ---: | ---: | ---: |
| Omit | 6/120 | 7/120 | 694 | 603094 |
| Reactive | 2/120 | 24/120 | 353 | 416647 |
| Progressive | 3/120 | 25/120 | 405 | 496773 |

Progressive versus reactive: 20 matched recovered successes, 5 progressive
only, 4 reactive only, 91 neither. No clear universal progressive advantage.
Gemma produced correct normalized content on all 60 documentary missions,
including omit, but **zero distinct verified reads**: the first actual
documentary context can already contain the answer through ranked passage
admission. Four explicit reads were required by the task, hence these are
legitimate failures of that task, not necessarily incorrect answers. Code
missions showed a different pattern (Gemma recovered 40/60, all in catalogue
arms). There were 93 invalid-JSON final presentations and 69 incomplete
runs. These are separate failure categories, not evidence that a more
aggressive normalizer should invent values or citations.

The C05u offline NimML observer extracted 144 eligible completed missions with
517 attributed source samples in 20 exact profiles. Only 20/144 missions in
six profiles were supported by the held-out training constraints (all
DeepSeek); some losses were worse than their training-only prior. No runtime
promotion is justified. The still-available earlier choice learner answers a
different question.

### C05v cost-aware matched evaluation

The new diagnostic reuses the established plan/trajectory identity and
family-fold join. Report each pair of declared arms (including progressive
versus reactive) within the exact model, harness, case and plan. Keep two
separate resource comparisons: all resolved matched attempts and the subset
where both succeed. Missing counters remain unknown. Costs on unsuccessful
attempts are not free. The secondary held-out policy first maximizes
training success, only breaking exact success-count ties by lower settled
training spend. No training success or fewer than five training blocks
means abstention. Compare both rules on identical held-out blocks: no
automatic policy export or inference-time activation.

```sh
python3 scripts/qa/catalogue_tradeoffs.py catalogue-trajectories.jsonl.gz catalogue-comparison.json \
  --observations-sha256 "$TRACE_SHA256" --comparison-sha256 "$COMPARISON_SHA256"
```

On verified 514 evidence this policy scored 26/74 vs 26/74 recoverable
held-out missions, with 280,793 vs 280,611 accounted micros (46 abstentions);
the cost tie-break does **not** show an improvement. Strict comparison scored
4/42 for both rules and 176,835 micros each. The 120 complete matched blocks
are identical, but the two verdicts have different training coverage. This is
observational held-out selection on one frozen synthetic benchmark, not a
generalizable causal effect.

Future depth-three publications automatically include
`2/catalogue-tradeoffs.json` alongside the existing summary and trajectories.
The summary additionally gives case/architecture breakdowns and counts of
zero/all explicit mission reads, including correct normalized content without
explicit reads. It stores no raw source, prompt or answer. Omnitest's generic
proof-depth interface is unchanged.

### Navigation-only documentary arm

`documentaryModule(..., automaticRetrieval = false)` preserves live refresh,
catalogue, pager and committed-read recall while skipping the initial ranked
full-passage admission. It exposes the existing passage-search tool name for
a bounded local metadata-only lexical lookup (up to eight current editions).
The returned exact fragment and revision can be read by the standard pager.
This also gives the omit control a genuine search path instead of denying it
access to the corpus. Default automatic retrieval stays unchanged.
The navigation-only mission has its own case identity; 514 and 515 stay
immutable. Successful read receipts still require four distinct actual
target sources, regardless of final answer quality.

Card 516 uses the new `navigation` profile: three cloud models, react,
review and metacognition, ten repetitions, omit/reactive/progressive arms
(270 missions, 1,080 target reads required on full success), context ceiling
131072, catalogue cap 2048, at most 4,320 physical POSTs and an 8 USD
authorization ceiling. It tests a different documentary harness and is not
a direct causal comparison to 514. Scripted controls exercise search → read
four times with omitted and admitted catalogues, verify no prefilled answer,
and require real pager and observer receipts. The campaign observer and
mission remain distinct from the example user harness; no real calls were
made in developing this lot.

## C05v follow-up — campaign 513 (long trajectories, budget-censored)

[Omnitest run 513](https://github.com/ThomasValbret/Omnitest/tree/dcbbe68f30022ab997aef9bdbf26f237082c719b/runs/run-20261220T232844-29203dd518eb1128)
tested SDK `6e09ecd716cb7325fbbf50a6d7152a43d577041e`, plan
`b35692ccfb64aabb4c0bca2797a3e0325b1aac1cacf9c3a0a8c4c750532b6c78`.
The SHA-256 of both the comparison and compressed trajectories matched the
published depth-three manifest. This older design has eight successive
questions per trial, not the autonomous four-source mission of 514/516.

| Arm | Planned | Blocked | Strict | Recoverable | Physical POSTs |
| --- | ---: | ---: | ---: | ---: | ---: |
| Omit | 120 | 26 | 34 | 67 | 1569 |
| Stable before history | 120 | 26 | 36 | 68 | 1396 |
| Lexical before history | 120 | 27 | 39 | 71 | 1407 |
| Reactive before history | 120 | 27 | 45 | 77 | 1336 |

480 planned, 374 resolved (154 strict and 283 recoverable successes), 106
blocked, of which 104 were not launched. Comparison/ledger counted 5,708
physical POSTs and 7,979,661 accounted USD micros under the 8 USD limit.
The last two repetitions have almost no observations (47/48 blocked in
round 9 and all 48 in round 10). These patterns are consistent with budget
censoring; the old public proof maps 104 prelaunch reasons to `other`, so
their exact original reason is not independently recoverable. The symbolic
trajectory's SDK POST metric is not the physical-ledger counter; its cost
field was null. Use the verified comparison for accounting, not an invoice.

Among the 374 resolved trials:
- GPT-OSS 120B: 77/129 strict and recoverable.
- DeepSeek V4.1 Flash: 77/117 strict, 78/117 recoverable.
- Gemma 4 31B: 0/128 strict, 128/128 recoverable. The old strict label
  therefore cannot measure the value of its context strategy without the
  normalized outcome.
- Review: 93/189 strict, 158/189 recoverable; metacognition: 61/185
  strict, 125/185 recoverable. Trace comparison includes 21 cognitive
  stagnation and 15 cognitive authority-denial suspensions at question
  level. Do not equate every suspension with a mistaken policy action.

Reactive versus lexical: among 93 observed matched pairs, 34 both strict
pass, 11 reactive only, 5 lexical only, 43 neither (27 unobserved).
Recoverable: 66 both, 11 reactive only, 5 lexical only, 11 neither.
This supports testing the reactive approach further but does not establish
a universally optimal ranker. The exact plan/case/harness family-fold
cost-aware evaluation has 93 complete blocks, 27 unresolved. For strict
outcomes, 49/61 for the cost tie-break versus 50/61 for the quality-only
rule (1,672,395 versus 1,640,941 accounted micros); 32 abstentions. For
recoverable outcomes, 82/93 versus 83/93 (1,942,158 versus 1,950,449
micros). No evidence to promote the learned policy. Run shorter or
budget-adjusted matched sets if more complete long trials are needed;
do not relabel blocked jobs as model failures.

Follow-up proof retains bounded receipt failure codes, including cost/post
limit exhaustion and credential/configuration refusals, in the comparison,
compact blocked-reason breakdown and symbolic trajectories. The error
diagnostic exposes accounted amount and authorized ceiling without private
ledger contents. Settled physical ledger costs are joined by job identity
into future trajectories; unknown costs stay unknown. Already published
campaigns and cards are not rewritten.


## C05w — recoverable tool contracts and exact documentary pages

The verified 513 trajectories recorded 95 argument-contract denials of
`read_context_fragment` on persistently failed questions and 96 on successful
questions (different populations). In 110/118 failed code questions with a
visible catalogue, the target row was already available at the first
inference. These counts do not identify the malformed fields: the public
proof did not contain raw arguments. They support improving feedback and
measuring recovery, not inferring that numeric strings caused the failures.

- Normalization refusal now returns bounded, schema-derived correction
  guidance (required field, expected type, range, enumeration, length,
  unknown fields). Never echo unrecognized keys, argument values or enum
  members in this guidance. The same strict validator remains authoritative.
- The ordinary default envelope level can convert canonical decimal strings
  to integers **only** on explicitly opted-in, read-only tool properties.
  The built-in pager opts in for `startLine` and `maxLines` alone. Full
  corrected arguments must pass the presented schema and ordinary dispatch
  validation, authorization and budgets. No missing value, guessed reference,
  revision, range clipping, or alternate effect is manufactured. Whitespace,
  validation-only, disabled normalization, and explicit custom registries
  retain their previous transformation rules. The receipt and private session
  preserve the original/effective arguments; public proof publishes only
  the rule, status and fixed rejection categories. Integral JSON numbers
  such as 2.0 are read at their actual line instead of Nim's fallback line;
  requests outside the actual fragment return an explicit range error.
- Metacognition distinguishes bounded private digests of changing no-effect
  argument-contract attempts from identical repetitions. Three identical
  failures still suspend; at most four consecutive contract-failure turns
  with changing attempts are admitted before suspension. All other authority,
  unknown effect, budget and read-stagnation rules are unchanged. Public
  traces expose the bounded failure-turn count, never argument digests.
- Scripted ordinary SDK runs exercise default and lower normalization levels,
  exact lines, unknown/missing fields, duplicate keys, overflow, refusal
  after correction, and three distinct failed attempts followed by a valid
  read. These are deterministic regression tests; not evidence of live model
  improvement. Object-wire providers may still refuse malformed JSON already
  in their history; no fabricated valid historical call is introduced here.

Pending live campaigns remain pinned to their original source commits. Their
comparisons cannot establish the effect of this later correction; a subsequent
matched live experiment should record contract denials, corrections leading
to a verified observation, physical POSTs, and remaining authority denials.


## C05x — inventory-aware catalogue relevance and declaration observations

The 513 evidence did not establish that better file ranking alone would
solve the failures: the target catalogue row was already shown for most
failed code questions. This lot addresses two separate, demonstrable
information bottlenecks in catalogue construction and measures the residual
within-file choice, rather than treating an admitted file as an admitted
declaration.

- The existing explicitly selected `crmProgressive` ranker now uses the
  maximum of its mission overlap from the old prefix and from the **same
  bounded authorized inventory**. Code uses all already-admitted declaration
  names in that file, not just the first 4 KiB/64 terms of concatenated names.
  Documents use their existing cached bounded sparse vocabulary (up to 128
  retained terms), not only the handful of tags shown in the compact report.
  Distinct matches saturate at four. The existing exact-edition search and
  coverage adjustments, ordering tie-breaks, permissions and overall byte
  and token ceilings remain unchanged. No larger inventory, provider call,
  source read, pin, or context ceiling is introduced. Inventory sampling
  remains bounded and may still omit a source or a term.
- In the progressive documentary arm alone, mission-matching terms are
  selected from that authorized TF-IDF ordered vocabulary before filling
  the remaining tag slots. The existing tag count and byte ceiling apply.
  This makes some otherwise hidden ranking evidence visible to the agent
  without sending entire documents. Stable, lexical, reactive and explicit
  learned ranking/rendering retain their prior behavior.
- Every admitted code row can now expose its own pre-reordering declaration
  rank, overlap and mission overlap separately from its file-level
  `forecast_features`. The two inventory counts are additive optional
  fields, not a reinterpretation of older data. Stable-mode counts are
  collected for matched observations; missing legacy values remain
  unobserved. Private symbol names, tags, paths and queries are not included
  in public numeric feature projections.
- Depth-three publication also writes
  `2/catalogue-navigation-diagnostics.json` from the already-sanitized
  streamed trajectories. Source evaluation compares the original and wider
  progressive scores on identical shown stable choice sets, with exactly
  one verified chosen edition. Declaration evaluation is conditional on
  the same chosen code edition: compare canonical order against relevance
  and exact read-coverage discount only when a read uniquely identifies a
  shown declaration. It abstains for missing features, invalid locators,
  ambiguous reads or non-stable choice sets. These are observational
  selection metrics, not task-success, causality or a promoted learned
  model. They are also available through the existing offline shadow
  policy report; no NimML dependency or model activation is added.

Deterministic tests select a late 81st declaration beyond the old file
feature prefix and a document whose useful terms were absent from the old
visible tag list, exercise the unchanged comparison arms, exact authority,
budget and sanitized proof, and reject ambiguous or missing choice evidence.
A future pinned live comparison should include a stable shown arm as well as
the progressive arm; otherwise these observational comparisons correctly
return zero identifiable choices. Cards 515 and 516 remain unchanged.

## C05y — stage-conditioned catalogue projection

[Campaign 515](https://github.com/ThomasValbret/Omnitest/tree/2f63880a408bc353a1bd8104f542ee527fd09d48/runs/run-20261221T023442-767e766e4af7d0b5)
tested `b81041ffe557683a837b29744a1b299641351faf`, not C05x. Its depth-three
compressed trajectory and comparison checksums matched the publication
manifest. All 360 trials settled, 3,503 physical POSTs, 3,388,266 accounted
USD micros (not an invoice). Omit 58/120, reactive 34/120, progressive
29/120 strict artifact successes; identical recoverable outcomes. Model
and harness breakdowns differ: GPT-OSS 120B omit 30/40, reactive 14/40,
progressive 11/40; DeepSeek 15/40 in every arm; Gemma 13/40, 5/40, 3/40.
All 105 cognitive authority suspensions occurred in metacognition, 51 at
its first step. The 239 failures also include 81 max-step, 51 tool-budget,
and two stagnation suspensions. All shown catalogues had the first target
file initially ranked first or second; this does not prove that the agent
understood either target. Review alone also regressed with a shown
catalogue. No authority rule is weakened in this experiment.

The earlier question-driven and investigation tasks are not the same
repair mission; 515 does not refute their observed context gain. The new
explicit cycle arm changes only the display policy relative to progressive:
same order and full authorized inventory, but stage-limited whole files,
declarations and documentary tags; fixed configured placement, no cumulative
catalogue history. The stage reflects the most recent settled batch of
observed actions; it is not a semantic task plan or a claim of test success.
Limits are initial experimental heuristics, not a learned optimal policy.

The `cycle_paired` campaign plan compares progressive and cycle at each
chosen non-omit placement, with one common omitted control. For repair,
use the same three models, two architectures, two cases and ten repetitions
per arm: 600 missions / 9,600 maximum physical POSTs with both before-history
and before-decision placements. Those positions are distinct in a one-user
mission; before-latest-user and before-history normally coincide there.
Budget ceiling 8 USD, not a promise of complete coverage. Existing cards
remain pinned. The generic matched tradeoff evaluator accepts the cycle
arm; depth-three observation publishes a closed-vocabulary `cycle_stage`
per admitted row and counts projection rows/tokens by stage in the
depth-two navigation diagnostic, without declaring unknown stages observed.
The existing neural feature width and qualification stay unchanged. No
provider calls, training, authorization or Omnitest changes in this lot.


## C05z — objective-conditioned catalogue and verification projection

The 514 directed code-recovery results (0/60 omit, 21/60 reactive, 22/60
progressive; Gemma 0/20 versus 20/20 for both shown arms) motivate a local
objective hypothesis, not a claim that the same ranking improves autonomous
repair. Campaign 516 also found the progressive arm economical for
documentary navigation, while 515 regressed on repair. Leave 517's pinned
cycle/placement experiment untouched.

The new `objective_paired` plan separates five arms at one fixed shown
placement: omit, progressive, cycle, objective, objective_adaptive. The
new `objective-repair` corpus profile uses two distinct case IDs, analogous
to the original two repair missions but with an immutable public test
declaration file containing sample checks for every subject. The independent
host verification grammar, hidden samples, two editable targets and
final-snapshot receipt rules are unchanged. Original repair digests and
the `repair` profile are unchanged. The test file is a normal navigation
resource, not an instruction in the consumer harness, and is never executed
as candidate code by the host oracle. Ten repetitions, three cloud models,
two architectures and two cases produce 600 trials (9,600 physical POST
ceiling); the 8 USD ledger may censor coverage. Separate reports count
actual objective-origin and stage occurrences, focused rows, verification
candidate rows and token observations. This measures a bounded advisory
heuristic, not learned-policy promotion, and the fixture is not a full
general-routine autonomy benchmark.

No model calls are made in ordinary CI. The objective variants are opt-in.


### C06a — One-hop relational projection (campaign 519)

The paired `relational_paired` plan holds the same objective-repair
case IDs, corpus digests, architectures, model editions, window, placement
and ceilings as the objective-adaptive experiment, comparing omit,
objective-adaptive and relational. Three models, two architectures, two
cases and ten repetitions yield 360 missions (5,760 maximum physical
POSTs, $8 ledger). This deliberately isolates the ranking/display change.
The public sample-check names exercise the naming-convention arm; the
cross-file signature association is qualified by deterministic discovery
and prompt controls, not by a realistic compiler dependency campaign.
Relation counts are retained at depth 3 and aggregated in navigation
diagnostics, alongside the prior objective projection counters. The
existing neural feature schema is unchanged; counts are collected for a
future versioned learner, not silently used as training inputs.
No real model result or superiority is claimed until the campaign runs.


### C06b — Multilingual repair panel (revised cards 518 and 519)

Both unlaunched cards use the new `multilingual-repair` corpus; card 517
and all old fixture IDs and digests are unchanged. The Nim SDK harnais is
the same ordinary `codeWorkModules` composition, with language-specific
sources and an external approved verifier; model instructions are supplied
as the mission, not through a test-specific system prompt. Six Python
families (affine, cap, floor, floor division, modulo, threshold) and one
each of TypeScript, JavaScript, Rust, C and SQLite SQL are balanced within
their exact case/model/architecture/arm blocks; Python is 6/11 of the
missions. Each mission fixes two hidden-location routines or views among
60 sources plus immutable policy and public sample checks, and must
verify the final snapshot using the approved command. The source grammar
is intentionally narrow (integer constant repair only); this is not a
general software engineering benchmark or sandbox for arbitrary code.

Card 518: five arms (omit, progressive, cycle, objective, objective-adaptive),
five repetitions, three models, two harnais = 1,650 missions, maximum
26,400 physical POSTs. Card 519: omit, objective-adaptive, relational,
same five repetitions = 990 missions, maximum 15,840 POSTs. Each retains
the $8 ledger ceiling; a budget-limited completion is not a full panel.
Both use the exact same corpus identities and fixed before-history
placement. Depth-2 summary additionally separates language and arm.

Native verification reconstructs only the accepted integer grammar
in a host-owned temporary directory; Python, Node (native erasable
TypeScript support), rustc and cc, plus Python SQLite, run independent
public/hidden samples. No candidate repository configuration, arbitrary
candidate code or external service is executed by the verifier. Native
preflight records toolchain versions and runs both positive and negative
real SDK controls for each family; missing or failing toolchains block
before cloud inference. Require Python 3, Node 24 (or a compatible
version with native TypeScript stripping), rustc, cc and SQLite in
addition to the existing Nim SDK toolchain. Omnitest remains unchanged.


### Card 517 — completed matched cycle/placement panel (2026-12-21)

[Omnitest run and proof manifest](https://github.com/ThomasValbret/Omnitest/tree/results/runs/run-20261221T124226-a5518e21dfcaa956), SDK `5fd20b7d2eac74fd77336fd94262a092ac55eb98`, plan `305c1e62e265b424634678028b07cf6d43c21629ec5deade6792d273b8587b6d`.
All 600 planned missions have a receipt (6,179 physical POSTs, $5.699244 accounted). Omnitest's passed status means the campaign runner completed, not that every mission succeeded. 185/600 strict passes, 217 independent hidden passes, 195 agent final-verification passes. The two Nim repair families have nearly identical strict results (92/300 and 93/300).

| Arm | Strict / 120 | Accounted USD |
| --- | ---: | ---: |
| Omit | 51 | 0.979259 |
| Progressive before history | 37 | 1.279480 |
| Progressive before decision | 43 | 1.315396 |
| Cycle before history | 30 | 1.050676 |
| Cycle before decision | 24 | 1.074433 |

Important interaction: DeepSeek review, progressive before history 19/20 vs omit 13/20; Gemma review progressive before decision 15/20 vs omit 8/20, and Gemma metacognition 15/20 vs omit 8/20. GPT-OSS overall omit 21/40, better than every catalogue arm. The cycle policy is not yet a general improvement; this does not qualify the later objective/relational modes. The matched before-history progressive vs omit comparison has 14 catalogue-only passes and 28 omit-only passes (23 both, 55 neither). No single position is empirically optimal for all models/harnais.

The 415 failures break down by run code: 163 step limit, 156 cognitive authority denial, 94 tool call budget and 2 stagnation. All 156 cognitive authority stops are in metacognition (57/300 strict vs review 128/300); 93 stop on the first step. Depth-3 replay shows first security denial: 97 `scopeDiscover` argument-authorizer `tool_forbidden`, 21 `scopeReadFile` technical permission denial, 17 `workRead` permission denial, 13 `scopeDiscover` technical permission denial, 5 `workEdit` permission denial, 3 `scopeReadFile` argument-authorizer refusal. These are not evidence of incorrect catalogue ranking by themselves. Absolute scoped paths and relative work paths use different contracts; traces do not retain raw arguments, so the exact invalid path cannot be inferred. First qualify path/reference guidance and bounded recovery from non-effect input mistakes; do not broaden workspace authority or suppress genuine security denials. Measure the cognitive stop policy separately from catalogue quality, especially before training a selector. Keep omitted controls and per-model/architecture matched blocks.

C06b's Rust CI failure was a verifier prerequisite: host rustup could run the independent tests, while the approved command's isolated HOME could not resolve the rustup proxy. Resolve the real absolute native compiler on the trusted host before invoking the agent; pass it identically to both oracles and retain the isolated HOME. The scripted negative control now requires actual exit 1, not a toolchain failure. Verification receipts include exit code/status; exit 2 is an invalid harness, not a model failure. The original 517 artifacts and historical corpus identities are unchanged.

### C06c — Typed locator contract and matched multilingual campaigns

The 517 observations above motivate separating three wire forms: normalized absolute
scope paths, repository-relative work paths and edition-bound catalogue locators.
Read-only scope tools recognize a relative locator only within an explicitly bound,
single, still-admitted root, or recognize the compact catalogue locator shape. Work
read recognizes the latter shape. No path is rewritten, resolved from a catalogue
reference or executed on a refusal. A genuine forbidden path, traversal, missing
grant or write authorization refusal remains a security refusal. The technical
validator still has precedence over a locator hint. The existing bounded
metacognitive contract-revision policy handles the no-effect error; no independent
retry loop or provider call is added. An already authorized discovery index can
enumerate relative paths, including when guessing an absolute path would be wrong.
The host's technical security policy is unchanged. The exact arguments in 517 are
not known and it is not established that these changes address all security stops.

The adaptive and relational catalogue reports use the same fixed position throughout
a run, with brief navigation guidance for the current phase only when the relevant
work tools are registered. For edits, the source of a revision is workRead; after an
edit or command the guidance favors verification instead of more inventory. The
existing admission byte ceiling and original ranking controls remain in effect.
Depth-three traces export only the typed `path_representation` category, not values;
depth-two navigation diagnostics group observed locator, security and other denials
by model/case/architecture/placement/ranking, including the first denial per stage
and the number of stages with evidence. Missing traces are not zero denials.

Cards 518 and 519 use a common multilingual panel of 11 families (six Python,
one each TypeScript, JavaScript, Rust, C, SQL), three repetitions, three cloud
models and two harnais (review, metacognition). Each block has exactly three arms:
omit, progressive, objective_adaptive (518); omit, objective_adaptive, relational
(519). Gemma uses before_decision; DeepSeek and GPT-OSS before_history. This
fixes placement within each model and block, not across models. Omit stays present
even for GPT-OSS; its historical result does not justify removing the test.
The per-model placement is a hypothesis from 517, not a learned optimum.
Each card has 594 missions, 324 Python and 54 per other language, 9,504 maximum
physical POSTs, 16 steps per mission, 131,072 context tokens and a hard USD 8 ceiling.
At 517's mean cost this would be about USD 5.64 each; completion within budget is
not guaranteed. The smaller panel drops the four-mode intermediate ablation in
518 to leave headroom and improve matching between campaigns. Three repetitions
per case/configuration are descriptive, not sufficient for narrow per-language
significance. Existing plans without the explicit model-placement option retain
their original arm construction. No Omnitest change is necessary: recipe parameters
are ordinary public string lists. Do not mix the unstarted old 518/519 pins with
the new source or reuse an authorization from a different plan.

### C06c preparation repair — TypeScript toolchain portability

518 and 519 stopped before a plan or provider authorization existed. Their
compilation, scripted controls and six Python controls passed on the operator's
Nim 2.4.2 / Python 3.14.10 / Node 24.22.2 host. Both stopped at the TypeScript
negative oracle with `ERROR execution`; the other language controls were not
reached. Do not treat this as model failure or discard the TypeScript cases.

Use an explicit TypeScript ESM file (`.mts`) for host-generated native Node
tests. Select a backend using a separate fixed TypeScript witness, first direct
Node, then its explicit strip-types flag, then an already installed `tsc`
compiler with strict checking and isolated CommonJS output. The latter is not
a JavaScript substitution, network install or execution of candidate source.
If no backend works, fail the toolchain preflight before compiling the worker.
Freeze the selected backend in the toolchain section of the plan; when using
`tsc`, record its version as well. Each verifier independently checks the
available toolchain in its isolated environment. Never retry a failed actual
assertion using another backend. The existing negative control still requires
exit 1 and positive controls require the independently verified results.

Use the same 518 and 519 numbers only for the unsubmitted preparation attempts,
pinning a corrected source revision and preserving failed output directories.
The original corpus, ranks, placement assignments, 594 missions per card and
USD 8 ceilings are unchanged. No cloud requests are required for qualification.

### C06d — bounded concurrent campaign execution

Omnitest controls local execution capacity across ordinary commands and
recipes. Do not edit or resume cards 518 and 519 under this new configuration:
their already submitted plans retain the old sequential worker and queue.

After those campaigns finish and both changes are installed:

    omnitest set max_parallelism 10
    omnitest config nimagent parallelism 10

For a new recipe, the explicitly reviewed parameter `"parallelism": 10`
is passed as `--parallelism 10` in prepare and live. The settings and plan hash
freeze this maximum (omitting it retains the existing serial behavior/hash).
The frozen limit must fit Omnitest's actual `OMNITEST_PARALLELISM` grant before
any paid operation. A locally invoked direct CLI can authorize its own width
but does not share the Omnitest slot pool.

At C06d, the catalogue coordinator used bounded waves, one private workspace, one
gateway and one durable receipt per mission. Ledger reservations remain atomic
before each physical POST. Only the coordinator writes campaign summaries,
ordered by the original plan. A physical 429 reduces later wave width, never
retries a POST or repeats an existing mission. A fatal harness error stops
admission of later waves; already-started work is cancelled/settled without
refunding unknown reservations. The comparison records the actual wave width
per observed mission, not a guarantee of simultaneous provider requests.
All other campaign families default to serial behavior. For newer campaigns,
see C06l below, which removes the wave barrier.

Omnitest's same-project FIFO and distinct plan budgets remain in force:
one active recipe may now use all ten granted slots. Different hosts/state
directories and native adapter campaigns do not share the ordinary slot pool.
Do not compare latency from sequential and parallel runs as if controlled.


### C06e — Coverage-aware catalogue projection (future card 520)

Do not reinterpret 518 or 519 while they are still executing. The hypothesis
is that an autonomous multi-target repair can lose a second useful source
when several files share the same high-scoring vocabulary. Add an explicit
`crmCoverage` arm derived from objective-adaptive, for both code and documents.
On the same authorized inventory, count distinct mission and local-objective
terms (up to 64 each) from visible features and the complete bounded
declaration/sparse-vector inventory. Assign deterministic transient bit
positions; no term text, masks or new permissions enter the proof or session.
The normal objective-adaptive score is retained. Greedily re-rank at most
16 of the first displayed candidates, preferring new term coverage and
modestly weighting matches in at most half/quarter of candidates. Bonus
capped at 16, objective novelty weighted slightly more than mission novelty.
Already selected terms gain no further novelty bonus; original scores and
stable ties control the rest. No new index, model call, extra context budget,
relation inference or neural-model upgrade. Unknown features fall back
stably; a source can still contain matches not rendered in the prompt.
Code declaration ordering, signatures, test guidance and fixed per-model
placement remain those of objective-adaptive. Documentary tags still use
the same objective-first sparse-vector selector.

Depth-three evidence exports bounded per-source counts of covered mission
and objective terms, NOT which terms, masks, union-of-terms across rows,
nor proof of relevance. Depth-two totals aggregate observed row counts
and sums (multiple declarations of a source may contribute repeatedly).
The current neural tensor shape remains unchanged; a future versioned
learner may evaluate these new observations independently.

The new `coverage_paired` plan compares omit / objective_adaptive / coverage
at the same model-specific placement, exact corpus edition, harnais and
budget. Proposed card 520: 11 multilingual repair cases, 3 repetitions,
3 models, review and metacognition, 198 matched blocks, 594 trials (324
Python, 54 each TS/JS/Rust/C/SQL), 9,504 maximum physical POSTs, context
131,072, 16 steps, USD 8 ceiling. Explicit parallelism 10 requires
Omnitest's grant of 10; the grant cannot affect older pinned cards.
Compare quality and cost within matched blocks; report censored trials,
actual widths and throttling separately. Parallel latency cannot be
compared as a controlled effect with old serial campaigns. This proposal
does not establish observed live improvement and must not automatically
launch before 518/519 complete and their results are examined.

### C06f — Action handoff (campaign 522 follow-up)

[Campaign 522 published evidence](https://github.com/ThomasValbret/Omnitest/tree/results/runs/run-20261223T015800-80db6ffe33712287),
source `4c7ca7b`, relational panel: 396 scheduled trials,
394 determinate, 132 strict passes, 262 failures and two indeterminate
Gemma responses. Accounted expense USD 5.261267, 4,747 physical POST
reservations. Strict success is not merely the hidden oracle: it also
requires the expected agent-side completion evidence.

| Model | Omit | Objective adaptive | Relational |
|---|---:|---:|---:|
| GPT-OSS 120B | 26/44 | 8/44 | 3/44 |
| DeepSeek V4.1 Flash | 28/44 | 29/44 | 29/44 |
| Gemma 4 31B (determinate) | 4/43 | 1/43 | 4/44 |

In 130 fully determinate matched blocks, omit/adaptive/relational achieved
58/38/36 strict passes. Across GPT-OSS's 44 trials per arm, average observed
read actions increased from 1.82 to 5.84 and 7.25; exact repeated ranges
averaged 0.02/0.36/0.50. Mean first-edit inference among trials with edits
moved from 7.79 to 8.88/8.73. The relation arm does not improve the initial
target rank over adaptive. This suggests excessive continued inspection,
not proof that additional reads causally reduce success. 206 of the 262
failures exhausted the step or tool budget. DeepSeek, conversely, maintained
29/44 with adaptive at lower accounted cost (USD 0.700385 vs 0.908522 omit).
Two repetitions per exact case do not justify autonomous policy promotion.

Card 523 freezes the coverage ablation on main `4c7ca7b`: omit/adaptive/
coverage, 396 trials, USD 8 ceiling, 10 granted parallel slots required.
Do not update its recipe or pinned revision after launch.

The next explicit rank setting `crmHandoff` keeps adaptive ordering
(including verification scoring) and changes only the display policy:
after an edition-bound read with an exact focus still in the authorized
inventory, 3 sources / 1 detail; after edit or command, 4 / 1.
An absent focus, unknown state, exploration, search and recovery retain
adaptive limits. Code signatures and documentary tags use the same
authorized metadata and byte/token budgets; placement does not move.
The host navigation hint refers to the previous result and existing
revision, then verification if authorized. It is advisory, never a new
execution requirement. Test harnesses still use SDK modules only.

The new `handoff_paired` plan compares omit / objective_adaptive / handoff
within frozen matched blocks. In addition to strict pass, cost and
provider uncertainty, inspect time to first edit, valid edits, read counts,
repeated ranges, actual completed verification, step/tool budget and
stage-specific projection sizes. Do not treat fewer reads alone as a
success or assume the 3/1 and 4/1 ceilings are optimal. Retain the same
neural input shape and expose handoff's ordinary objective/stage evidence
without relation or coverage-only features.

### C06g — stage-selective presence and matched panels

The 524 card remains frozen on the merged handoff lot (omit, adaptive,
handoff). This lot introduces an explicit orthogonal stage mask and
`action_silent`, with exactly zero report text and zero catalogue rows in
hidden decisions. The new mode uses objective-adaptive ordering and limits
where visible, not the handoff's shortened report. Unknown/recovery stay
visible; the current stage derives from the most recent settled tool batch,
including unclassified batches, rather than a stale earlier read.

The plan generator supports two additional choices:
- `action_silent_paired`: omit, objective_adaptive, coverage, handoff,
  action_silent in each matched model/case/repetition/architecture block.
- `catalogue_panel`: omit plus all eleven deterministic ranking/presence
  modes (stable, lexical, reactive, progressive, cycle, objective,
  objective_adaptive, relational, coverage, handoff, action_silent). It
  excludes trained policies because no universally verified learned profile
  exists. Each non-omit selected position is crossed with every mode; a
  fixed model-to-placement mapping remains available.

Neither choice silently raises the ledger budget or runs a model. A full
panel requires proportionally more trials; incomplete blocks must be
reported as censored, not treated as failures. Public trajectory evidence
records stage-suppressed manifests explicitly with zero catalogue tokens;
source-choice credit still requires admitted rows, not invented negatives.
The same generic SDK harness and existing Omnitest parallel grants apply.

### C06h — campaign 524: search-first versus catalogue-first

Verified depth-3 report:
https://github.com/ThomasValbret/Omnitest/tree/results/runs/run-20261223T051038-199b33b92c106e09
Plan a5d31afd7546921ca3e8fe22048d42575c908cef16f7329b22ded0d38e9edf09,
SDK 96545dc314ca129a91ff6deb3d2dbba1844aceb4.
396 trials, 138 strict, 249 failed, 9 indeterminate (Gemma omit; transport);
4570 physical reservations, USD 5.122773 accounted against USD 8 ceiling.
No model digest was observed.

| Model | Omit | Objective adaptive | Handoff |
|---|---:|---:|---:|
| DeepSeek | 21/44 | 32/44 | 32/44 |
| GPT-OSS | 43/44 | 3/44 | 1/44 |
| Gemma | 0/44 | 2/44 | 4/44 |

DeepSeek handoff retains strict quality while reducing accounted cost
(0.643765 vs 0.676984 USD). The 9 opposing matched outcomes each way do
not establish superiority over adaptive. Review/metacognition split was
20/22 vs 12/22 for handoff, and 19/22 vs 13/22 for adaptive. The effect
is architecture- and model-dependent, and these are finite fixture panels.

GPT-OSS first requested searchDiscovery in 41/44 omit missions versus
10/44 adaptive and 8/44 handoff; first requested workRead in 0/44 versus
34/44 and 36/44. Observed workRead receipts averaged 2.57 / 6.57 / 6.34.
The first visible oracle-target row ranked 7 or 8, yet both catalogue arms
eventually read the target in all 44 missions (verified same-trial alias
join); hidden repair oracle passed 44 / 5 / 4. Thus mere target discovery
does not explain the collapse. Neither these trajectories nor a changed
first action prove a causal mechanism. A search-gated ablation tests whether
normal first decisions preserve the useful autonomous strategy.

Card 525 is frozen on merged C06g (660 planned trials, 132 matched blocks,
five arms, two repetitions, ten granted parallel slots, USD 8 ceiling).
It is not edited by this lot. Given the 524 cost, it can be budget-censored.

The next plan choice `search_gated_paired` compares omit / adaptive /
action_silent / search_gated in otherwise identical blocks. The last two
differ only in initial exploration presence, including restoration after
recovery. The full deterministic panel now supports twelve non-omit modes.
All arms in the next revision share improved logical outcome observation
from dispatch; the 525 predecessor is immutable. No provider calls occur
during preparation of this lot.

Depth-2 navigation diagnostics at proof depth 3 additionally summarize first
requested tools, exact repeated reads, edits, verified repairs, hidden
oracle outcomes, and first-target reads only when the verified first
manifest identifies that target. Missing receipts and invisible targets
remain unobserved, not negative labels. These diagnostics are aggregated
from existing sanitized trajectories and no path or result text is exported.

### C06i — decision-level catalogue exposure and observed continuation

Use observed 525 evidence to select a targeted presence ablation; do not promote a default ranker or retrain automatically.
Instead, make the next test able to distinguish the catalogue seen during a
decision from the action taken afterwards. At proof depth 3 the same
verified symbolic trajectories now generate an additional depth-2
`catalogue-decision-diagnostics.json` (schema /1).

A sample joins a unique inference-start action to the exact manifest alias
in the same question stage; a manifest built but not joined to an inference
is explicitly counted, not a model exposure. The earlier batch is
reconstructed only from linked requested tools and terminal events before
the next inference boundary. It is an observed batch **not** an estimate of
the SDK cycle stage. Thus the omit arm can be compared after an observed
search/read/edit/command even where the SDK stage is unobserved. The actual
SDK cycle stage comes only from unanimous admitted row metadata or valid
suppression metadata. Missing/mixed stages stay unobserved. Configured and
effective placement, layout, estimated catalogue/prompt/tool/source tokens
and row counts remain separate; no unobserved count is imputed to zero.

Only linked requests and unique matching terminal receipts produce outcome
counts. Dispatch completion without a logical receipt is `dispatch_only`,
not successful work; a completed inference with no linked dispatch is
`none_observed`, not a correct final answer. Exact repair receipts count
verified edits and passed/failed verification separately. Duplicate,
foreign, contradictory or missing joins are censored with coverage counters.
Every group retains provider/model/digest (if observed), case, architecture,
exact hash-verified harness descriptor identity, context/catalogue/step/tool
ceilings, planned arm and effective placement. No raw action, path,
prompt, command or source text is exported; no final success duplicated as a
label for each step or causal credit assigned to observed outcomes.
The decision diagnostic itself changes neither the catalogue nor the tools.
The optional presence ablation below adds no NimML import, authority, paid
call or Omnitest change.

Retrospective replay of the published 524 gzip SHA-256
`8e7fa204c7fea60904b0bfc318e22ad166373e4b33b074e9af5dff0f445fb8c0`
verified the source/plan and all 396 trial identities: 4,570 manifests,
4,549 inference starts joined to their exact manifests, 21 unjoined
manifests, nine missing stage traces, 1,108 aggregate groups. For GPT-OSS,
first requested workEdit after an observed read batch:

| 524 arm | After-read decisions | First requested workEdit | First requested workRead |
|---|---:|---:|---:|
| Omit | 113 | 40 (35.4%) | 41 (36.3%) |
| Adaptive | 302 | 37 (12.3%) | 165 (54.6%) |
| Handoff | 280 | 32 (11.4%) | 133 (47.5%) |

These are decision counts, not independent trials or matched counterfactual
states: differing previous trajectories select different populations.
They corroborate a navigation-to-action bottleneck but do not establish that
suppression causes better repair. Evaluate a future learned presence policy
on held-out matched missions and report strict success and cost, not just
this conditional action frequency. The standalone reader can retrospectively
reaggregate one published gzip with the SHA-256 from the Omnitest manifest:

```sh
python3 scripts/qa/catalogue_decision_diagnostics.py catalogue-trajectories.jsonl.gz \
  --observations-sha256 <verified-evidence-sha256>
```


#### 525 outcome and targeted 526

Published 525 evidence: [Omnitest run](https://github.com/ThomasValbret/Omnitest/tree/adac901a914b42a9e51624583c52a7b2f05c4a77)
`run-20261224T102615-38da6e7d46be101e`, source
`3adfe5b1eaa604a257377894392d052ad960f998`, plan
`895d0ecf0b1f8949f02c54f06a9e7a28f07a1c63978be9a35cca601bf499138e`.
Verified summary SHA-256
`99ba147297e2f35b3f34964a306c798c36861e3995bb38ac86fbb1ff695b7f69`
and full trajectory gzip SHA-256
`62cc7f5a98108b3ef5392b1db9cb7b46fd570e40b7ad73f4ab92121f96f4550a`.
660 planned trials: 183 strict passes, 424 failed, 47 blocked and six
indeterminate; USD 7.541104 accounted, 7,389 physical POST reservations.
Report planned-cell strict passes separately from paired determinate cells:

| Model (44 planned per arm) | Omit | Adaptive | Coverage | Handoff | Action silent |
|---|---:|---:|---:|---:|---:|
| GPT-OSS | 33 | 10 | 3 | 2 | 5 |
| DeepSeek | 17 | 22 | 25 | 29 | 20 |
| Gemma | 2 | 5 | 4 | 4 | 2 |

On matched determinate cells GPT-OSS omit vs adaptive is 33/44 vs
10/44 (26 vs 3 discordant); omit vs action silent 33/44 vs 5/44
(30 vs 2). DeepSeek omit vs handoff is 13/29 vs 27/29 (2 vs 16);
handoff vs action silent 27/29 vs 16/29 (12 vs 1). In the 27 DeepSeek
blocks with all five determinate, strict passes are 13/18/17/25/15
in table order. Do not equate blocked/indeterminate to failure.
No model digest was observed.

Decision replay verifies 660 rows and 640 attempted stages: 7,416
manifests, 7,382 exact inference-start joins, 34 unjoined manifests,
six missing stage traces, 1,821 groups. After an observed read batch,
GPT-OSS action-silent suppressed decisions first requested searchDiscovery
156/212 and workEdit 18/212; omitted decisions 19/142 and 31/142,
respectively. This is a conditional, trajectory-selected observation,
not independent paired evidence or a causal credit assignment.
Initial and post-search catalogue exposure may still shape repeated
navigation even when later action stages are silent.

Introduce opt-in `crmRecoveryOnly`: the same adaptive ranker and
projection as search-gated, now also silent after search, always
fail-open for recovery, unobserved stages or unavailable query.
No change to the default or to placement. Compare against handoff
(the DeepSeek lead), action silence, search gate and omit.

Revised card 526 uses `recovery_probe_paired`: omit / handoff /
action_silent / search_gated / recovery_only. Focus on the two models
with opposed responses (GPT-OSS and DeepSeek); defer Gemma, not a
model ban. Eleven multilingual repair cases, two architectures,
two repetitions, 88 matched blocks, 440 trials, 7,040 maximum
physical POST reservations, ten granted parallel slots, 131,072 context
tokens and USD 8 ceiling. Both non-omit model placements remain
before_history; catalogue cap 2,048 and 16 steps. The smaller panel
reduces budget censoring risk but cannot guarantee completion.
Run on the integrated exact C06i revision; card 525 is unchanged.
No new live result or causal improvement is claimed.

### C06j — cross-family catalogue selection, without further inference

The existing exact-case placement/ranking learner cannot score 525:
there are only two repetitions per case and it needs at least five
complete training blocks. The published `catalogue-tradeoffs.json`
nevertheless contains verified all-arm matched counts for each exact
case/architecture/model. C06j adds a separate **shadow** evaluation of
whether that policy choice transfers to another repair family. It does
not train a source ranker, change an agent configuration, prescribe a
model default or treat its observations as step-level causal credit.

The six multilingual semantic families (affine, clamp, floor, divide,
modulo, threshold) form the holdouts. All languages and repetitions
of the held-out family are excluded from training; e.g., no Python
affine result trains a choice tested on Rust affine. Training requires
at least two distinct remaining families and five complete matched
blocks, with at least one successful observed arm. Average each arm's
within-family success fraction with equal family weight, preventing
the six affine language variants from counting as six task families.
Use exact rational comparisons; omit wins ties. The test only scores
the chosen arm and omit on the same held-out blocks. Unmatched,
unresolved or incompatible cells remain censored under the original
matched tradeoff contract, not labelled failures.

The cohort changes only the case dimension of the verified tradeoff
profile: exact provider/model, architecture, neutral harness
descriptor, harness revision, model edition (or single frozen plan
when unknown), plan/lane and candidate matrix remain separate.
Unknown/non-multilingual cases are not assigned invented families.
Pair cardinality, all-arm coverage and arm marginal consistency are
checked before transfer. Report discordances, full training family
support, the selected and tested held-out cells, and directionally
correct observed resource deltas (all resolved attempts and both-pass
attempts separately). Missing resource values are not interpreted as
zero; a self-comparison with omit contributes no measured resource
contrast. Strict and recoverable oracle labels remain separate.

Existing campaigns require no new execution or full comparison download:

```sh
python3 scripts/qa/catalogue_family_transfer.py catalogue-tradeoffs.json \
  --tradeoffs-sha256 <verified-evidence-sha256>
```

With proof depth 3 on future revisions, `catalogue-family-transfer.json`
is automatically published at depth 2 from the same matched aggregate
and carries its exact byte SHA-256. Incompatible evidence records
unavailable, not an invented result. The currently running 526 remains
frozen; its existing tradeoff artifact can be replayed after publication.

#### Retrospective 525 (same published run, no paid requests)

Source `catalogue-tradeoffs.json` SHA-256
`5c8f65c158f97591a6e127dd8384f52b3d251668e623ee62c34ffeeea9b293f4`,
verified against the Omnitest evidence manifest at results commit
`adac901a914b42a9e51624583c52a7b2f05c4a77`.
The original exact-case evaluator had zero scored blocks; 109/132
all-arm blocks were complete. This replay scores all 109 in 36
family holdouts (23 remain incomplete). Strict outcome:

| Model | Architecture | Held-out matched blocks | Selected successes | Omit successes |
|---|---|---:|---:|---:|
| DeepSeek | Metacognition | 14 | 13 | 7 |
| DeepSeek | Review | 13 | 12 | 6 |
| GPT-OSS | Metacognition | 22 | 19 | 19 |
| GPT-OSS | Review | 21 | 14 | 14 |
| Gemma | Metacognition | 21 | 0 | 2 |
| Gemma | Review | 18 | 3 | 0 |
| Total | | 109 | 61 | 48 |

17 selected-only successes, 4 omit-only; recoverable is identical on
these matched observations. DeepSeek selects handoff in all 12
architecture/family folds and GPT-OSS selects omit in all 12. Gemma
remains weak and differs by architecture. Across 62 non-self
comparisons with settled usage, selected minus omit consumes 1,306,916
fewer prompt tokens and 104 fewer physical POST reservations, and
218,395 fewer accounted USD micros; completion tokens increase by
8,322. The 11 both-pass non-self comparisons account for 38,852 fewer
USD micros. These are matched resource deltas, not the cost of
retrospective training or a promise of future savings.

Interpretation: this is retrospective cross-validation on a small,
related synthetic fixture corpus, with selection and model aliases
limited to the original frozen plan. It does not measure transfer to
a new repository, model edition, unseen harness, documentary task or
long autonomous mission, and cannot determine the causal effect of
an individual catalogue exposure. Do not deploy the chosen policy or
use this as a neural improvement claim. Validate independently on a
later frozen campaign; future neural learners can use the same
case-family split and compare against this simple baseline.

### C06k — one matched panel across task regimes, placements and harnesses

The 501–526 history shows that directed retrieval, autonomous navigation and
code repair are different regimes. Gemma's 517 Nim repair improvement at
`progressive/before_decision` (30/40 strict versus 16/40 omit) must not be
silently dropped because its later multilingual performance was poor. The 526
results motivate `handoff` and `recovery_only`, not a model default. Testing
only a different predicted winner per model would confound model and arm.

The native worker already implements the required cases and modes. No new
harness, tool, permission, default catalogue projection, model-specific SDK
policy or NimML dependency is introduced. C06k generalizes the experiment
planner without duplicating that runtime:

- `--cases CASE ...` selects unique existing frozen fixture IDs instead of a
  whole corpus profile; known source digests and native/host oracles remain.
- `--arms PLACEMENT=RANK ...` declares the exact common matrix with one
  `omit=stable` control. It cannot be combined with legacy placement/ranking
  expansion or per-model placement. No `learned` mode is admitted here.
- `--trajectory-max-steps N` optionally limits each externally directed
  request separately from `--max-steps` for single-request autonomous work.
  The physical POST and tool ceilings are computed **per case**, with at most
  64 physical POST reservations per trial. Explicit panels rotate cases,
  lanes, architectures and arms. Old settings regenerate identical plan hashes.
- Only selected multilingual verifier controls and their actual toolchains are
  required for the mixed preflight. Existing full-corpus preparation remains
  unchanged. The recipe generator and read-only status reader use the same
  frozen settings and selected controls.
- Major-value catalogue campaigns can receive at most USD 15 (15,000,000
  micros); smaller budgets remain explicit and are not raised automatically.
  All five lanes share one provider/global ledger ceiling; concurrent physical
  requests reserve before sending. This is a conservative accounted estimate,
  not an invoice limit on an external account. No new allowance is inherited.

Two new, opt-in Ollama Cloud lanes use direct API names and published uncached
text rates (checked 2026-12-24; USD per million input/output tokens):

| Direct API model | Documented context | Input | Output | Source |
|---|---:|---:|---:|---|
| `glm-5.3-flash` | 1M | 0.15 | 0.50 | [Ollama model card](https://ollama.com/library/glm-5.3-flash) |
| `beam` | 1M | 0.125 | 0.40 | [Ollama model card](https://ollama.com/library/beam) |

Provider-window reservation bounds are conservative; SDK context remains the
same 131,072 tokens for all models, not a claim that the actual context is
filled or that each provider exposes its maximum. The three historical default
models and their original plan metadata are preserved. No cache discount is
assumed. Actual authorized-account availability still must be checked on the
operator host; absent or ambiguous exact identities block the plan rather
than substitute a model. No local Ollama server is used.

#### First external request versus complete trajectory

`catalogue-trajectory-contrasts.json` is automatically published at depth 2
when depth 3 provides the verified symbolic trajectories. It joins them to
all scheduled cells and reuses the all-arm verified harness/model/plan
contract. Strict and recoverable verdicts are separate. It records planned
blocks and exclusion reasons per exact cohort; every pair is evaluated on
the same all-arm complete block set. For directed multi-request tasks, the
first-request contrasts and full-trajectory contrasts use the **same** subset
where the first verdict is known for *every* arm and trajectory-wide authority
is valid. It also reports initial-to-whole transitions. A missing, conflicting
or unknown first label is unobserved, not a failed answer. An autonomous
single-request mission is deliberately not labelled as one inference or one
ReAct step: only its full-mission contrast is applicable. All profiles retain
model, edition or frozen plan fallback, exact neutral harness, case, and arm
identity. This is observational task-level evidence, not step-level causal
credit or a deployable learned policy.

Offline replay with both manifest-verified hashes:

```sh
python3 scripts/qa/catalogue_trajectory_contrasts.py \
  catalogue-trajectories.jsonl.gz catalogue-comparison.json \
  --observations-sha256 <trajectory-sha256> \
  --comparison-sha256 <comparison-sha256>
```

#### Campaign 527 — high-value screening and historical replication

Five models (GPT-OSS 120B, DeepSeek V4.1 Flash 1017, Gemma 4 31B,
GLM-5.3-Flash, Beam), three native SDK constructions (`react`, `review`,
`metacognition`), five arms, eight exercise IDs, two distinct repetitions:
240 matched blocks, 1,200 trials, 28,800 maximum physical POST reservations,
10 simultaneous agents, USD 15 maximum shared. Each model/harness/arm has 16
scheduled observations across eight cases, but only two per exact case; this
is a broad screening/replication panel, not definitive per-case inference.

| Regime | Exact fixture IDs | External requests / max SDK steps per request |
|---|---|---:|
| Directed code/document | `catalogue-code-varied`, `catalogue-documents-varied` | 3 / 8 |
| Longer directed document | `catalogue-documents-long` | 8 / 8 |
| Autonomous document navigation | `catalogue-documents-navigation-mission` | 1 / 16 |
| Historical autonomous Nim repair | `catalogue-code-repair` | 1 / 16 |
| Autonomous Python repairs | `catalogue-code-repair-python-affine`, `catalogue-code-repair-python-clamp` | 1 / 16 |
| Autonomous TypeScript repair | `catalogue-code-repair-typescript-affine` | 1 / 16 |

Common arms: `omit=stable`, `before_history=progressive`,
`before_decision=progressive`, `before_history=handoff`,
`before_history=recovery_only`. Progressive position can be contrasted with
ranking held fixed; the other two modes can be contrasted against it at
before_history. They are whole runtime policies; this alone does not isolate
the causal contribution of each individual phase or ranking feature. The
first directed request is not a dedicated single-inference fixture.

Budget planning estimate: about USD 10.39 from observed settled token means on
these same cases in published 505–526 trajectories (results commit
`34c7bcd0ba93779cc9cdf5862faa1e14239f880c`), priced without cache discounts.
For the two new models, the mean token usage of the three historical models
on each case is only a proxy, not a measurement. The USD 15 ceiling leaves
about USD 4.61 margin; completion is not guaranteed. Budget/availability or
invalid-harness outcomes are censored rather than counted as model failures.
The selection is synthetic and narrow: the richer real project/dependency
missions, standalone one-inference exercises and remaining languages require
later independent panels. No C06k live run is claimed until the operator
approves the exact plan. Earlier cards are not modified.

### C06l — continuous bounded dispatch (future campaigns)

The C06d wave barrier is replaced in newly prepared plans by continuous
admission, with at most the reviewed parallelism grant outstanding. A free
slot admits the next job without waiting for slower siblings. Each model lane
keeps its own frozen FIFO; the scheduler prefers the lane with the fewest
outstanding jobs and breaks ties by the frozen plan index. Thus grouped slow
models cannot fill every slot while faster models are queued. Unused capacity
is redistributed when a lane drains. Completion is reported as it occurs;
final/exported receipts are ordered by the original plan, including on resume.
The worker binary is still built once during preparation, not per job.

`execution_parallelism` records the effective admission cap at dispatch,
bounded by the remaining/outstanding work, not the instantaneous number of
provider requests. `execution_lane_parallelism` records the outstanding count
for that model lane at admission, and `execution_admission_index` the order
within a dispatch invocation (previous receipts retain their original values
on resume). A completed mission carrying a durable HTTP 429 reduces
subsequent admission capacity before refill; in-flight work is not replayed.
Fatal harness errors stop new admissions as soon as observed and signal
outstanding workers. Per-POST atomic budget reservations, private workspaces,
provider availability, and the Omnitest capacity grant are unchanged.

The regression suite uses a real SQLite ledger and scripted slow missions
that cannot finish until a replacement has started, including a grouped
two-model plan. This proves removal of the wave barrier and avoidance of lane
starvation, not cloud throughput or a new model ranking. Timing may
change under the new dispatch policy; compare latency only with that caveat.
The already submitted campaign 527 retains its original scheduler and plan.

### C06m — performance diagnosis and operator exclusions

While a legacy (including 527) or current plan is running, use the standalone
read-only observer from this revision, not the SDK checkout pinned in the plan:

    python3 scripts/qa/catalogue_performance.py --card 527 --journals

Use `--output /absolute/plan/output` if card resolution is ambiguous; use
`--state` for a non-default Omnitest home. Add `--detail` for exact
model/harness/case/ranking/placement groups. No import of the agent, provider
call, credentials, file mutation, campaign lock or process signal. The live
snapshot can race progress; missing metrics and unavailable ledger data remain
unknown, never zero. Older plans have SDK journal timing, observed receipt age,
wall time and physical HTTP/ledger outcomes, but no direct provider or ledger
operation latency. Journal timing includes model transport and local overhead;
it is not provider generation time. Verify commands may compile target code.

Future gateways record separate whole HTTPS-call, atomic reserve, and settle
durations with monotonic clocks, including failed calls. The aggregate
`catalogue-performance.json` is staged at proof depth >=2, even when only
verified partial results are available; it contains no prompts, responses,
keys, process IDs, or arbitrary error messages. It reports failed missions at
the physical POST ceiling as candidates for review, not as evidence of futility.

New live catalogue runs enable an owner-only, plan-bound exclusion channel.
Preview before applying, for example:

    python3 scripts/qa/campaign_control.py --output /absolute/plan/output --model MODEL --architecture review
    python3 scripts/qa/campaign_control.py --output /absolute/plan/output --model MODEL --architecture review --apply

Exact case, ranking, placement and job ID selectors are also available. The
operator may monotonically exclude particular jobs: no alteration of the
frozen plan, no new budget, no replay, no refund, and no numerical PID signal.
A POST already admitted concurrently with the request may settle; further
physical requests for the excluded job are refused before reservation. Queued
matching jobs are censored as blocked `operator_excluded`, not model failures.
An active worker may still finish locally or hit its existing deadline.
No automatic statistical pruning is enabled by default; a small pilot can
inform an explicit operator decision, but removing configurations changes
coverage, so the resulting report may not be a complete matched qualification.
Do not use the exclusion command on 527: its pinned coordinator lacks the
capability marker. The separate observer remains safe on that campaign.

### C06n — editor/catalogue panel

The optional `--editor-modes exact hashline patch declared` dimension is
repair-only. A matched block fixes model, fixture edition, cognition,
repetition and editor; catalogue alternatives are rotated within it, always
including its own omit baseline. Editor selection is part of the frozen
job identity and exact-configuration statistics. The declared editor exposes
one tool with a per-call strategy, not an extra selection inference.
All four editors automatically receive anchored work reads and, in the
catalogue arms, verified declaration anchors in catalogue projection.
The comparisons concern whole harness configurations, not an isolated
causal effect of hashing. Record successes, independent verifier evidence,
read counts, concrete edit methods, inference usage, latency and budget.
Missing, excluded or exhausted trials are not treated as model failures.

A major panel may authorize up to USD 20. The Beam lane is not selected
for this panel; use a separate plan for any future slow-model study. The
new MiMo V2.6 Pro Cloud model is opt-in, with a conservative 1M-token
reservation bound and published input/output pricing. Use separate
immutable model cohorts and a host capacity of at most ten slots; never
raise the operator's slot grant from a project card. Separate Omnitest
plans must not be interpreted as concurrent if the project queue serializes
them. No credentials or paid requests are necessary for the scripted editor
controls.

### Independent execution and physical inference capacity

A test worker slot is not a provider request slot. With recent Omnitest,
the operator can configure the host-wide shared capacity independently:
`omnitest set resource_limit inference-ollama=10`. Name the same resource in
each participating campaign with `--inference-pool inference-ollama
--inference-wait-seconds 30` (card recipe parameters `inference-pool` and
`inference-wait-seconds`). The existing `--parallelism` is the maximum
concurrent test workers, bounded by the independent Omnitest model-worker grant (`model_parallelism` /
`max_model_parallelism` in Omnitest 0.7.1, exposed through the compatible
`OMNITEST_PARALLELISM` environment variable). Ordinary Omnitest test slots
remain separate. To run 20 test agents with at most 10 physical calls, grant
20 model workers and configure the shared named resource to 10. The two
limits can be changed independently; the host resource bound can be lowered
without revoking an in-flight call.
An explicitly pooled plan may request up to 64 workers; historical plans
without the pool retain their existing maximum of 10.

The gateway acquires one host lease after request validation and before
the financial reservation and physical POST. It returns the lease after
the upstream response, not after the test. A missing pool fails closed
before model calls; queue expiry is a resource blockage, not a model-quality
failure. The observer records `inference_queue_ms` separately from
`provider_ms`. Worker and job deadlines include the bounded queue time;
provider timeout, post ceilings and financial limits do not increase.
This is cooperative, host-local coordination of participating gateways,
not a provider-side or distributed quota. Other applications and old
unpooled plans are not counted. A single gateway still serializes its own
requests. Do not mix unpooled live campaigns with a pooled campaign if a
single shared physical concurrency ceiling is required.

### C07d search handoff and long trace credit

The [543 protocol and 542 comparison](c07d_search_handoff.md) distinguish
model decisions from individual search calls. Decision groups include
`prior_search_decisions` in the range 0–3, with 3 denoting at least three.
This prefix feature is available in all arms including omission. It
measures exposure opportunities independently of actual admission.

Credit exports use `nimagent.catalogue-credit-dataset/2` for a declared
64-step envelope. The optional NimML reader scales the remaining count
by 63 and restores inference units for evaluation. Version 1 retains its
31-inference scale. The descriptor selects the version before outcomes
are considered. Mixed horizons in one profile are rejected. Only joined,
complete evidence contributes. The transfer observer partitions families
by task variant, keeping directed repairs, mission reports, shell and
delegation settings separate.

### C07e Click editor panel

[Campaign 544](c07e_click_editors.md) uses six separate SDK consumers on
historical Python checkouts, with no catalogue module. It reports editor
choices, argument lengths, strict and functional outcomes, matched token
deltas and the cost of unsuccessful attempts.

### C07f Click recovery pilot

[Campaign 545](c07f_click_recovery.md) retains these six consumers, checks
candidate import failures against an isolated reference and records actual
source changes separately from historical patch size.

### C07g Click anchor presentation

[Campaign 546](c07g_click_anchors.md) compares two ways of presenting the
same numbered anchors. The comparison reports both complete eight-editor
blocks and matched pairs within each Hashline contract.

### C07h Click truncation recovery

[Campaign 547](c07h_click_truncation.md) compares bounded opt-in recovery within two editor contracts.
