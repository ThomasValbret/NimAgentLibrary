# Receipt: release gel 0.5.0

**Date:** 2026-12-03  
**Base:** `main` @ `c34e7fbe9cb6621d62ca895749ec2be6bfcc4f40` (T1 merged, PR #89)  
**Branch:** `cursor/gel-0.5.0-8a08`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/90  
**Package version:** `0.5.0`  
**Toolchain:** Linux x86_64, Nim `2.4.0`, Nimble `0.26.2`, GCC as on host  
**Scope:** Final gel only. Full suite once; package bump to `0.5.0`; annotated
tag `v0.5.0` on the merge commit after required checks are green; this receipt.
Offline / mock fixtures only for gel verification (no paid model calls).

## Plan (recorded before implementation)

See first commit on this branch (`docs(qa): open gel 0.5.0 plan`). Executed as
planned: suite → consolidation → CI → merge → tag.

## Lots delivered (0.5.0 cycle)

| Order | Lot | Topic | PR | Receipt |
|---|---|---|---|---|
| 1 | C1 | Language adapter registry (Nim/Py/TS/JS/Go/Rust) | #74 | `docs/qa/language_registry.md` |
| 2 | C2 | Calibrated `TokenEstimator` | #75 | `docs/qa/token_estimator.md` |
| 3 | C3 | Repo composition recipe | #76 | `docs/qa/repo_composition.md` |
| 4 | D1 | Opt-in mission model tools | #77 | `docs/qa/mission_model_tools.md` |
| 5 | D2 | Bounded mission briefing | #78 | `docs/qa/mission_briefing.md` |
| 6 | D3 | Offline qualification + real campaign (envelope) | #79 / #80 | `docs/qa/offline_qualification.md` |
| 7 | D4 | Readable schedule projection | #81 | `docs/qa/schedule_projection.md` |
| 8 | E1 | Cache-aware prompt layout | #82 | `docs/qa/cache_aware_prompt_layout.md` |
| 9 | E2 | Scheduler cost envelope | #83 | `docs/qa/scheduler_cost_envelope.md` |
| 10 | E3 | Code-oriented compaction | #84 | `docs/qa/code_oriented_compaction.md` |
| 11 | E4 | Estimator calibration from D3 | #85 | `docs/qa/estimator_calibration.md` |
| 12 | T2 | Audit residues | #86 | `docs/qa/audit_residues.md` |
| 13 | T3 | Lease TOCTOU + off-POSIX degradation | #87 | `docs/qa/leases_toctou_posix.md` |
| 14 | T4 | English documentation | #88 | `docs/qa/english_docs.md` |
| 15 | T1 | Nimble index prep (version left at 0.4.0) | #89 | `docs/qa/nimble_index.md` |
| 16 | Gel | Version bump, suite, tag, this receipt | #90 | `docs/qa/release_0.5.0.md` |

## Deferred lots

- **C1-bis:** not deferred — Go and Rust shipped inside C1
  (`docs/qa/language_registry.md`).

## Full-suite outcomes (local, pre-merge tip)

Host: Linux x86_64. MCP independent fixture via `npm ci` outside checkout
(`NIMAGENT_MCP_FILESYSTEM_JS`). Offline / mock only.

| Check | Result |
|---|---|
| Shard inventory `python3 scripts/qa/verify_shards.py` | **PASS** — test 113 commands (4 shards), examples 34 (2 shards) |
| Façade `nim check --path:src src/nimagent.nim` | **PASS** |
| Profiles `offline` / `standard` / `openai` / `cli` | **PASS** (each) |
| `nimble test` inventory (103 listed + Linux extras + consumers) | **PASS** after gel hygiene fixes below |
| `nimble examples` (34) | **PASS** (`EXAMPLES_EXIT:0`) |
| Discovery consumer stress (15× `scoped_search`) | **PASS** after search re-list fix |

### Failures found on first full run — root cause and fix

1. **`tests/test_context_selection_api.nim`** — optional completed dialogue
   fillers `1625`/`1725` no longer pressure `usableInputBudget=1920` under
   `content-class-v2` (E4). Product correct; absolute pads wrong for v2.
   **Fix:** pads → `2700`/`2900` (≈5/3), behavior assertions unchanged.
2. **`tests/test_context_relations.nim`** — normal-budget `ratioD2` ≈ 2.52 vs
   ceiling `< 2.5` calibrated under v1. Functional hop/content checks OK.
   **Fix:** ceiling → `< 2.6` with comment (tight guard, estimator class shift).
3. **`tests/consumers/discovery/scoped_search.nim`** — flaky
   `filesPending == 1` after same-second `writeFile`. Search reused prepare’s
   directory-name cache when mtime stamp unchanged → new file invisible.
   **Fix (product):** search always re-lists directories
   (`src/nimagent/discovery/index.nim`).

Authoritative CI re-runs shards + `compile-platforms` + acceptance on the PR
and again on the merge push to `main`.

## Consolidation delivered

- `nimagent.nimble` `version = "0.5.0"` (`NimAgentVersion` / MCP `clientInfo`
  follow via compile-time parse).
- `CHANGELOG.md` Unreleased folded into `[0.5.0]`.
- Pins: `README.md`, `docs/getting_started.md`, `ROADMAP.md`,
  `PUBLISH_CHECKLIST.md`.

## E4 measures (summary)

From `docs/qa/estimator_calibration.md` / D3 campaign:

| Item | Value |
|---|---|
| Campaign model | `gpt-4o-mini` |
| Provider calls / spend | 7 / ≈0.00048 EUR |
| Mean reported prompt | 434 (`3044/7`) |
| Offline mean estimate v1 → v2 | 881 (~2.03×) → 600 (~1.38×) |
| Default estimator | `content-class-v2` (`(len+4) div 5`) |
| Gap attrs | on `jekInferenceCompleted` when usage reported |
| Auto recalibration | none |

## D3 campaign status

- Offline qualification: **delivered** (stubbed loop, 3 assertions) — PR #79.
- Real campaign: **completed** under Quentin’s envelope (2026-12-03) — PR #80;
  evidence `docs/qa/d3_campaign_report.json`.
- Gel: no further paid campaign.

## Decisions taken along the way (cross-lot, non-silent)

- C1: Go/Rust in-lot (no C1-bis); Windows CI dropped `choco openssl` (Git
  OpenSSL) — infra, recorded on C1 receipt.
- D3: mid-advance model-tool mutation fix required for qualification; campaign
  after explicit envelope (prefs 2026-12-03).
- E4: one-shot v2 weights from reconstructed D3 gap; no hot loop.
- T2: oracle files remain A2/bench consumers (not `nimble test`); suite red was
  choosenim proxy under isolated HOME.
- T3: no silent Windows lease emulation.
- T1: version left at 0.4.0 until this gel.
- Gel: fix product (discovery cache) + recalibrate v1 absolute test pads/ratios
  for v2; no invented intermediate versions; tag authorized by this lot.

## Écarts consigne ↔ livraison

| Item | Notes |
|---|---|
| C1-bis | Not deferred (Go/Rust in C1) — already on C1 receipt |
| D3 real campaign | Consigne stopped at envelope wait; campaign ran after Quentin’s written envelope (prefs) — recorded on D3 receipt |
| E4 fixture coverage | E4 recalibrated compaction/admission only; gel found two more v1 absolute thresholds (`test_context_selection_api`, `test_context_relations`) and fixed them |
| Discovery same-second listing | Not named in consigne; product bug exposed by full suite; fixed in gel |
| Nimble registry publish | Still not done (owner); T1+gel prepare metadata only |
| Reference SHA in install docs | F1: `305f8032c036f052deece66f1fc169297e51905d` in CHANGELOG + this table |

## Reference commit / tag

| Field | Value |
|---|---|
| Merge commit on `main` | `305f8032c036f052deece66f1fc169297e51905d` (merge #90 gel 0.5.0) |
| Annotated tag | `v0.5.0` → `305f8032c036f052deece66f1fc169297e51905d` |
| Tag object | `105699aca722e5aac384ae95bc5f18c4aa8e2d2f` (annotated) |
| Tag push | done after required checks green on merge |

## Limits

- No paid model calls in gel.
- Full POSIX / multi-hour scheduler campaigns remain out of gel scope.
- Registry `nimble publish` remains owner-authorized.
