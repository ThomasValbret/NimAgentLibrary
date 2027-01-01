# Construire un agent

La surcharge `newAgent(modules = […])` accepte `name`, `model`, `offline`, `tools`, `providers`, `providerName` et, en option, `role`. Son registre initial est explicite et sa politique part du mode embarqué. Voir [composition et réglages](composition.fr.md).

[Manuel d’utilisation](sdk.fr.md) · `buildConfig` et `defaultConfig` restent des noms compatibles pour `applicationConfig` et `baseConfig`. `workspaceModule` et `workModule` restent disponibles pour `projectSearchModule` et `projectEditModule`. Les paramètres nommés `skills` et `vectorMemory` suivent chacun leur option de compilation.

[English](agent_construction.md)

Ce guide décrit le contrat de construction du SDK de développement, pas le
tag 0.5.1. Les deux seules entrées de construction ordinaires sont
`newAgent` et `buildAgent`. Un rôle est une configuration, non un type
d'agent. Les anciennes recettes de construction ont été déplacées dans
`nimagent/compat/constructors`, qui n'est pas réexporté.

## 1. Constructeurs et profils

```nim
import nimagent

let agent = newAgent()
let receipt = agent.runSync("Explique le contenu du workspace.")
```

Sans argument, le profil standard choisit Ollama (llama3.2, endpoint local
configuré par OLLAMA_HOST), ReAct, rtOneShot, sécurité active, un prompt
généraliste/codeur, les quatre outils de workspace, mémoire de session
en RAM, journal interne et pas de sortie de trace console verbeuse.
Aucun sous-agent, recherche web, shell, OCR, transfert distant ou
chiffrement n'est ajouté. Aucune inférence ni écriture de workspace au
moment de la construction. Ollama et son modèle doivent être disponibles
pour une inférence réelle. Le dossier par défaut est ./workspace ;
l'hôte le crée au besoin (une lecture ne le crée jamais).

- `newAgent` : raccourci généraliste. Surcharges nommées/non nommées,
  registre ou tableau/liste de Tool. Un registre ou une liste explicites
  remplacent les outils par défaut, même vides.
- `buildAgent(name, AgentOptions(...))` : assemblage explicite d'un
  consommateur avancé, contrôles de cohérence session/mémoire/stockage,
  permissions déclarées strictement et liste exacte des outils, contributeurs
  de contexte et extensions injectés. Provider explicite ou offline=true ;
  pas de sélection implicite de modèle ni de découverte de skills.

`applicationConfig()` est la configuration applicative utilisée par newAgent
quand on ne fournit pas de config. Par défaut, les arguments locaux sont
autorisés et le terminal interactif est désactivé. Choisir
`interfaceEnabled = false` pour une application embarquée. Si l'interface
est active, `interactive = true` autorise le terminal et les interruptions.

`workspaceTools` vaut par défaut `NimAgentWithWorkspace and NimAgentWithBuiltinTools`.
Sans liste ni registre, `newAgent` installe les quatre outils de fichiers
quand ces deux fonctions sont compilées. Sur ce parcours, une demande
explicite dans un profil incompatible déclenche `ValueError`. Avec
`tools = []`, le registre initial est vide. Les modules peuvent encore
ajouter des outils.

L'argument facultatif `modules` assemble les capacités même lorsque
les canaux du terminal sont désactivés.
`baseConfig()` reste le profil de base historique et minimal pour
les consommateurs bas niveau, sans outils automatiques ni politique de
contrôle explicite. Ne pas confondre ces deux profils.

```nim
let headless = newAgent(offline = true,
  config = applicationConfig(interfaceEnabled = false, workspaceTools = false))

var cfg = applicationConfig()
cfg.workspaceRoot = "/absolute/authorized/project"
cfg.maxSteps = 20
cfg.maxRepeatedReadTurns = 3
let worker = newAgent(newOpenAIProvider(), config = cfg)
```

Profils de rôle facultatifs dans `nimagent/roles/profiles` :
assistant, coder, researcher, documentalist. Exemple :

```nim
import nimagent/roles/profiles
let cfg = roleConfig(RoleProfile(id: "documentalist",
  instructions: "Vérifier la provenance avant de conclure."),
  config = applicationConfig(workspaceTools = false))
let worker = newAgent(config = cfg)
```

Le rôle ne donne aucun droit. Les modules explicitement assemblés
fournissent leurs instructions de contexte et descriptions d'outils via
les slots existants. Une description ne doit pas être recopiée dans le
prompt global. Pour un module de recherche, OCR ou code, importer le
module, construire sa configuration/outil, et assembler le même agent.

