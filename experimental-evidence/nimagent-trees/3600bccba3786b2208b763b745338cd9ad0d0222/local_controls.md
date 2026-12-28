# Qualification des contrôles déclarés et modules locaux

Candidat exécuté `5eb44cd221daf652fda3c43e37000434b95345a3`, construit sur `8fe430a1f5b5477351c15df64b576d2ba415bb22`. La tête de livraison ajoute uniquement ce reçu. Les contrôles spécialisés utilisent les déclarations publiques. Les options historiques du noyau CLI conservent leur parseur de compatibilité et leurs vérifications de `ControlPolicy`.

## Consommateurs installés

`bash scripts/qa/local_controls.sh` est sorti avec le code 0 sous Linux x86-64, Nim 2.4.0. Nimble a installé hors ligne le paquet `nimagent-0.2.0-5a39e1628ade0bfa6b4835ba2a43d42b0911d76f` dans un répertoire isolé. Les 138 sources Nim installées concordent octet par octet avec le candidat. La compilation release des consommateurs a eu lieu hors du checkout, sans `--path:src`. La recette vérifie aussi les chemins des imports dans les traces Nim.

| Programme | Modules SDK observés dans les traces d’import | Taille du binaire en octets |
| --- | ---: | ---: |
| Assistant embarqué | 61 | 2 389 608 |
| CLI à rôle fixe | 66 | 4 483 136 |
| Agent documentaire | 75 | 4 679 832 |
| Agent de programmation | 87 | 5 706 072 |

La variante embarquée exclut l’adaptateur terminal et son exécution affiche `assistant` (sortie 0). Dans `readelf -d`, les entrées NEEDED déclarent libc pour cette variante, libc et libm pour les trois autres. Les bibliothèques éventuellement chargées à la demande ne sont pas comptées par cette mesure. Les autres programmes embarquent la même CLI. Seul le dernier importe les modules Git local et shell. Les tailles décrivent ces quatre constructions et ne constituent pas une mesure isolée du coût de chaque module.

| Parcours | Oracle exécuté |
| --- | --- |
| Surface déclarée | Aide propre à chaque exécutable, canaux et identifiants indisponibles refusés, paramètre entier borné, sélection de rôle bornée, refus de modèle verrouillé et de modification de sécurité. |
| Console et processus | Saisie en pseudo-terminal, édition et rappel, shell refusé sans effet puis commande consentie, stdout sélectionné uniquement sur demande, arrêt du groupe local avec témoin PID et suspension d’un run après SIGINT sans création tardive. |
| Projet | Diagnostic réel du compilateur C, lecture et édition avec révision, compilation ensuite réussie, octets et diff vérifiés. Le dossier sans dépôt permet la création de répertoire et retourne `no_repository` au contrôle Git. |
| Périmètre | Demande identifiée, refus puis approbation d’une seconde demande. Création et lecture externes autorisées, lecture après réouverture dans un nouveau processus, puis refus dès le retrait de l’éligibilité hôte. |
| Contexte | Consignes racine et locales observées dans les requêtes HTTP de fixture, pratique éditable actualisée, consigne modifiée relue, système stable comparé au SHA du manifeste et lots préparés ou réutilisés. |
| Continuité | Six POST sur la fixture, deux réservations encore disponibles dans la session rouverte. Le parcours de compatibilité vérifie aussi l’épuisement avant envoi, l’historique avec identifiants d’appel réutilisés, les confirmations et les deux exécutables distincts. |

Les tests Nim `test_declared_controls` et `test_local_authority` figurent dans la suite Docker. Ils exercent notamment le refus d’un contrôle pendant un run, le refus d’un effet avant inclusion complète de sa pratique obligatoire, la préservation des manifestes, la confirmation Git, la concurrence sur l’index, la sélection exacte des chemins du commit, la création du premier commit et celle d’un worktree. Aucun POST vers un fournisseur LLM réel dans cette qualification.

## Intégration et CI

`bash scripts/qa/integration_ci.sh` est sorti avec le code 0 dans l’image épinglée du dépôt, avec UID 65534 et interface réseau limitée à loopback. Les neuf étapes ont réussi, y compris A1 et A2. Le journal de `nimble test` contient **940 cas réussis et 1 sauté(s)**. Le serveur de référence Node de la fixture MCP externe est absent du conteneur. Le lanceur signale aussi l’inférence réelle comme non exécutée.

GitHub Actions a enregistré un job en échec avant attribution d’un runner (`runner_id=0`, zéro étape). Les annotations sont inaccessibles avec le jeton de lecture disponible (HTTP 403). Aucune compilation ni aucun test GitHub n’ont été exécutés. [Exécution du candidat](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/46116154443)

## Preuves conservées

Répertoire de qualification du serveur `/opt/NimAgentLibrary-qualification/20261128-local-controls-5eb44cd`. Les chemins ci-dessous sont relatifs à ce répertoire.

| Preuve | SHA-256 |
| --- | --- |
| `embedded.stdout` | `18f567b536cbac636bf0abc739e9a90e6d635c3b2552c623f39a00f66503dbbb` |
| `linked-libraries.txt` | `a0d4d556664644aaa7f687b2fb126d679cfc2d6e91c9278fcd9137fe835c32da` |
| `installed/package.json` | `a5ff716a351054c51a7265d9d5502cb3493bc12bc7245da035c2b55885212f7b` |
| `installed/consumer-sources.sha256` | `681bc8b0c8dfc31748733e8bda2482b2245603243e9f634a09cf3f3a3a1a0ef7` |
| `installed/local.log` | `6d692c241d7edf109f5ea85e6a4feb21097242c36358fb128ad0cd2f873cdb84` |
| `installed/compatibility.log` | `fa3789d9763136a7d48607170c9aa0ebaa0ddefc9ab1873522b79b13fc256425` |
| `installed/logs.sha256` | `85c34ed07e8e113e8354e8e4c2584120516e74d28fabe3b8e8d2cffcf761f3ef` |
| `integration-receipt/summary` | `716f57d00f365049afa075c7b6614da4e7ddf56f27b2ff001660114cbc54b048` |
| `integration-receipt/logs.sha256` | `55237b63b8ee537cdaeaf1c64eeb9e866b6e22ed331c81ce4e4d63c47d13723c` |
| `integration-receipt/exhaustive.log` | `cc6685bffc31297ae7fb8a105e6b2429f80ee6967ec687be1c5d45e7480593e5` |
| `receipt/summary.md` | `6b86b761dfec48da83f7fc2569dd61312d5cb91983862cbe13d208667e736b63` |
| `receipts/summary` | `b01c01257a96841e39af40cf4000e5a2ce46abd7f8f5684a81189361e546d7ee` |

Le shell local utilise les droits de son UID. L’arrêt qualifié couvre le groupe de processus de l’exécuteur local. Une requête HTTP déjà envoyée peut attendre la réponse ou l’expiration de son délai. Le cache qualifié concerne la préparation locale et l’empreinte du contenu système. Les compteurs d’usage absents restent inconnus. Aucun taux de cache fournisseur, gain de coût ou comportement de KV cache n’a été mesuré. Les restrictions par opération figurent dans le [contrat des modules](../local_agent_modules.md).
