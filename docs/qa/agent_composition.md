# Reçu de composition publique

Base `4ff0a71e4633d27416b20896d2c0bfd41fa7dd57`. Candidat exécuté `039e44488c400976169ca5e4f92da1fc83b6f7d2`. Le commit de publication suivant ajoute exclusivement ce reçu. Environnement local Linux x86_64, Nim 2.4.0 et Nimble 0.26.2.

| Commande sur le candidat | Sortie | Oracle exécuté |
|---|---:|---|
| `nim c -r --parallelBuild:4 --path:src --nimcache:"$out/project-cache" -o:"$out/project-suite" tests/test_project_coder_tools.nim` | 0 | Neuf tests directs et par dispatch. La déclaration d’un champ absent du schéma de déplacement est rejetée avec le nom du champ fautif. Le scénario historique à cibles manuelles refuse toujours la création lorsque la consigne a été tronquée. |
| `bash scripts/qa/explicit_consumers.sh` | 0 | Six exécutables compilés hors dépôt. Slate offline, Metronome avec deux POST de fixture et reprise CLI, Atlas avec édition de préférence, fragment révisionné et outil optionnel, Office avec deux runs entrelacés, sélecteur d’opérations et Records. |
| `bash scripts/qa/local_controls.sh` | 0 | Quatre exécutables installés. Canaux embarqué, terminal fixe, researcher et exemple de programmation. Les recettes exercent notamment l’interruption, l’extension approuvée, les refus avant effet, la réparation compilée, la sélection de modèle bornée et la reprise en processus indépendant. |

Les deux recettes installent le paquet en mode Nimble offline et comparent les 141 fichiers Nim aux sources du candidat. Paquet identifié dans les deux installations : `nimagent-0.2.0-36969109fe2496ca977de3a163093c47b0176720`. Seul le test interne de la première ligne utilise `--path:src`. Les traces d’import des exécutables consommateurs ont été contrôlées hors checkout.

| Programme externe | Modules SDK analysés | Exécution observée |
|---|---:|---|
| Slate | 42 | Agent sans fournisseur, Git, shell ou CLI. |
| Metronome | 49 | Aide et réglage borné, contrôle interdit refusé, appel d’outil de conversion en 180 secondes et historique durable. |
| Atlas | 47 | Rôle sélectionné, préférence atteignant la requête de contexte, révision SHA-256 exacte et dispatch conditionné à la présence de l’outil. |
| Office | 44 | Un agent Direct et un ReAct, sessions, registres enfants, journaux, rôles et contrôles indépendants. Deux appels suspendus simultanément sur des futures distinctes. Le premier atteint son plafond et le second termine un autre run. Réservations simulées du parent explicitement injecté : 1 + 2 = 3. |
| Sélecteur d’opérations | 38 | Énumération du type public puis production d’un fichier de paramètres. |
| Records | 54 | Deux constructions, l’une directe à cibles manuelles, l’autre par options à cibles projetées. À chaque démarrage et reprise, manifestes de construction identiques, rôle et révision de la consigne vérifiés. Création effective puis lecture des mêmes octets. La consigne de destination empêche le déplacement avant effet. Les deux reprises retrouvent l’identifiant de l’action confirmée et la préférence sauvegardée. Une sélection réduite à la lecture refuse la création par dispatch avec le code `wrong_tool`. |

Les comptes de modules proviennent des traces d’import du compilateur. Les simulations d’Office exercent les réservations, sans trafic réseau. Les fournisseurs des recettes HTTP utilisent des fixtures locales. Aucun appel LLM payant. La concurrence exercée est celle d’une boucle événementielle dans un processus. Les écritures dans Records utilisent les primitives de workspace Linux. La projection éprouvée concerne les opérations de fichiers. Aucun générateur général n’a été ajouté. Docker et GitHub Actions ne font pas partie de ces résultats locaux.

## Empreintes SHA-256

| Chemin sur le serveur de recette | SHA-256 |
|---|---|
| `/tmp/nimagent-composition-check.BSdx3bNC/project.log` | `649772ed56b0d47ca2a61898157f2a7b43ff15082fd960939da4ef97b5b6aba7` |
| `/tmp/nimagent-composition-check.BSdx3bNC/explicit.log` | `ba3365712e25c74313f87a0c534f1a9157c3f3dd53f40e515e42f61cfa5f6ef3` |
| `/tmp/nimagent-composition-check.BSdx3bNC/local.log` | `a073136e076d86c1ae6a82d68d6588997224f68a0b8adaab720ba44c833f94e1` |
| `/tmp/nimagent-explicit-package.0MngFrKj/hashes` (journaux, sources externes et exécutables) | `bd4bf59498b1b7464fcc7d2725578fd1b028f5ae6ce199f5a544c32646dbb34a` |
| `/tmp/nimagent-local-controls.f4x65aZo/logs.sha256` (journaux et identités des paquets et exécutables) | `33ef202218c23793f9cf160b3cfb0403e902d0cb4184971500da439cd18acf6f` |
