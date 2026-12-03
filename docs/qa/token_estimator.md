# Receipt: calibrated token estimator (C2 / 0.5.0)

**Date:** 2026-12-02  
**Base:** `main` @ `2efddd17331221fa7348c0f3bfe4063de95a6f78` (C1 merged, PR #74)  
**Branch:** `cursor/c2-token-estimator-07b4`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/75  
**Scope:** SDK budget/compaction estimation only. No package version bump. No agent product.

## Périmètre livré

1. **Contrat `TokenEstimator`** (`src/nimagent/utils/token_estimator.nim`)
   - `estimateString` / `estimateMessage`
   - `charsPerTokenFloor` réservé au **clip** (troncature d’entrée de compaction), jamais comme métrique de décision budget
   - `resolveTokenEstimator`, exporté via `providers/base`, `context/compaction`, `nimagent/context`
2. **Estimateur embarqué par défaut `content-class-v1`**
   - Classes: identifiants, littéraux (chaînes/nombres), mots de prose, ponctuation/opérateurs
   - Délibérément sur-conservatif vs l’ancienne heuristique `len/4`
3. **Branchement budget / compaction**
   - `LLMProvider.countTokens` → estimateur injecté ou défaut
   - `estimateTextTokens` / `estimateMessageTokens` / router sans fournisseur principal → même contrat
   - Clips `formatBoundedSummaryInput` via `clipCharCap` (plus de `* 4` brut)
4. **Injection externe**
   - `newExternalTokenEstimator(id, proc)` — pas de dépendance obligatoire, pas de réseau, jamais actif par défaut
5. **Repli nommé**
   - `newLegacyCharDiv4TokenEstimator` (`legacy-char-div4-v1`) — opt-in explicite uniquement

## Écarts à la consigne

Aucun écart fonctionnel.

Notes de périmètre (non-écarts):

- `presentation.nim` et le lab / exemples Code Zero conservent des `div 4` **hors** chemin de décision budget/compaction (affichage / campagnes). Non touchés.
- `effectiveReservedOutputTokens` garde `maxContextTokens div 4` (= plafond à 25 % de la fenêtre pour la réserve de sortie). Ce n’est **pas** l’heuristique de comptage de tokens.

## Décisions

- Module sous `utils/` pour éviter un cycle `providers` ↔ `context`.
- Champ `LLMProvider.tokenEstimator` comme point d’injection unique côté fournisseur; vide = défaut `content-class-v1`.
- `estimateMessage` du contrat reprend les surcoûts historiques (4 / message, 6+noms/args / toolCall, images).
- Pondérations `content-class-v1` (sur-conservatrices, calibrées post-CI au lot C2; **remplacées par E4**):
  - identifiant / littéral / mot de prose: `(len+2) div 3` (≥ 1) — ~3 chars/token
  - ponctuation/opérateurs: **pool** sur toute la chaîne, `(n+2) div 3`
- Distinction identifiant / prose: `_`, chiffre, ou CamelCase interne → identifiant.
- Clip: `charsPerTokenFloor = 2` pour le défaut (sous-estime les caractères par token, cohérent avec la sur-estimation).
- **Calibration CI (push-checks, C2):** un premier réglage (ponctuation à 1/glyphe, id/littéral à `/2`) faisait échouer le consommateur offline `tests/consumers/retrieval/admission.nim` sur fenêtre 4096. Correctif C2: assouplir les poids; filler admission piloté par `defaultTokenEstimator()`.
- **E4 (2026-12-03):** une seule recalibration des bornes depuis les mesures D3 → défaut `content-class-v2` (`(len+4) div 5`). Voir [estimator_calibration.md](estimator_calibration.md). Pas de boucle automatique.

## Bornes d’erreur (error bounds)

Objectif: **stabilité des décisions**, pas l’exactitude billing.

| Contenu (ASCII) | Relatif à `len/4` | Relatif à un tokenizer BPE typique (ordre de grandeur) |
|---|---|---|
| Prose anglaise | typiquement ~1.2×–1.5× plus haut | proche / légèrement au-dessus |
| Identifiants / code dense | ~1.2×–1.5× (`/3` vs `/4`) | souvent au-dessus |
| JSON / ponctuation dense | ~1.3×–1.5× (pool `/3`, plus littéraux `/3`) | sur-estimation modérée (volontaire) |
| Chaîne vide | 0 = 0 | exact |

Bornes documentées pour le défaut:

- **Plancher décisionnel** pour texte non vide: `max(1, estimate)` via `countTokens` / `estimateTextTokens`.
- **Magnitude** attendue sur ASCII non vide: environ `len/8 … len` (suite `test_token_estimator`).
- **Monotonie**: préfixe plus long ⇒ estimation ≥ (même suite).
- **Biais**: sur-estimation volontaire ⇒ compaction / omission **plus tôt** qu’avec `len/4` (fixture compaction recalibrée). Fenêtre offline 4096 du consommateur admission reste viable après calibration.
- **Sous-estimation résiduelle possible** sur alphabets non ASCII / tokens multi-octets: le classifieur travaille au **byte** ASCII; hors scope C2. **Calibration mesurée livrée en E4** ([estimator_calibration.md](estimator_calibration.md)): écart D3 reconstruit hors ligne, défaut passé à `content-class-v2`.
- Le repli `legacy-char-div4-v1` conserve l’ancien biais (souvent sous-estimant le code).

## Vérifications

| Contrôle | Résultat |
|---|---|
| `nim check` `token_estimator`, `providers/base`, `providers/router`, `context/compaction`, `context.nim`, façade `src/nimagent.nim` | OK |
| Profils `offline`, `standard`, `openai`, `cli` | OK |
| `tests/test_token_estimator.nim` (magnitude + monotonie + legacy + external) | OK |
| `tests/test_providers.nim` (`countTokens`) | OK |
| `tests/test_compaction.nim` (fixture recalibrée content-class) | OK |
| `tests/consumers/retrieval/admission.nim` (offline, fenêtre 4096) | OK après calibration poids + filler |
| Requête modèle payante / réseau | aucune |

## Fichiers touchés (principaux)

- `src/nimagent/utils/token_estimator.nim` (nouveau)
- `src/nimagent/providers/base.nim`, `providers/router.nim`
- `src/nimagent/context/compaction.nim`, `selection.nim`, `context.nim`
- `tests/test_token_estimator.nim` (nouveau), `test_providers.nim`, `test_compaction.nim`
- `nimagent.nimble`, `docs/targeted_context_recipe.md`, `docs/sdk_capabilities.md`, ce récépissé
