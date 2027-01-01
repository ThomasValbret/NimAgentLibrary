# Composer un agent et le régler en cours de session

**Vous avez déjà un exécutable ?** Ouvrez-le dans son dossier de travail, tapez `/menu` et appuyez sur Entrée. Les choix disponibles dépendent des composants que la personne qui a construit cet agent a retenus. Vous pouvez les modifier entre deux demandes, sans quitter la conversation.

**Vous préparez un exécutable ?** Commencez par [les exemples](../../examples/agents/). Ces programmes utilisent le SDK de cette révision. La bibliothèque ne lance aucun programme à l’import. Le tag `v0.5.1` précède cette API.

[Prise en main](#1-prendre-en-main-le-terminal) · [Compilation](#2-choisir-les-composants-à-compiler) · [Réglages](#3-affiner-sans-réécrire-lagent) · [Garanties et rejeu](#4-vérifier-ce-qui-sest-réellement-passé) · [Contrôle et télémétrie](#http)

## 1. Prendre en main le terminal

Le terminal interactif (TUI) affiche le nom de la session au démarrage. La ligne au-dessus de la saisie résume le rôle, le modèle, la méthode de travail et le niveau de détail. Elle montre aussi les réservations d’inférences quand un plafond est fixé. Une réservation peut couvrir du travail délégué. Les jetons n’apparaissent que si le fournisseur les renseigne.

1. Tapez `/settings` pour connaître les modules présents et les réglages actuels.
2. Tapez `/menu`. Entrez le numéro du réglage, puis le numéro du choix ou la valeur proposée. Entrée seule annule la saisie. `0` quitte le menu.
3. Pour voir davantage de choix, ouvrez **Niveau de détail** et choisissez **detailed**. Le menu se reconstruit avec les valeurs de cet agent.
4. Posez une question en langage courant. `/activity` affiche les derniers événements du journal. `/quit` ferme le terminal.

| Niveau | Ce qui apparaît si le module est présent |
|---|---|
| `simple` | Rôle, méthode de travail, nombre maximal d’étapes |
| `detailed` | Tours récents, passages documentaires, outils réglables et liste des outils enregistrés |
| `expert` | Limite des lectures répétées, identifiant de session, messages et plafonds d’inférences et de requêtes HTTP |

Le niveau change l’affichage. Il ne donne aucun droit. Une commande autorisée reste utilisable directement, même si le menu actuel la masque. `/` et `/help` affichent les commandes. `/commands tool` cherche les commandes qui commencent par `tool`. Sur les terminaux POSIX compatibles, Tab complète les commandes et les choix. `/clear` efface l’écran sans effacer l’historique.

### Essai avec l’exemple polyvalent

Placez une note dans `documents/` et les sources à examiner dans `project/`. Autorisez uniquement des contenus que le modèle peut recevoir. Laissez `state/` et `.nimagent-documents/` privés et séparés des deux dossiers. Le programme ouvre ou crée son état même pour une commande de consultation.

```text
/settings
/level detailed
/steps 6
Quels passages de mes notes décrivent le démarrage du service ? Cite tes sources.
/persona coder
/strategy react
Où le projet implémente-t-il ces étapes ? Donne les fichiers et les lignes.
/persona researcher
/strategy plan
/tool-reviewer false
Compare les deux réponses et liste les points encore incertains.
/activity
/quit
```

Le rôle change les instructions de travail. L’historique et les droits restent communs à la session. Si les documents et le code doivent rester confidentiels l’un vis-à-vis de l’autre, utilisez des agents et des dossiers d’état séparés. Mettre un outil en pause ne retire ni ses résultats passés ni les autres accès autorisés.

## 2. Choisir les composants à compiler

Les quatre programmes ci-dessous sont des exemples indépendants. Pour compiler, utilisez Nim 2.4 ou ultérieur et un compilateur C. Depuis la racine du dépôt, choisissez le fichier voulu. Les commandes suivantes préparent l’exemple polyvalent dans un dossier de travail séparé.

```bash
mkdir -p build/atelier/documents build/atelier/project
nim c -d:release --opt:size -d:ssl -d:withCli --path:src -o:build/atelier/agent examples/agents/workbench.nim
cd build/atelier
./agent --settings
./agent
```

La consultation des réglages fonctionne sans modèle en ligne. Pour poser des questions, démarrez Ollama avec un modèle compatible avec les outils. Les exemples utilisent `llama3.2`. Installez-le si nécessaire avec `ollama pull llama3.2`. Vérifiez la destination avant d’envoyer des données. Par défaut, Ollama utilise `http://localhost:11434`. La variable `OLLAMA_HOST` peut changer cette adresse.

| Usage | Exemple à compiler | Ce qu’il autorise |
|---|---|---|
| Lire des documents | [documents.nim](../../examples/agents/documents.nim) | Lecture d’un corpus texte, catalogue, passages et pagination. Index local séparé |
| Comprendre du code | [code_review.nim](../../examples/agents/code_review.nim) | Recherche et lecture du projet. Aucune édition ni commande shell |
| Enquêter en plusieurs étapes | [deep.nim](../../examples/agents/deep.nim) | Planification et relecture déléguée à un seul niveau, avec lecteur de fragments et budgets bornés. Aucune recherche Web implicite |
| Passer d’un usage à l’autre | [workbench.nim](../../examples/agents/workbench.nim) | Trois rôles, deux sources en lecture, mémoire persistante et possibilité de suspendre la délégation |

### Un seul import

Voici une déclaration minimale pour choisir le comportement à la compilation. Compilez ce fichier avec `-d:withCli`.

```nim
import nimagent

let agent = newAgent(model = ollama(), modules = [
  memory(), lifecycle(), planning(), tui(), cli()
])
quit(agent.start())
```

Un modèle explicite, un catalogue `providers` ou `offline = true` est requis pour cette surcharge. Un fournisseur nommé unique est choisi automatiquement. Avec plusieurs fournisseurs, indiquez `providerName`. Un rôle fixe se déclare avec `role = coder`. Pour changer de rôle en session, utilisez `roles([coder, documentalist])` dans les modules, sans rôle fixe. Le premier rôle sert de point de départ. Les plafonds communs les plus bas restent en vigueur.

| Interfaces déclarées | Comportement de `agent.start()` |
|---|---|
| `tui()` | Ouvre le terminal sans analyser les arguments du processus |
| `cli()` | Accepte les arguments et affiche l’aide quand aucun argument n’est fourni |
| `tui(), cli()` | Ouvre le terminal sans argument ou avec `--interactive`. Une commande ou `--prompt` utilise la CLI |
| Aucune | L’application appelle `agent.runSync(question)` ou `await agent.runResult(question)`. `start()` refuse de démarrer une interface absente |

### Choisir le fournisseur et le modèle sur l’agent

Aucun accès à une console distante n’est nécessaire. Dans le terminal, attendez la fin du tour, tapez `/menu` et choisissez **Fournisseur et modèle**. Choisissez une paire dans la liste de l’hôte ou un fournisseur compilé, puis saisissez l’identifiant exact du modèle si le terminal le demande. Une ligne vide annule le choix. Le changement seul ne déclenche aucune génération.

| Intention | TUI | CLI pour le prochain lancement |
|---|---|---|
| Voir les choix autorisés | `/models` | `--help` |
| Garder le fournisseur actuel | `/model llama3.2` | `--model=llama3.2 --prompt="Bonjour"` |
| Choisir les deux | `/provider ollama qwen3:8b` | `--provider=ollama --model=qwen3:8b --prompt="Bonjour"` |

`/model ollama:qwen3:8b` est un raccourci. Avec `model = ollama()`, les choix locaux suivent les adaptateurs inclus dans le binaire. Avec `providers = [...]`, le choix reste limité aux paires déclarées, même si d’autres adaptateurs existent. Une liste d’un seul élément fixe le choix local. La présence d’un adaptateur ne garantit pas que son serveur ou le modèle soit disponible.

`lockProvider = true` garde le fournisseur. Le modèle peut encore changer si la politique le permet. `lockModel = true` fixe aussi l’identité du modèle. `tui(settings = false)` et `cli(settings = false)` ferment les réglages sur le canal concerné. Le mode hors ligne reste hors ligne.

Pour déléguer une génération depuis la console, consultez [le parcours aller-retour](remote.fr.md#changer-de-fournisseur-entre-deux-tours).

L’import explicite `import "nimagent/interface/terminal"` remplace le drapeau `-d:withCli`. Pour un programme embarqué, omettez les deux interfaces et ce drapeau. Pour ne compiler que l’adaptateur Ollama tout en conservant les briques évoluées, ajoutez `-d:nimagentProfile=ollama -d:withComposition` à la commande de compilation. `tui(compact = false)` retrouve la présentation classique. `tui(settings = false)` retire le menu et les réglages de composition sur cette interface. Les commandes que d’autres modules déclarent explicitement conservent leurs propres règles.

## 3. Affiner sans réécrire l’agent

| Besoin | Déclaration de l’hôte | Réglage en session |
|---|---|---|
| Privilégier les échanges récents | `memory(recentTurns = 8)` | `/recent 3` privilégie trois tours sous réserve du budget. L’historique reste intact |
| Retrouver la session après fermeture | `persistentMemory("./state", sessionId = "main")` à la place de `memory()` | Même réglage de contexte. Le dossier et l’identité restent fixes |
| Borner une demande | `lifecycle(12, repeatedReads = 4)` | `/steps 6` et `/repeats 2` restent dans les bornes prévues |
| Organiser les étapes | `planning(actWithTools)` | `/strategy direct` répond sans boucle d’outils, `react` utilise les outils autorisés, `plan` planifie avant d’agir |
| Limiter les stratégies | `planning(answerOnly, {answerOnly, actWithTools})` | `plan` est refusé. Un seul choix verrouille la stratégie |
| Sélectionner des passages | `documents("./documents")` | `/recall false` coupe l’ajout automatique de nouveaux passages. Le catalogue et les lectures explicites restent disponibles |
| Consulter un projet | `project("./project")` | Les chemins restent ceux que l’hôte a autorisés |
| Accorder des éditions Git | `project("./project"), editing(@["src/main.nim"])` | Seul le fichier déclaré est modifiable. L’exécution de commandes demande une autorisation distincte |
| Suspendre un outil enregistré | `switchableTools(["searchDiscovery"])` | `/tool-searchdiscovery false` le retire du schéma et bloque l’appel. `true` rétablit les contrôles d’origine |
| Ajouter une relecture | `verification()` ou `reflection()` | La relecture guide le raisonnement. Elle ne certifie pas la réussite d’un test ni d’une écriture |
| Déléguer | `reviewer(tools = @["read_context_fragment"])` | Ajoutez `switchableTools(["reviewer"])` pour autoriser `/tool-reviewer false` |

Avec `adjustable = false`, la mémoire, le cycle de vie ou le rappel documentaire restent fixes. Utilisez `lifecycle(goals = true)` pour les objectifs. Les plafonds de session `maxProviderSends` et `maxProviderPosts` restent définis par l’hôte. La délégation requiert deux plafonds positifs, par exemple ceux du rôle `researcher`. `reviewer()` sans outil ne reçoit que la question. Pour un mandat personnalisé, utilisez [subagentModule et les contrats de délégation](../contracts/delegation.md).

Pour naviguer manuellement dès la construction, utilisez `documents("./documents", automaticRetrieval = false)`. La recherche documentaire s’appelle `searchDocuments` en présence de `project()` afin de garder `searchRelevantPassages` pour le code. Les deux utilisent le lecteur `read_context_fragment`, qui vérifie la portée et la révision.

### Piloter le même programme par arguments

```bash
./agent --level expert --settings
./agent --persona coder --strategy react --steps 4 --prompt "Quels fichiers démarrent le service ?"
./agent --tool-reviewer false --interactive
./agent --activity
```

La CLI utilise les mêmes déclarations et validateurs que le menu. `--steps 4` s’applique au processus que vous lancez. Avec `--interactive`, les choix de démarrage s’appliquent avant la première question. Une valeur hors limites est refusée. Le code de sortie `64` indique une erreur de configuration. L’affichage seul des commandes disponibles ne permet pas de déduire qu’une action a réussi.

### Ajouter son propre réglage

```nim
import nimagent

type Style = enum bref, complet
let style = hostSetting("style", "Longueur de la réponse", bref,
  operatorChannels, operatorChannels, startupSetting = true)
let agent = newAgent(model = ollama(), modules = [
  setting(style, dlSimple), tui(), cli()
])
let code = agent.start()
echo style.value(agent)
quit(code)
```

`style.value(agent)` lit la même valeur que le menu. Le code de l’application doit l’utiliser pour adapter le comportement souhaité. Cet exemple affiche le choix final. Il ne modifie pas les instructions du modèle à lui seul. Seuls les canaux autorisés à lire **et** écrire cette préférence la voient. Réservez ce mécanisme aux données publiques. Pour un module muni de son propre gestionnaire, utilisez `declareControl et asSetting` depuis `nimagent/controls/declarations`.

## 4. Vérifier ce qui s’est réellement passé

* **Pendant une demande**, les commandes de réglage attendent le retour à l’invite. Ouvrez `/menu` à ce moment. Sur un terminal compatible, `/interrupt texte` demande un arrêt coopératif. Attendez la fin réelle. Une action en attente ou d’issue incertaine exige un examen avant le prochain changement. Une interruption ne confirme pas l’arrêt d’un processus externe.
* **À chaque changement**, le SDK vérifie le canal, la valeur et l’état de la session. Il consigne un événement `jekConfigUpdated` en phase `prepared` avant de modifier un réglage intégré. Si l’écriture du journal échoue, le changement est refusé. Le reçu indique une préparation. Consultez `/settings` pour l’état courant. Le texte brut d’une commande et la valeur d’une préférence personnalisée ne figurent pas dans ce reçu.
* **Pour inspecter**, `/activity` présente jusqu’à douze événements récents avec leurs identifiants. Le journal reste actif même sans sortie console. Ajoutez `tracing("./diagnostic.jsonl", console = false)` pour obtenir un export de diagnostic. Les sorties de diagnostic, le stockage privé de session et la validation d’une trace de mission ont des usages distincts. Protégez les fichiers privés et contrôlez tout export avant partage.
* **Pour protéger les effets**, `safeguards()` exige un contrat de vérification des effets et un stockage durable strict pour les opérations concernées. Utilisez `persistentMemory` avec sa synchronisation par défaut. Cet ajout peut refuser un outil incompatible. Les confirmations, les politiques et les mandats restent applicables après réactivation.
* **Pour reprendre**, rouvrez la même session avec le même hôte. Un seul processus peut écrire dans son stockage. Fermez `agent.storage` en fin d’usage comme dans [workbench.nim](../../examples/agents/workbench.nim). Les réservations déjà consommées restent comptées. Les pauses d’outils sont enregistrées dans l’état privé de la session après l’écriture de la trace. Une tentative de réactivation refusée par un export obligatoire reste sans effet au redémarrage. Un outil absent reste absent. Le rôle initial, la stratégie, les préférences de contexte, les étapes et le niveau d’affichage repartent des déclarations du programme.
* **Pour interpréter les résultats**, `rsCompleted` signifie que le protocole a fourni une réponse. Vérifiez séparément le résultat structuré éventuel, les reçus d’outils et les tests métier. `asDenied` indique un refus avant exécution. Pour `asStartedIndeterminate`, contrôlez la destination et réconciliez l’action avant de poursuivre.

### Rejeu hors ligne pour les développeurs

L’import spécialisé maintient l’analyse hors des exécutables qui n’en ont pas besoin. Sur un agent déjà construit, le code suivant lit les événements en mémoire.

```nim
import nimagent/mission_trace

let trace = projectMissionTraceFromJournal(agent.journal.events,
  "inspection", agent.session.sessionId)
let rapport = replayMissionTraceJson(trace)
echo rapport.decision
doAssert not rapport.replayExecutedTools
doAssert not rapport.replayAttemptedPromotion
```

Le rejeu valide les informations présentes. Il n’envoie aucune demande au modèle, ne relance aucun outil et ne publie aucun changement. Une trace valide ne prouve pas qu’une opération externe a abouti. Consultez le [contrat des traces de mission](../contracts/mission_trace.md), le [contrat du runtime](../contracts/runtime.md) et le [manuel du SDK](sdk.fr.md).

Pour reproduire les contrôles sous Linux, exécutez à la racine du dépôt `nim c -r --path:src tests/test_progressive_composition.nim` puis `nimble sdk_composition_acceptance`. Le second contrôle installe le paquet isolément, inspecte les symboles et pilote des terminaux réels avec des réponses simulées.

<a id="http"></a>

## 5. Contrôler ou observer par HTTP ou socket TCP

La bibliothèque sépare **le droit de commander** et **le droit de lire des données**. Le contrôle distant ne s’active pas en ajoutant `tui()`, `cli()` ou `tracing()`. Les exemples de ce guide n’ouvrent aucun serveur HTTP.

| Besoin | Côté application qui héberge l’agent | Côté opérateur ou collecteur |
|---|---|---|
| Piloter | [OperatorLink](../../src/nimagent/experimental/operator_link.nim) et [controlConsoleEndpoint](../../src/nimagent/experimental/console_control.nim) | Le navigateur peut envoyer une demande, suivre les reçus, demander une interruption et invoquer les seules commandes accordées |
| Lire à la demande | [TraceFeed](../../src/nimagent/runtime/trace_feed.nim) et [traceConsoleEndpoint](../../src/nimagent/experimental/console_trace.nim) | Consultation par curseur et export JSON des événements affichés. Un point de lecture seul ne peut envoyer aucune commande |
| Envoyer à un serveur externe | [newHttpJournalSink](../../src/nimagent/runtime/journal_http.nim) | Un collecteur fourni par l’application reçoit les lots par HTTP POST. Sa réponse ne commande jamais l’agent |
| Collecter les mesures de consommation | [usage_costs_http](../../src/nimagent/runtime/usage_costs_http.nim) | Un destinataire configuré reçoit les lots d’usage et de coûts disponibles |

**Pour utiliser une console autonome**, suivez le [manuel de la flotte](remote.fr.md). L’import `nimagent/remote` fournit `httpControl()`, `socketControl()`, `httpTelemetry()` et `socketTelemetry()`. `nimble agent` construit par défaut le compagnon des modules inclus. La console rassemble les deux fonctions à l’écran. `--separate` produit deux consoles et `--agent-only` compile uniquement l’agent. Les réglages de composition ajustables utilisent le même état et les mêmes contrôles que le terminal.

**Pour héberger la page dans votre propre application**, utilisez la [console Web locale](../architecture/browser-console.md) décrite ci-dessous. Dans les deux architectures, le navigateur communique exclusivement sur `127.0.0.1` avec vérification du jeton et de l’origine.

### Essai local sans fournisseur de modèle

Depuis la racine du dépôt, lancez [browser_console.nim](../../examples/browser_console.nim) avec un profil autorisant le réseau.

```bash
mkdir -p build
nim c --path:src -o:build/browser_console examples/browser_console.nim
./build/browser_console both
```

Ouvrez l’adresse locale affichée et saisissez le jeton temporaire uniquement dans cette page. Essayez la commande de démonstration `status` et observez les événements synthétiques. Arrêtez le programme avec Ctrl-C. Remplacez `both` par `trace` pour la lecture seule ou `control` pour le contrôle seul.

Dans cet assemblage manuel, l’hôte déclare `cmRemote` et les commandes autorisées dans `OperatorGrant`. Les contrôles réservés au démarrage, les saisies sensibles et les commandes qui attendent une saisie locale restent exclus. Les réglages publics de composition peuvent être accordés explicitement pour une utilisation en cours de session. Un contrôleur actif a l’usage exclusif de l’agent. L’observation passive peut accompagner une autre interface.

Le flux de traces commence à l’abonnement et garde un nombre borné d’événements. Vérifiez `gap` et `omittedRecords`. L’historique complet et la reprise relèvent du stockage de session. Le flux exporte les métadonnées par défaut. Pour le collecteur HTTP, les points de reprise sont inclus par défaut et peuvent contenir des données sensibles. Utilisez `includeCheckpoints = false` si vous souhaitez uniquement les événements. Le mode par défaut peut perdre un lot en cas d’échec. Le mode `jsmStrict` propage l’erreur d’envoi. Aucun des deux ne garantit une livraison unique.

[Protocole de contrôle](../architecture/operator-link.md) · [Séparation des transports et des droits](../architecture/remote-composition.md)
