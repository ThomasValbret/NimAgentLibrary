# Receipt: offline qualification then real campaign protocol (D3 / 0.5.0)

**Date:** 2026-12-03  
**Base (offline PR):** `main` @ `07707b3f58b1dd99378b6a09302df1f1c7821dfd` (D2 merged, PR #78)  
**Offline PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/79 — merged as `f2c7e03005dcb404c958812874a234b3b3855166`  
**Campaign follow-up branch:** `cursor/d3-campaign-results-e161`  
**Scope:** Offline qualification (stubbed loop) **and** envelope-bounded real campaign after Quentin’s authorization (2026-12-03). No package version bump. No other lots / no D4.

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

Aucun écart de périmètre pour la partie hors ligne. La campagne réelle a ensuite été exécutée **uniquement** après enveloppe écrite de Quentin (voir section résultats).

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
| Campagne réelle | **exécutée** sous enveloppe (voir ci-dessous) ; JSON `docs/qa/d3_campaign_report.json` |

## Protocole de campagne réelle

Campagne distincte de la qualification hors ligne. Lancée seulement après enveloppe écrite de Quentin (2026-12-03). Aucun agent produit: qualification des capacités SDK (D1 / D2 / C2) avec un modèle réel à tool-calling.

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

## Enveloppe (demandée puis autorisée)

| Champ | Demandé | Autorisé (2026-12-03) | Observé |
|---|---|---|---|
| Modèle | un tool-calling (ex. `gpt-4o-mini`) | `gpt-4o-mini` figé | `gpt-4o-mini` @ `https://api.openai.com/v1` |
| Requêtes | ≤ 30 | ≤ 30 | **7** |
| Spend | ≤ 5 EUR / 48 h | ≤ 5 EUR / 48 h | **≈ 0.00048 EUR** (estim. list price × 0.92) |
| SHA candidat | tête après fusion D3 | `f2c7e03005dcb404c958812874a234b3b3855166` | idem |

## Résultats de la campagne réelle

**Exécutée:** 2026-12-03T00:57:54Z → 00:57:59Z (UTC), checkout `f2c7e03`, harness local (compteur dur ≤ 24, plafond enveloppe 30). Preuve machine: [d3_campaign_report.json](d3_campaign_report.json).

### Missions

| Mission | Résultat | Notes |
|---|---|---|
| `verified_success` | `gaVerifiedSuccess` / `gpVerified` | `inspectRepo` complété; marqueur fixture attesté par `GoalVerifier`. Briefing D2: 157 tokens estimés (`content-class-v1`), non tronqué, `requested` intact. |
| `awaiting_info_supply` | `gpAwaitingInfo` puis `supplyGoalInformation` (`asCompleted`) → `gaFinalAnswerReceived` | Outil D1 `supplyGoalInformation` complété hors avance (session idle). 1 apport `host_information` dans le briefing. |
| `max_steps_bound` | `gaSuspended` / `rsSuspended` / `max_steps_reached` | `maxSteps=1`; `requested` préservé; pas de retry hors borne. |

### Critères de réussite

| # | Critère | Statut |
|---|---|---|
| 1 | `gaVerifiedSuccess` + au moins un outil D1 dans le journal | **OK** — succès vérifié (mission 1); D1 `supplyGoalInformation` complété (mission 2). Écart: mission 1 n’a pas invoqué `reviseStrategy`/`recordContradiction` (le modèle a choisi `inspectRepo` seul). |
| 2 | Briefing D2 + C2 | **OK** — `content-class-v1`, `requested` intact |
| 3 | Arrêt propre sur borne | **OK** — `RunCodeMaxSteps` |
| 4 | Dans l’enveloppe | **OK** — 7 ≤ 30 requêtes; ≈0.00048 ≤ 5 EUR |

### Métriques

| Métrique | Valeur |
|---|---|
| Provider calls | 7 |
| Prompt / completion / total tokens (rapportés) | 3044 / 111 / 3155 |
| Estimation C2 briefing (mission 1) | 157 (`content-class-v1`) |
| Écart C2 vs usage (ordre de grandeur) | briefing 157 vs usage run total 3155 (usage = messages+outils complets; calibration fine → E4) |
| `stoppedEarly` (plafond soft 24) | false |
| D1 tools observés | `supplyGoalInformation` (oui); `reviseStrategy` / `recordContradiction` (non en campagne réelle — couverts hors ligne) |

### Déviations

- Pas de bascule de modèle, pas de requête hors `gpt-4o-mini`.
- Mission 1: le modèle réel n’a pas exercé `reviseStrategy`/`recordContradiction` (contrairement à la boucle scriptée hors ligne). Le critère « au moins un outil D1 » est satisfait via mission 2 (`supplyGoalInformation`).
- Aucune recalibration E4 dans ce lot (mesures consignées seulement).

## Statut

**CAMPAIGN_COMPLETE_WITHIN_ENVELOPE.** Qualification hors ligne fusionnée (`f2c7e03` / PR #79). Campagne réelle exécutée et consignées. D4 non démarré.

## Fichiers touchés

### Offline (PR #79)
- `src/nimagent/core/goal.nim` (autorisation mutation outil pendant avance propriétaire + reload board)
- `tests/test_d3_offline_qualification.nim` (nouveau)
- `tests/fixtures/d3_qualification/**` (nouveau)
- `nimagent.nimble`
- `docs/qa/offline_qualification.md` (récépissé)
- `docs/autonomy_goals.md`
- `docs/sdk_capabilities.md`

### Campagne (ce follow-up)
- `docs/qa/offline_qualification.md` (résultats + statut)
- `docs/qa/d3_campaign_report.json` (preuve compteurs)
