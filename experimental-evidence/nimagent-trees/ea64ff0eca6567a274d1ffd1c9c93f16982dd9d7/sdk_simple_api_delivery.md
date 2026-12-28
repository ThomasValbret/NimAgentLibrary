# Livraison — SDK simple, lot 1

## État de départ et corrections déjà présentes

Le travail part de `main@f0e528962755992514e198930055d86c770f7c43` ;
`git ls-remote origin refs/heads/main` a confirmé le même SHA distant.
`git status --short` était vide. Aucun `AGENTS.md` dans le dépôt ou ses parents.
Branche de travail : `feat/sdk-simple-api`.

Le `nim` initial du PATH était 1.6.14, incompatible avec la version déclarée du
paquet. Les validations utilisent Nim **2.4.0**, hash compilateur
`14991af742d0833503741fd9a0918133d1bcf8a4`, Nimble 0.26.2, Linux/POSIX.

Les fonctionnalités suivantes étaient déjà intégrées et ont été réutilisées :

| Correction existante | Vérification |
|---|---|
| Outils synchrones via `llmTool`, `newToolRegistry(openArray[Tool])` | Consommateur installé, suites outils, nouvelle suite SDK |
| Résultats typés et troncature (`691f3ad`) | `test_run_result`, nouvelle comparaison des cinq statuts |
| Options fournisseur isolées et verrou de session (`8a6b344`) | `test_provider_options_isolation`, `test_runtime_invariants` |
| Exports de diagnostic en métadonnées (`7911ee7`) | `test_diagnostic_export_privacy` |
| Frontière de reprise SQLite / capture HTTP (`0b13ace`) | `test_sql_resume_and_capture` |
| Registre durable des envois, compaction, checkpoints (`74d43a1`) | Suites runtime, compaction, contexte |
| Fournisseur Code Zero compatible OpenAI, coûts (`31a4e45`, `50d3450`) | Suites Code Zero et `test_usage_costs` |

## Changement livré

- Surcharges `newAgent(..., tools = [tool1(), tool2()])` et séquences, avec ou
  sans nom, pour les profils standard et minimal. Conversion par
  `newToolRegistry` ; anciens constructeurs inchangés. `[]`, `@[]`, `nil` et
  l'absence du paramètre sont couverts sans ambiguïté.
- `runSync` retourne directement le résultat de `waitFor runResult`, y compris
  les réponses partielles, codes, usage et checkpoints ; pas d'adaptation texte.
- CLI : réutilisation automatique du handler terminal existant si le constructeur
  ne reçoit pas de callback ; callbacks explicites conservés. Vérification TTY
  avant toute lecture de confirmation, refus sur EOF/erreur ; REPL sans terminal
  rejetée rapidement.
- Exemples courants avec outil pur, liste et appel bloquant ; options, RAG et
  callbacks déplacés vers les parcours avancés. Suppression des exemples
  d'approbation automatique. Fournisseur local expliqué, choix payant explicite.
- Recette externe automatisée et intégrée à la CI Ubuntu. Aucun changement des
  schémas persistés ou des valeurs globales par défaut.

L'[exemple avant/après et la recette](../sdk_simple_api.md) montrent le code
consommateur complet. Le développeur n'a plus à connaître `ToolRegistry`, le
wrapper async de l'outil, `Future`, `await`/`waitFor` pour son script, ni la forme
d'un `ConfirmationCallback` pour un agent terminal. Il conserve la responsabilité
de choisir ses outils/fournisseur et de traiter le statut du résultat.

## Commandes exécutées

Depuis le dépôt, après sélection de la chaîne disponible :

