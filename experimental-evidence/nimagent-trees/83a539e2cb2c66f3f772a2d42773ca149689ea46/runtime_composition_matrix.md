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
| Anthropic SSE | oui (E-anthropic) | oui (E-complete) | via marqueur commun |
| Gemini SSE | oui (E-gemini) | oui (E-complete) | via marqueur commun |

## Budgets / reprises

| Scénario | Preuve |
| --- | --- |
| Reprise avec plafond posts fini | H1, stockage récupéré dans un second processus, réservations 2 → 2 → 3 → 3 |
| Reprise bloquée par effet indéterminé | H2, refus de sécurité corrélé à m2 et action indéterminée conservée |
| Procédure offline reprise sans rejeu | H3 et generalist, checkpoint portable sans ledger POST |
| Réservations OpenAI / Anthropic / Gemini | C (JSON et SSE avant envoi), C-retry (HTTP 500, budgets 1 et 2, transport JSON commun) |
| Travail sur fichiers après réouverture | file_worker, lecture corrélée après édition complète et progressive |
| Budget du plan | B, B-budget et B-window, manifeste et messages transmis |
| Finalisation structurée | D-typed, D-raw, D-publication et D-owner |

## Limites restantes

| Limite | Raison |
| --- | --- |
| Chronos : fragments non incrémentaux ; `timeoutMs` non consommé | client Chronos du dépôt bufferise le corps SSE ; pas de `withTimeout` sur send/body |
| Délai = par tentative HTTP, pas sur toute l’inférence avec retries | documenté ; tests timeout + retry |
| Adaptation sur Direct | pas de boucle d’outils à adapter |
| OpenAI `chatAccounting` + streaming | refusé avant envoi (`stream_unsupported`) |
| Exécution spéculative d’outils pendant le stream | hors périmètre ; frontière après tour protocole complet |
| Portée fournisseur réelle | OpenAI gpt-4o-mini-2024-07-18, HTTP standard. PlanAndExecute observé et typé avec édition progressive, puis ReAct avec lecture en processus indépendant. Les autres configurations restent couvertes par les seules fixtures. [Résultats et limite du conducteur B](runtime_composition.md#intégration-avec-le-service-openai) |
