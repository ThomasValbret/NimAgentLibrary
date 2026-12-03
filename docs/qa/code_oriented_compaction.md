# Receipt: code-oriented compaction (E3 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `e9aeda32a12789aad16c5ab22dce856ab5335d3b` (E2 merged, PR #83)  
**Branch:** `cursor/e3-code-oriented-compaction-730b`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/84  
**Scope:** Compaction keeps code references (identifiers, paths, signatures, citations); thresholds use C2 `TokenEstimator`. No package version bump. No other lots. No agent product. No paid LLM.

## Plan (recorded before implementation)

### 1. Code-oriented summarizer contract

Tighten compaction so a coding conversation is compacted without losing referents:

| Keep verbatim | Summarize | Never do |
|---|---|---|
| Identifiers, file paths, function/type signatures, backtick citations, `artifactId` / `artifactRef` | Prose (objectives, decisions, outcomes, open questions) | Paraphrase fenced/code bodies so names/paths/signatures disappear |

Mechanics (deterministic, offline-safe):

1. Extract anchors from the bounded compaction input (paths, signatures, backtick citations, artifact refs).
2. Skeletonize fenced code blocks in the summarizer *input*: keep language tag + signature-like lines; omit paraphraseable bodies (references retained via anchors).
3. Update the summarizer system prompt for code-oriented rules (prose only; preserve anchors verbatim).
4. After the summarizer returns, `ensurePreservedReferences` merges any missing anchors into a `[Preserved references]` trailer so references survive even if the model drops them.

Does not insert mutable content into the E1 invariant prompt prefix (system/briefing/tools); compaction remains a session-summary side channel.

### 2. Thresholds consume C2 (not raw `len/4`)

Confirm and keep: trigger/target selection, turn costs, and bounded-input clipping all go through `estimateTextTokens` / `estimateTurnTokens` / `effectiveTokenEstimator` → injectable `TokenEstimator` (default `content-class-v1`). No decision path reintroduces a bare `len/4` heuristic. Legacy `legacy-char-div4-v1` remains opt-in only.

### 3. Tests (strict — one only)

One compaction test on a fixture conversation that contains code (paths, signatures, backtick citations). Mock summarizer returns prose that omits those anchors; assert the recorded `SummaryRecord` still contains them. Nothing else.

### 4. Docs

- This receipt; `docs/sdk_capabilities.md` row for code-oriented compaction (E3).

## Périmètre livré

1. `extractCodeCompactionAnchors` / `skeletonizeCodeForCompaction` / `ensurePreservedReferences` / `CodeOrientedSummarizerPrompt` in `src/nimagent/context/compaction.nim`.
2. `maybeCompactSession` extracts anchors from the full bounded input, feeds a skeletonized view to the summarizer, and re-injects missing anchors into the recorded summary.
3. Thresholds unchanged in contract: still `estimateTurnTokens` / `effectiveTokenEstimator` (C2); documented in this receipt and asserted in the test via `ContentClassEstimatorId`.
4. Test unique: `tests/test_code_oriented_compaction.nim`.
5. Docs: ce récépissé, `docs/sdk_capabilities.md`.
6. Entrée `test_code_oriented_compaction` dans `nimagent.nimble`.

## Écarts à la consigne

Aucun.

## Décisions

- **Ancrages déterministes + trailer** plutôt que de faire confiance seule à la consigne du modèle: le mock (et un résumé défaillant) omettent volontairement les références; le SDK les réinjecte. Garantit le critère « never lose references » hors ligne.
- **Skeletonize des fences** dans l'entrée du summarizer uniquement: le texte borné d'origine reste la source des ancrages; le modèle ne reçoit pas le corps paraphraseable.
- **Pas de nouveau module**: helpers colocalisés dans `compaction.nim` (même surface d'export via façade / `nimagent/context`).
- Seuils C2 déjà branchés en C2: E3 **vérifie et documente**, sans rebascule vers `len/4`. `effectiveReservedOutputTokens` garde `maxContextTokens div 4` (= plafond 25 % réserve sortie), hors métrique de décision tokens.

## Vérifications

Environnement local: Linux x86_64, Nim 2.4.0, zéro requête modèle payante.

| Contrôle | Résultat |
|---|---|
| `nim check` `context/compaction.nim` | OK |
| `nim check` façade `src/nimagent.nim` | OK (warnings sha1 préexistants) |
| `test_code_oriented_compaction` | 1/1 OK |
| `test_compaction` (périmètre) | 2/2 OK |
| Version paquet | inchangée (`0.4.0` jusqu’au gel 0.5.0) |

## Fichiers touchés

- `src/nimagent/context/compaction.nim`
- `tests/test_code_oriented_compaction.nim` (nouveau)
- `nimagent.nimble`
- `docs/sdk_capabilities.md`
- `docs/qa/code_oriented_compaction.md` (ce récépissé)
