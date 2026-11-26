# Matrice — composition runtime (lot homogénéité)

Légende : oui = pris en charge et couvert par un test ou un consommateur ; limite = restriction explicite.

| Organisation | Transmission complète | Transmission progressive | Observation | Composition (présentation / normalisation) | Adaptation | Résultat typé `runStructured[T]` |
| --- | --- | --- | --- | --- | --- | --- |
| Direct | oui | oui | oui | présentation oui ; normalisation non | non | oui |
| ReAct | oui | oui | oui | oui (après assemblage) | oui | oui |
| PlanAndExecute | oui | progressive sur l’exécution | oui (plan + exécution) | oui | oui (exécution) | oui (schéma hors planification) |
| emStructured (alias) | oui | oui si `onChunk` | oui | oui | oui | oui |
| emStream (alias) | — | oui (ReAct) | oui | oui | oui | oui |
| Procédure sans LLM | n/a | n/a | oui via journal | n/a | n/a | n/a |

## Limites restantes

| Limite | Raison |
| --- | --- |
| Chronos : fragments non incrémentaux ; délais SSE moins fins | client Chronos du dépôt bufferise le corps SSE |
| Adaptation sur Direct | pas de boucle d’outils à adapter |
| OpenAI `chatAccounting` + streaming | refusé avant envoi (`stream_unsupported`) |
| Exécution spéculative d’outils pendant le stream | hors périmètre ; frontière après tour protocole complet |
| Service fournisseur réel | non couvert ; fixtures HTTP locales uniquement |