```bash
export PATH=/root/.gemini/antigravity-cli/brain/db53d60f-e098-4117-a1ba-46b88cc1a7a4/scratch/nim-2.4.0/bin:$PATH
git switch -c feat/sdk-simple-api
nimble -y test
nimble -y examples
python3 tests/sdk_acceptance.py
nimble sdk_acceptance
nim c --hints:off --path:src -o:build/tests/test_run_result -r tests/test_run_result.nim
nim c --hints:off --path:src -o:build/tests/test_sdk_simple_api -r tests/test_sdk_simple_api.nim
nim c --hints:off -d:nimagentMinimal -d:withCli --path:src -o:build/tests/test_sdk_simple_cli -r tests/test_sdk_simple_api.nim
nim c -d:nimagentNoNetwork -u:ssl --hints:off --path:src -o:build/tests/test_sdk_no_network -r tests/test_sdk_simple_api.nim
nim c -d:release -d:ssl -d:nimagentMinimal --path:src -o:build/profiles/sdk-minimal examples/example_compiled_binary.nim
nim c -d:release -d:ssl -d:withCli --path:src -o:build/profiles/sdk-cli examples/example_compiled_binary.nim
git diff --check
git diff --cached --check
```

Les `--path:src` ci-dessus servent aux tests internes du dépôt. La recette
consommateur installe réellement le paquet dans un répertoire Nimble isolé et
compile depuis un autre répertoire, avec uniquement
`--nimblePath:<temp>/packages/pkgs2`, sans import interne ni helper privé.
Le premier consommateur a été écrit dans `/tmp/nimagent-sdk-consumer` et a échoué
sur la version initiale installée : `tools` n'acceptait que `ToolRegistry`.

## Résultats

Toutes les commandes de validation listées ci-dessus ont terminé avec le code 0.

| Validation | Résultat local |
|---|---|
| `nimble -y test` | 51 programmes de test compilés et exécutés, aucun échec |
| `nimble -y examples` | 16 exemples compilés |
| `nimble sdk_acceptance` | 4 profils, 28 résultats d'outils inspectés |
| Suite SDK finale standard / sans réseau | 5 tests réussis dans chaque profil |
| Suite SDK minimal+CLI | 4 tests réussis (le test hors CLI est exclu) |
| Exemple natif release minimal / CLI | Compilation réussie |
| `git diff --check`, `git diff --cached --check` | Aucun défaut d'espacement |

La recette extérieure vérifie quatre profils : standard, minimal, CLI et
minimal+CLI. Dans chaque cas : compilation et exécution de l'outil pur
`add(20, 22)`, résultat `42` inspecté dans la mémoire publique et reçu par la
fixture HTTP ; compilation de l'ancien appelant avec registre et outil async.

La confirmation vérifie 16 échanges PTY (deux profils × deux entrées × quatre
réponses : oui/non/vide/EOF), quatre pipes stdin maintenus ouverts sans entrée,
quatre pipes contenant `yes` et deux REPL sans terminal. Au total, le serveur
observe **28 résultats d'outils réels**, acceptés ou refusés. Aucune approbation
sur pipe, aucune lecture bloquante sans terminal, aucun appel fournisseur payant.

La suite SDK compare les cinq statuts synchrones/asynchrones, les codes, textes,
usage et présence des identifiants/checkpoints. Elle vérifie également les listes
vides, la compatibilité des registres, le callback explicite et les métadonnées
de sécurité. La comparaison des diagnostics d'erreur ignore uniquement la pile
async de debug, qui contient la ligne d'appel propre à chaque entrée.

## Limites conservées

- `runSync` bloque le thread et pilote la boucle async ; usage à la racine des
  scripts seulement. En application async, conserver `await runResult`.
- Une confirmation terminal attend la réponse humaine. Sans terminal, refus
  immédiat. Sans profil CLI ni callback, refus inchangé.
- Pas de demande d'approbation reprenable : un refus est une erreur d'outil
  transmise au modèle ; une réponse finale peut néanmoins être `rsCompleted`.
  Inspecter les messages d'outil pour savoir si l'action a eu lieu.
- La recette terminal a été exécutée sous Linux/POSIX, sans validation Windows
  ou Chronos. Les modèles locaux réels et fournisseurs distants n'ont pas été
  appelés ; la validation utilise une fixture HTTP déterministe.
- `newOfflineAgent` reste sur son API avec registre. La syntaxe
  `llmTool(..., async = true)` reste pour le lot 2. Publication, licence et
  décisions commerciales hors périmètre.
