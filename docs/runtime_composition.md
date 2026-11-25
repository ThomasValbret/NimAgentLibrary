# Composition du runtime : organisation, transmission, résultat, observation

## Quatre dimensions indépendantes

| Dimension | Choix | Contrôle principal |
| --- | --- | --- |
| Organisation du travail | Direct, ReAct, plan puis exécution, procédures/tâches | `agent.executionMode` / `runProcedure` |
| Transmission du contenu | réponse complète ou fragments progressifs | `onChunk` / `ContentTransmission` |
| Forme du résultat | texte ou structuré/typé | `runStructured[T]`, `emStructured`, `forceJson` |
| Observation | événements d’exécution (+ fragments facultatifs) | `observe`, `JournalListener`, sinks |

Ajouter un observateur ou un callback de fragments **ne remplace plus** l’organisation choisie. Un agent en `emPlanAndExecute` conserve sa phase de planification lorsqu’un `onChunk` est fourni.

## Compatibilité des anciennes entrées

| Entrée historique | Traduction |
| --- | --- |
| `emStream` | ReAct + transmission progressive |
| `emStructured` | ReAct + forme structurée |
| `runStream` | ReAct progressif (contrat historique) |
| `runResult(..., onChunk=...)` | conserve `executionMode` ; active seulement la transmission progressive |

Si `emStream` et `onChunk` sont combinés, l’organisation reste ReAct. Une configuration impossible (par ex. adaptation sur Direct) est refusée **avant** le premier appel fournisseur.

## Observation

```nim
agent.observe(proc(ev: JournalEvent) =
  echo ev.kind, " ", ev.runId)
```

- Les listeners sont best-effort : une erreur d’affichage n’annule pas et ne rejoue pas un effet.
- Un sink `jsmStrict` reste fail-closed.
- Fermer un abonnement n’annule pas le run ; utiliser le contrôle d’annulation du runtime.
- Les fragments (`onChunk`) sont provisoires et ne sont pas persistés unitairement dans le journal durable.
- Après reprise, rattacher `observe` / présentation / normalisation / comportement côté hôte.

Événements utiles déjà émis : `jekRunStarted` / `jekRunCompleted`, `jekInferenceStarted` / `Completed` / `Failed`, outils, `jekPlanGenerated`, checkpoints, suspensions. La phase de planification porte `attributes.phase = "planning"`.

## Plan puis exécution

La planification est une inférence complète sans schéma d’outils ni schéma de résultat final. Elle n’incrémente pas la stagnation d’édition. L’exécution ReAct qui suit réutilise le même `runId` et peut transmettre des fragments.

## Réservations HTTP

JSON (`postWithRetry`) et SSE (`postSseStream`) réservent **avant** l’envoi pour OpenAI compatible, Anthropic et Gemini. Chaque tentative HTTP compte une fois ; un plafond épuisé refuse avant transport.

## Chronos

Avec `-d:useChronos`, la réservation SSE est appliquée, mais les fragments sont diffusés après réception du corps complet. La réception réellement progressive est qualifiée sur le backend HTTP standard.

## Matrice courte

Voir [docs/qa/runtime_composition_matrix.md](qa/runtime_composition_matrix.md).
