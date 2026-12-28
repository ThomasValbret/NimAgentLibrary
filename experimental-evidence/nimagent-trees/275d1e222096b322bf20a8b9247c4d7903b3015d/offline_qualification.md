# Receipt: offline qualification then real campaign protocol (D3 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `07707b3f58b1dd99378b6a09302df1f1c7821dfd` (D2 merged, PR #78)  
**Branch:** `cursor/d3-offline-qualification-e161`  
**Scope:** Offline qualification only (stubbed/scripted model, **zero network model requests**). Real campaign protocol + envelope request for Quentin. **No paid/real model calls in this lot.** No package version bump. No other lots.

## Plan (recorded before implementation)

1. Fixtures: example repo under `tests/fixtures/d3_qualification/`, D2 briefing reconstruction, goals verifiable with existing `GoalVerifier`.
2. Offline loop with `ScriptedProvider`; assertions on the trace: D1 tools used, C2 budget respected, clean stop on bounds.
3. Write real-campaign protocol: success criteria, metrics, requested envelope (models, request count, spend/ceiling).
4. Stop. Receipt documents waiting for envelope. No campaign without envelope.

## Périmètre livré

1. **Fixtures** `tests/fixtures/d3_qualification/`
   - `example_repo/` (README + `src/target.nim` with `MARKER=d3-ok`)
   - `briefing_seed.json` (requested / criteria / constraints)
2. **Offline qualification tests** `tests/test_d3_offline_qualification.nim` (3 tests):
   - Scripted goal loop uses D1 `reviseStrategy` + `recordContradiction`, inspects example repo, reaches `gaVerifiedSuccess`; D2 briefing reconstructed; C2 `content-class-v1` bounds size.
   - `supplyGoalInformation` model tool resumes `gpAwaitingInfo` while idle (between advances), zero network.
   - Clean stop on `maxSteps`: `rsSuspended` / `RunCodeMaxSteps`, requested preserved.
3. **D1 mid-advance fix** (required for qualification of the loop):
   - `missionModelMayMutateGoal`: model tools may mutate during **their owning** goal advance.
   - Host APIs remain idle-only unless `fromMissionModelTool=true` from the tool wrappers.
   - After `runResult`, `advanceGoal` reloads `_nimagent.goals` so tool mutations are not clobbered.
4. Docs: this receipt (incl. campaign protocol + envelope), `docs/autonomy_goals.md`, line D3 in `docs/sdk_capabilities.md`.
5. `nimagent.nimble` entry `test_d3_offline_qualification`.

## Écarts à la consigne

Aucun écart de périmètre. La campagne réelle n’est **pas** exécutée (interdiction ratifiée).

## Décisions

- Correction D1 découverte en qualification: les outils modèle de mission refusaient toute mutation pendant `advanceGoal` (`Session is busy` / idle required) puis l’avance réécrivait un `GoalRecord` périmé par-dessus le board. Sans ce correctif, la boucle D3 ne peut pas asserter l’usage D1. Host APIs inchangées pour les appelants hors outil.
- Trois tests ciblés = les trois classes d’assertions de la consigne (D1 / C2 / bornes). Pas de campagne, pas de test spéculatif.
- Vérifieur existant (`GoalVerifier`) sur observation `jekToolCompleted` d’`inspectRepo` + preuve `actionId`; contenu du marqueur relu depuis la fixture.

## Vérifications

Environnement local: Linux x86_64, Nim 2.4.2 (≥ 2.4.0), **zéro requête modèle payante / réseau**.

| Contrôle | Résultat |
|---|---|
| `nim check` `core/goal.nim` + façade | OK |
| Profils offline / standard / openai / cli | OK |
| `test_d3_offline_qualification` | 3/3 OK |
| `test_mission_model_tools` (D1 voisin) | 4/4 OK |
| `test_mission_briefing` (D2 voisin) | 1/1 OK |
| `test_autonomy_goals` (périmètre touché) | 28/28 OK |
| Version paquet | inchangée (`0.4.0` jusqu’au gel 0.5.0) |
| Campagne réelle | **non exécutée** — en attente d’enveloppe |

## Protocole de campagne réelle (non exécuté)

