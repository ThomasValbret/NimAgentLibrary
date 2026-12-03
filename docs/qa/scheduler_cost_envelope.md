# Receipt: scheduler cost envelope (E2 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `253ee14a4db6c8238052e6585ff04d159c63e54d` (E1 merged, PR #82)  
**Branch:** `cursor/e2-scheduler-cost-envelope-b048`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/83  
**Scope:** Cost-per-execution + mission cost ceiling in the durable scheduler. No package version bump. No other lots. No agent product. No paid LLM.

## Plan (recorded before implementation)

### 1. Mission schema fields

Extend `ScheduleEnvelope` / `ScheduleDefineOptions` (session fact `_nimagent.schedules`, schema version **unchanged at 1** — new fields default to 0 on read):

| Field | Meaning |
|---|---|
| `costPerExecution` | Abstract cost units charged after each successful `advanceGoal` wake |
| `costCeiling` | Hard mission ceiling in the same units (**required**, must be `> 0`) |
| `costUsed` | Accumulated cost (persisted on the envelope) |

Units are host-chosen abstract cost units (token-economy axis), not a SDK currency ledger. Distinct from the existing optional `maxInferences` / `maxProviderPosts` envelope (unchanged).

### 2. Refuse without ceiling

- `defineSchedule` raises if `costCeiling <= 0`.
- `runScheduled`: if an entry has `costCeiling <= 0` (legacy board), clean stop without advance (`seDone` / `cost_ceiling_required`), recorded in the session fact. No effect.

### 3. Exceed → clean stop, no silent relaunch

- Before wake: if `costUsed >= costCeiling` → `seDone` / `cost_ceiling_exceeded` (no lease, no `advanceGoal`).
- After a successful advance: `costUsed += costPerExecution`; if then `costUsed >= costCeiling` → same terminal transition.
- `seDone` (not `seSuspended`): host cannot `resumeSchedule` a done entry; next `runScheduled` pass skips it (no silent relaunch). Distinct from inference/posts `budget_exhausted` suspension.

### 4. Tests (strict — one only)

One stop-at-ceiling test on stubbed offline execution: define with a finite ceiling, one wake that consumes it, assert `seDone` / `cost_ceiling_exceeded` in the session fact, second pass empty with no further effects. Nothing else.

Existing perimeter callers (`test_durable_scheduler`, `test_schedule_projection` fixture, example) receive a defined ceiling so they keep compiling under the new contract — not new behavioural tests.

### 5. Docs

- This receipt; contract + guide lines for the cost envelope; `docs/sdk_capabilities.md` row update.

## Périmètre livré

1. `ScheduleEnvelope.costPerExecution` / `costCeiling` / `costUsed` + define options; JSON round-trip on schema v1.
2. `defineSchedule` refuses `costCeiling <= 0` (and negative `costPerExecution`).
3. `runScheduled`: missing ceiling → `seDone` / `cost_ceiling_required`; exceed → `seDone` / `cost_ceiling_exceeded`; charge after successful advance.
4. Test unique: `tests/test_scheduler_cost_envelope.nim`.
5. Docs: ce récépissé, `docs/contracts/durable_scheduler.md`, `docs/durable_scheduler.md`, `docs/sdk_capabilities.md`.
6. Entrée `test_scheduler_cost_envelope` dans `nimagent.nimble`.
7. Callers périmètre mis à jour avec un plafond défini (suite L5, fixture D4, exemple).

## Écarts à la consigne

Aucun.

## Décisions

- Unités de coût **abstraites** (hôte), pas de ledger monétaire SDK — axe économie de tokens, distinct de `maxInferences` / `maxProviderPosts`.
- Arrêt au plafond en `seDone` (terminal) plutôt que `seSuspended`, pour garantir l’absence de relance silencieuse et l’impossibilité de `resumeSchedule` sans nouvelle planification.
- Schema board **reste à 1** : champs nouveaux avec défaut 0 à la lecture ; pas de migration destructive. Entrées legacy sans plafond → `cost_ceiling_required` à la passe.
- `costPerExecution < 0` refusé à la définition ; `0` autorisé (avance gratuite) — seul le plafond est obligatoire par la consigne.

## Vérifications

Environnement local: Linux x86_64, Nim 2.4.0, zéro requête modèle payante.

| Contrôle | Résultat |
|---|---|
| `nim check` `scheduler/types.nim` | OK |
| `nim check` `scheduler/api.nim` | OK (warnings sha1 préexistants) |
| `nim check` `scheduler.nim` | OK |
| `nim check` façade `nimagent.nim` | OK (warnings sha1 préexistants) |
| `test_scheduler_cost_envelope` | 1/1 OK |
| `test_durable_scheduler` (périmètre) | 8/8 OK |
| `test_schedule_projection` (périmètre) | 1/1 OK |
| Version paquet | inchangée (`0.4.0` jusqu’au gel 0.5.0) |

## Fichiers touchés

- `src/nimagent/scheduler/types.nim`
- `src/nimagent/scheduler/api.nim`
- `tests/test_scheduler_cost_envelope.nim` (nouveau)
- `tests/test_durable_scheduler.nim` (plafond défini pour les call sites)
- `tests/test_schedule_projection.nim` (fixture envelope)
- `examples/example_durable_scheduler.nim`
- `nimagent.nimble`
- `docs/qa/scheduler_cost_envelope.md` (ce récépissé)
- `docs/contracts/durable_scheduler.md`
- `docs/durable_scheduler.md`
- `docs/sdk_capabilities.md`
