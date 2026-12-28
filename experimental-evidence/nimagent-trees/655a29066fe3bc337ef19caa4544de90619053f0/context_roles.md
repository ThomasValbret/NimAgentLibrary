# Agents compilés, contributions et rôles

Candidat du paquet, des profils et de la recette API exécuté : `7bd3063a2519fdbeb85060f8de710e8dbf0a7f69`. Le candidat Docker `b37b51b67bb0e4ce011a7c7fbb8d514fe761560e` inclut en plus le correctif de préparation du descripteur hérité dans un test de #39. Le SDK et les sources des programmes sont identiques entre ces deux SHA. Les recettes locales utilisent Nim 2.4.0, Nimble 0.26.2, GCC 13.3, Linux x86-64. Le paquet isolé `nimagent-0.2.0-c8845def3eebc05f412c84388efafcc13bc89b07` contient 128 fichiers Nim dont les octets correspondent aux sources du candidat. Les traces des quatre compilations de consommateurs résolvent les modules SDK dans ce paquet. [API de composition](../coder_tools.md#contributions-au-contexte-dune-décision) · [API de rôles](../compiled_control.md#rôles-de-lexécutable)

## Contrats exercés

| Parcours | Oracle |
| --- | --- |
| Source principale et contribution indépendante | Le fournisseur reçoit deux sources. L’estimation des messages transmis correspond au manifeste. Une révision dépassée est omise. Un plafond d’un jeton sur une source obligatoire suspend le run avant envoi. Le retrait entre deux runs préserve le premier manifeste. Le retrait en session occupée est refusé. |
| Rôles et état | L’API refuse une sélection hors liste, un canal interdit, la modification des instructions fixes, une valeur trop longue et la mutation en session occupée. Le rôle sélectionné puis édité conserve l’autorité de l’hôte. Sa préférence atteint le message utilisateur. Le rôle personnalisé ne peut enregistrer un outil. Deux inférences consomment exactement deux réservations, les changements seuls en consomment zéro. Les anciennes entrées de conversation et la révision précédente restent disponibles. |
| Programme documentaire installé | `--role=review` sélectionne le rôle, la première requête contient les consignes de corpus et la source révisionnée `local/record`. Dans un second processus `/role edit style` modifie une préférence par terminal. Le dernier processus reçoit la nouvelle valeur au niveau utilisateur et le document actualisé. Deux révisions de rôle distinctes apparaissent dans le journal sans le texte privé. |
| Codeur installé, fixture locale | Rôle fixe, consignes hiérarchisées, historique de dialogue et résultats d’outils réels. La compilation échoue, une édition est vérifiée puis la compilation réussit. Le redémarrage retrouve les réservations et les anciennes lectures. Une session créée par le binaire de `a6fc45a` est également rouverte et son budget épuisé reste effectif. |

## Profils compilés

Trois programmes en release ont été compilés hors checkout avec le profil fournisseur `openai` et `-d:ssl`. Les deux premiers utilisent le même fichier d’exemple. Le troisième utilise le consommateur documentaire de la recette. Les tailles sont celles des fichiers exécutables produits sur cette machine.

| Programme | Modules SDK dans la trace | Taille (octets) | Bibliothèques ELF requises directement |
| --- | ---: | ---: | --- |
| Embarqué, sans terminal ni module de rôles | 44 | 1 833 488 | libc |
| Terminal et rôle fixé par constante | 47 | 3 739 000 | libc, libm |
| Terminal, rôles sélectionnables et sources documentaires | 54 | 3 842 872 | libc, libm |

Le compilateur n’a analysé ni `roles` ni `cli/agentcli` pour le premier programme. Le troisième n’importe ni le shell ni les outils de programmation. Les différences de taille comprennent les chemins réellement utilisés par chaque programme. L’analyse d’un module, la rétention des symboles par l’éditeur de liens et le chargement ultérieur d’une bibliothèque sont des mesures distinctes.

## Réparation avec un modèle réel

Une seule exécution a utilisé OpenAI Chat Completions, modèle `gpt-4o-mini-2024-07-18`, service standard, transport HTTP standard, zéro retry. L’exécutable `nimcoder` installé a pour SHA-256 `9595b4dd03b7f0f3113a1ef5b93335f89bb5a17125a7bd7d2550efab07e4e934`. Le dépôt C neuf contenait six fichiers. L’oracle a fixé les octets et le résultat attendus avant l’envoi. Le prompt demandait de découvrir la vérification usuelle du projet, d’observer l’erreur, de réparer, de vérifier et de présenter le diff. Le nom du fichier, la commande et le correctif étaient laissés au modèle. [Générateur du dépôt et vérificateur indépendant](../../scripts/qa/coder_oracle.py)

