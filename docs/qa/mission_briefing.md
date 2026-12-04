# Receipt: mission briefing (D2 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `a5d3ee6f45bf11485bd9b3bedf3805d32f12679f` (D1 merged, PR #77)  
**Branch:** `cursor/d2-mission-briefing-d1ba`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/78  
**Scope:** Bounded mission briefing reconstructed from the existing session goal fact. No package version bump. No other lots. No agent product. No paid LLM.

## Plan (recorded before implementation)

### 1. Bounded briefing type

Define a `MissionBriefing` projection with sections in this order:

| Section | Source on `GoalRecord` / host | Bounds |
|---|---|---|
| Requested goals | `requested` (+ optional `successCriteria`) | Immutable; never altered by reconstruction |
| Revisable strategy | `strategy` | Ceiling `DefaultMaxStrategyRevisions` (= 8) |
| Constraints | `constraints` | As stored |
| Budget | `maxStrategyRevisions` / `revisionsUsed` plus optional host ceilings (`maxContextTokens`, `maxSteps`) when supplied | Strategy revisions capped at 8 |
| `supplyGoalInformation` contributions | Observations with kind `host_information` only | Bounded by size contract below |

### 2. Reconstruction from session fact

- Read `_nimagent.goals` via existing `loadGoalBoard(session)`.
- No second journal, no new `StoredRecordKind`, no new durable fact key.
- Public entry: reconstruct from `Session` + `goalId` (plus agent convenience that forwards config ceilings).

### 3. Size bound via C2

- Rendered briefing text measured with injectable `TokenEstimator` (`resolveTokenEstimator` / default `content-class-v1`).
- Optional `maxBriefingTokens`: when positive and estimate exceeds, drop oldest `host_information` first, then trim strategy hypotheses / plan text; never drop or rewrite `requested`.
- `truncated` flag + `estimatedTokens` on the result.

### 4. Tests (strict — one only)

One reconstruction test from a fixture session: seed `GoalsFact`, reconstruct, assert requested/strategy/constraints/budget/supplied info and token bound. Nothing else.

### 5. Docs

- This receipt; line in `docs/sdk_capabilities.md`; short note in `docs/autonomy_goals.md`.

## Périmètre livré

1. Module `src/nimagent/core/mission_briefing.nim` — types `MissionBriefing` /
   `MissionBriefingBudget`, `reconstructMissionBriefing` (session + agent),
   `renderMissionBriefing`.
2. Export façade via `src/nimagent.nim`.
3. Strategy ceiling in the briefing never exceeds `DefaultMaxStrategyRevisions` (8).
4. Size bound via injectable C2 `TokenEstimator`; optional `maxBriefingTokens`.
5. Test unique: `tests/test_mission_briefing.nim` (fixture `_nimagent.goals`).
6. Docs: ce récépissé, `docs/autonomy_goals.md`, ligne D2 dans `docs/sdk_capabilities.md`.
7. Entrée `test_mission_briefing` dans `nimagent.nimble`.

## Écarts à la consigne

Aucun.

## Décisions

- Module dédié (pas d’extension de `composeGoalPrompt` / `advanceGoal`) : le
  briefing D2 est une projection pour hôtes et lots suivants (E1/D3), sans
  changer le prompt ReAct actuel.
- Apports `supplyGoalInformation` = observations `kind == "host_information"`
  uniquement ; les autres observations de mission restent hors briefing.
- Budget briefing = plafond de révisions de stratégie (+ used) et, si fournis,
  `maxContextTokens` / `maxSteps` de l’hôte. Pas de nouveau champ durable.
- Si `maxBriefingTokens` est trop bas pour contenir même le `requested`,
  `truncated` est vrai mais `requested` reste intact (jamais tronqué).
- Pas de bump de `GoalBoardSchemaVersion` : lecture seule du fait existant.

## Vérifications

Environnement local: Linux x86_64, Nim 2.4.2 (compatible ≥ 2.4.0), zéro requête
modèle payante.

| Contrôle | Résultat |
|---|---|
| `nim check` `core/mission_briefing.nim` + façade | OK |
| Profils offline / standard / openai / cli | OK |
| `test_mission_briefing` | 1/1 OK |
| `test_mission_model_tools` (périmètre voisin) | 4/4 OK |
| `test_autonomy_goals` (périmètre touché) | 28/28 OK |
| Version paquet | inchangée (`0.4.0` jusqu’au gel 0.5.0) |

## Fichiers touchés

- `src/nimagent/core/mission_briefing.nim` (nouveau)
- `src/nimagent.nim`
- `tests/test_mission_briefing.nim` (nouveau)
- `nimagent.nimble`
- `docs/qa/mission_briefing.md` (ce récépissé)
- `docs/autonomy_goals.md`
- `docs/sdk_capabilities.md`

## Follow-up: information authority

The model-facing supplyGoalInformation tool records a bounded model_information_proposal, never host_information, and does not clear gpAwaitingInfo. Only the trusted host API supplies the missing fact and releases the barrier. Mission tools target the active explicit goal; strategy changes cannot reopen a waiting or terminal goal or a suspended reconciliation. During a live owning advance, its in-flight marker still permits ordinary strategy changes. The briefing excludes superseded host observations and model proposals; recent prompt selection counts current observations rather than obsolete slots. Existing historical host_information records cannot be retrospectively authenticated by this migration. Update D1/D3 fixtures to prove the host confirmation step. No paid calls.
