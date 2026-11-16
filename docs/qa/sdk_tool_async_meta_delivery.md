# Livraison — métadonnée async des outils (lot 2)

## Base et périmètre

Branche : `feat/sdk-tool-async-meta`, base exacte
`434e9c9736609ab865930eb9e2e92bf24f72fed5` (lot 1, PR #5).
Au départ : arbre propre, aucun `AGENTS.md` dans le dépôt ou ses parents.
`CONTRIBUTING.md` encourage les exemples minimaux ; sa demande d'issue préalable
concerne les changements architecturaux importants, absents de ce lot.
`origin/main` était `f0e528962755992514e198930055d86c770f7c43` ; PR #5 **ouverte**,
non fusionnée. Cette livraison dépend de #5 et sa PR cible `feat/sdk-simple-api`.
Le filtre CI inclut désormais la base dépendante `feat/sdk-simple-api` pour
exécuter les recettes sur cette PR empilée. L'API Checks refuse l'accès
(HTTP 403 ; non authentifiée : 404), mais l'API Actions est accessible : [run 43891174916](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/43891174916)
`completed/success` pour le SHA de base `434e9c9`. L'état de #5 et de sa CI a été
vérifié, sans présumer sa fusion ni son succès.

Seul `src/nimagent/tools/registry.nim` change dans le SDK : surcharges de macro,
normalisation de la déclaration et adaptation du retour void. Le runtime, les
statuts, les confirmations, les valeurs globales, les fournisseurs automatiques,
les formats persistés et la licence ne changent pas. Pas de release ni de fusion.

## Contrat et compatibilité

Le [programme complet](../../examples/example_async_tool.nim), compilé aussi
hors dépôt comme [contract.nim](../../tests/consumers/sdk_async/contract.nim), utilise :

```nim
llmTool("Adds two integers asynchronously", async = true):
  proc addLater(a, b: int): int =
    await sleepAsync(1)
    return a + b
```

`Future`, le pragma async et `<nom>Tool()` sont générés avec le backend sélectionné
par `async_compat`. Aucun import direct d'asyncdispatch ajouté à l'expansion.
`await` reste explicite ; aucun thread, pool ou scheduler supplémentaire.
Un appel bloquant reste bloquant.

| Forme | Contrat vérifié |
|---|---|
| Sans métadonnée : `T`, `Future[T] {.async.}` | Historique conservé ; coexistence et exécution |
| Sans métadonnée : procédure retournant Future sans pragma | Historique conservé |
| `async = true` avec `T` | Une transformation en `Future[T] {.async.}` |
| `async = true` avec void / retour omis | `Future[void]`, résultat d'outil `""` après achèvement |
| `async = true` avec `Future[T] {.async.}` | Idempotent, pas de double Future ni double pragma |
| `async = true` avec une seule annotation historique | Rejet avec suggestion de signature métier ou des deux annotations |
| `async = true` avec Future imbriqué ou alias Future | Rejet avec suggestion d'utiliser `T` ; alias métier accepté |
| `async = false` avec signature pure | Accepté |
| `async = false` avec Future, alias Future ou pragma async | Rejet explicite de contradiction |
| Constante booléenne / valeur invalide ou variable | Constante acceptée ; autre valeur rejetée (`static[bool]`) |
| `agentTool` | Formes historiques pure et async testées ; contrat inchangé |

La base ne compilait pas les outils void (`$` appliqué à void). L'adaptateur de
macro les termine désormais avec une chaîne vide, selon le contrat existant
`ToolAction: Future[string]`. Ce support est additif ; il n'invente pas de texte
de réussite. Les autres retours gardent la sérialisation `$`, dont `JsonNode`.

## Preuves extérieures

Avant toute modification, le programme cible a été écrit dans
`/tmp/nimagent-async-consumer/main.nim`, installé via Nimble isolé puis compilé
hors checkout, sans `--path:src`, config du dépôt ou import interne. Échec produit
attendu sur la base, code 1 :

```text
main.nim(3, 8) Error: type mismatch
Expression: llmTool("Adds two integers asynchronously", async = true) do:
...
unknown named parameter: async
```

Après modification, la recette `nimble sdk_async_acceptance` réinstalle le paquet
et copie les consommateurs dans un nouveau répertoire extérieur. `contract.nim`
compile exactement la syntaxe demandée, avec le fournisseur par défaut, sans
l'appeler. `main.nim` choisit explicitement la fixture HTTP locale pour exécuter
ensemble les outils pur, ancien async et nouveau async : trois résultats réels
`42`, contrôlés en mémoire publique et reçus par le serveur ; compteur après
`await sleepAsync(1)` égal à 1. Quatre profils donnent 12 résultats ; confirmations
CLI/minimal+CLI (oui, non, pipe ouvert) en ajoutent 6 : **18 résultats inspectés**.

Le scénario local utilise deux futures de synchronisation, sans seuil de durée :
l'outil signale son entrée puis attend une libération ; une autre tâche progresse,
vérifie que l'exécution de l'agent est encore en attente, puis libère l'outil.
Trace observée dans chaque profil :

```text
order: tool:entered -> peer:progress -> tool:resumed
```

Les cinq tests locaux vérifient aussi int, void explicite/implicite, JSON structuré,
défaut d'argument, rejet d'un type incorrect **avant effet**, exception après await,
nom/description/schéma/sécurité/permissions et confirmation refusée puis accordée
(compteur d'effet 0 puis 1). Les outils historiques coexistent dans le même agent.

Neuf déclarations invalides sont compilées séparément contre le paquet installé.
Les erreurs pointent vers le fichier utilisateur (ligne de procédure ou de macro) :

```text
llmTool async = false contradicts Future[T] or {.async.}; remove the async signature or use async = true
llmTool async = true: use a business return type T without {.async.}, or keep both Future[T] and {.async.}
llmTool async = true does not accept Future[Future[T]]; use the business return type T
llmTool async = true: return a business type T, not an alias of Future[T]
llmTool async = false contradicts an alias of Future[T]; return a business type T or omit the metadata
```

Pour `async = "yes"` et une variable booléenne, Nim 2.4.0 émet `Error: type mismatch`
sur l'appel utilisateur et attend `async: static[bool]` : utiliser un booléen constant.

## Commandes exécutées et environnement

Le PATH initial pointait sur Nim 1.6.14. Sélection explicite de Nim 2.4.0,
compilateur `14991af742d0833503741fd9a0918133d1bcf8a4`, Nimble 0.26.2, Linux :

```bash
export PATH=/root/.gemini/antigravity-cli/brain/db53d60f-e098-4117-a1ba-46b88cc1a7a4/scratch/nim-2.4.0/bin:$PATH
nimble --nimbleDir:/tmp/nimagent-async-baseline-nimble -y install
# Dans /tmp/nimagent-async-consumer : échec initial attendu
nim c --hints:off --nimblePath:/tmp/nimagent-async-baseline-nimble/pkgs2 main.nim
# Depuis le dépôt :
nim c --hints:off --path:src -o:build/tests/test_tool_async_meta -r tests/test_tool_async_meta.nim
nimble -y test
nimble -y examples
nimble sdk_acceptance
nimble sdk_async_acceptance
nim c -d:release -d:ssl -d:nimagentMinimal --path:src -o:build/profiles/example-minimal examples/example_compiled_binary.nim
git diff --check
git diff --cached --check
```

Les deux recettes sélectionnent uniquement le répertoire Nimble installé avec
`--nimblePath:<temp>/packages/pkgs2` ; aucune compilation consommateur ne reçoit
`--path:src`. L'installation a téléchargé l'index Nimble, sans échec de téléchargement.

## Résultats locaux

| Commande / vérification | Résultat |
|---|---|
| `nimble -y test` | 52 programmes compilés et exécutés, code 0 |
| `nimble -y examples` | 17 exemples compilés, code 0 |
| `nimble sdk_acceptance` | Lot 1 : quatre profils, 28 résultats d'outils ; code 0 |
| `nimble sdk_async_acceptance` | Quatre profils + local sans réseau ; 25 tests locaux, 18 résultats HTTP, 9 diagnostics ; code 0 |
| Binaire natif release minimal | Compilation réussie, code 0 |
| `git diff --check`, `git diff --cached --check` | Aucun défaut d'espacement |

## Limites et problème séparé

Chronos : **non validé**. Installation isolée effective :
`nimble --nimbleDir:/tmp/nimagent-async-chronos -y install chronos` (4.4.1), puis
installation du SDK et tentative extérieure avec `-d:useChronos`. Le même essai
sur le paquet du lot 1 avec les mêmes dépendances échoue également avant expansion :

```text
registry.nim(116, 49) Error: validateToolArguments(argsJson, tool.schema) can raise an unlisted exception: Exception
```

C'est une contrainte d'effets préexistante, laissée hors périmètre. Les symboles
sont liés à l'abstraction sélectionnée, mais cela ne prouve pas l'exécution Chronos.
Windows non validé. Le helper `runSync` reste réservé au sommet des scripts ; les
applications async gardent `await runResult`. Les confirmations restent celles du
lot 1, non reprenables. Aucun appel fournisseur payant : dépense fournisseur **0**.
