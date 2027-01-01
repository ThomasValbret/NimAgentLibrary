# Manuel d’utilisation du SDK NimAgent

[Composer les onglets et widgets du GUI et du TUI](panels.fr.md)

[Ouvrir l’agent dans sa propre fenêtre avec son terminal](gui.fr.md)

[Piloter ou observer une flotte par HTTP et TCP](remote.fr.md)

**Vous avez un agent compilé ?** Ouvrez [le guide du terminal](composition.fr.md) pour modifier son comportement entre deux demandes. Les [programmes d’exemple](../../examples/agents/) restent séparés de la bibliothèque.

[English](sdk.md) · [Détail des paramètres](agent_construction.fr.md) · [Carte de l’API](../reference/api.md)

Ce manuel suit **la révision de développement qui contient cette page**. Le tag `v0.5.1` précède ces ajouts. Pour le tester, utilisez les sources de cette révision. Si vous avez déjà installé une autre copie du SDK, les commandes ci-dessous donnent la priorité au dossier `src`.

| Votre objectif | Point de départ | Ce que vous contrôlez |
|---|---|---|
| Composer directement | `newAgent(model = …, modules = […])` | Modules, limites et interfaces optionnelles |
| Obtenir une réponse | `newAgent(provider, tools = [])` | Le fournisseur et les outils initiaux |
| Ajouter des capacités | `applicationConfig(modules = …)` | L’interface, les droits et les budgets |
| Gérer l’assemblage | `buildAgent(name, AgentOptions(...))` | Les permissions, la session, le stockage, les extensions et les hooks |

Ces parcours utilisent le même type `Agent`. Vous pouvez garder vos outils et la façon de lire les résultats en changeant d’assemblage.

## 1. Exécuter un premier agent sans modèle

Installez Nim 2.4.0 ou ultérieur, Nimble, Git et un compilateur C. Depuis la racine du dépôt, lancez les trois programmes indépendants.

```bash
git rev-parse HEAD
nim c -r --path:src -d:nimagentProfile=offline examples/start/first_run.nim
nim c -r --path:src -d:nimagentProfile=offline examples/start/first_tool.nim
nim c -r --path:src -d:nimagentProfile=offline examples/start/checked_tool.nim
```

Les sorties attendues sont `Hello`, `42` et `42`. Pour travailler dans une application séparée, exécutez `nimble -y install` à la racine de cette révision, puis copiez un des fichiers dans votre projet et retirez `--path:src`. [Installation isolée et choix du commit](../getting_started.md).

Dans [first_run.nim](../../examples/start/first_run.nim), le fournisseur renvoie le message prévu. L’agent exécute le même cycle que dans une application. Aucune clé API ni installation de modèle n’est requise.

<!-- sdk-start-first_run -->
```nim
## Compile and run without a model, API key or network request.
import nimagent
import nimagent/testing

let model = newScriptedProvider([assistantMsg("Hello")])
let agent = newAgent(model, tools = [])
let reply = agent.runSync("Say hello.")
doAssert reply.status == rsCompleted
doAssert reply.text == "Hello" and model.calls == 1
echo reply.text
```

`nimagent/testing` est un import explicite. Créez un fournisseur par scénario séquentiel. `calls` compte les tentatives, y compris après épuisement. Un script épuisé donne `rsFailed` et `RunCodeProviderError` via `runSync`. `toolReplies` contient les sorties d’outils visibles dans la dernière requête, historique inclus. Utilisez des données fictives. **Les outils enregistrés s’exécutent réellement**, même avec des réponses simulées.

### Passer à un modèle local

Avec le profil standard, démarrez Ollama, installez `llama3.2` avec `ollama pull llama3.2` et lancez `nim c -r --path:src examples/example_basic_chat.nim`. Le [programme complet](../../examples/example_basic_chat.nim) indique le modèle et passe `tools = []`. Pour un fournisseur HTTPS, sélectionnez l’adaptateur, fournissez ses identifiants côté application et compilez avec `-d:ssl`. [Configuration des fournisseurs](../provider_setup.md).

## 2. Vérifier un outil indépendamment du modèle

Dans [first_tool.nim](../../examples/start/first_tool.nim), `llmTool` déclare une fonction pure et génère `addTool()`. `dispatchToolCall` applique les contrôles de l’agent et produit un reçu.

