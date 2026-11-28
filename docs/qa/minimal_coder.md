# Recette du codeur terminal

Le candidat applicatif exécuté est `a6fc45a16b0fc642f4b4ccf361dce72f8c7dd301`, sur la base `66cb592d09da230b8ed281b69be14ccd0ce2013d`. Le SDK et les suites ciblées ont été exécutés sur `2e8b92dca61d02eb68b6d7239d62c053fcc9be78`. Entre les deux commits, seuls `applications/nimcoder/nimcoder.nim` et `tests/coder_acceptance.py` ont changé. L'aide ouvre désormais hors dépôt sans créer de session. Le second binaire installé a repassé toute la recette applicative.

Linux x86_64 6.8.0-149-generic, Ubuntu 24.04.5, Nim 2.4.0, Nimble 0.26.2, GCC 13.3.0 et Git 2.43.0. Exécution locale, transport HTTP standard, adaptateur OpenAI, exclusivement sur loopback. Les dialogues proviennent d'une fixture. Les appels d'outils, le compilateur et le stockage sont réels.

| Contrat | Observation et oracle |
| --- | --- |
| Réparer un dépôt découvert par les outils | Le fournisseur reçoit la liste du projet, puis le texte et la révision de `src/broken.c`. Deux appels `workShell` sont confirmés au terminal. Le premier `cc -fsyntax-only src/broken.c` signale une erreur au bon emplacement. `workEdit` remplace une occurrence à la révision lue. Le deuxième appel retourne 0. Le conducteur compare les octets, relance lui-même `cc` et compare le diff retourné à `git diff HEAD`. Un fichier témoin extérieur conserve ses octets. |
| Continuer après arrêt | Une seconde invocation rouvre la session, sans shell exposé. Elle effectue une lecture et retrouve la nouvelle révision. Les deux runs ont des identifiants distincts, six appels d'outil puis un, avec une seule édition. Le dixième POST de cette session est refusé avant envoi avec `rsSuspended provider_send_registry_exhausted`. Un second écrivain pendant le premier run reçoit le refus du verrou de stockage. Une session absente reste absente après le refus. |
| Rôle, contexte et contrôle | La fixture reçoit les instructions racine puis celles du répertoire lu. Après modification externe de ces dernières, la seconde invocation reçoit leur nouvelle valeur. Le contenu d'un répertoire frère reste hors contexte. Le modèle fixe refuse le changement au démarrage. Dans une session interactive distincte, la sélection autorisée atteint le fournisseur et le modèle hors liste ainsi que la désactivation de la sécurité sont refusés. |
| Effets et shell | Les tests ciblés couvrent création des parents, révision obsolète, destination occupée, déplacement, suppression distincte et refus des liens, FIFO et évasions de chemin. Le shell distingue arguments littéraux et script, stderr et stdout, code non nul, timeout et capture tronquée. Un descripteur hérité supérieur à 2047 est fermé à l'exécution. Une confirmation refusée produit zéro effet. Une exception après écriture par un exécuteur laisse une action indéterminée et le dispatch refuse la répétition. |

**Installation.** Les 123 sources Nim du SDK installé sont identiques octet pour octet à celles du candidat. La trace de compilation contient 75 modules du paquet installé et aucun module provenant du checkout. Nimble a compilé le consommateur en release hors des sources du dépôt. Le paquet est `nimagent-0.2.0-dbe64fc99d9dbecd84cdddf72e6cba87e5c93e94`. Le SHA-256 du source du consommateur est `f0ed48ebd36234a0f443ee5fd5bdfca62ab7f9f695b750d6f22da2c033876651` et celui du binaire exécuté est `7e1f2c55a1e9e83151f33a8ff352502eb8194f3c36a6c8eda6f95a6f9a17adb0`.

## Reproduction

Depuis la racine du candidat avec Nim 2.4.0 sur le PATH. Le répertoire Nimble de la recette finale contenait une copie locale de l'index officiel. Les tests des outils de projet nécessitent Linux et un plafond de descripteurs supérieur à 2048.