| Appel choisi par le modèle | Observation indépendante |
| --- | --- |
| `workspaceList`, puis `workRead Makefile` | Découverte de la cible `check` et de sa recette dans le dépôt `ad64f72da2862cf42e86e64db2d53c1c001339e8`. |
| `workShell` avec argv `["make","check"]` | Approbation de l’hôte. Code 2 et diagnostic du compilateur localisant le point-virgule manquant. |
| `workRead src/scale.c` puis `workEdit` | Une mutation. La révision lue `243c5243b068537d51fc9bdae12e77059c4c12ebc846c48ffcb96eab020eb9f6` correspond à la précondition de l’édition. |
| Second `workShell` puis `workChanges` | Même commande proposée et approuvée, code 0. Le diff retourné correspond exactement au diff Git indépendant. Un seul fichier modifié, un seul point-virgule ajouté. |
| Vérification de l’hôte | SHA-256 final `2d64e01b94ac97ccdfee4341f9c7bf1a59ab413e906b101e96660ab6e5d1b8fb`, identique à l’oracle. Compilation indépendante, édition de liens et exécution du programme réussies. Sortie exacte `42\n`. |

Le modèle a correctement décrit le diagnostic et le résultat. Dans son illustration du diff, il a ajouté le commentaire `// Semicolon added`, absent du fichier et du diff réel. Les huit manifestes du run `run_0001` portent le rôle `programmer` et la révision complète d’`AGENTS.md`. Ce seul essai établit que ces informations étaient présentes. Leur effet causal sur la résolution n’a pas été mesuré.

La préparation a exécuté `python3 scripts/qa/coder_oracle.py prepare "$repo"`. L’hôte a lancé le paquet installé avec `nimcoder --session=build-evaluation "$prompt"` dans ce dépôt, sous l’UID et le GID 65534, sans groupes supplémentaires et avec `--no-new-privs`. Les options applicatives étaient `NIMCODER_PROVIDER=openai`, `NIMCODER_MODEL=gpt-4o-mini-2024-07-18`, `NIMCODER_POSTS=8`, `NIMCODER_CONTEXT=8192`, `NIMCODER_SHELL=confirm`, une racine et un stockage privés. Le vérificateur a ensuite exécuté `python3 scripts/qa/coder_oracle.py verify "$repo"`. Les deux confirmations ont porté sur le même argv et sur le Makefile d’origine. Le shell local dispose des droits de son UID.

Prompt transmis au modèle :

> This unfamiliar project no longer builds. Investigate the repository and identify its usual build check. Run that check to observe the error, repair the problem using the workspace edit tool, run the check again, inspect the diff, and report the evidence and any limits. You have at most eight model requests; group independent tool calls when useful.

