# Qualification du contrôle des agents compilés · PR #39

## Qualification finale de fusion

La revue de clôture a trouvé un cas où le garde avant effet acceptait une révision partiellement présentée. Sur `c784b7c`, une ligne d’instructions de 5,5 ko dépassait la fenêtre d’extrait. La requête envoyée contenait `[line truncated]` et omettait le témoin de fin. Malgré cela, `workCreate` réalisait l’écriture. Le manifeste indiquait « ligne 1 à 1 sur 1 ». Le correctif conserve aussi l’indicateur de source intégralement présentée, calculé par la projection effectivement retenue. La garde exige cet indicateur. Les anciens manifestes dépourvus du champ ne peuvent attester une lecture complète.

Le correctif SDK exécuté est `2fe233a408717218b0f19ccd8edce49d5a9e54b4`. Le même scénario atteint le dispatch et reçoit le refus de consignes incomplètes, sans créer le fichier. Les huit cas de `tests/test_project_coder_tools.nim` passent. La fixture positive du codeur installé conserve la création et le déplacement après présentation des consignes complètes. Le paquet isolé est `nimagent-0.2.0-be7576b932e981d2621b7f0f844d30327b1adb55`. Les commandes de compilation et de recette figurent plus bas dans le présent reçu.

Le premier Docker lancé sur `c784b7c` a été arrêté après la reproduction du défaut, avec un code de sortie de 137. Cette tentative partielle est exclue des cas qualifiés. Le Docker du candidat corrigé utilise la commande `bash scripts/qa/integration_ci.sh`.

Le Docker de `2fe233a` a ensuite reproduit un défaut de préparation de la fixture de descripteur élevé. Le conteneur avait une limite NOFILE souple de 1024 et dure de 524288. La duplication du descripteur 2048 échouait avant de pouvoir observer le comportement du shell. Le correctif de test relève temporairement la limite souple à 2049 et restaure sa valeur initiale. La vérification du descripteur et le code de l’exécuteur demeurent identiques. Les huit tests sont passés avec une limite initiale de 1024. Le Docker final porte sur `482123faae1644bca5409a746ee955867071e427`. Son seul écart avec `2fe233a` est la préparation de la fixture dans `tests/test_project_coder_tools.nim`.

GitHub Actions a enregistré le job de la tête précédente avec `runner_id=0` et aucune étape. Aucune compilation ni exécution de test n’y est attestée. La description de la PR indique le contrôle GitHub de la tête publiée. [Exécution GitHub Actions](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/46104869471)


**Docker sur `482123faae1644bca5409a746ee955867071e427`.** La commande `bash scripts/qa/integration_ci.sh` retourne 0. Les neuf étapes passent, dont `exhaustive`, A1 et A2. Le journal exhaustif contient **933 cas réussis** et **un cas MCP sauté**. La fixture externe Node indiquée par `NIMAGENT_MCP_FILESYSTEM_JS` est absente du conteneur hors réseau. La mention « SKIPPED live inference » du lanceur concerne ce conteneur. Le reçu de la campagne payante appartient à la branche de composition et rôles.

Les journaux complets sont conservés sur le serveur sous `/opt/NimAgentLibrary-qualification/20261128-astra-context-roles/pr39`. Le fichier `logs.sha256` a été vérifié contre chacun des neuf journaux.