Campagne distincte de la qualification hors ligne. À lancer **seulement** après enveloppe écrite de Quentin. Aucun agent produit: on qualifie les capacités SDK (D1 outils mission, D2 briefing, C2 estimateur) avec un modèle réel à tool-calling.

### Objectif

Répéter le scénario fixture (exemple repo + buts vérifiables) avec un fournisseur réel, mesurer écart estimation C2 vs usage rapporté, et confirmer arrêt propre sur bornes.

### Critères de réussite

1. Au moins une mission atteint `gaVerifiedSuccess` via le même vérifieur (preuve d’outil / marqueur fixture), avec au moins un outil D1 effectivement complété dans le journal.
2. Briefing D2 reconstructible après la mission; `estimatedTokens` via `content-class-v1`; `requested` intact.
3. Une mission volontairement bornée (`maxSteps` bas ou plafond de révisions) s’arrête proprement (`gaSuspended` / code stable), sans retry silencieux ni requête hors enveloppe.
4. Zéro requête hors modèles autorisés; compteur de requêtes et coût estimé ≤ plafond.

### Métriques à consigner

| Métrique | Source |
|---|---|
| Requêtes provider (POST / generate) | journal / ledger campagne |
| Tokens prompt / completion rapportés | `TokenUsage` provider |
| Estimation C2 avant envoi | `defaultTokenEstimator()` sur messages / briefing |
| Écart estimation vs usage | pour E4 ultérieur |
| Outils D1 complétés / refusés | journal `jekToolCompleted` / `jekToolDenied` |
| Attainments | `GoalProgress.attainment` |
| Arrêts sur borne | `RunCodeMaxSteps`, `max_strategy_revisions` |

### Déroulement proposé (après enveloppe)

1. Checkout du SHA candidat (tête D3 fusionnée ou gel ultérieur).
2. Copier la fixture `tests/fixtures/d3_qualification/example_repo` dans un workspace de campagne isolé.
3. Configurer le provider réel **uniquement** avec les modèles de l’enveloppe; `maxSteps` / plafonds session alignés.
4. Exécuter 2–3 missions scriptées hôte (succès vérifié, awaiting_info+supply, borne maxSteps) — pas de boucle ouverte.
5. Écrire le reçu de campagne sous `docs/qa/` (SHA, modèles, compteurs, écarts C2, incidents).
6. Stop si le plafond ou le nombre de requêtes est atteint.

## Enveloppe demandée à Quentin

La ratification du lot D3 **ne vaut pas** enveloppe. Demande explicite:

| Champ | Demande |
|---|---|
| Modèles autorisés | Un seul modèle tool-calling à faible coût, ex. `gpt-4o-mini` **ou** équivalent OpenAI-compatible local déjà qualifié sur le dépôt (un seul id figé à l’autorisation). Pas de bascule de modèle en cours de campagne. |
| Nombre de requêtes | **≤ 30** appels provider au total (toutes missions + retries inclus). |
| Plafond / spend | **≤ 5 EUR** (ou équivalent compte), fenêtre **48 h** à compter de l’autorisation écrite. |
| SHA candidat | Tête `main` après fusion de cette PR D3 (ou SHA que Quentin désigne). |
| Hors scope | Pas d’autre lot, pas de bump `0.5.0`, pas de calibration E4 hors mesures consignées. |

Dès réception de l’enveloppe écrite (modèles + plafond + plafond de requêtes + SHA), un lot/campagne ultérieur peut exécuter le protocole ci-dessus. **Ce lot s’arrête ici.**

## Statut d’attente

**WAITING_FOR_ENVELOPE.** Qualification hors ligne livrée. Campagne réelle non démarrée. Aucune requête modèle payante n’a été émise pour D3.

## Fichiers touchés

- `src/nimagent/core/goal.nim` (autorisation mutation outil pendant avance propriétaire + reload board)
- `tests/test_d3_offline_qualification.nim` (nouveau)
- `tests/fixtures/d3_qualification/**` (nouveau)
- `nimagent.nimble`
- `docs/qa/offline_qualification.md` (ce récépissé)
- `docs/autonomy_goals.md`
- `docs/sdk_capabilities.md`
