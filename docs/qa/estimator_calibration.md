# Receipt: estimator calibration (E4 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `d5582f7011bc41a1dbd43c74cf9ad2f5b79d6116` (E3 merged, PR #84)  
**Branch:** `cursor/e4-estimator-calibration-9d97`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/85  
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
| `estimatorId` | Active estimator id (default `content-class-v2` after this lot) |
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

**Aucun test nouveau** (consigne). Verification = `nim check` on touched files + façade, plus existing perimeter suites. The measured gap lives in this receipt only.

### 4. Docs

- This receipt under `docs/qa/`.
- Row / pointer in `docs/sdk_capabilities.md` for E4 calibration.
- Cross-note from C2 receipt that E4 adjusted bounds once from D3.

## Périmètre livré

1. **Instrumentation** (`estimatorUsageGapAttributes` / `mergeEstimatorUsageGap` in `utils/token_estimator.nim`):
   - Attached on `jekInferenceCompleted` in direct / ReAct loops, plan-and-execute planning, and decision-context task inference.
   - Emitted only when `usage.hasCounter(ucInput)`.
   - Diagnostic allowlist extended in `runtime/journal.nim` for the four scalar keys.
2. **One-shot weight adjust → `content-class-v2`**:
   - Content-class runs (id / literal / prose / punct pool): `(len+4) div 5` (~5 chars/token; was `(len+2) div 3` ≈ 3 chars/token in v1).
   - `charsPerTokenFloor` remains 2 (clip only).
   - Default id constant `ContentClassEstimatorId` = `content-class-v2`.
3. **Fixture recalibration** (existing consumers only, same behaviour assertions):
   - `tests/test_compaction.nim` filler `repeat(4)` so 8 turns still exceed the 80% trigger under v2.
   - `tests/consumers/retrieval/admission.nim` pressure pad 80 (was 160 under v1) so the small window still admits exactly one ranked block.
4. Docs: this receipt; `docs/sdk_capabilities.md` E4 row; C2 receipt cross-note; recipe / provider comment id updates.

## Écarts à la consigne

Aucun. La campagne D3 n’avait pas consigné d’`estimatedPromptTokens` par requête; l’écart mesuré est reconstruit hors ligne (même fixture / 7 appels) contre la moyenne de prompt rapportée (`3044/7`), sans nouvelle requête payante.

## Décisions

- **Pas de boucle de calibration**: l’instrumentation écrit des attributs de journal; les poids ne bougent plus à l’exécution.
- **Version `content-class-v2`**: changement de pondération ⇒ nouvel id (traces / `estimatorId` distinguables de v1).
- **Cible ~1.2×–1.5×** au-dessus de l’usage prompt gpt-4o-mini D3 (toujours sur-conservatif), plutôt que de viser l’égalité billing.
- Recalibrage des fixtures compaction / admission uniquement: assertions de comportement inchangées; seuls les fillers/pads absolus suivaient v1.

## Écart mesuré (D3) et bornes ajustées

### Mesures source (campagne réelle, `docs/qa/d3_campaign_report.json`)

| Métrique | Valeur |
|---|---|
| Modèle | `gpt-4o-mini` |
| Provider calls | 7 |
| Prompt / completion / total rapportés | 3044 / 111 / 3155 |
| Moyenne prompt rapportée | **434** (`3044 / 7`) |
| Briefing mission 1 (v1, campagne) | 157 |

### Reconstruction hors ligne (même fixture D3, zéro réseau)

Pré-send `estimatedPromptTokens` lus sur `jekInferenceStarted` pour un parcours aligné sur les 3 missions (7 appels au total):

| Estimateur | Somme est. (7) | Moyenne est. | Ratio vs moyenne rapportée 434 | Gap moyen (est − rapp.) | Over-reported bp |
|---|---|---|---|---|---|
| `content-class-v1` (avant E4) | 6173 | **881** | **2.03×** | +447 | ≈ +10250 |
| `content-class-v2` (après E4) | 4199 | **600** | **1.38×** | +166 | ≈ +3825 |

Briefing reconstruit hors ligne: 158 (v1) → **114** (v2).

### Bornes d’erreur documentées (`content-class-v2`)

Objectif inchangé: **stabilité des décisions**, pas l’exactitude billing.

| Contenu (ASCII) | Relatif à `len/4` | Relatif à gpt-4o-mini D3 (prompt moyen) |
|---|---|---|
| Mix agent codeur D3 (messages + outils) | typiquement ≥ `len/4` sur runs courts via ceil | **~1.38×** (mesure E4) |
| Prose / id / littéral / ponctuation pool | `(len+4) div 5` (~5 chars/token) | sur-estimation modérée volontaire |
| Chaîne vide | 0 = 0 | exact |

- **Plancher décisionnel** non vide: `max(1, estimate)` inchangé.
- **Magnitude** ASCII non vide: toujours environ `len/8 … len` (suite `test_token_estimator`).
- **Monotonie** inchangée.
- **Biais**: reste sur-conservatif (compaction / omission plus tôt qu’un tokenizer billing); E4 réduit le sur-comptage D3 de ~2.0× à ~1.4× **une seule fois**.
- Pas de second réglage prévu avant le gel 0.5.0.

## Vérifications

Environnement local: Linux x86_64, Nim 2.4.0, zéro requête modèle payante.

| Contrôle | Résultat |
|---|---|
| `nim check` `token_estimator`, `journal`, `execution`, `task_runtime`, façade | OK (warnings sha1 préexistants) |
| `test_token_estimator` | 5/5 OK |
| `test_providers` (`countTokens`) | OK |
| `test_compaction` | 2/2 OK (filler recalibré) |
| `test_code_oriented_compaction` | 1/1 OK |
| `test_d3_offline_qualification` | 3/3 OK |
| `test_mission_briefing` | 1/1 OK |
| `test_journal_and_trace` | OK |
| `tests/consumers/retrieval/admission.nim` (offline) | PASS (pad recalibré) |
| Sonde locale gap attrs (usage rapporté stub) | attrs présents + allowlist diagnostic |
| Version paquet | inchangée (`0.4.0` jusqu’au gel 0.5.0) |

## Fichiers touchés

- `src/nimagent/utils/token_estimator.nim` (v2 + gap helpers)
- `src/nimagent/runtime/journal.nim` (allowlist)
- `src/nimagent/core/private/execution_loops.nim`
- `src/nimagent/core/private/execution_entrypoints.nim`
- `src/nimagent/core/private/task_inference.nim`
- `src/nimagent/providers/base.nim` (commentaire id)
- `tests/test_token_estimator.nim`, `tests/test_compaction.nim`
- `tests/consumers/retrieval/admission.nim`
- `docs/qa/estimator_calibration.md` (ce récépissé)
- `docs/qa/token_estimator.md` (renvoi E4)
- `docs/sdk_capabilities.md`
- `docs/targeted_context_recipe.md`, `docs/repo_composition_recipe.md` (id défaut)