| Preuve | SHA-256 |
| --- | --- |
| summary | `5fd6ca72eae16fb2f01b5a26bc3b95b6f92f11c8992da708f610a13ea673ea52` |
| logs.sha256 | `b080ffd2e2f546bc2dcce8a0c9f03398b730ab80b38c28613955fb44e5a7517b` |
| exhaustive.log | `0d9b0ff7cefb29acd9cecfe964f26f522afcb2af0aa84586b5dd94c8f1910ec0` |
| a1.log | `fe23cb5c73f5bb7d275140d935b2edd0e6ba4f1e455fd403499fb6fb9aed686e` |
| a2.log | `988f03d87805760a7875da25a01686b669d297f38dea1c18bf5c44c25547afc1` |
| clip-repro.log | `630f343269c99b1856298e703d33e9e9f980340002822a68b5e1383725d84660` |
| clip-final.log | `42be0f1445147da5272b8c68eceefbf3eaec19b60c35a9039bd4dbc772d8a1ff` |
| fd-test.log | `42be0f1445147da5272b8c68eceefbf3eaec19b60c35a9039bd4dbc772d8a1ff` |
| installed-positive.log | `35b576054af4b728522fcb698e55190dc0ade52a70a17a7f6df507837a2a25cc` |

## Audit ciblé préalable à la clôture

