# Receipt: mission model tools (D1 / 0.5.0)

**Date:** 2026-12-02  
**Base:** `main` @ `bf5a5005c80a9cd48e387a890addabe84dd5bafe` (C3 merged, PR #76)  
**Branch:** `cursor/d1-mission-model-tools-3829`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/77  
**Scope:** Opt-in model tools for existing host Goal APIs only. No package version bump. No other lots. No agent product.

## Plan (recorded before implementation)

### 1. Inventory (host APIs)

| API | Signature (essence) | Semantics | Preconditions |
|---|---|---|---|
| `reviseStrategy` | `(goal, planSummary, nextAction, invalidateHypothesisIds=, newHypothesis=): bool` | Mutates revisable strategy only; never `requested` | Revision ceiling (`maxStrategyRevisions`); returns `false` when exhausted |
| `recordContradiction` | `(agent, goalId, hypothesisIdOrText, observationSummary, nextAction=): GoalProgress` | Appends contradiction observation + revises strategy | Idle session; known goal; may suspend at revision limit |
| `supplyGoalInformation` | `(agent, goalId, observation): GoalRecord` | Bounded briefing addition (`host_information`); resumes from `awaiting_info` | Idle session; user-explicit goal in `gpAwaitingInfo`; non-empty observation |

### 2. Exposure (opt-in, governed dispatch)

- `installMissionModelTools(agent)` registers three tools of the same names through the existing tool registry.
- Activation requires mission configuration: `GoalStartOptions.enableModelMissionTools = true` (default **false**), persisted on `GoalRecord`.
- Tools run only via `dispatchToolCall` / normal model path; same permission / authorization gates as other tools.
- Never registered by `newAgent` / builtins / façade defaults.

### 3. Host prerogative

- Host procs stay callable unchanged; model tools call into them (or the same board mutations) and add no privilege the host lacks.

### 4. Bounds

- `reviseStrategy` touches strategy only; `requested` stays immutable.
- `supplyGoalInformation` remains a bounded observation + phase resume, not a new mandate.

### 5. Tests (strict — four only)

1. `recordContradiction` dispatch → execution  
2. `reviseStrategy` dispatch → execution  
3. `supplyGoalInformation` dispatch → execution  
4. Rejection when mission opt-in is off  

## Périmètre livré

1. Champ `enableModelMissionTools` sur `GoalStartOptions` / `GoalRecord` (défaut false; sérialisation rétrocompatible).
2. `installMissionModelTools(agent)` dans `src/nimagent/core/goal.nim` — enregistre
   `recordContradiction`, `reviseStrategy`, `supplyGoalInformation` avec
   `authorizeArgs` qui refuse si l’objectif n’a pas l’opt-in mission.
3. Permissions outils: `{tpSafe, tpNoNetwork, tpWriteOnly}`, `secStandard` (même famille que les wrappers mission DEM-6).
4. Host API inchangées et toujours appelables sans le flag.
5. Tests: `tests/test_mission_model_tools.nim` (4 tests).
6. Docs: ce récépissé, `docs/autonomy_goals.md`, ligne D1 dans `docs/sdk_capabilities.md`.

## Écarts à la consigne

Aucun.

## Décisions

- Opt-in en deux couches: enregistrement explicite des outils **et** flag mission
  sur l’objectif. L’une sans l’autre ne suffit pas (outils absents vs
  `authorizeArgs` → `tool_forbidden`).
- `reviseStrategy` outil charge / sauve le board (la proc hôte mutait déjà un
  `GoalRecord` vivant; la persistance board reste du côté appelant, comme
  avant pour l’hôte).
- Pas d’ajout dans `nimagent/optional_tools` (gel hors façade).
- Pas de bump de `GoalBoardSchemaVersion`: champ booléen optionnel, défaut false.

## Vérifications

Environnement local: Linux x86_64, Nim 2.4.2 (compatible ≥ 2.4.0), zéro requête
modèle payante.

| Contrôle | Résultat |
|---|---|
| `nim check` `core/goal.nim` + façade | OK |
| Profils offline / standard / openai / cli | OK |
| `test_mission_model_tools` | 4/4 OK |
| `test_autonomy_goals` (périmètre touché) | 28/28 OK |
| Version paquet | inchangée (`0.4.0` jusqu’au gel 0.5.0) |

## Fichiers touchés

- `src/nimagent/core/goal.nim`
- `tests/test_mission_model_tools.nim` (nouveau)
- `nimagent.nimble`
- `docs/qa/mission_model_tools.md` (ce récépissé)
- `docs/autonomy_goals.md`
- `docs/sdk_capabilities.md`
