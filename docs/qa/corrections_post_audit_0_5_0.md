# Receipt: post-audit corrections consolidation (gel after F9)

**Date:** 2026-12-03  
**Base at start:** `main` @ `8cebae413e938e60b5a564fa2623cf41175325ca` (merge #100 / F9)  
**Audit tip (consigne):** `db77025f` — main advanced by F1→F9 (+ post-tag #91 already at audit tip)  
**Branch:** `cursor/gel-corrections-post-audit-f3c2`  
**PR:** [#101](https://github.com/ThomasValbret/NimAgentLibrary/pull/101)  
**Package version:** unchanged (`0.5.0`) — **no bump in this lot**  
**Toolchain:** Linux x86_64, Nim `2.4.0`, Nimble `0.26.2`  
**Network / paid models:** none (offline suite; API keys unset)

## Scope

Final gel after lots F1→F9 from the 3 December 2026 audit consigne
(`consigne_corrections_post_audit_0_5_0.md`). Deliverable §5 only:

1. Full `nimble test` once, entirely offline; consign commands + outcome.
2. This receipt: lots in order, gaps, decisions, F5/F8 measures, status.
3. Propose a consolidation version (e.g. **0.5.1**) and record tag `v0.5.0`
   vs current tip. **Decision is Quentin’s. No tag pushed. No version bump.**
4. One-line recall of intentionally out-of-scope audit items (§4).
5. Any difference vs consigne written here, never silent.

## Lots delivered (F1→F9)

| Order | Lot | Topic | PR | Merge SHA | Receipt | Status |
|---|---|---|---|---|---|---|
| 1 | F1 | Release reference chain (fill 0.5.0 SHA; Unreleased #91) | [#92](https://github.com/ThomasValbret/NimAgentLibrary/pull/92) | `e9d771d84d1a2d30b45ddbcaf77a89c9feb5294a` | `docs/qa/release_reference_chain.md` | **merged** |
| 2 | F2 | Empty-excerpt guard in `verifyCorpusCitation` (`excerpt_empty`) | [#93](https://github.com/ThomasValbret/NimAgentLibrary/pull/93) | `d1f9f4fa5847a4694a26d54880e6a4f91ff1f737` | `docs/qa/corpus_citation_excerpt.md` | **merged** |
| 3 | F3 | `heartbeatMs = 0` semantics (bound required for zero delay) | [#94](https://github.com/ThomasValbret/NimAgentLibrary/pull/94) | `b461ff8e2ff3ababe675fc73e5e3de1781cc0327` | `docs/qa/heartbeat_zero_semantics.md` | **merged** |
| 4 | F4 | Coder mission recipe with re-run oracle | [#95](https://github.com/ThomasValbret/NimAgentLibrary/pull/95) | `753209535366fbfcb331603ef9e15dff68bd710f` | `docs/qa/coder_mission_recipe.md` | **merged** |
| 5 | F5 | Short verified-citation composition | [#96](https://github.com/ThomasValbret/NimAgentLibrary/pull/96) | `09570c290d38976fdc7e57c367515efb046444a1` | `docs/qa/citation_short_form.md` | **merged** |
| 6 | F6 | Citable snapshot interface | [#97](https://github.com/ThomasValbret/NimAgentLibrary/pull/97) | `0b235f7a3c59a60cda3a61759527d6e861a38eb3` | `docs/qa/citable_snapshot.md` | **merged** |
| 7 | F7 | Documentary ingestion chain | [#98](https://github.com/ThomasValbret/NimAgentLibrary/pull/98) | `1d2e158971b8120a2fd8a66fe218b709071d5c2e` | `docs/qa/documentary_ingestion.md` | **merged** |
| 8 | F8 | Offline multi-model estimator bench | [#99](https://github.com/ThomasValbret/NimAgentLibrary/pull/99) | `0037aef212936d10aa4741b1d91fbed26a1753ca` | `docs/qa/estimator_multimodel_bench.md` | **merged** |
| 9 | F9 | Emblematic resume-without-replay proof | [#100](https://github.com/ThomasValbret/NimAgentLibrary/pull/100) | `8cebae413e938e60b5a564fa2623cf41175325ca` | `docs/qa/emblematic_resume_proof.md` | **merged** |
| 10 | Gel | Full suite + this consolidation receipt | [#101](https://github.com/ThomasValbret/NimAgentLibrary/pull/101) | `2a5eb12e364c890a7dae3674c1de880fee6d6938` | `docs/qa/corrections_post_audit_0_5_0.md` | **merged** |

**Pre-cycle on tip at audit:** PR [#91](https://github.com/ThomasValbret/NimAgentLibrary/pull/91) (`db77025f9e89ab9a614d318e3d1749315a1e17d7`) — pkgs2 `nimagent.nimble` path fix; post-tag; traced by F1 into CHANGELOG Unreleased.

## Decisions taken along the way (cross-lot)

| Lot | Decision | Choice |
|---|---|---|
| F2 | Empty-excerpt failure code | `excerpt_empty` (distinct from `excerpt_missing` / access codes) |
| F3 | Zero-delay `runHeartbeat` | Require explicit `maxTicks > 0`; refuse unbounded zero-delay |
| F4 | Offline oracle | Real `nim c` of disposable fixture; docs recipe only (no new SDK runtime/test) |
| F5 | Module / names | Opt-in `citation_compose`; draft names adapted; `runStructured` stays `agent.runStructured` |
| F6 | Clock / persistence | Mandatory injectable `SnapshotClockProc`; only existing fragment store |
| F7 | Notice queue | Dedicated JSON artifact on `FileStorageBackend` (not session fact; not second journal) |
| F8 | Recalibration | **Leave `content-class-v2` unchanged** (primary pair 1.41× inside 1.2×–1.5×) |
| F9 | Scenario B stop | `deadline_exceeded` (ceiling already covered elsewhere); mid-tool crash via real `_exit(41)` |
| Gel | Version / tag | **Propose 0.5.1; do not bump or tag** without Quentin (ratified 2026-12-04 → release cut) |

## Measures — F5 (citation short form)

From `docs/qa/citation_short_form.md` (28 Nov audit line-count convention: physical
code lines, imports/asserts included; blank and comment-only excluded):

| Measure | Lines |
|---|---:|
| `example_corpus_inquiry.nim` before | **62** |
| `example_corpus_inquiry.nim` after | **42** |
| Verified-citation sequence in `investigate` (incl. `proc` signature) | **9** |
| Consumer path body inside `investigate` (excl. signature) | **8** |

Target ≈ eight application lines for the verified-citation sequence: **met** on
the consumer body (8); 9 including the procedure signature.

## Measures — F8 (estimator multi-model bench)

From `docs/qa/estimator_multimodel_bench.md` (offline only; zero network):

| Model | Content type | n | Ratio est/reported | Gate |
|---|---|---:|---:|---|
| `gpt-4o-mini` | coder_agent_mix (D3 reconstructed) | 7 | **1.41×** | within E4 1.2×–1.5× |
| `qwen2.5-coder:7b` | opaque `input_bytes` proxy | 2 | 0.72× | informational only; not a gate |
| `gpt-5.4-mini-2026-03-17` / `llama3.2` / `qwen2.5-coder:3b` | reported only | — | — | not reconstructible |

**Bounded decision:** leave estimator unchanged. No recalibration. D3 envelope
question untouched in `offline_qualification.md` / `d3_campaign_report.json`.

## Full-suite outcomes (local, gel tip)

Host: Linux x86_64. Tip under test:
`8cebae413e938e60b5a564fa2623cf41175325ca` (F9 merge). API keys unset.
No paid model / network campaign calls.

| Check | Command | Result |
|---|---|---|
| Shard inventory | `python3 scripts/qa/verify_shards.py` | **PASS** — test **117** unique commands (4 shards), examples **34** (2 shards) |
| Façade | `nim check --path:src src/nimagent.nim` | **PASS** |
| Full suite | `nimble test -Y` | **PASS** — exit **0**; **1053** `[OK]`; **0** `[FAILED]`; **1** `[SKIPPED]` (MCP independent filesystem fixture absent — expected without `NIMAGENT_MCP_FILESYSTEM_JS`) |

Suite window (UTC): started `2026-12-03T23:00:10Z`, ended
`2026-12-03T23:19:55Z` (~19.8 min). Toolchain Nim `2.4.0` / Nimble `0.26.2`
installed from the official Linux x64 archive for this host.

Evidence paths (local gel run):

- `/tmp/gel-suite/nimble_test.log` (also copied under agent artifacts)
- `/tmp/gel-suite/verify_shards.log`
- `/tmp/gel-suite/nim_check_facade.log`

No product/test hygiene fixes were required on this gel pass (first full run
green aside from the known optional MCP skip).

Authoritative CI re-runs shards + `compile-platforms` + acceptance on this PR
and again on the merge push to `main`.

### CI note on PR #101 (first head `09d5f92`)

| Check | Result | Root cause |
|---|---|---|
| `push-checks` | success | — |
| `compile-platforms (macos-latest)` | success | — |
| `compile-platforms (windows-latest)` | success | — |
| `compile-platforms (ubuntu-latest)` | **failure** | Infra flake: `jiro4989/setup-nim-action@v2` curl timed out at 120s while downloading Nim 2.4.0 (`15160385/27016268` bytes), then `xz`/`tar` EOF. Job never reached `nim check` / compile. |

Classification: **unrelated to this docs-only diff**; not a product defect and not a wrong test. Token lacks permission to `gh run rerun`; this receipt update re-triggers CI on the same branch. No workflow/product change for a one-shot download timeout.

## Consolidation proposal (Quentin decides)

| Field | Value |
|---|---|
| Proposed package version | **0.5.1** (post-audit F1→F9 + #91 on top of tagged 0.5.0) |
| Current `nimagent.nimble` version | `0.5.0` (**unchanged by this gel**) |
| Annotated tag `v0.5.0` | object `105699aca722e5aac384ae95bc5f18c4aa8e2d2f` → commit **`305f8032c036f052deece66f1fc169297e51905d`** (merge #90) |
| Tip after F9 (gel base) | **`8cebae413e938e60b5a564fa2623cf41175325ca`** (merge #100) |
| Commits on `main` since `v0.5.0` | **29** (includes #91 + F1→F9 merges and their plan/impl commits) |
| Tag move | **forbidden** — `v0.5.0` stays on `305f8032…` |
| Tag / bump in this lot | **none** — await Quentin’s ratification |

If Quentin ratifies 0.5.1: bump `nimagent.nimble`, fold CHANGELOG Unreleased
(including #91 + F1→F9 pointers) into `[0.5.1]`, set Reference commit to the
gel merge of this PR (or a dedicated release commit), and push a **new**
annotated tag `v0.5.1` — never relocate `v0.5.0`.

## Intentionally out of scope (consigne §4 — one line each)

- **Unified typed view** of the run, effects, and verdict — open; awaits Quentin.
- **Named safe profiles** (`offlineDeterministic`, `readOnlyResearch`, `boundedWorkspace`, `durableMission`) — open; awaits Quentin.
- **MCP dual-era** — open; awaits Quentin.
- **OTLP** — open; awaits Quentin.
- **A2A** — open; awaits Quentin.
- **API exposure of “why this fact disappeared”** — open; awaits Quentin.
- **Nimble index publication** (owner action) — open; awaits Quentin.

Also reserved by consigne §1 (not “§4 items”, but not touched here): D3 envelope
question in `docs/qa/offline_qualification.md` / `docs/qa/d3_campaign_report.json`.

## Écarts consigne ↔ livraison

| Item | Notes |
|---|---|
| Functional F1→F9 | No functional écart recorded on lot receipts beyond documented naming/order adaptations (F4 candidate order; F5 draft names; F7 notice-store choice; F8 non-retained `ten-editions-models.csv`; F9 deadline vs ceiling). |
| Gel suite extras | Consigne §5 asks for the full suite once. This gel also ran `verify_shards.py` and façade `nim check` as inventory/façade corroboration (same pattern as gel 0.5.0). Not a substitute for `nimble test`. |
| MCP skip | One SKIPPED case without Node MCP fixture — same known optional gap as prior local-controls notes; not a suite failure. |
| Version / tag | Consigne forbids bump/tag without Quentin — obeyed. Proposal is **0.5.1** only. |
| CHANGELOG Unreleased | F1 listed #91; this gel adds a pointer to F1→F9 / this receipt under Unreleased **without** creating a versioned section. |
| `nimble examples` | Not re-run in this gel (consigne asks for the full test suite). Examples remain covered by shard inventory (34 commands). |
| CI `compile-platforms (ubuntu-latest)` on first #101 head | Flake in Nim install download (curl timeout), not product; re-triggered by this receipt amend. |

## Limits

- No paid model calls; no campaign; no envelope spend.
- `nimagent/optional_tools` untouched; recovery/archives untouched.
- Tag `v0.5.0` not moved; package version not bumped; history not rewritten.