<!-- sdk-start-first_tool -->
```nim
import nimagent

llmTool("Add two integers", defaultSafePermissions()):
  proc add(a, b: int): int = a + b

let agent = newAgent(offline = true, tools = [addTool()])
let call = ToolCall(id: "sum", name: "add", arguments: """{"a":20,"b":22}""")
let receipt = waitFor agent.dispatchToolCall(call, "Add", agent.journal.newRunId())
doAssert receipt.state == asCompleted and receipt.rawOutput == "42"
echo receipt.rawOutput
```

`offline = true` crée ici un agent sans fournisseur principal. Le profil de compilation `-d:nimagentProfile=offline` réduit les adaptateurs disponibles. Aucune de ces options n’isole du système les fonctions Nim de l’application. Réservez `defaultSafePermissions()` aux fonctions réellement sans effet et déclarez les droits des autres outils. [Permissions et confirmation](../tools.md).

## 3. Choisir les droits et les limites

| Choix | Comportement |
|---|---|
| `newAgent()` en standard | Ollama par défaut, arguments locaux autorisés, terminal interactif désactivé |
| `applicationConfig()` | Même configuration que celle de `newAgent` sans argument `config`. Traces détaillées désactivées, journal conservé |
| `baseConfig()` | Traces activées, aucun outil automatique, aucune politique de contrôle explicite. Pour interdire les arguments locaux, utilisez `applicationConfig(interfaceEnabled = false)` |
| `tools` omis ou `nil` | Avec le profil applicatif, `workspaceList`, `workspaceRead`, `workspaceSearch` et `workspaceWrite` sont inscrits si l’espace de travail et les outils intégrés sont compilés |
| `tools = []` ou registre explicite | Remplace les outils automatiques. Les modules peuvent en ajouter ensuite |
| `workspaceTools = true` sans registre explicite | L’assemblage lève `ValueError` si les outils demandés sont indisponibles |

Pour limiter la lecture à un projet, partez du profil standard et d’un dossier existant dont vous autorisez la lecture. Cet extrait construit l’agent sans envoyer de requête.

```nim
import nimagent

let cfg = applicationConfig(interfaceEnabled = false, workspaceTools = false,
  modules = [projectSearchModule("./mon-projet")])
let reader = newAgent(offline = true, config = cfg)
doAssert reader.tools.hasTool("searchDiscovery")
doAssert not reader.tools.hasTool("workspaceWrite")
```

`projectSearchModule` autorise la découverte et la lecture sous la racine choisie. Le paramètre `admit` peut restreindre ce périmètre. Pour l’édition dans un dépôt Git, déclarez séparément `projectEditModule("./mon-projet", modifiableFiles = @["src/main.nim"])`. Les fichiers modifiables, les lectures et les commandes autorisées ont des listes distinctes. Par défaut, le mandat d’édition autorise la lecture sous `"."`. Restreignez `readablePrefixes` et `readableFiles` si nécessaire. Une liste d’édition vide est refusée. Cumuler deux modules additionne leurs droits indépendants. [Mandat Git](../work_tools.fr.md).

`roleConfig(role = coder)` choisit des instructions et des réglages. L’hôte accorde les droits séparément. Pour régler les budgets, modifiez une variable `var cfg = applicationConfig(...)` avant de créer l’agent. `maxSteps` limite les étapes d’une exécution, `maxProviderSends` les inférences de la session et `maxProviderPosts` ses requêtes HTTP POST. Un envoi peut produire plusieurs POST. [Profils et fournisseurs nommés](agent_construction.fr.md).

## 4. Passer à un assemblage explicite

[checked_tool.nim](../../examples/start/checked_tool.nim) simule une demande d’outil puis une réponse finale. Le calcul est exécuté par Nim. Le test vérifie ce que le fournisseur a reçu au deuxième appel.

