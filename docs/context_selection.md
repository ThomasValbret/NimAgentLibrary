# Context selection, experience reuse and memory capabilities

For a new document agent, import `nimagent/context/corpus` with the ordinary SDK. Discovery, indexing and the decision-time source pins are separate from the evidence a conclusion actually cites. `verifyCorpusCitation` reopens the source and checks scope, subject, revision, fragment identity and the supplied excerpt. A changed revision or missing excerpt invalidates that citation. The ledger and task APIs retain explicit dependencies and support selective reevaluation. Source labels apply within a host-admitted corpus. Discovery bounds the number of results and scans the authorized tree.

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
- NimRed "latest" means **last arrival**; a late older observation silently becomes the applicable state.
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

### NimRed Lab (zero SQL / network / LLM; all arrival permutations; restart included)

| Case | A (arrival order) | B (versioned observations + local rule, `OBS_SEQ`) | D (+ `supersedes` relations) |
|---|---|---|---|
| late observation (2 orders) | 1 ok / **1 wrong** | 2 ok | 2 ok |
| stamped revision (6 orders) | 2 ok / **4 wrong** | 6 ok | 6 ok |
| stamp-less correction (2 orders) | 1 ok / **1 wrong** | 0 ok / **2 explicit "unresolved"** | **2 ok** |
| control: single observation | ok | ok | ok |

B and D are never confidently wrong. Relations only matter when an observation has **no validity stamp of its own**.
`examples/nimred_state_lab.nim` links zero SQL and zero HTTP (checked on the C units, `ldd`, `nm`) and reports
`sqlLinked=false, networkUsed=false, llmUsed=false`.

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
| NimRed validity ordering | **Part of the NimRed local profile** (`reconstructApplicableEdgeSource`) | fixes arrival-order errors with zero extra dependency |
| `supersedes` relations in NimRed | **Optional, only for stamp-less sources** | B alone is safe (explicit "unresolved"); D resolves it |
| Read-only handoff | **Internal helper** (`exportExperienceHandoff` / `readExperienceHandoff`) | bounded, versioned, hash-checked, re-assessed on the recipient's checkout; recipient without the `experience` scope gets nothing |
| Index (re)build, reads, projection | **Internal**, but reported separately in the lab | no case needs to choose them |

Profiles worth naming (documentation only, no new API): **evidence** (Deep: `selectionPolicy=targeted_passages`),
**local-state** (NimRed: versioned observations + validity rule, relations only for stamp-less sources),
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
- **Lot 4 — NimRed Lab Validity Ordering (`feat/nimred-validity-order`)**: Integrates `reconstructApplicableEdgeSource` directly into the real `verify_gateway_link` mission step, `record_local_proof`, and `NimRedLocalPolicy.decide` (`runNimRedMission` + `resumeNimRedMission` across storage close/reopen), ordering stamped observations by `OBS_SEQ`, suspending explicitly (`code = "unresolved_order"`, `verdict = "unresolved"`) when validity order is indeterminate, and supporting `supersedes` (`clkSupersedes` / `SUPERSEDES_REVISION`) under Lot 3's scope and data-subject admissibility checks with zero SQL, zero network, and zero LLM (`tests/test_nimred_validity_order.nim`).

```bash
export PATH=<nim-2.4.0>/bin:$PATH
nim c -d:ssl --path:src -r tests/test_context_selection_deep.nim                           # Lot 1 suite
nim c -d:ssl --path:src -r tests/test_code_zero_experience_cards.nim                       # Lot 2 suite
nim c -d:ssl --path:src -r tests/test_context_relations.nim                                # Lot 3 suite
nim c -d:ssl --path:src -r tests/test_nimred_validity_order.nim                            # Lot 4 suite
nimble test -Y && nimble examples -Y
```

Limits: the "agent" in offline suites is a deterministic extractive reader and a rule-based patcher; results validate the *context and runtime*, not a model's capability. Real-model campaigns remain optional and separate.

## 6. Recovered measurement harness (2026-11-17)

The six opt-in `nimagent/lab` modules and both examples are now recovered from
`a102bc0`, using the current runtime and strengthened integrated components.
Run `nimble test` for the lab assertions, or compile `examples/context_selection_lab.nim`
with `--out=build/lab.json` to inspect scenario rows. The native
`examples/nimred_state_lab.nim` remains the SQL/network-free recipe.

These are controlled comparisons, not a model benchmark. In the new run Deep's
real mission is verified by B at about 2,060 estimated tokens versus A's insufficient
evidence at about 2,021: provenance has changed the historical cost comparison.
Code Zero cards remove a redundant trial when visible. Under a tight 3,072-token
budget, longer absolute fixture paths can cause a card to be omitted; the verified
fix still succeeds, but the one-call gain is not guaranteed. The lab tests both cases.
NimRed's observation-only B passes an explicit empty link registry; `nil` now reloads
persisted relations. No production selection, budget or policy was changed.

See [recovery report and code diff](qa/recovery_20261117.md),
[public capability/import map](sdk_capabilities.md) and
[next parallel missions](parallel_development.md).