Candidat exécuté `b8977bd51e7bccfd6764b223f43220436e6fcc4e`, base `66cb592d09da230b8ed281b69be14ccd0ce2013d`. Le commit de livraison suivant ne contient que ce reçu. Linux x86_64 6.8.0-149-generic, Ubuntu 24.04.5, Nim 2.4.0, Nimble 0.26.2, GCC 13.3.0, Git 2.43.0. La qualification est locale. Les deux consommateurs utilisent le paquet SDK installé et le transport HTTP standard sur loopback. [Reçu initial du codeur et du shell](https://github.com/ThomasValbret/NimAgentLibrary/blob/19f338b/docs/qa/minimal_coder.md)

## Répartition des responsabilités

| Capacité | Module SDK responsable | Configuration hôte | Consommation depuis l’application |
| --- | --- | --- | --- |
| C1 · Aide, arguments, terminal et sessions | `cli/agentcli`, `core/runtime`, stockage de session | `ControlPolicy`, `CliSessionHost`, répertoire privé, fabrique différée | Appeler `runCliMain` avec le nom de l’exécutable et le constructeur. Le même point d’entrée sert au codeur et à l’agent documentaire. |
| C1 · Export local des conversations et actions | `runtime/session_history`, `memory/session`, `runtime/journal` | Accès au stockage et identité de session | `--resume=ID --history` ou itérateur public `sessionHistory`. L’export JSONL contient aussi des données potentiellement sensibles. |
| C2 · Liste, recherche, lecture, diff et mutations | `workspace/project_policy`, `workspace/project_files`, `core/workspace`, `tools/work_tools` | Droits par catégorie Git, chemins cachés admis, plafond d’opérations sur ceux-ci, préfixes réservés | Passer une même `ProjectFilePolicy` aux outils et au lecteur de consignes. Le codeur admet trois chemins ou sous-arbres cachés. |
| C3 · Disponibilité, autorisation et confirmation | `newProjectTools`, registre et dispatch commun | `permissions`, `confirmations`, politique de chemin, callback d’approbation | Le constructeur choisit création, édition et déplacement, puis éventuellement suppression. Le terminal transmet la réponse de l’opérateur. |
| C4 · Documents de projet révisionnés | `context/project_guidance`, magasin de fragments, assembleur et manifeste | Noms, ancêtres, ordre, budgets, champs de chemins des outils et garde avant effet | Attacher `AGENTS.md` et les cibles de mutation. L’agent documentaire attache `CATALOG.md` et privilégie le répertoire le plus proche. |
| C5 · Identité du workspace et reprise | `worktools`, `tools/work_tools` et session durable | Choisir workspace ordinaire ou mandat fixé à un commit | `openProjectSession` vérifie la racine et le dépôt à la reprise. `workChanges` donne le HEAD consulté. |
| C6 · Construction et contrôle | Profils de compilation, adaptateurs et `ControlPolicy` | Adaptateurs compilés, connexion choisie au démarrage, modèles autorisés pendant la session | Seul l’exemple interprète `NIMCODER_*`. Le constructeur documentaire verrouille sa connexion et peut réserver les runs au canal embarqué. |
| C7 · Boucle de travail, édition et processus | `core/execution`, outils d’édition, `shell`, `workspace/fingerprint.runSubprocessArgv`, journal | Mode ReAct ou Direct, outils, autorisation du shell, exécuteur | Le codeur garde son rôle, ses choix de construction et la présentation du diff et du compilateur. L’autre programme utilise Direct sans importer le shell ni les outils du codeur. |

## Constats et oracles

| Point | Avant | Résultat observé après correction |
| --- | --- | --- |
| C1 · Historique | Deux runs réutilisant `shared-read` perdaient le lien aux deux réponses dans l’export applicatif. | Les deux réponses portent les octets avant/après avec deux identifiants de message et deux actions distinctes. À la réouverture d’une session écrite par l’ancien binaire, les deux liaisons ambiguës sont signalées `unresolved`. Les entrées brutes et le plafond épuisé sont conservés. |
| C1/C6 · Interface du binaire | Le codeur gérait lui-même l’ouverture du stockage et l’historique. Un binaire limité à `cmEmbedded` refusait même `--help` avec le code 64. | L’aide fonctionne hors projet sans stockage ni POST. Avec le canal embarqué seul, l’aide est minimale et toute exécution terminal reste refusée. Le modèle fixe et l’interactif absent ne figurent pas dans l’aide du documentaliste. Le codeur accepte uniquement les modèles autorisés et refuse le changement de sécurité. |
| C2/C3 · Fichiers et effets | La liste et la lecture exposaient un fichier ignoré que la recherche omettait. Les chemins cachés étaient systématiquement exclus et la confirmation de création imposée. | Le dispatch liste, recherche, lit et inspecte le fichier ignoré explicitement admis. Il refuse l’édition de ce fichier, d’un fichier caché en lecture seule et la création sur des chemins réservés avant confirmation. Création sans confirmation, édition refusée par l’opérateur, déplacement et suppression absents sont vérifiés séparément. La CLI applique aussi la politique avant l’effet. |
| C4 · Portée du contexte | L’exemple déduisait ses consignes de la dernière lecture. | La création est différée pour charger les consignes de sa cible, puis réévaluée après modification externe de ces consignes. Un déplacement charge aussi les consignes de destination. Les deux seuls prompts de confirmation correspondent aux deux effets appliqués. Le corpus documentaire reçoit les consignes régionales avant les générales, sans celles du répertoire frère. |
| C5 · HEAD et révisions | Un commit rendait également inutilisable le workspace ordinaire. | Après commit, le workspace ordinaire annonce le nouveau HEAD et lit la nouvelle révision. Une édition proposant l’ancienne révision échoue. Le mandat fixé conserve son refus `mandate_denied` pour divergence de HEAD. |
| C7 · Shell, édition et réparation | La revue des appels rattache déjà le shell à `runSubprocessArgv`. | La piste d’un deuxième moteur de processus est réfutée. La fixture observe un échec réel de `cc`, une édition unique, une compilation réussie, le diff Git exact et les octets du témoin extérieur. La seconde invocation retrouve le fichier corrigé et le budget. |

## Reproduction

Depuis le checkout du candidat avec Nim 2.4.0 sur le PATH. Les suites internes utilisent le chemin des sources. Les deux consommateurs se compilent dans des répertoires externes à partir du paquet Nimble installé. Le codeur est installé en release. La recette documentaire utilise le profil de compilation OpenAI.

```bash
set -eu
unset NIMAGENT_SRC NIMPATH OPENAI_API_KEY GEMINI_API_KEY ANTHROPIC_API_KEY
q=$(mktemp -d)
mkdir -p "$q/packages" "$q/app" "$q/reader" "$q/tmp"
cp ~/.nimble/packages_official.json "$q/packages/"
cp -a applications/nimcoder/. "$q/app/"
cp tests/consumers/sdk_cli/researcher.nim "$q/reader/"
nimble --offline --nimbleDir:"$q/packages" -y install
(cd "$q/app" && nimble --offline --nimbleDir:"$q/packages" -y --verbose install \
  -p:--parallelBuild:6 -p:--processing:filenames -p:--listFullPaths:on)
(cd "$q/reader" && nim c --parallelBuild:6 --processing:filenames --listFullPaths:on \
  -d:nimagentProfile=openai -d:ssl --nimblePath:"$q/packages/pkgs2" -o:researcher researcher.nim)
python3 tests/coder_acceptance.py "$q/packages/bin/nimcoder" --researcher "$q/reader/researcher"
# LEGACY désigne le binaire installé et qualifié sur a6fc45a dans le reçu initial.
python3 tests/coder_acceptance.py "$q/packages/bin/nimcoder" --legacy "$LEGACY"
export TMPDIR="$q/tmp"
for suite in test_project_coder_tools test_work_tools; do
  nim c -r -d:ssl --parallelBuild:4 --path:src --out:"$q/$suite" "tests/$suite.nim"
done
python3 tests/sdk_cli_acceptance.py
```

La première fixture vérifie 21 POST sur loopback, répartis entre les différents scénarios. Le parcours réparation et reprise y consomme ses neuf réservations, puis le dixième POST est refusé avant transport. La fixture distincte de migration consomme neuf POST locaux avec l’ancien binaire et vérifie le refus à la reprise avec le nouveau. Aucun appel LLM payant. Les décisions sont scriptées, les effets, les processus, le compilateur et les contrôles du journal sont réels.

Les huit suites sur `311c491ac32cdb44b3c9105d7cbe446a88feec88` totalisent 112 cas réussis. Les changements ultérieurs portent sur les droits des chemins cachés, les préfixes réservés et l’aide sans canal terminal. Les deux suites workspace, les consommateurs installés, la migration et la recette CLI ont été rejoués sur le candidat final. La campagne complète et Docker n’ont pas été exécutés pour cet audit. GitHub Actions est suivi séparément sur la PR.

## Compatibilité et limites

- Les constructeurs historiques, les appels `agent.runCliMain()` et les outils sous mandat restent disponibles. Pour que l’aide précède toute ouverture de session, un hôte qui construit son agent en avance doit adopter la surcharge à fabrique différée.
- Le profil projet ordinaire exige un worktree Git. Par défaut, les fichiers ignorés perdent l’accès direct auparavant possible. Le profil sous mandat continue de vérifier son commit et les deux profils conservent les contrôles de révision.
- L’attachement des consignes exige un emplacement libre pour la fabrique de contexte. Une limite de lecture ou de contexte peut empêcher une mutation. L’hôte choisit les outils et les champs protégés par la vérification du manifeste.
- L’isolation du shell dépend de l’exécuteur et des accès de son UID. La politique des outils de fichiers ne confine pas un processus arbitraire. L’autonomie de résolution d’un modèle réel et le comportement hors Linux restent non mesurés.

## Provenance et empreintes

Les 126 sources Nim du paquet `nimagent-0.2.0-5c6f246d60b95d108e9f238283587867b8b6315a` ont été comparées octet par octet au candidat. Les traces de compilation des consommateurs ne contiennent aucun module du checkout.

| Programme | Modules SDK analysés depuis le paquet | SHA-256 du source | SHA-256 du binaire exécuté |
| --- | ---: | --- | --- |
| nimcoder | 77 | `0f09e3fa701fe4ae5c0aac1344993a6789801c25aa98be09360d0fd557df4688` | `af4dc03f83fbbf89f4fc5da82394f390b7220d9db398ccf14f430c4be0e7f4fb` |
| researcher | 52 | `00592c88d06feb6938a65ce3423a02d27051119ba3480b0c674b1f8f28c3059b` | `cfd181a4c56dd75ca928009f43552c9ce6bcfeceafd87f69b22eb8722fa19a0c` |

Les chemins ci-dessous sont relatifs à `/tmp/nimagent-policy-mX5Rti` sur le serveur de recette. Les journaux ne contiennent aucune réponse d’un fournisseur réel. Les commandes de qualification correspondant aux lignes suivantes ont retourné 0.

| Journal | Résultat | SHA-256 |
| --- | --- | --- |
| `before.log` | Reproduction sur le SDK initial | `ef12bae126e8411692cc6c8c88bca23ccf41d6dd67b7c8e3f8a24d7c61e1273f` |
| `legacy-history.log` | Reproduction de l’association manquante | `1f0ce9c8d6a23c79dc89956c2156020ad6d9743ad5479588866ae2c90b367449` |
| `test_builtin_tools.log` | 5 cas sur 311c491 | `8ee8d477896172be39c692546568a428d44faad7b96cb74e0b4e67dfab069cae` |
| `test_normalization.log` | 19 cas sur 311c491 | `7c5e7faff5f57211c7f6fa43c6d649db37229b511eee6d70c14db230305cb689` |
| `test_project_coder_tools.log` | 7 cas sur 311c491 | `74c5c03452f614898d7a0e8cfb30b5e577401c482ecab2e9b30b2faaa96db7a5` |
| `test_runtime_composition.log` | 31 cas sur 311c491 | `41b18ea3fc4434e04ae545e13aebad7201f1a54f3a3cf5c3fbe14eaa770c8d1b` |
| `test_sdk_convergence.log` | 28 cas sur 311c491 | `beb3a7a18245195398a33dda6361db6a64c96c3765b8fe6d687fb819382bbd58` |
| `test_security.log` | 5 cas sur 311c491 | `b79dcb25b33662e0e90c2864062963f8bc797cae0928740fd10ceef36416d8a1` |
| `test_session_and_context.log` | 4 cas sur 311c491 | `da13223c20746c56d8ae5e50a4eb7b67d330add6463477c810eeddc8930e1171` |
| `test_work_tools.log` | 13 cas sur 311c491 | `6a8bc9a66fdcfe35d162620c009438715ec20ed47838d227fc3637e87ee4235d` |
| `b8977bd/install-sdk.log` | Installation du SDK | `0026ebd218148c72fdb9115f0ed0960c957cf7fd4e9ef4332769d756cfc1cffa` |
| `b8977bd/install-app.log` | Installation du codeur | `c625676752f2ccd59e9ba6ba73a493cbf17821389c53da2361ae538a9d90ddc0` |
| `b8977bd/researcher.log` | Compilation du documentaliste | `0913a954a68d35e5120142c807a2515bce0ce079ce3fd2dbc4eb441cd76d6a9b` |
| `b8977bd/installed.log` | Recette des deux programmes | `fa3789d9763136a7d48607170c9aa0ebaa0ddefc9ab1873522b79b13fc256425` |
| `b8977bd/migration.log` | Réouverture des données de l’ancien binaire | `8744f3f3ac5c28951f6ef3a8fdd8fe861a21e3cfec83de24ef0c366983339cca` |
| `b8977bd/test_project_coder_tools.log` | 7 cas sur le candidat final | `60905bc367ecfb4b601a1b6700aa7b31a51bc3d5becce5c623bbe515c25ddd43` |
| `b8977bd/test_work_tools.log` | 13 cas sur le candidat final | `0cf0c8687186f9a258c07af504e3eef9db383d1f5f794d8978f547f37113311c` |
| `b8977bd/sdk-cli.log` | Profils CLI, PTY, streaming et contrôles | `f04dfb248064ad54d013743cc85754c084996a4b972ba3eb221a9161aba1229c` |
| `b8977bd/package-proof.json` | Provenance des deux exécutables | `909912fbe6b54bfeaa0ac17da2aa60a729e807f52fd73455bf653374f4b4577f` |

Le refus d’aide avant la dernière correction est consigné dans `e8a893e/embedded-before.log`. Le processus a retourné 64 avec `Control channel is disabled: cmArguments`. Sur le candidat final, la même configuration retourne 0 pour l’aide et 64 pour un prompt, avec zéro POST et aucun répertoire de session créé.