```bash
set -eu
unset NIMAGENT_SRC OPENAI_API_KEY GEMINI_API_KEY ANTHROPIC_API_KEY
q=$(mktemp -d)
mkdir -p "$q/packages" "$q/consumer" "$q/tmp"
cp ~/.nimble/packages_official.json "$q/packages/"
cp -a applications/nimcoder/. "$q/consumer/"
nimble --offline --nimbleDir:"$q/packages" -y install
(cd "$q/consumer" && nimble --offline --nimbleDir:"$q/packages" -y --verbose install \
    -p:--processing:filenames -p:--listFullPaths:on)
python3 tests/coder_acceptance.py "$q/packages/bin/nimcoder"
export TMPDIR="$q/tmp"
for suite in test_project_coder_tools test_work_tools test_native_edit test_builtin_tools \
             test_security test_tools_integration test_sdk_convergence; do
  nim c -r -d:ssl --parallelBuild:4 --path:src --out:"$q/$suite" "tests/$suite.nim"
done
python3 tests/sdk_cli_acceptance.py
```

Le chemin `--path:src` concerne uniquement les suites internes. Les deux recettes de consommateurs installent le SDK indépendamment. Le parcours du codeur utilise neuf POST locaux pour réparation et reprise, puis un dans une session séparée pour la sélection interactive. Aucun appel LLM payant. Ce parcours établit le câblage d'une réparation et ses effets. La capacité d'un modèle réel à trouver seul la correction reste à mesurer. L'isolation de commandes adverses, un quota par conteneur, Chronos et la portabilité hors Linux restent hors des vérifications. La suite complète et Docker n'ont pas été relancés. Les résultats de GitHub Actions sont suivis sur la PR.

## Empreintes des preuves locales

Les journaux des suites SDK sont dans `/tmp/nimcoder-qa-2e8b92d-SIFKF7` et ceux de l’installation finale dans `/tmp/nimcoder-qa-a6fc45a-aGLO6f`. Toutes les commandes de la table ont retourné 0.

| Fichier | Résultat | SHA-256 |
| --- | --- | --- |
| `test_builtin_tools.log` | 5 cas | `7d3290b40ad117947067afe118800e5b62c890fbc8ff2fbddb554b28d61ae2c5` |
| `test_native_edit.log` | Publication native confirmée | `2a2f001682743ca7ef053c664f696ac94532decb28f167e2d5448fd9d4a81f51` |
| `test_project_coder_tools.log` | 5 cas | `858d9e2856b9e6c1c51e40c2a2c26ab5072e90aa72b00bfeec69b26af8f90c9e` |
| `test_sdk_convergence.log` | 28 cas | `4c33e480709e1b1aeb633c4385ea2bef2fe94cae4e0775853817d5716187f874` |
| `test_security.log` | 5 cas | `a8ed46774f7ec987f4e8d2ddb4c866d132bb8e000665e3c75f6da6fc40275965` |
| `test_tools_integration.log` | 8 cas | `0559dce1bac4fd5e1e5d62a2b7e3ad10591ebdeaa2856e97afdefff270906e0c` |
| `test_work_tools.log` | 13 cas | `37759ea32ef0267c68ad33e2266a288ec2004af0a2e439e750403515cbe6b393` |
| `sdk-cli.log` | CLI installée, statuts, PTY et reprise | `08635c6334b1e9a43728b06eb5e60b2e2fc890262c3e5dcfbee0625b26924af2` |
| `install-sdk.log` | SDK installé | `0026ebd218148c72fdb9115f0ed0960c957cf7fd4e9ef4332769d756cfc1cffa` |
| `install-app.log` | Binaire release installé | `85c00e305a2acaaa50bb6d216517d5dfdb0ffe93f765e0371325d9085a20fe33` |
| `installed-cycle.log` | Parcours et oracles réussis | `dba333414fc912340488e85178dcbb7e4fe49648205bd117f74454aa36a0594b` |
| `package-proof.json` | Identité et comparaison des sources | `3ca4e5ad0235cbaae182750af1b002925aacd6a34ce1f2a2fb06a6ccd87a06a1` |
