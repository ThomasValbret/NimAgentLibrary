# Matrice — composition runtime (lot homogénéité)

Légende : oui = pris en charge et couvert par un test ou un consommateur ; limite = restriction explicite ; partiel = implémenté avec limite documentée.

| Organisation | Transmission complète | Transmission progressive | Observation | Composition (présentation / normalisation) | Adaptation | Résultat typé `runStructured[T]` |
| --- | --- | --- | --- | --- | --- | --- |
| Direct | oui | oui (refuse succès si tour incomplet) | oui | présentation oui ; normalisation non | non | oui |
| ReAct | oui | oui (effets après tour protocole complet) | oui | oui (après assemblage) | oui | oui |
| PlanAndExecute | oui | progressive sur l’exécution | oui (plan + exécution) | oui | oui (exécution) | oui (schéma / JSON textuel hors planification) |
| emStructured (alias) | oui | oui si `onChunk` | oui | oui | oui | oui |
| emStream (alias) | — | oui (ReAct) | oui | oui | oui | oui |
| Procédure sans LLM | n/a | n/a | oui via journal | n/a | n/a | n/a |

## Complétude progressive (preuve ciblée)

| Adaptateur | Incomplet → zéro effet | Complet → effet une fois | Direct sans succès définitif |
| --- | --- | --- | --- |
| OpenAI SSE | oui (E) | oui (E-positive) | oui (E-direct) |
| Anthropic SSE | oui (E-anthropic) | (même chemin runtime ; témoin complet OpenAI) | via marqueur commun |
| Gemini SSE | oui (E-gemini) | (même chemin runtime ; témoin complet OpenAI) | via marqueur commun |

## Budgets / reprises

| Scénario | Preuve |
| --- | --- |
| Reprise avec plafond posts fini | H1 (2e processus) |
| Reprise bloquée par effet indéterminé | H2 |
| Procédure offline reprise sans rejeu | H3 + consommateur generalist |
| Réservations OpenAI / Anthropic / Gemini | C + C-retry |

## Limites restantes

| Limite | Raison |
| --- | --- |
| Chronos : fragments non incrémentaux ; `timeoutMs` non consommé | client Chronos du dépôt bufferise le corps SSE ; pas de `withTimeout` sur send/body |
| Délai = par tentative HTTP, pas sur toute l’inférence avec retries | documenté ; tests timeout + retry |
| Adaptation sur Direct | pas de boucle d’outils à adapter |
| OpenAI `chatAccounting` + streaming | refusé avant envoi (`stream_unsupported`) |
| Exécution spéculative d’outils pendant le stream | hors périmètre ; frontière après tour protocole complet |
| Service fournisseur réel | non couvert ; fixtures HTTP locales uniquement |
| Témoin « effet une fois » Anthropic/Gemini HTTP | même barrière runtime ; fixture complète OpenAI comme témoin positif principal |
