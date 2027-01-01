# Context selection, experience reuse and memory capabilities

For a new document agent, import `nimagent/context/corpus` with the ordinary SDK. Discovery, indexing and the decision-time source pins are separate from the evidence a conclusion actually cites. `verifyCorpusCitation` reopens the source and checks scope, subject, revision, fragment identity and the supplied excerpt. An empty or whitespace-only excerpt fails with `excerpt_empty`; a changed revision or an excerpt absent from the live document invalidates that citation (`stale_revision` / `excerpt_missing`). The ledger and task APIs retain explicit dependencies and support selective reevaluation. Source labels apply within a host-admitted corpus. Discovery bounds the number of results and scans the authorized tree.

Optional short composition (`import nimagent/context/citation_compose`) keeps the host's store, ledger, scopes, budget and provider explicit while collapsing discover → attach → `runStructured` → verify-presented-quote → record into a few application lines. `verifyPresentedQuote` refuses excerpts outside the range actually sent and reuses `verifyCorpusCitation` for live revision and access codes. [Short-form receipt](qa/citation_short_form.md)

Optional citable snapshots (`import nimagent/context/citable_snapshot`) register an already-acquired URL/path body into the existing revisioned fragment store with provenance and an injected acquisition clock, then verify a bounded passage against that frozen revision (refuse when a newer edition of the same source is registered). Acquisition stays `httpFetchTool` / bounded HTTP — no generic web discovery. [Contract](contracts/citable_snapshot.md), [receipt](qa/citable_snapshot.md)

Optional documentary ingestion (`import nimagent/context/documentary_ingestion`) admits a bounded local corpus with a replaceable text extractor (no OCR), registers pieces through editable memory with provenance and revision, extracts passages at admission into a catalogue (reading views do not re-walk), tracks modification/deletion with existing withdraw/revalidate, and persists a host-readable revalidation notice artifact. [Contract](contracts/documentary_ingestion.md), [receipt](qa/documentary_ingestion.md)

