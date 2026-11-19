# Décision d’architecture — autonomie par objectifs v0 (Lot A1)

Base figée : `c59e0a1c11d9d7e5f597bde41c8200763fc98169` (paquet 0.2.0).  
PR #18 `postv3/repair-outcome` reste ouverte et hors périmètre d’écriture.

## Alternatives envisagées

| Option | Verdict |
|---|---|
| Second runtime + journal « goals » | Rejetée : contredit AGENTS.md et duplique vérité |
| Remplacer `runSync` / `WorkingMemory.goal` | Rejetée : casse le parcours 9 lignes |
| DSL de planification ou graphe BDI | Hors lot (§11) |
| Façade fine sur TaskState + ReAct + session | **Retenue** |

## Conception retenue

1. **`GoalRecord`** distinct de la stratégie : `requested` immuable ; stratégie / hypothèses / observations séparées.
2. **Persistance** via fait réservé `_nimagent.goals` dans `WorkingMemory` (même canal que les budgets fournisseur) ; pas de nouveau `StoredRecordKind` ; reprise avec `FileStorageBackend` explicite.
3. **Exécution** : `advanceGoal` réutilise `runResult`/`runSync` (ReAct) ou `runTask`/`runProcedure` lorsqu’une procédure est liée ; aucun second dispatch d’outils.
4. **Vérification** : `GoalAttainment` compose `RunResult` / `TaskOutcomeStatus` / `BusinessCheckStatus` sans fausse attestation — une réponse modèle seule donne `gaFinalAnswerReceived`, jamais `gaVerifiedSuccess` sans vérificateur ou procédure.
5. **API** : `startGoal` / `advanceGoal` / `cancelGoal` / `getGoal` à côté de `runSync` ; pas de surcharge géante de `newAgent`.
6. **Bornes** : plafonds agent existants + `maxStrategyRevisions` sur l’objectif.

## Hors portée v0

Swarm, graphe, BDI, mémoire vectorielle dédiée, daemon multi-workers, runner GitHub auto-hébergé.
