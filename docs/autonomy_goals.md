# Autonomie par objectifs (v0)

API additive sur le runtime existant. Un seul import suffit :

```nim
import nimagent

llmTool "Additionne deux entiers":
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
let quick = agent.runSync("Calcule 20 + 22 avec add")

let progress = agent.runTowardGoalSync("Calcule 20 + 22 avec add")
# progress.attainment distingue réponse modèle et réussite vérifiée
```

## Concepts

| Notion | Rôle |
|---|---|
| `requested` | Objectif demandé, immuable |
| `strategy` | Plan / hypothèses révisables |
| `observations` | Constats (outils, contradictions, preuves) |
| `GoalAttainment` | `gaFinalAnswerReceived` ≠ `gaVerifiedSuccess` |

Persistance : fait réservé `_nimagent.goals` dans la session. Avec
`newFileStorageBackend(...)` explicite, `startGoal` / `advanceGoal` reprennent
après redémarrage. Sans backend durable : RAM uniquement, aucun fichier implicite.

## API

- `startGoal` / `advanceGoal` / `advanceGoalSync` / `runTowardGoalSync`
- `cancelGoal` / `getGoal` / `listGoals`
- `recordContradiction` / `reviseStrategy` / `markStaleProof`

Une procédure optionnelle réutilise `runTask`. Un vérificateur métier optionnel
peut attester `gaVerifiedSuccess` ; son absence ne produit jamais une fausse
réussite d’effet externe.

Voir `docs/architecture/autonomy_goals_v0.md` et les exemples
`example_autonomy_simple.nim` / `example_autonomy_durable.nim`.