For a fixed-position catalogue whose displayed content changes with the
current ReAct cycle, select `CatalogueRanking(mode: crmCycle)` in
`projectSearchModule` or `documentaryModule`. It reuses progressive ranking and
reduces the number of sources and details shown after observed navigation
or work actions, reopening the view after a refusal. The full authorized
inventory remains searchable; old projections are not added to conversation.
Placement remains a separate host option. See [runtime contract](contracts/runtime.md#optional-cycle-conditioned-catalogue-projection-c05y).

For sustained autonomous missions, two opt-in alternatives use the agent's
own observed operational intent rather than only the original mission:
`CatalogueRanking(mode: crmObjective)` ranks the same inventory using the
latest settled search/working-set evidence or accepted strategy revision;
`crmObjectiveAdaptive` additionally changes the projection to include
bounded declaration signatures after reads/edits and prioritizes existing
verification candidates after edit or approved-command attempts. Documents
prefer local-objective keywords from their existing sparse vectors. No
second planner, extra model call, new authority, or stored catalogue turn.
These are experimental alternatives, not defaults; see
[contract](contracts/runtime.md#optional-objective-conditioned-catalogue-projection-c05z).


For code navigation, an explicit `CatalogueRanking(mode: crmRelational)`
in `projectSearchModule` extends the objective-adaptive arm with one-hop
associations between prepared declarations. For example, a relevant routine
whose signature names a unique type can prioritize that type's file even
when its name does not overlap the original request. A verification
candidate named `checkFoo` or `testFoo` can be prioritized for `Foo`.
These are bounded lexical associations across the default language families (Nim, Python, TS/JS, Go, Rust, C, SQL), not compiler-resolved dependencies,
actual call sites or evidence of passing tests. The catalogue still shows
versioned locators and can label the reason for a selected declaration.
The existing document relations and ordinary document ranking are unchanged.
See [runtime contract](contracts/runtime.md#optional-relational-code-catalogue-c06a).

For multi-part missions, opt into `CatalogueRanking(mode: crmCoverage)` in
the same ordinary code or documentary module. It retains objective-adaptive
projection, placement and ceilings, but reorders a bounded prefix by the
novel distinct mission/local-objective terms of each authorized source.
Uncommon matches receive modest extra weight; repeated matches receive no
further novelty bonus. This is a deterministic advisory heuristic using the
existing symbol/sparse keyword inventory, not semantic equivalence, a new
search, automatic learning, an authority grant or evidence of task success.
The exact term identities and masks stay transient; depth-three observations
export only per-source counts. The default ranking is unchanged.

For the transition from inspection to action, opt into
`CatalogueRanking(mode: crmHandoff)` in the same ordinary module.
It keeps the objective-adaptive ranking and fixed catalogue position.
After a completed read whose objective binds a current admitted edition,
only the first three sources with one declaration or keyword each are
projected. After an edit or command the ceiling is four sources and one
detail; search, exploration, recovery and an unobserved stage keep the
adaptive limits. A read without a matching current edition also keeps
the adaptive view. Code navigation advises using the existing read
result/revision and verifying the actual change when authorized, not
forcing an edit. It introduces no tool, permission, retry, extra
inference or persistent history entry. These limits are experimental,
not a new default or a learned policy.




Import `nimagent/context/corpus` for corpus primitives and `nimagent/context/corpus_files` for the controlled file reader. Consumers of `deep/types`, `deep/agent_app`, the old synthesis verifier or the mission-lab driver can take the example application under `examples/deep/` with its task types. The historical experimental results below describe that application's workflow. [Independent document consumer](../examples/example_corpus_inquiry.nim) · [Example application](../examples/deep/agent_app.nim)


This document records what a decision actually sees in NimAgent, what was measured when that view
was improved, and which memory capabilities should be public options, profile members or internal.
**Historical measurements (before the recovery of 2026-11-17):** figures below come from `examples/context_selection_lab.nim` and `tests/test_context_selection_lab.nim`
(offline, deterministic, simulated provider, Nim 2.4.0). **Token counts are estimates** (`chars / 4`,
provider-less), always including tool schemas and `<untrusted_data>` envelopes.

## 1. What the SDK does today (map)

| Concern | Who writes | Who reads | Persists | What the model sees |
|---|---|---|---|---|
| Fragments (files, docs, logs, tests) | tools / policies via `ContextFragmentStore.putFragment` | `assembleDecisionContext` (`getFragment`, `searchCandidates`), `read_context_fragment` where exposed | content as storage artifacts + `ctx_fragment_catalog_v1`; index rebuilt by `rebuildIndex()` | numbered excerpts in `<untrusted_data id source revision scope lines reason>` |
| Evidence ledger (conclusions, contradictions, dependencies, revisions) | runtime (`observeSourceRevision`, `recordConclusion`, `openContradiction`) | assembler header sections | JSON in checkpoint observations (`evidence_ledger`) | `[CONCLUSIONS REQUIRING REVERIFICATION]`, `[OPEN CONTRADICTIONS]` (all of them) |
| `ContextManifest` | assembler | audit / tests | `srkContextManifest` records | never (metadata only) |
| Journal, checkpoints | runtime | resume, audits | JSONL + versioned checkpoint | never |
| Session summary | compaction | assembler | session storage | only if not stale |

Findings that motivated the change (verified on `main` at `3b0a7d9`):

- Deep pins a document with `startLine=1, maxLines=60` and mode `verify` allows ~3 800 bytes: **evidence after
  line ~60 is never visible**, and the truncation footer advertises `read_context_fragment`, which Deep does not expose.
- Search hits only move off line 1 if the *first matched term* occurs in the text (usually an exact path, which does not).
- *All* open contradictions are queued as tier-0 candidates regardless of the decision; off-topic ones consume budget.
- Code Zero keeps its failure history inside one session only; nothing is reused across sessions.

## 2. Variants

| | Change | Where |
|---|---|---|
| A | historical head-window baseline (`cspHeadWindow`; report key `A_current_sdk`) | — |
| B | targeted passages: exact signals (error signals, symbols, **identifier-like tokens of the question**) dominate lexical ones; explicit required pin ranges (`exactRange` or `startLine>1`) are preserved (only covered when 100 % of their lines are already visible; partial overlaps retain the missing lines, and budget/byte truncations explicitly report missing required lines in both prompt and `ContextManifest`); off-topic contradictions demoted; near-duplicate non-required windows dropped | `context/passages.nim`, `DecisionContextRequest.selectionPolicy`, `DeepTaskConfig.selectionPolicy` |
| C | B + flat experience cards from verified red trials (repo, base commit, symptom, trial, result, file revisions + validation command digests as applicability conditions; recipient mandate checked before rendering) | `context/experience.nim`, `CodeZeroTaskConfig.experienceDir` |
| D | B/C + bounded (≤ 2 hops, ≤ 6 targets) traversal of **observed** links (text references, shared conclusion dependencies, correction notices), enforcing scope/subject/freshness at every hop | `context/relations.nim`, `DecisionContextRequest.linkRegistry/linkMaxHops` |

Links say where to look; the target is always read at its current revision through the usual scope,
data-subject and revision checks. Cards are derived from verified traces only (never from hypotheses); their
applicability is computed by the runtime against the current checkout and rendered as
`APPLICABLE` / `OBSOLETE_REVALIDATE` (foreign repositories are never shown).

## 3. Results

Legend: *proof* = decisive evidence visible in the real request; *verdict* = independent verifier
(stored sources, revision and line text; for the real Deep mission `verifyDeepSynthesisReport`; for Code Zero a
fresh-checkout re-application of the delivered diff). *distr/irr* = distractor blocks / off-topic contradiction blocks.
Normal budget = 8 192 context tokens, tight = 3 072.

### Deep (A vs B; real assembler and real `runDeepTask`)

| Scenario | A normal | A tight | B normal | B tight |
|---|---|---|---|---|
| Late proof (line 118) + relevant & off-topic contradictions | proof no, **wrong** (`supported` on the proposal) | proof no, insufficient | **verified `contradicted`** (400 vs 365) | **verified**, 0 off-topic blocks |
| Revision change (conclusion invalidated) | proof no | proof no | **verified**, `invalidated=true`, no stale | **verified** |
| Real mission through `runDeepTask` | `insufficient_evidence` (3 129 tok) | `insufficient_evidence` | **verified** (2 060 tok) | **verified** (2 060 tok) |
| Control: short versioned doc read directly | verified | verified | verified (same blocks) | verified |
| Proof only in a forbidden scope/subject | explicit insufficiency, 0 leak | same | same, 0 leak | same |

B costs about the same on the late-proof case (5 292 → 5 350 tok at normal budget) and **less** on the real mission
(−34 %), because the evidence replaces head lines rather than adding to them.

### Deep relations (B vs D, same sources, permissions, budgets)

| Scenario | B | D 1 hop | D 2 hops | Extra cost (est. tokens, normal) |
|---|---|---|---|---|
| One observed link (conclusion depends on handbook + annex) | fails (both budgets) | **verified** (both budgets) | verified | +643 (1 hop), +1 192 (2 hops) |
| Two hops (annex cites appendix) | fails | fails | **verified (normal)**; fails under the tight budget | +1 192 |
| Link to a forbidden fragment | verified | verified, **0 leak** | — | 0 |

Relations recover exactly one thing B cannot: a proof reachable only through a recorded dependency or reference whose
text shares no signal with the question.

### Code Zero (real sessions, real tests, simulated provider)

| | A (no experience) | C (flat cards) |
|---|---|---|
| Same repo, new session, symptom reworded | 2 calls, **1 redundant trial**, verified fix | **1 call, 0 redundant trial**, verified fix; total est. tokens 4 828 → 2 472 |
| Same under the tight budget | 2 calls, 1 redundant | 1 call, 0 redundant |
| A file the verdict depends on changed | — | card shown `OBSOLETE_REVALIDATE`, 0 stale shown as applicable, trial revalidated, verified fix |
| Another repository | — | 0 foreign card visible |

Code Zero's in-session revision loop already recovers from the first failure; the card removes the *first redundant
trial*, i.e. one inference + one validation run.

### Refresh cadence (model, not a shipped feature)

One step = one decision = one `assembleDecisionContext` call (what `TaskBudget.inferenceAttempts` already counts).

| Strategy | stale decisions after a revision change at step 4 of 8 |
|---|---|
| event-driven re-projection (current runtime) | 0 |
| hypothetical notes cache refreshed every 1 / 3 / 5 steps | 0 / 2 / 1 (up to N−1) |

## 4. Decisions

| Capability | Decision | Why |
|---|---|---|
| Targeted passages | **Public per-request option** `selectionPolicy` (default stays `head_window`); **Deep opts in via `DeepTaskConfig.selectionPolicy`** | A fails where B verifies; control shows no regression; default path unchanged (default == explicit `head_window`, existing suites unchanged) |
| Contradiction ranking, near-duplicate window dedup | **Internal** (follow `cspTargetedPassages`) | always the same policy; no use case wants them separately |
| Identifier signals, exact-over-lexical weighting | **Internal** | part of B's scoring |
| Flat experience cards | **Option** `experienceDir` (Code Zero), off by default | measurable gain, needs a repo-level store directory the operator must choose |
| Applicability / obsolescence status | **Internal, mandatory with cards** | never optional: a card without its status is unsafe |
| Observed-link traversal | **Request-level option** (`linkRegistry`, `linkMaxHops`); **not enabled by default in any profile** | gain limited to dependency-only proofs; +0.6–1.2 k est. tokens |
| Read-only handoff | **Internal helper** (`exportExperienceHandoff` / `readExperienceHandoff`) | bounded, versioned, hash-checked, re-assessed on the recipient's checkout; recipient without the `experience` scope gets nothing |
| Index (re)build, reads, projection | **Internal**, but reported separately in the lab | no case needs to choose them |

Profiles worth naming (documentation only, no new API): **evidence** (Deep: `selectionPolicy=targeted_passages`),
**experience** (Code Zero: `experienceDir`).

### Not justified yet (and the test that would decide)

- **Agent self-editing of working notes / sharing between agents with a live shared state.** No measured need: every
  scenario above is solved by runtime-written, versioned, read-only material. Decide with a test where an agent-authored
  note outperforms the runtime-derived card on the same verified outcome *and* a validator (runtime or human) accepts it;
  and a test where two agents genuinely need to read each other's state mid-run (a versioned read-only handoff is stale
  for that task).
- **Fixed cadence refresh.** Costs up to N−1 stale decisions in the model above and nothing is gained over per-decision
  re-projection. If ever added: a step is one decision; the counter must live in `TaskState` observations (restored from
  the checkpoint) and **fall back to "refresh now" when absent**.
- **New engine, shared service, wider public API.** No measured need.

## 5. Bench vs. Integrated Entry Points & Reproduction

- **Experimental Bench Reference (`feat/context-selection-lab`)**: `examples/context_selection_lab.nim` and `tests/test_context_selection_lab.nim` compare all four variants (`A`, `B`, `C`, `D`) side by side.
- **Lot 1 — Targeted Passages for Deep (`fix/context-selection-deep`)**: Integrates `src/nimagent/context/passages.nim`, `DecisionContextRequest.selectionPolicy`, and `DeepTaskConfig.selectionPolicy` (default `head_window`, explicit `targeted_passages`), plus exact required-range coverage (`20..39` + `25..44` preserves `40..44`) and explicit missing-range / post-compaction manifest reporting (`tests/test_context_selection_deep.nim`).
- **Lot 2 — Code Zero Experience Cards (`feat/code-zero-experience-cards`)**: Integrates `src/nimagent/context/experience.nim` and `CodeZeroTaskConfig.experienceDir` with per-decision applicability re-evaluation (file revisions + validation command digests) and strict mandate-scope visibility filtering (`tests/test_code_zero_experience_cards.nim`).
- **Lot 3 — Bounded Relation Traversal (`feat/context-relations`)**: Integrates `src/nimagent/context/relations.nim` and hop-by-hop scope/data-subject/revision enforcement in `assembleDecisionContext`, halting traversal on forbidden targets or forbidden intermediates with zero metadata leakage (`tests/test_context_relations.nim`).

```bash
export PATH=<nim-2.4.0>/bin:$PATH
nim c -d:ssl --path:src -r tests/test_context_selection_deep.nim                           # Lot 1 suite
nim c -d:ssl --path:src -r tests/test_code_zero_experience_cards.nim                       # Lot 2 suite
nim c -d:ssl --path:src -r tests/test_context_relations.nim                                # Lot 3 suite
nimble test -Y && nimble examples -Y
```

Limits: the "agent" in offline suites is a deterministic extractive reader and a rule-based patcher; results validate the *context and runtime*, not a model's capability. Real-model campaigns remain optional and separate.

## 6. Recovered measurement harness (2026-11-17)

The six opt-in `nimagent/lab` modules and the context selection example are now recovered from
`a102bc0`, using the current runtime and strengthened integrated components.
Run `nimble test` for the lab assertions, or compile `examples/context_selection_lab.nim`
with `--out=build/lab.json` to inspect scenario rows. 

These are controlled comparisons, not a model benchmark. In the new run Deep's
real mission is verified by B at about 2,060 estimated tokens versus A's insufficient
evidence at about 2,021: provenance has changed the historical cost comparison.
Code Zero cards remove a redundant trial when visible. Under a tight 3,072-token
budget, longer absolute fixture paths can cause a card to be omitted; the verified
fix still succeeds, but the one-call gain is not guaranteed. The lab tests both cases.
No production selection, budget or policy was changed.

See [recovery report and code diff](qa/recovery_20261117.md),
[public capability/import map](sdk_capabilities.md) and
[next parallel missions](parallel_development.md).

### Optional stage-selective catalogue presence

The catalogue is optional navigation, not a permission or a durable message.
In addition to ranking and fixed placement, a workspace or documentary
contributor can explicitly choose when it renders a report:

```nim
import nimagent

let agent = newAgent(config = applicationConfig(modules = [
  projectSearchModule("project", catalogueRanking = CatalogueRanking(
    mode: crmCoverage, silentStages: ActionSilentStages))
]))
```

`ActionSilentStages` denotes `ccsRead`, `ccsEdit`, and `ccsCommand`.
The corresponding experimental preset `crmActionSilent` uses the ordinary
objective-adaptive ranking and removes the entire optional report at those
stages. The explicit mask works independently of the ranking mode and can
also include `ccsExplore` or `ccsSearch`. For documents, use the same
`catalogueRanking` argument on `documentaryModule` or
`attachLiveDocumentary`. No masking is enabled by default.

These stages are host-observed settled tool batches, not predictions of
hidden model reasoning. An unclassified recent batch no longer inherits an
older navigation stage. Unknown observations, a query without usable terms,
and recovery after a journalled failure/denial keep navigation available.
A completed command/edit denotes a settled attempt, **not** an oracle of
success. No new read authority, tool availability, previously issued locator,
message history, or mandatory evidence is changed by suppressing a report.
The next admitted report uses the same configured placement.

A withheld report is not generated; no replacement text is injected. The
host manifest records `stage_suppressed` when every optional report was
masked, plus closed-vocabulary `suppressedStages` and
`suppressedReportCount`; a partially suppressed contribution can coexist
with an admitted report. A disabled budget or missing authorized source is
not counted as stage suppression. These are diagnostic fields, not model
input or training labels.

### Search-gated catalogue

`crmSearchGated` uses the same ranker, projection and fixed placement as
`crmActionSilent`, with one extra silent stage: initial exploration.
The first decision therefore has no optional catalogue text and can choose
its normal tools. After an observed search the catalogue is available;
after read/edit/command it is hidden again. Unknown observations and recovery
are deliberately visible, and a query without usable terms also fails open.
The equivalent explicit mask is `SearchGatedStages`. This is opt-in on both
workspace and documentary modules; no model-specific default is promoted.

Dispatch records a bounded, typed `toolResultObservation` for standard
navigation/work tool results before artifact projection. This separates
logical failure (e.g. a command's nonzero exit) from successful transport
and normal completion of the dispatch. Recovery wins over sibling results;
unobserved bounded receipts are not treated as an action stage. No output
body, arguments, or exit value is added to the metadata receipt; no new
authority or artifact reads are needed. An old journal without this
attribute retains the earlier terminal-event classification. A logical
success remains an observation of the tool response, not mission success.

### Recovery-only catalogue

`crmRecoveryOnly` is an explicit experiment which differs from
`crmSearchGated` only after a settled search: it also hides the optional
catalogue at that stage. With a usable query all five normal stages
(explore, search, read, edit and command) are silent. Recovery and
unobserved stages keep the report available; an unavailable query fails
open as before. The equivalent explicit mask is
`SuppressibleCatalogueStages`. Ranking, projection, fixed placement,
tool receipts, permissions and mandatory evidence are unchanged. The
preset is available for code and documentary modules; no default changes.

### One compact catalogue after two searches

Use `catalogueRanking = CatalogueRanking(mode: crmSearchHandoff)` in a
workspace or documentary module to opt in. The catalogue stays at the
configured position. Two consecutive model decisions consisting entirely
of successful search calls make a compact view eligible for the next
decision. Several calls in one response count once. A third consecutive
search leaves the following decision silent. A read, edit, mixed response,
failure or new run breaks the sequence.

The view can show up to three files with one declaration each, or three
documents with up to four terms each. Existing references, revision checks
and access controls apply. The model still chooses its next action.
Recovery and unobserved stages retain the ordinary adaptive view. An
explicit host mask for the search stage takes precedence. See the
[paired test protocol](qa/c07d_search_handoff.md).