### Contrôleur d'effort ReAct facultatif

Activer `cfg.budgetAwareEffort = true` dans la configuration ordinaire,
sans installer de module cognitif. Cette option vaut false par défaut.

```nim
var cfg = baseConfig()
cfg.maxSteps = 8
cfg.maxProviderSends = 12
cfg.maxProviderPosts = 12
cfg.budgetAwareEffort = true
let worker = newAgent(newOpenAIProvider(), config = cfg)
```

Pour n'activer que les indications de budget et de progression, laisser
le booléen désactivé et écrire :

```nim
import nimagent
var cfg = baseConfig()
cfg.effortComponents = {ecBudgetHints, ecReadHints}
let worker = newAgent(config = cfg)
```

Les autres composants sont `ecReserveReport`, `ecAuthorityStop` et
`ecStagnationReport`. Les plafonds et refus d'autorité restent appliqués
par le SDK ; seule la stratégie cognitive change. Le booléen historique
activé est prioritaire et sélectionne les cinq composants.

Les registres de session et de fournisseur restent les autorités de quota.
Le contrôleur utilise leurs reliquats et le nombre d'étapes restantes pour
préserver une synthèse sans outils, limite les compactions, embeddings et
retries facultatifs près du plafond, et refuse un lot direct trop grand
avant dispatch. Il détecte les observations en lecture seule répétées, y
compris en alternance, et propose une correction de stratégie bornée.
Le rapport de limite reste suspendu, sauf autorisation de réponse par
le contrôle de préparation hôte existant. Une réponse naturelle avant
le plafond conserve son statut. Aucun appel LLM ajouté pour décider de
la stratégie. Voir le [contrat runtime](../contracts/runtime.md#optional-budget-aware-react-effort)
pour les limites et la priorité des politiques.

### Cognition facultative à la construction

```nim
import nimagent
import nimagent/cognition
import nimagent/roles/profiles

let cfg = applicationConfig(interfaceEnabled = false,
  modules = [cognitionModule()])
let general = newAgent(config = cfg)
let documentary = newAgent(config =
  roleConfig(documentalist, modules = [cognitionModule()]))
```

La même configuration est transmissible à `buildAgent` via AgentOptions.
La cognition reste facultative ; elle n'ajoute ni outil, ni permission,
ni appel au modèle. Le rôle seul ne l'active pas. Recherche web, OCR et
autres capacités restent à assembler explicitement. Voir
[contexte et mémoire](context-memory.md#optional-generic-cognition-g01g02).

### Compositions de capacités et providers nommés

Déclarer les adaptateurs existants une seule fois dans
`applicationConfig(providers = ...)`. Un seul fournisseur nommé devient
automatiquement le fournisseur de l'agent. Avec plusieurs, choisir
`providerName` dans la configuration ou passer un adaptateur déclaré.
Les noms sont des alias de la liste de sélections hôte existante ;
ils ne donnent aucun droit supplémentaire de changement de fournisseur.

```nim
import nimagent
import nimagent/discovery/web_research

let mainProvider = newOllamaProvider(model = "llama3.2")
let cfg = applicationConfig(providers = [("main", LLMProvider(mainProvider))],
  workspaceTools = false, modules = [deepResearchModule()])
let agent = newAgent(config = cfg)
```

Avec deux adaptateurs, choisir `providerName = "main"` dans applicationConfig
et `deepResearchModule(providerName = "research")` si la recherche doit
utiliser l'autre. Sans surcharge, elle hérite du fournisseur actif.
Même configuration pour buildAgent et roleConfig(profile, config).
Le service de recherche local doit réellement fonctionner ; l'hôte peut
définir NIMAGENT_SEARCH_ENDPOINT ou fournir son backend.
Voir [recherche web](../architecture/web-research.md).

### Arguments

| Argument newAgent | Usage |
|---|---|
| name | Nom de l'agent, défaut NimAgent |
| provider | Adaptateur LLM ; absent : Ollama dans le profil standard |
| config | AgentConfig ; profil applicatif par défaut |
| tools | ToolRegistry ou openArray[Tool] ; liste explicite remplace le magasin automatique |
| memory, session, storage | Injection ou reprise ; stockage RAM par défaut |
| journal, sinks | Journal et destinations d'observation explicites |
| hooks, confirmationHandler | Callbacks de l'hôte ; jamais de droit implicite |
| security | true par défaut |
| executionMode, runtimeMode | emReAct, rtOneShot par défaut ; variantes direct/plan et cycle de vie |
| forceJson, autoSave, systemPrompt | Compatibilité historique ; préférer la configuration et le contrat de résultat |
| offline | true : aucun provider instancié, procédures et outils autorisés toujours utilisables |
| skills, vectorMemory | Optionnels, quand les composants sont présents ; pas de sous-agent |

AgentOptions pour buildAgent : provider/offline, config, tools,
requireExplicitPermissions (true), hooks, confirmationHandler, security,
executionMode, runtimeMode, storage, session, memory, sinks, contributors,
et skills/vectorMemory lorsqu'ils sont compilés. Pas de journal arbitraire
injecté par cette entrée : il est assemblé à partir de la session/du stockage.
La liste tools est exacte ; si l'on souhaite les outils de workspace,
les déclarer ou assembler un module correspondant. Aucun constructeur
spécifique au rôle n'est requis.

## 2. Magasin d'outils

```nim
let registry = newToolRegistry(requireExplicitPermissions = true)
for tool in newWorkspaceTools(defaultWorkspaceConfig("/absolute/project")):
  registry.register(tool)
let a = newAgent(tools = registry)
```

Un Tool porte nom, description, schéma JSON, permissions, niveau de
sécurité, action native et éventuellement un contrat d'effet. Les macros
llmTool, les outils natifs et les adaptateurs optionnels alimentent le même
registre. Le dispatch de l'agent contrôle l'autorisation et journalise
l'exécution. invokeToolRaw est réservé au code hôte de confiance, pas un
substitut au dispatch. Les outils de workspace par défaut sont
workspaceList, workspaceRead, workspaceSearch et workspaceWrite, avec
racine dédiée et refus de liens symboliques dans le profil applicatif.
Pour des éditions par révision, un shell ou un confinement, assembler
explicitement work_tools/shell et les politiques de workspace nécessaires.
L'absence de confirmation ne donne pas une permission d'écriture.

## 3. Mémoires

Le noyau contient Session (messages, mémoire de travail, faits, résumés),
MemoryHistory (vue historique), stockage RAM ou durable, journal et
construction du contexte. Pour reprendre :

```nim
let store = newFileStorageBackend("/absolute/private/state", "session-a")
let a = newAgent(storage = store)
# À la fin de la session, fermer le backend dont l'hôte est propriétaire.
```

VectorMemory est une option injectée ; les fragments de contexte et
preuves sont gérés par ContextFragmentStore et EvidenceLedger. Mémoire
éditable (`nimagent/memory/editable`, openMemory), ingestion documentaire
et consolidation prospective sont des services facultatifs : construire
leurs magasins hors de l'agent, puis rattacher les contributions via
`useContext` ou l'assembleur existant. Ne pas créer un second historique
de conversation. Un magasin persistant doit avoir sa portée, sa politique
de rétention et son propriétaire ; les données ne passent pas
automatiquement entre projets ou sessions.

## 4. Interface

```nim
import nimagent
import "nimagent/interface/terminal"

let a = newAgent()
quit(waitFor a.runCliMain())
```

Compiler `nim c app.nim` ; passer `--prompt="..."` ou une commande
déclarée. L'import n'exécute rien automatiquement. Pour le TUI, utiliser
`newAgent(config = applicationConfig(interactive = true))` puis
`waitFor a.runTui()`. Les modules déclarent leurs commandes et arguments
dans la config.control ; sessionModule fournit notamment ask, verbose,
effort, compact, etc. Les commandes de cœur et les modules installés
déterminent la surface réelle, pas le nom d'un rôle. interfaceEnabled=false
refuse les canaux locaux ; aucun droit distant n'est accordé par ce profil.
Une interface locale peut fournir une confirmation seulement pendant son
exécution explicite, si la politique l'autorise ; une entrée non TTY est
refusée. Les clients distants (OperatorLink), flux TraceFeed, navigateur
expérimental et cryptographie sont assemblés séparément. Leurs droits
restent indépendants.

Le nouveau namespace interface/terminal est disponible sans -d:withCli.
Le dossier d'implémentation cli/ et les anciens imports subsistent comme
compatibilité de transition. Les flags de profils de compilation
historiques restent des exclusions de code, non des rôles : offline,
noWorkspace, noBuiltinTools, noRag, noSkills, noSecurity, etc. Les options
runtime permettent de ne pas attacher les capacités correspondantes dans
le binaire standard ; elles n'enlèvent pas le code compilé et ne sont pas
une isolation réseau OS. Les builds HTTPS peuvent encore requérir -d:ssl.
La suppression complète des variantes conditionnelles et le déplacement
physique de cli/ restent un chantier distinct ; les profils dépouillés
ne peuvent pas reconstituer à l'exécution un module absent.

## 5. Nimble

Le .nimble déclare version 0.5.1, srcDir=src, Nim >=2.4.0, licence
Apache-2.0 et exclut docs/tests/examples/scripts/build du paquet installé.
Il ne publie pas un binaire d'agent universel.

| Tâche | Fonction |
|---|---|
| nimble install | Installer les sources de bibliothèque ; compiler ensuite son propre programme Nim |
| nimble test | Compiler et exécuter les suites, extras Linux inclus |
| nimble examples | Compiler les exemples dans build/examples, sans les lancer |
| nimble sdk_capabilities_acceptance | Tester les consommateurs du paquet installé, contexte/mémoires/extensions |
| nimble sdk_acceptance, sdk_async_acceptance, sdk_installation_acceptance | Qualification installation, métadonnées des outils et parcours terminal |
| nimble sdk_convergence_acceptance, sdk_profile_acceptance, sdk_cli_acceptance | Budgets, transitions fournisseurs, profils compilés, codes de sortie et PTY |
| nimble wave1_acceptance, wave2_acceptance, wave3_acceptance | Suites d'intégration historiques, indépendantes du chemin minimal |
| nimble decision_bench | Compiler et exécuter le banc de décisions R42 |
| nimble code_zero | Compiler l'ancien exemple Code Zero ; pas un constructeur SDK |
| nimble namespace_lock, native_namespace | Compiler séparément les auxiliaires natifs Linux |
| nimble windows_job_guardian | Compiler séparément le témoin de récupération Win32 |

Les tâches QA historiques utilisent Python pour le banc/PTY, pas comme
dépendance du runtime Nim. Les variables NIMAGENT_QA_SHARD_COUNT,
NIMAGENT_QA_SHARD_INDEX, NIMAGENT_QA_LIST servent à la CI, pas à sélectionner
un type d'agent. L'installation du tag et celle du main ne sont pas
interchangeables ; épingler le commit de développement.

## 6. Composants externes à l'instance

| Composant | Situation |
|---|---|
| Builder | buildAgent est un assembleur in-process. Pas de builder externe générique d'agents livré comme programme SDK. Les exemples/composition et hôtes consommateurs sont des programmes Nim distincts. |
| Mémoires et contexte | StorageBackend, EditableMemory, ContextFragmentStore, EvidenceLedger, ingestion et contributeurs peuvent être construits hors Agent et injectés. Leur stockage et leur cycle de vie appartiennent à l'hôte. |
| Interface | Terminal compilé avec l'application via import ; OperatorLink et TraceFeed indépendants, client navigateur statique intégré à un serveur optionnel. Pas de binaire universel de contrôle distant imposé. |
| Workspaces et vérificateurs | CandidateWorkspace, mandats, exécuteurs, vérificateurs de candidat et GoalVerifier sont des services hôte. Aucun droit de publication automatique. |
| Processus natifs | namespace_lock, native_namespace, windows_job_guardian sont des binaires auxiliaires facultatifs. |
| Fournisseurs et connecteurs | Adaptateurs injectés ; Ollama, services API, MCP stdio, moteurs OCR/voix sont des services/processus externes seulement si choisis. |
| Orchestration | scheduler, jobs, délégation bornée, workers documentaires sont facultatifs ; pas de sous-agent ou de planificateur actif par défaut. |
| Secrets et transferts | Broker, enveloppes, transport scoped, export de traces et protection asymétrique sont des modules séparés, non installés par défaut. |

Ce guide est le chemin canonique pour construire. Les anciens guides de
recettes décrivent parfois des noms désormais rangés dans le module de
compatibilité. Les tests de construction et de candidat vérifient les
contrats, sans prétendre mesurer l'autonomie d'un véritable modèle.


Un rôle permanent choisi par `roleConfig` peut être associé à `cognitionModule()` sans argument de composition supplémentaire. La politique cognitive optionnelle change seulement les postures de travail temporaires et bornées du run, jamais le profil permanent, le fournisseur, les modules ou les droits. Voir [contexte et mémoire](context-memory.md).
