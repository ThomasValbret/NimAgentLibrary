# Intégration de la pile #25 à #31

## Résultat de l’intégration

La PR [#32](https://github.com/ThomasValbret/NimAgentLibrary/pull/32) a été fusionnée dans `main` par le commit `876c8bd904aa7205874b615d2bf0d3f8fba6281e`. Ses parents sont `651b5ca` et `25a13e0`. Son arbre est celui du candidat qualifié. Les sept têtes sont ancêtres de cette fusion. GitHub attribue le statut fusionné à #25 et #32. Les PR #26–#31 ont été closes avec un lien vers la convergence après contrôle de chaque tête.

Le champ `integrationUpdate` de [l’inventaire](b2_b3_inventory.json) décrit l’état après fusion. Les autres champs et le dossier de préparation ci-dessous conservent leur date de référence. Le complément de télémétrie porte le choix Q/R sur l’émetteur générique, avec les ACK v2 existants. La [recette NimRed](../../examples/nimred_audit_fixture/RECETTE.md) précise la priorité du fichier et les conditions de reprise. Le [document local V3-R1](v3r1_criteria.md) a été récupéré après lecture et comparaison avec la fixture, le vérificateur, les critères de la vague 3 et la recette mémoire. Aucun essai LLM supplémentaire.

## Préparation historique

Le candidat reprend les 69 commits qui séparent `main@651b5caf9e7490005bc9ed8f83983e09fa0d8103` de `#31@4ae36d29659078ff4970c3989ec7ca2a2ed7dc6a`, puis ajoute un commit documentaire. Les 59 premiers commits conduisent à B2. La branche de préparation est `integration/stack-25-31`. Le SHA et l’arbre de son commit documentaire sont consignés dans la description de sa PR pour permettre leur vérification sans référence circulaire.

<a id="cloture-b3"></a>
## Clôture B3

Les huit demandes de la revue ciblée sont closes sur la tête B3 ci-dessus. Sur #31, GitHub renvoie zéro fil de revue, zéro revue soumise, zéro commentaire et zéro élément de projet visible. L’issue de coordination #10 ne contient aucune demande de ce lot à résoudre. Le tableau conserve le verdict pour chaque demande. La PR source reste ouverte en brouillon. [PR source](https://github.com/ThomasValbret/NimAgentLibrary/pull/31) · [Reçu du correctif](composition-fidelity-ci.json)

| Demande | Changement livré et preuve de clôture |
| --- | --- |
| 1. Original et projection | L’entrée assistant privée conserve les préimages transformées, indexées dans l’ordre des appels, et les arguments effectifs avant le premier effet. L’échec injecté bloque le lot. Deux processus retrouvent l’enveloppe et le patch avec LF, les événements et l’action. [Régressions](../../tests/test_normalization.nim) · [Réouverture](../../tests/accept_composed_editor.nim) |
| 2. Sérialisation sortante | Anthropic et Ollama valident l’objet avec le parseur strict commun. Le corps OpenAI conserve la chaîne effective. La fixture vérifie rôles, identifiants, Unicode et arrêt avant envoi pour un historique ambigu. [Tests des corps](../../tests/test_normalization.nim) |
| 3. Éditeur et B2 | Le refus précède la mutation. La reconfiguration spécialisée puis l’épinglage alignent action, schéma, décision et fait durable. Les budgets survivent à la reprise. [Consommateur installé](../../tests/accept_composed_editor.nim) |
| 4. Lecteur automatique | Le slot `artifacts / tool.artifactRead` suit la présentation et le manifeste de session. Le test observe remplacement, préfixe, suffixe, omission et masquage sur la requête simulée. [Régressions](../../tests/test_normalization.nim) |
| 5. Modules sans outil | L’instruction commune des skills suit le contenu effectivement présenté. L’omission commune préserve le contenu individuel, et le manifeste rend compte du filtrage. [Régressions](../../tests/test_normalization.nim) |
| 6. Registre de règles | Le contrat distingue les enveloppes littérales, le LF spécialisé et les responsabilités du callback hôte. Le consommateur ajoute, remplace par identifiant et retire sa règle. [Contrat](../composition.md) · [Consommateur de consultation](../../tests/accept_normalized_lookup.nim) |
| 7. Consommateur codeur | Patch et Hashline effectuent chacun une lecture et une édition par le paquet Nimble installé. L’oracle examine le fichier et le second processus rouvre le stockage. [Consommateur](../../tests/accept_composed_editor.nim) · [Recette](../../scripts/qa/a2_ci.sh) |
| 8. Octets finaux des refus | L’oracle fixe le résultat de chaque bras et contrôle le fichier candidat contre le préimage ou le résultat attendu. Les deux contrôleurs détectent une substitution de l’empreinte d’un refus. [Contrôles](../../examples/comparison/test_normalization_controls.py) · [Rejeu élémentaire](../../examples/comparison/test_normalization_replay.py) |

## Périmètres Git et fonctionnels

Chaque base du tableau est un ancêtre de la tête correspondante. Les nombres de fichiers sont des différences nettes avec la base de la ligne. Les valeurs intermédiaires et les bases complètes figurent dans [l’inventaire par référence](b2_b3_inventory.json).

| PR et tête | Base | Commits / fichiers | Apport et preuve disponible |
| --- | --- | ---: | --- |
| [#25](https://github.com/ThomasValbret/NimAgentLibrary/pull/25) `f704bd7` | main | 3 / 13 | Prévol, budget et six paires de tâches. Recette campagne sur `908ffdb`, préparation figée sur `2039d1d`. [Reçu](a1_a2_main_and_campaign.json) |
| [#26](https://github.com/ThomasValbret/NimAgentLibrary/pull/26) `c17dad6` | #25 | 31 / 44 | Feedback, processus confiné, workspace candidat et édition native expérimentale. Qualification sur `0939689`. [Reçu](integrated_pilot.json) |
| [#27](https://github.com/ThomasValbret/NimAgentLibrary/pull/27) `24887b4` | #26 | 3 / 12 | Réservations monétaires partagées et reprise du pilote. Le reçu distingue la source `357091a` de la tête de pilote `9085440`. [Reçu](pilot-eur1-relaunch-20261122.json) |
| [#28](https://github.com/ThomasValbret/NimAgentLibrary/pull/28) `7f69702` | #27 | 7 / 8 | Dix éditions et corpus de développement. Empreintes de workers par campagne, SHA unique pour les 120 observations inconnu. [Reçu historique](ten-editions-models.json) |
| [#29](https://github.com/ThomasValbret/NimAgentLibrary/pull/29) `a94a43e` | #28 | 9 / 36 | B1, profils et politique adaptative explicable. Le reçu qualifie `08f6562` et décrit les ajouts ultérieurs. [Reçu](adaptation-ci.json) |
| [#30](https://github.com/ThomasValbret/NimAgentLibrary/pull/30) `d07843c` | #29 | 6 / 28 | B2, diagnostic et corrections bornées au prochain tour ReAct. Qualification sur `123fb91`. [Reçu](corrective-ci.json) |
| [#31](https://github.com/ThomasValbret/NimAgentLibrary/pull/31) `4ae36d2` | #30 | 10 / 35 | B3, normalisation, composition et correctif de fidélité. Qualification sur `13111f8`. [Reçu](composition-fidelity-ci.json) |

À B2, le diff avec main couvre **59 commits et 97 fichiers**. À B3, il couvre **69 commits et 117 fichiers**. Le candidat documentaire couvre **70 commits et 119 fichiers**. Le code de B3 s’appuie sur les contrats du runtime, de B2, du dispatch, de la session et de l’édition A2. Les campagnes, leurs anciens résultats et leurs dépendances d’évaluation arrivent par ascendance Git. Leur présence dans la pile ne rend pas ces campagnes obligatoires pour un consommateur du SDK.

## Branches et worktrees hors pile

L’instantané initial comprend 33 branches distantes et sept PR ouvertes. Les sept sont celles du tableau. #25 et #26 sont prêtes pour revue, #27 à #31 sont en brouillon. La publication ajoute une branche et une PR de préparation. L’inventaire fournit SHA locaux et distants, PR fusionnées ou fermées, écarts d’amont, ancêtres communs, chemins touchés, commits divergents et références de qualification. Une qualification non établie à la tête exacte y reste inconnue. [Inventaire](b2_b3_inventory.json)

| Groupe | Preuve et disposition |
| --- | --- |
| 18 têtes distantes ancêtres de main | Inclusion exacte, dont `postv3/api-chain`, `postv3/repair-outcome`, `recovery/context-lab-20261117`, les convergences A1/A2 et les intégrations des trois vagues. Conserver ces références historiques. |
| `docs/v3r1-final-receipt`, `v3r1/integration` | Le patch du reçu figure dans main. L’arbre complet de `fa8e05c` est identique à celui du squash `4703a83` de #15. Aucun apport à ajouter au candidat. |
| `wave3/real-usage`, `wave3/usability`, `wave3/verification` | Respectivement 13, 11 et 8 patchs équivalents dans main selon `git cherry`. Les chemins touchés par la vérification correspondent au contenu de `116d38b`. Aucun recoupement de chemins avec le diff main→B3. [Livraison de la vague 3](wave3_delivery.md) |
| `feat/code-zero-compatible-provider` | #4 fermée sans fusion. Quatre commits distants propres au graphe, dont l’ancien émetteur de coûts. Le local `50d3450` est ancêtre de main. La récupération documente la reprise du transport et la généralisation de la télémétrie. Recoupements avec la pile sur le manifeste Nimble, les messages, le fournisseur de base et OpenAI compatible. Garder séparé. [Audit de récupération](recovery_20261117.md) |
| `feat/context-selection-lab` | Quatre commits propres au graphe. Passages, relations et cartes ont évolué sur main. Les six modules du banc ont été récupérés sous imports optionnels par #11. Des différences de contenu persistent dans l’assembleur, le banc et ses tests. Le chemin commun aux deux diffs de branche est `nimagent.nimble`. Conserver les expériences originales. [Cartographie de récupération](recovery_20261117.md) |
| Branches locales des vagues et de V3-R1 | Les patchs des travaux locaux des vagues 1 et 2 ont des équivalents dans main. Le consommateur de `v3r1/usability` y a été repris avec isolation du dossier de résultats. Sur `v3r1/verification`, les fixtures et le vérificateur existent sur main, le document `docs/qa/v3r1_criteria.md` reste propre à la branche. Le conserver pour examen documentaire séparé. |
| Worktrees | Trois clones de travail inventoriés, y compris le clone historique Code Zero. Avec les huit sources détachées de CI, 15 chemins présents et 37 inscriptions historiques dont les chemins sont absents. Le principal `/opt/NimAgentLibrary` reste à `c59e0a1` avec `AGENTS.md` modifié et `AGENTS.md.bak` non suivi. Le worktree B3 à `14732aa` est propre, en retard de quatre commits. B2 à `d07843c`, le correctif à `4ae36d2` et le checkout détaché à `123fb91` sont propres. |

## Qualification et conditions d’intégration

Le reçu qualifie `13111f83602aa81daaa91f31bb4b1b2118ee9932` avec Nim 2.4.0 dans Docker hors réseau. La suite exhaustive compte 863 réussites, zéro échec et un test MCP facultatif ignoré faute de serveur de référence. CLI, profils, consommateurs installés et reprise en deux processus ont passé leurs contrôles. Sur les dix fixtures Git, les dix patches complets réussissent, les dix refus sans normalisation préservent le préimage, huit réparations réussissent et deux réparations multi-blocs sont refusées. Le rejeu Qwen reste `SKIPPED`, zéro proposition rejouée, résultat historique `UNKNOWN`. Le contrat conserve ReAct non streamé et la réparation LF mono-bloc. [Qualification du SDK](composition-fidelity-ci.json)

Diff exhaustif entre le SDK qualifié et la préparation documentaire :

| Chemin | Évolution |
| --- | --- |
| `docs/qa/composition-fidelity-ci.json` | Reçu ajouté par B3 au commit `4ae36d2`. |
| `docs/composition.md` et `docs/sdk_capabilities.md` | Deux points d’entrée actualisés. |
| `docs/qa/b2_b3_integration.md` et `docs/qa/b2_b3_inventory.json` | Clôture et inventaire ajoutés par la préparation. |

La qualification du contenu exécutable est réutilisée. Les contrôles nouveaux portent sur les ancêtres, la liste exacte des différences, les liens, le JSON, les références GitHub et `git diff --check`. Aucune nouvelle exécution de la suite Nim et aucun appel fournisseur réel.

Le workflow CI se déclenche pour une PR ciblant main. Au relevé initial, les checks de main et de #25 affichaient un échec avec `runner_id=0` et aucune étape exécutée. Les têtes #26 à #31 n’avaient aucun check agrégé. GitHub indiquait `MERGEABLE` pour les sept PR vis-à-vis de leurs bases respectives. La branche main était indiquée non protégée, les méthodes merge, squash et rebase étaient activées, la fusion automatique désactivée. L’API des règles de branche a répondu HTTP 403. Les obligations supplémentaires éventuelles restent inconnues. L’état GitHub du candidat après publication figure dans sa PR. [Job main](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44969682462/job/137046496614) · [Job #25](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44971329889/job/137051550610) · [Workflow](../../.github/workflows/ci.yml)

## Séquence proposée au mainteneur

1. Faire relire la convergence avec ses deux repères B2 et B3. Revérifier main, les sept têtes, les checks, les règles accessibles et les exigences de revue au moment de décider. Si main diverge, préparer et qualifier son nouveau résultat de convergence.
2. Après autorisation distincte, intégrer la PR de convergence par **commit de fusion**. Les sept têtes deviennent alors ancêtres de main et leurs identifiants qualifiés sont conservés. Laisser les bases des PR sources en place jusque-là. Un squash ou un rebase créerait de nouveaux SHA et imposerait de vérifier l’équivalence et de réaligner les descendants. Changer seulement la base d’une PR ne réalise pas ce réalignement.
3. Vérifier sur le nouveau main les sept tests d’ascendance, puis relire les états GitHub. Rattacher chaque source à la convergence et clore explicitement les PR encore ouvertes dont le contenu est intégré. La reconnaissance automatique par GitHub peut différer pour les PR empilées. Aucune fusion B3 dans B2 n’est nécessaire.
4. Si des approbations séparées par lot sont requises, utiliser l’alternative séquentielle #25 → #31 par commits de fusion. Recibler uniquement la prochaine PR une fois sa base incluse dans main et revérifier son diff. Conserver un seul parcours de fusion effectif.

## Vérification reproductible

Depuis un clone disposant des références distantes, exécuter :

```sh
git fetch origin
base=651b5caf9e7490005bc9ed8f83983e09fa0d8103
sdk=13111f83602aa81daaa91f31bb4b1b2118ee9932
candidate=origin/integration/stack-25-31
previous=$base
for head in f704bd7 c17dad6 24887b4 7f69702 a94a43e d07843c 4ae36d2; do
  git merge-base --is-ancestor "$previous" "$head" || exit 1
  previous=$head
done
git merge-base --is-ancestor "$previous" "$candidate"
git rev-parse "$candidate" "$candidate^{tree}"
git rev-list --count "$base..$candidate"
git diff --shortstat "$base" "$candidate"
git diff --name-status "$sdk" "$candidate"
git diff --check "$previous" "$candidate"
git cherry "$base" origin/wave3/real-usage
git diff --exit-code 4703a83 fa8e05c
```
