# Receipt: offline multi-model estimator bench (F8)

**Date:** 2026-12-03  
**Base at start:** `main` @ `1d2e158971b8120a2fd8a66fe218b709071d5c2e` (merge #98 / F7)  
**Audit tip (consigne):** `db77025f` — main advanced by F1–F7; F8 starts from F7 merge tip  
**Branch:** `cursor/f8-estimator-multimodel-bench-654f`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/99  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0` (D3 offline reconstruction helper); Python 3 (bench driver)  
**Network / paid models:** none (offline records + stubbed reconstruction only)

## Scope

Lot F8 only: offline multi-model bench of `content-class-v2` estimate vs
provider-reported prompt usage, using existing `docs/qa` records. At most one
versioned recalibration if documented multi-model instability exceeds the
announced E4 bounds; otherwise leave the estimator and consign stability.
No campaign. No envelope. No modification of `docs/qa/offline_qualification.md`
or `docs/qa/d3_campaign_report.json` regarding the D3 envelope question.
F9+ out of scope.

## Plan (committed before implementation)

### 1. Inventory `docs/qa` records with reported prompt usage

Scan `docs/qa` for provider-reported prompt / input token counters and, when
present, pre-send estimates. Consign:

- **Retained** sources (usable for the bench: real reported prompt counters).
- **Examined, not retained** (mentions estimate/usage but no real prompt
  counters, stub-only usage, or bytes without tokens).

Named candidates from the audit: `d3_campaign_report.json`,
`ten-editions-models.csv` (and siblings). Full retained list lands in this
receipt after the inventory step.

### 2. Offline bench script (not a nimble test suite)

Add `scripts/qa/estimator_multimodel_bench.py` that:

- Reads only retained `docs/qa` records (no network).
- Computes estimate ↔ reported gap **by model** and **by content type**.
- When pre-send `estimatedPromptTokens` is missing, reconstructs it offline
  from logged inputs (D3: re-run the stubbed fixture path / journal
  `jekInferenceStarted` estimates with current `content-class-v2`; byte-only
  records: documented proxy only when message text is absent, labelled as
  such).
- Optionally invokes a small Nim helper under `scripts/qa/` for D3 journal
  reconstruction when the toolchain is available; the Python driver remains
  the bench entrypoint.
- Prints a machine-readable summary (JSON on stdout) consumed by this receipt.

### 3. Per-model table in this receipt

Fill a table: model, content type, n (calls or aggregate), mean/sum estimated,
mean/sum reported, ratio `est/reported`, gap, over-reported bp, reconstruction
method.

### 4. Bounded decision

Announced E4 bounds for the default estimator (`content-class-v2`):

- Decision target vs gpt-4o-mini D3 mix: about **1.2×–1.5×** over reported
  prompt (measured ~**1.38×** in E4).
- Goal remains decision stability, not billing equality.

Rule (consigne): **one** versioned recalibration only if a documented
instability appears (a model whose over-estimation exceeds those announced
bounds in a reconstructible estimate↔usage pair). Otherwise leave
`content-class-v2` unchanged and state stability. No automatic loop either
way.

### 5. Hard limits

- Zero network / zero paid model calls / no campaign / no envelope.
- Do not edit `docs/qa/offline_qualification.md` or
  `docs/qa/d3_campaign_report.json` on the D3 envelope question.
- No new nimble test suite entry required for this lot (verification =
  script run + receipt).

## Inventory

### Retained

| Source | Status | Why retained |
|---|---|---|
| `docs/qa/d3_campaign_report.json` | retained (gap) | Aggregate `usage.promptTokens=3044` over 7 calls, model `gpt-4o-mini`. Per-call pre-send estimate missing → offline D3 fixture reconstruction. |
| `docs/qa/sdk_local_campaign_evidence.json` | retained (informational proxy) | Per-attempt `returned_usage.prompt_tokens` + `input_bytes` for `qwen2.5-coder:7b`. Message text not logged → length-matched ASCII proxy only, **not** an instability gate. |
| `docs/qa/pilot-eur1-relaunch-20261122.json` | retained (reported only) | Per-task `promptTokens` for `gpt-5.4-mini-2026-03-17`. No logged message text → estimate not reconstructible. |
| `docs/qa/sdk_cli_real_evidence.json` | retained (reported only) | `returned_usage` prompt/input tokens for `llama3.2` and `qwen2.5-coder:3b`. No logged request body → estimate not reconstructible. |

### Examined, not retained

| Source | Reason |
|---|---|
| `docs/qa/ten-editions-models.csv` | `inputBytes`/`outputBytes` only; **no** provider-reported prompt tokens (audit-named candidate). |
| `docs/qa/ten-editions-models.json` | Billing micros / campaign aggregates; no prompt token counters. |
| `docs/qa/composition-ci.json` | Synthetic `estimatedPromptTokens`; `realPosts=0`. |
| `docs/qa/composition-fidelity-ci.json` | Same as composition-ci. |
| `docs/qa/integrated_pilot.json` | Scripted `estimatedPromptTokensByInference`; no reported prompt counters. |
| `docs/qa/adaptation-replay.json` | Estimates only. |
| `docs/qa/corrective-replay.json` | Estimates only. |
| `docs/qa/runtime_composition_ci.json` | Stub `usage.reported` on fixtures. |
| `docs/qa/gemini-usage-ci.json` | `usage.reported=false`. |
| `docs/qa/pilot-eur1-20261122.json` | `reportedUsage` null (401). |
| `docs/qa/estimator_calibration.md` | E4 derived note; not a primary source record. |
| `docs/qa/wave3_verification_real.json` | `prompt_eval_count` without request bodies / model binding for reconstruction. |

## Bench results — table by model

Command (offline, zero network):

```bash
nim c --path:src -o:build/estimator_multimodel_d3_reconstruct \
  scripts/qa/estimator_multimodel_d3_reconstruct.nim
python3 scripts/qa/estimator_multimodel_bench.py \
  --helper-bin build/estimator_multimodel_d3_reconstruct
```

D3 reconstruction helper output: **7** `jekInferenceStarted` estimates, sum **4302**,
mean **614.57** (`content-class-v2`). Campaign reported mean prompt =
`3044/7 ≈ 434.86`.

| Model | Content type | n | Est. mean | Reported mean | Ratio est/reported | Gap (est−rep) | Over bp | Reconstruction | Within 1.2×–1.5× |
|---|---|---:|---:|---:|---:|---:|---:|---|---|
| `gpt-4o-mini` | `coder_agent_mix_messages_tools` | 7 | 614.57 | 434.86 | **1.41×** | +179.7 | +4133 | offline D3 fixture `jekInferenceStarted` | yes |
| `qwen2.5-coder:7b` | `opaque_wire_bytes_proxy` | 2 | 156.0 | 215.5 | 0.72× | −59.5 | −2761 | length-matched ASCII proxy from `input_bytes` (informational) | no (proxy; excluded from gate) |
| `gpt-5.4-mini-2026-03-17` | `coder_edit_campaign_aggregate` | 12 | — | 6130.25 | — | — | — | not reconstructible (no message text) | — |
| `llama3.2` | `short_cli_chat` | 6 | — | 147.33 | — | — | — | not reconstructible (no request body) | — |
| `qwen2.5-coder:3b` | `short_cli_chat` | 6 | — | 292.67 | — | — | — | not reconstructible (no request body) | — |

### Content-type mix (D3 reconstructed previews only)

Classification of reconstructed message previews with the same content-class
buckets as `content-class-v2` (share of preview estimate; not provider-reported):

| Content class | Share of preview estimate |
|---|---:|
| prose | 80.2% |
| identifier | 10.1% |
| punct | 9.7% |
| literal | 0.0% |

## Bounded decision

**Leave estimator unchanged** (`content-class-v2`).

- Primary reconstructible pair (`gpt-4o-mini` / coder-agent mix): **1.41×**,
  inside the announced E4 band **1.2×–1.5×** (E4 offline mean was ~1.38×;
  this reconstruction is 4302 vs E4’s 4199 — same fixture family, slightly
  different scripted mission wording; both within bounds).
- Opaque `input_bytes` proxy for `qwen2.5-coder:7b` is **informational only**
  (no logged message text); it does **not** authorize recalibration.
- Other models have reported usage without reconstructible pre-send estimates;
  no documented multi-model instability gate is triggered.
- No automatic calibration loop. No weight change. No new estimator id.

## Écarts à la consigne

Aucun écart fonctionnel. `ten-editions-models.csv` was inventoried as named by
the audit and **not retained** for the gap table (no prompt tokens). The D3
envelope question is untouched in `offline_qualification.md` /
`d3_campaign_report.json`.

## Vérifications

| Contrôle | Résultat |
|---|---|
| `nim c` `scripts/qa/estimator_multimodel_d3_reconstruct.nim` (Nim 2.4.0) | OK |
| Helper emits 7 estimates, pure JSON on stdout | OK |
| `python3 scripts/qa/estimator_multimodel_bench.py --helper-bin …` | OK (decision `leave_estimator_unchanged`) |
| Network / paid model calls | none |
| `docs/qa/offline_qualification.md` / `d3_campaign_report.json` envelope text | unmodified |
| Estimator source (`token_estimator.nim`) | unmodified |
| New nimble test | none (script + receipt) |

## Fichiers touchés

- `docs/qa/estimator_multimodel_bench.md` (this receipt; plan then results)
- `scripts/qa/estimator_multimodel_bench.py` (offline bench driver)
- `scripts/qa/estimator_multimodel_d3_reconstruct.nim` (offline D3 estimate helper)
