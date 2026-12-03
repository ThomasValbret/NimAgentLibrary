# Receipt: offline multi-model estimator bench (F8)

**Date:** 2026-12-03  
**Base at start:** `main` @ `1d2e158971b8120a2fd8a66fe218b709071d5c2e` (merge #98 / F7)  
**Audit tip (consigne):** `db77025f` — main advanced by F1–F7; F8 starts from F7 merge tip  
**Branch:** `cursor/f8-estimator-multimodel-bench-654f`  
**PR:** (filled after open)  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0` (D3 offline reconstruction helper); Python 3 for the bench script  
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

## Inventory (to be filled)

### Retained

_(filled at implementation)_

### Examined, not retained

_(filled at implementation)_

## Bench results — table by model

_(filled after script run)_

## Bounded decision

_(filled after script run)_

## Vérifications

_(filled after script run)_

## Fichiers touchés

_(filled after implementation)_