<!-- sdk-start-checked_tool -->
```nim
import nimagent
import nimagent/testing
import nimagent/runtime/inspection

llmTool("Add two integers", defaultSafePermissions()):
  proc add(a, b: int): int = a + b

let model = newScriptedProvider([
  assistantMsg("", @[ToolCall(id: "sum", name: "add", arguments: """{"a":20,"b":22}""")]),
  assistantMsg("Done")])
var cfg = applicationConfig(interfaceEnabled = false, workspaceTools = false)
cfg.maxSteps = 3
let agent = buildAgent("calculator", AgentOptions(provider: model, config: cfg,
  tools: @[addTool()], storage: newMemoryStorageBackend()))
doAssert agent.constructionManifest()["tools"].len == 1
let reply = agent.runSync("Add 20 and 22.")
doAssert reply.status == rsCompleted
doAssert model.calls == 2 and model.toolReplies == @["42"]
echo model.toolReplies[0]
```

Pour démarrer avec moins de paramètres, remplacez l’appel à `buildAgent` par `newAgent(model, config = cfg, tools = [addTool()])`. Avec un registre existant, passez `tools = newToolRegistry([addTool()])`. Inspectez les outils et canaux assemblés via `constructionManifest()`. L’autorisation effective est contrôlée lors de chaque appel.

Avant de migrer vers `buildAgent`, vérifiez trois points.

1. Choisissez un fournisseur direct, une sélection nommée dans la configuration, ou `offline = true`. Un fournisseur direct combiné à `offline = true` est ignoré par `newAgent` et refusé par `buildAgent`.
2. Donnez un nom unique à chaque outil. La liste de `newAgent` garde la dernière définition en cas de doublon. `buildAgent` refuse le doublon.
3. Déclarez les permissions explicitement. `buildAgent` exige ces déclarations par défaut et construit son registre à partir de `AgentOptions.tools`. Il vérifie aussi la cohérence de la mémoire, de la session et du stockage.

Pour reprendre une session, conservez son identifiant et son backend durable. `newMemoryStorageBackend()` vit dans le processus. [Persistance et reprise](execution.md).

## 5. Interpréter le résultat

Dans une fonction asynchrone, utilisez `await agent.runResult(...)`. Hors boucle asynchrone, utilisez `agent.runSync(...)`. Ces deux appels renvoient un `RunResult`. Les raccourcis historiques `run`, `chat`, `execute` et `runStream` renvoient du texte.

- Lisez `status`, `code`, `message` et `runId`. `rsPartial` indique une sortie tronquée. Pour `rsBlocked`, `rsSuspended` ou `rsFailed`, examinez la cause avant de relancer.
- Avec un schéma de réponse, acceptez `finalObject.text` uniquement si `status == rsCompleted` et `finalObject.status in {fosValidated, fosNormalized}`. Un objet refusé (`fosRefused`) peut accompagner une exécution terminée.
- Pour une action, contrôlez le reçu, puis l’état de la destination si un effet externe était attendu. Une réponse « 42 » seule ne prouve aucun appel. Avant de répéter une écriture incertaine, vérifiez ce qui a déjà été appliqué.

[Contrat d’exécution](../contracts/runtime.md) · [Tests de ces cas](../../tests/test_sdk_paths.nim)

## 6. Migrer sans rupture

| Nom encore pris en charge | Nom recommandé | Import direct |
|---|---|---|
| `buildConfig` | `applicationConfig` | `nimagent/core/config` |
| `defaultConfig` | `baseConfig` | `nimagent/core/config` |
| `workspaceModule` | `projectSearchModule` | `nimagent/workspace/modules` |
| `workModule` | `projectEditModule` | `nimagent/workspace/modules` |

`import nimagent` suffit pour ces quatre fonctions en standard. `import nimagent/recipes` reste valide. Conservez les noms transmis aux modèles, les commandes et les données de session. Les anciens noms de constructeurs spécialisés restent dans `nimagent/compat/constructors`.

Avec `-d:noRag`, `newAgent(skills = ...)` reste disponible. Avec `-d:noSkills`, `newAgent(vectorMemory = ...)` reste disponible. Les deux arguments disparaissent sous `-d:nimagentMinimal`. Préférez les arguments nommés. Dans les profils dépourvus d’outils intégrés, demandez explicitement `workspaceTools = true` si leur absence doit bloquer le démarrage.

Pour reproduire les contrôles depuis le dépôt, exécutez `nimble sdk_capabilities_acceptance` puis `nim c -r -d:ssl --path:src tests/test_sdk_paths.nim`. [Tous les profils](../reference/platforms.md) · [Autres exemples](../../examples/start/).
