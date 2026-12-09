# SDK simple — premier lot

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`sdk_simple_api.md`](sdk_simple_api.fr.md), le texte français fait foi.

Le parcours courant ne demande plus de construire un registre, d'écrire une
procédure async pour un outil pur, de gérer `waitFor`, ni d'implémenter un callback
de confirmation pour la CLI. `RunResult` reste le contrat de résultat explicite.

## Avant / après

Ancien parcours, toujours compatible :

```nim
import std/asyncdispatch
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): Future[int] {.async.} = return a + b

let registry = newToolRegistry()
registry.register(addTool())
let agent = newAgent("Calculator", newOllamaProvider(), tools = registry)
let reply = waitFor agent.runResult("Use add to calculate 20 + 22.")
echo reply.status, ": ", reply.text
```

Nouveau parcours (Ollama local, modèle `llama3.2` installé) :

```nim
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
let reply = agent.runSync("Use add to calculate 20 + 22.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)
```

Pour inspecter l'exécution de l'outil :

```nim
for message in agent.memory.messages:
  if message.role == Role.Tool:
    echo message.content
```

`tools` accepte un tableau ou une séquence, y compris `[]` et `@[]`. Les surcharges
avec liste exigent ce paramètre ; `newAgent()`, `tools = nil` et les appels avec
registre continuent à sélectionner les anciens constructeurs. La liste est
convertie par `newToolRegistry`, sans second système d'enregistrement. Les
signatures avec nom, fournisseur, hooks, stockage et autres options restent
utilisables. Utiliser `newAgent(offline = true, executionMode = emDirect, config = defaultConfig())` pour le profil direct historique sans fournisseur. L'ancien alias nécessite l'import explicite de compatibilité. Voir [le guide de construction](guides/agent_construction.fr.md).

## Recette extérieure reproductible, sans modèle payant

Depuis ce checkout, avec **Nim 2.4.0**, Nimble et Python 3 sur le PATH :

```bash
nimble sdk_acceptance
```

Cette commande lance `python3 tests/sdk_acceptance.py`. Le programme :

1. Installe ce checkout avec `nimble --nimbleDir:<temp>/packages -y install`.
2. Copie [le consommateur](../tests/consumers/sdk_simple/main.nim) dans un répertoire
   temporaire extérieur au dépôt, sans `config.nims` du projet.
3. Compile avec `nim c --nimblePath:<temp>/packages/pkgs2 main.nim`, sans
   `--path:src`. `--nimblePath` sélectionne uniquement le répertoire des paquets
   installés pour cette recette isolée. Avec une installation Nimble ordinaire,
   `nim c -r main.nim` suffit.
4. Lance un serveur HTTP sur `127.0.0.1`, port éphémère, puis le binaire. Le faux
   fournisseur demande `add(20, 22)` ; le SDK exécute le véritable outil Nim. Le
   serveur vérifie que le message d'outil reçu vaut `42`, puis répond `42`.
   Le consommateur vérifie aussi le résultat d'outil dans sa mémoire publique.
5. Compile et exécute les profils standard, minimal, CLI (`withCli`) et
   minimal+CLI (`nimagentCli`). Compile aussi un ancien appelant async utilisant
   un registre explicite dans chaque profil.
6. Vérifie la confirmation avec un vrai pseudo-terminal : oui, non, entrée vide,
   EOF ; via `runCli` et via `runSync`. Compte les invocations effectives de
   l'outil (`1` si accepté, `0` sinon).
7. Garde un pipe stdin ouvert sans entrée, puis teste un pipe contenant `yes` :
   aucun des deux ne bloque ni n'approuve. La REPL sans terminal échoue rapidement.

Les binaires consommateurs n'importent que `nimagent` et, si nécessaire,
`std/os`. La recette utilise un fournisseur explicitement pointé sur sa fixture
locale ; aucun appel à un fournisseur payant. Nimble peut télécharger son index
de paquets lors de l'installation initiale. La partie pseudo-terminal exige
POSIX ; elle est intégrée à la CI Ubuntu.

## Confirmation et statuts

Avec `-d:withCli` (ou `-d:nimagentCli`), les constructeurs installent
`defaultCliConfirmation` si aucun handler n'est fourni. `runCli` continue à le
faire pour les agents construits autrement. Les callbacks personnalisés sont
conservés. Sans CLI, l'absence de handler continue à refuser un outil protégé.

La confirmation lit uniquement un stdin terminal. `y`, `yes`, `o`, `oui` acceptent ;
autre réponse, EOF ou erreur de lecture refusent. En dehors d'un terminal,
refus immédiat, sans lecture. Une attente humaine dans un terminal reste
bloquante ; les applications GUI/serveur peuvent fournir leur handler async.

`runSync` appelle directement `waitFor agent.runResult(...)`. Les cinq statuts
(`rsCompleted`, `rsPartial`, `rsBlocked`, `rsSuspended`, `rsFailed`), codes,
texte, usage, identifiants et checkpoints suivent le même chemin. Un texte
tronqué reste `rsPartial`. Les exceptions non absorbées par le chemin async
restent des exceptions. Utiliser ce helper seulement à la racine d'un script,
jamais dans un callback async ou une boucle événementielle déjà active ; dans
ce cas conserver `await agent.runResult(...)`.

Le refus d'un outil reste un résultat d'outil en erreur transmis au modèle,
qui peut ensuite produire une réponse finale `rsCompleted`. Ce statut indique
une réponse finale, pas la réussite de chaque action. Le lot n'ajoute pas de
confirmation reprenable ; il ne transforme pas un refus en suspension.

## Fournisseur et compatibilité

`newAgent()` choisit Ollama `llama3.2` à `OLLAMA_HOST` ou
`http://localhost:11434`. Depuis le lot de convergence, `defaultConfig().model`
vaut `""` pour hériter du fournisseur, et la configuration de l’agent expose le
modèle effectif. Le plafond de sortie par défaut est désormais 2 048 tokens ;
voir les autres valeurs et migrations dans [Getting started](getting_started.md). Passer un fournisseur explicitement pour le remplacer,
ou fixer `baseUrl` pour ignorer `OLLAMA_HOST`. Une clé d'API présente dans
l'environnement ne sélectionne pas un fournisseur payant.

Les formats persistés, la licence et la publication ne changent pas.
Les outils réellement async existants restent supportés. Le deuxième lot ajoute
`llmTool(..., async = true)` avec retour métier et `await` explicite ; voir le
[guide des outils](tools.md#a-tool-that-really-awaits-asynchronous-work).
