# Composition du runtime : organisation, transmission, résultat, observation

## Quatre dimensions indépendantes

| Dimension | Choix | Contrôle principal |
| --- | --- | --- |
| Organisation du travail | Direct, ReAct, plan puis exécution, procédures/tâches | `agent.executionMode` / `runProcedure` |
| Transmission du contenu | réponse complète ou fragments progressifs | `onChunk` / `ContentTransmission` |
| Forme du résultat | texte ou structuré/typé | `runStructured[T]`, `emStructured`, `forceJson` |
| Observation | événements d’exécution (+ fragments facultatifs) | `observe` → `ObservationSubscription` |

Ajouter un observateur ou un callback de fragments **ne remplace plus** l’organisation choisie. Un agent en `emPlanAndExecute` conserve sa phase de planification lorsqu’un `onChunk` est fourni.

## Compatibilité des anciennes entrées

| Entrée historique | Traduction |
| --- | --- |
| `emStream` | ReAct + transmission progressive |
| `emStructured` | ReAct + forme structurée |
| `runStream` | ReAct progressif (contrat historique) |
| `runResult(..., onChunk=...)` | conserve `executionMode` ; active seulement la transmission progressive |
| `runStructured[T]` | honore `executionMode` et `onChunk` ; succès journalisé après validation typée |

Si `emStream` et `onChunk` sont combinés, l’organisation reste ReAct. Une configuration impossible (adaptation sur Direct, `chatAccounting` OpenAI avec streaming) est refusée **avant** le premier appel fournisseur.

## Observation

```nim
let sub = agent.observe(proc(ev: JournalEvent) =
  echo ev.kind, " ", ev.attributes{"phase"})
# ...
sub.close()  # n’annule pas le run
```

- Projection par défaut `opPresentation` : texte libre omis, attributs structurés (dont `phase`) conservés.
- `opFull` sur choix explicite de l’hôte.
- Les listeners reçoivent une copie des attributs : une mutation n’altère pas le journal durable.
- Erreur d’affichage = best-effort. Sink `jsmStrict` / stockage obligatoire = fail-closed.
- Fermer un abonnement n’annule pas le run.

## Plan puis exécution

La planification passe par le chemin commun : contexte budgété, présentation, `beforeInference`, réservation, journal. Elle utilise les outils **effectifs** (pas le registre masqué), sans `responseSchema` final ni `forceJson`. Elle n’est pas une édition manquée : l’adaptation `requiredAction` n’est pas invoquée sur cette phase.

## Streaming et effets

Pour OpenAI Chat Completions SSE, la fin de transport n’autorise pas les effets : un `finish_reason` terminal est requis. Une réponse incomplète (`openai_sse_incomplete`) produit `rsPartial` / `incomplete_stream` sans exécution d’outil.

## Délais

`timeoutMs` du fournisseur est un budget total (connexion + lecture + corps d’erreur) sur le backend HTTP standard. Il n’y a plus de plancher silencieux à 120 s. Avec `-d:useChronos`, la réservation SSE est appliquée mais les fragments restent bufferisés après le corps complet ; documenter cette limite plutôt que d’annoncer une équivalence.

## Matrice courte

Voir [docs/qa/runtime_composition_matrix.md](qa/runtime_composition_matrix.md).