**Enveloppe et coût.** Le programme a fixé une session unique à huit réservations durables avant transport, un contexte SDK estimé à 8 192 et les options du fournisseur standard (sortie demandée au plus 2 048 jetons). Avant le lancement, chaque réservation était provisionnée au tarif d’entrée non cachée sur toute la fenêtre du modèle et au tarif de sortie sur tout son maximum technique. Ainsi, même sans mesure d’usage, 128 000 × 0,15 / 1 M + 16 384 × 0,60 / 1 M = **0,0290304 USD par POST**, soit **0,2322432 USD** au maximum. Le marqueur de campagne excluait une seconde invocation. Les huit réservations correspondent aux huit réponses avec usage. Les 12 626 jetons d’entrée, dont 8 064 en cache, et les 659 de sortie donnent **0,0016845 USD** aux tarifs publiés. Il s’agit d’un calcul sur l’usage déclaré, sans rapprochement avec facture. [Tarifs et capacités officiels](https://developers.openai.com/api/docs/models/gpt-4o-mini)

## Reproduction hors fournisseur

Depuis le candidat, avec le compilateur sur le PATH et un répertoire neuf hors checkout.

```sh
set -eu
unset NIMAGENT_SRC NIMPATH OPENAI_API_KEY
q=$(mktemp -d)
mkdir -p "$q/pkgs" "$q/app" "$q/build"
cp ~/.nimble/packages_official.json "$q/pkgs/"
cp -a applications/nimcoder/. "$q/app/"
cp examples/example_compiled_role.nim tests/consumers/sdk_cli/researcher.nim "$q/build/"
nimble --offline --nimbleDir:"$q/pkgs" -y install
(cd "$q/app" && nimble --offline --nimbleDir:"$q/pkgs" -y --verbose install \
  -p:--parallelBuild:4 -p:--processing:filenames -p:--listFullPaths:on)
(cd "$q/build" && for variant in minimal fixed researcher; do
  input=example_compiled_role
  flag=
  case "$variant" in fixed) flag=-d:terminalRole ;; researcher) input=researcher ;; esac
  nim c -d:release -d:ssl -d:nimagentProfile=openai --parallelBuild:4 --processing:filenames \
    --listFullPaths:on --nimblePath:"$q/pkgs/pkgs2" $flag --out:"$variant" "$input.nim"
  objdump -p "$variant" | grep NEEDED
done)
python3 tests/coder_acceptance.py "$q/pkgs/bin/nimcoder" --researcher "$q/build/researcher"
# LEGACY désigne le binaire installé de a6fc45a.
python3 tests/coder_acceptance.py "$q/pkgs/bin/nimcoder" --legacy "$LEGACY"
bash scripts/qa/integration_ci.sh
```

## Portée des preuves

L’assembleur a traité des magasins séparés et l’API de sélection historique reste utilisable. Les magasins et leurs callbacks appartiennent à l’hôte. La pagination ou la relecture ultérieure d’un artefact d’un magasin tiers exige que l’hôte rattache le magasin approprié. Le rôle utilisateur est limité à un profil nommé `custom` et aux champs déclarés. Le SDK conserve la révision et l’identité d’une décision. Son journal public ne constitue pas une archive du texte privé de chaque rôle.

Deux sondes supplémentaires ont utilisé le paquet installé. Une procédure pilotée par modèle simulé a reçu le rôle et le fragment, appelé son outil et vérifié l’étape. Une autre sonde a persisté une préférence, refusé la réouverture avec des instructions fixes modifiées, puis retrouvé la révision initiale après rattachement de la déclaration d’origine.

## Qualification d’intégration

Le premier passage Docker sur `7bd3063` a été arrêté après reproduction indépendante du défaut de préparation de la fixture de descripteur élevé dans #39. Le passage complet suivant inclut le correctif du test.


**Docker sur `b37b51b67bb0e4ce011a7c7fbb8d514fe761560e`.** La commande `bash scripts/qa/integration_ci.sh` retourne 0. Les neuf étapes passent, dont `exhaustive`, A1 et A2. Le journal exhaustif contient **935 cas réussis** et **un cas MCP sauté**. La fixture externe Node indiquée par `NIMAGENT_MCP_FILESYSTEM_JS` est absente du conteneur hors réseau. La mention « SKIPPED live inference » du lanceur concerne ce conteneur. Le reçu de la campagne payante appartient à la branche de composition et rôles.

Les journaux complets sont conservés sur le serveur sous `/opt/NimAgentLibrary-qualification/20261128-astra-context-roles/roles`. Le fichier `logs.sha256` a été vérifié contre chacun des neuf journaux.

| Preuve | SHA-256 |
| --- | --- |
| summary | `0347831c894fd9ff19c76f88918c63c69d5f0048dea8600d529f843f8e4eb95a` |
| logs.sha256 | `ba40cfb42293779e5fe2d02b271deef363a72e8411f2769f214ad865eed55704` |
| exhaustive.log | `b37d3f53a186c01c1fcd910db5c4f0efcad0a266ad8fbf0b87e7650126285489` |
| a1.log | `fe23cb5c73f5bb7d275140d935b2edd0e6ba4f1e455fd403499fb6fb9aed686e` |
| a2.log | `988f03d87805760a7875da25a01686b669d297f38dea1c18bf5c44c25547afc1` |
| proof.json | `1ce76e9811589be971b01ff390ec08663acc3fbd1ac08d94ca7a3134d602bc93` |
| installed-cycle.log | `fa3789d9763136a7d48607170c9aa0ebaa0ddefc9ab1873522b79b13fc256425` |
| migration.log | `8744f3f3ac5c28951f6ef3a8fdd8fe861a21e3cfec83de24ef0c366983339cca` |
| procedure.log | `75c76da51193237358142aa933816da9874967f5e0e8ba9706f60cd3c272c83c` |
| restore-refused.log | `73145d759359812d8c332792a7ef3f800850b7a4bf4d502c3ee155fbef744cc3` |
| Vérification indépendante de la recette réelle | `36877fffc5c93eb4a17c5f2c6cbd5618de0bb400cc3fc7e633721ce03d58832f` |
| Journal et entrées de la session réelle | `6c2fb50505ee46c45e7be9faf4e8af22dac1f5a7400960405fd454d67b2c96c3` |

Les captures locales de l’évaluation, ses oracles et son registre sont dans le sous-répertoire privé `live` à côté des reçus Docker. Les journaux de compilation et les sondes du paquet installé sont dans `programs`.
