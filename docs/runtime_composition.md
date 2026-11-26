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
| `runStructured[T]` | honore `executionMode` et `onChunk` ; succès journalisé après validation typée, avec usage/manifeste/checkpoint du vrai `RunResult` |
| `runStructuredRaw` | même organisation ; cycle terminal journalisé y compris en succès |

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
- Fermer un abonnement n’annule pas le run, y compris en se détachant depuis le callback.
- Sémantique d’ajout pendant une notification : l’abonnement ajouté n’est pas invoqué pour l’événement en cours (instantané) ; les événements suivants peuvent le livrer.

## Plan puis exécution

La planification passe par le chemin commun : contexte budgété, présentation, `beforeInference`, réservation, journal. Elle utilise les outils **effectifs** (pas le registre masqué), sans `responseSchema` final ni `forceJson`, et sans l’instruction textuelle JSON du résultat structuré.

La directive de planification est une **instruction de phase** injectée dans la requête de planification uniquement. Elle ne remplace pas `session.systemPrompt` et n’est pas persistée comme entrée système `turnId=0`. Le prompt système hôte reste donc actif pendant le plan, l’exécution et les runs suivants (y compris après réouverture).

Elle n’est pas une édition manquée : l’adaptation `requiredAction` n’est pas invoquée sur cette phase.

## Streaming et complétude protocolaire

Chaque adaptateur établit la complétude selon son protocole ; le runtime refuse l’effet outil et le succès définitif tant que le tour progressif est incomplet :

| Protocole | Marqueur d’incomplétude | Critère de fin |
| --- | --- | --- |
| OpenAI Chat Completions SSE | `openai_sse_incomplete` | `finish_reason` non vide |
| Anthropic Messages SSE | `anthropic_sse_incomplete` | `stop_reason` + `message_stop` + blocs fermés |
| Gemini `streamGenerateContent` | `gemini_sse_incomplete` | `finishReason` candidat non vide |

Transport EOF ≠ fin de tour. Direct et ReAct (et donc PlanAndExecute en phase d’exécution) appliquent la même barrière. Les fournisseurs personnalisés / non streamés ne sont pas forcés sous une règle « OpenAI only ».

## Schémas `Option[enum]`

`schemaForType[Option[enum]]` produit un `type` union incluant `null` **et** ajoute `null` à `enum`. La validation `enum` est à nouveau stricte : un schéma explicite `type=["string","null"], enum=["safe"]` refuse `null`.

## Délais

Sur le backend HTTP **standard** :

- `timeoutMs` est un budget total par tentative POST (connexion + lectures + corps d’erreur).
- Il n’y a plus de plancher silencieux à 120 s.
- Avec retries, chaque tentative a son propre budget ; le délai **ne borne pas** toute l’inférence cumulée (tentatives + backoff). Documenté et couvert par les tests de timeout.

Sur le backend **Chronos** (`-d:useChronos`) :

- La réservation SSE avant transport est appliquée.
- Les fragments restent bufferisés après le corps complet (pas de livraison incrémentale sur le fil).
- `timeoutMs` est accepté pour parité d’API mais **n’est pas consommé** par `send` / `getBodyBytes` Chronos : aucune échéance murale n’est garantie sur ce backend. Ce n’est pas une équivalence avec le client standard.

## Matrice courte

Voir [docs/qa/runtime_composition_matrix.md](qa/runtime_composition_matrix.md).
