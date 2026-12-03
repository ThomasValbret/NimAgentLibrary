# Receipt: release gel 0.5.0

**Date:** 2026-12-03  
**Base:** `main` @ `c34e7fbe9cb6621d62ca895749ec2be6bfcc4f40` (T1 merged, PR #89)  
**Branch:** `cursor/gel-0.5.0-8a08`  
**Package version (target):** `0.5.0`  
**Toolchain:** Nim `2.4.0` / Nimble `0.26.2`  
**Scope:** Final gel only. Full suite once; package bump to `0.5.0`; annotated
tag `v0.5.0` on the merge commit after required checks are green; this receipt.
No feature code. Offline / mock fixtures only (no paid model calls in gel).

## Plan (recorded before implementation)

### 1. Full suite (once)

Run and document outcomes for:

| Check | Command |
|---|---|
| Façade | `nim check --path:src src/nimagent.nim` |
| Profiles | `nim check --path:src -d:nimagentProfile={offline,standard,openai,cli} src/nimagent.nim` |
| Shard inventory | `python3 scripts/qa/verify_shards.py` |
| Tests | `nimble test` (full, unsharded locally) |
| Examples | `nimble examples` (full, unsharded locally) |

MCP independent fixture (as CI): `NIMAGENT_MCP_FILESYSTEM_JS` from
`tests/fixtures/mcp/independent` via `npm ci` outside the checkout.
Authoritative CI re-runs shards + `compile-platforms` + acceptance on the PR /
merge push.

### 2. Consolidation (version bump)

- `nimagent.nimble`: `version = "0.5.0"` (MCP `clientInfo` follows via
  `NimAgentVersion` / compile-time parse).
- `CHANGELOG.md`: fold Unreleased into `[0.5.0]`; record Reference commit after
  merge (merge SHA of this PR).
- Pin docs: `README.md`, `docs/getting_started.md`, `ROADMAP.md`,
  `PUBLISH_CHECKLIST.md` — package **0.5.0** and Reference commit / tag
  `v0.5.0`.
- No invented intermediate versions.

### 3. Tag (authorized by this gel lot)

After merge of this PR onto `main` with required checks green: annotated tag
`v0.5.0` on the merge commit, then push the tag. Prefs: tag only when gel says
so — this lot authorizes it.

### 4. Receipt content (this file, completed after suite + bump)

- Lots delivered in order C1→…→T1→gel, with prior receipt paths.
- Deferred lots (none expected: C1-bis not deferred).
- Decisions taken along the way (cross-lot, from prior receipts).
- E4 measures summary.
- D3 campaign status.
- Any consigne ↔ delivery difference — nothing silent.
- Full-suite outcomes table.

### 5. Out of scope

- Feature work under `src/` beyond the version constant path.
- Registry `nimble publish`.
- Paid model calls / new D3 campaign.
- Changing tests unless the suite proves a test is wrong (prefer product/CI
  wiring per prefs).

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
| 12 | T2 | Audit residues (MCP version, urandom, sha256, suite red) | #86 | `docs/qa/audit_residues.md` |
| 13 | T3 | Lease TOCTOU + off-POSIX degradation | #87 | `docs/qa/leases_toctou_posix.md` |
| 14 | T4 | English documentation | #88 | `docs/qa/english_docs.md` |
| 15 | T1 | Nimble index prep (version left at 0.4.0) | #89 | `docs/qa/nimble_index.md` |
| 16 | Gel | This lot | *(this PR)* | `docs/qa/release_0.5.0.md` |

## Deferred lots

- **C1-bis:** not deferred — Go and Rust shipped inside C1
  (`docs/qa/language_registry.md`).

## Suite outcomes

*(filled after execution)*

## E4 measures (summary)

See `docs/qa/estimator_calibration.md`. One-shot adjust to `content-class-v2`
from D3 campaign (`gpt-4o-mini`, 7 calls, mean reported prompt 434): offline
reconstruction average estimate 600 (~1.38× reported). Gap attributes on
`jekInferenceCompleted` when usage is reported. No automatic recalibration.

## D3 campaign status

See `docs/qa/offline_qualification.md` and `docs/qa/d3_campaign_report.json`.
Offline qualification: delivered (stubbed loop, 3 assertions). Real campaign:
**completed** under Quentin’s envelope (2026-12-03): `gpt-4o-mini`, 7 requests,
≈0.00048 EUR. No further paid campaign in gel.

## Écarts consigne ↔ livraison

*(filled after bump; record every difference)*

## Reference commit / tag

*(filled after merge + tag push)*
