# Receipt: estimator calibration (E4 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `d5582f7011bc41a1dbd43c74cf9ad2f5b79d6116` (E3 merged, PR #84)  
**Branch:** `cursor/e4-estimator-calibration-9d97`  
**PR:** *(filled on open)*  
**Scope:** Instrument estimate↔usage gap when a trace reports real usage; one-shot bound adjustment from D3 campaign measurements. No package version bump. No other lots. No agent product. No paid LLM. No new tests. No automatic calibration loop.

## Plan (recorded before implementation)

### 1. Instrument the gap (when usage is real)

When an execution completes an inference and the provider supplies reported usage
(`TokenUsage.isReported` with input/prompt counters), record the gap between the
pre-send C2 estimate and the reported prompt tokens on the same
`jekInferenceCompleted` event (and equivalent completion sites).

Attributes (scalars, allowlisted for diagnostic metadata export):

| Key | Meaning |
|---|---|
| `estimatedPromptTokens` | C2 estimate used for that send (`ContextManifest.estimatedPromptTokens`) |
| `estimatorId` | Active estimator id (default `content-class-v1` / post-adjust id) |
| `estimateGapPromptTokens` | `estimated − reportedPrompt` (positive ⇒ over-estimate) |
| `estimateOverReportedBp` | Over-estimate in basis points: `(estimated − reported) * 10000 / reported` when `reported > 0` |

Rules:

- Gap attributes are emitted **only** when usage is reported and prompt tokens are present.
- No second journal, no new persistence, no hot tuning, no background calibration loop.
- Helper lives next to the C2 contract (`token_estimator.nim`) so all completion sites share one formula.

### 2. One-shot bound adjustment from D3

Sources (already on `main`, offline reuse only):

- `docs/qa/d3_campaign_report.json` — campaign totals: 7 provider calls, 3044 prompt / 111 completion / 3155 total; briefing estimate 157 (`content-class-v1`).
- `docs/qa/offline_qualification.md` — mission outcomes; notes that fine calibration was deferred to E4.
- Offline reconstruction: re-run the D3 fixture path **without network** to collect pre-send `estimatedPromptTokens` from `jekInferenceStarted`, then compare to the campaign’s mean reported prompt tokens (`3044 / 7`).

Actions:

1. Document the measured gap (estimate vs reported prompt) in this receipt.
2. Adjust content-class weights **once** so documented error bounds reflect the D3 observation while remaining deliberately over-conservative vs `len/4` / typical BPE.
3. Keep a versioned estimator id if weights change (`content-class-v1` → `content-class-v2`); update C2 receipt cross-link / `sdk_capabilities` row only as needed for the default id.
4. No automatic recalibration; no runtime self-tuning.

### 3. Tests

**Aucun test nouveau** (consigne). Verification = `nim check` on touched files + façade, plus existing perimeter suites (`test_token_estimator`, neighbors that exercise inference journal / compaction / providers). The measured gap lives in this receipt only.

### 4. Docs

- This receipt under `docs/qa/`.
- Row / pointer in `docs/sdk_capabilities.md` for E4 calibration.
- Cross-note from C2 receipt that E4 adjusted bounds once from D3.

## Périmètre livré

*(filled after implementation)*

## Écarts à la consigne

*(filled after implementation)*

## Décisions

*(filled after implementation)*

## Écart mesuré (D3) et bornes ajustées

*(filled after implementation)*

## Vérifications

*(filled after implementation)*

## Fichiers touchés

*(filled after implementation)*
