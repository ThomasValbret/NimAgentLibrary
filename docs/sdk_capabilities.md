# Capacités réelles et imports du SDK

Base historique `a5d98ac`, récupération intégrée dans `bf22665`, puis première
vague F1/F2/F3 qualifiée le 17 novembre 2026 (voir les reçus ci-dessous). Code Zero est l’ensemble de briques NimAgent pour les agents codeurs :
mandat, lecture, patch, commandes autorisées, vérification et livraison sur le
runtime commun. Son namespace spécialisé ne constitue pas un produit extérieur.

Le parcours usuel reste un seul import :

```nim
import nimagent
llmTool "Additionne deux entiers":
  proc add(a, b: int): int = a + b
let agent = newAgent(tools = [addTool()])
# Fournisseur local configuré selon getting_started.md ; aucun appel ici.
# let result = agent.runSync("Calcule 20 + 22 avec add")
```

## Disponibilité et preuves

« Public » signifie exporté par la façade ou un namespace importable du paquet,
pas simplement présent dans un fichier source. « Installé » indique exactement
la portée du test, distincte des tests source. Les commandes de référence sont
les tâches Nimble, sans appel distant à un modèle.

| Capacité | Implémenté | Accès public / imports nécessaires | Documenté | Test depuis paquet installé |
|---|---|---|---|---|
| Agent, outils sync/async, résultat typé | oui, `Agent`, `llmTool`, `ToolRegistry`, `dispatchToolCall`, `RunResult` | `import nimagent` | `sdk_simple_api.md`, `tools.md` | oui : sdk_acceptance, sdk_async_acceptance, sdk_cli_acceptance |
| Outils de travail composables F1 | oui : lecture/recherche bornées, édition CAS, commande structurée, captures séparées et artefacts | `nimagent` + `nimagent/worktools` ; aucun import interne | [work_tools.md](work_tools.md) | oui : wave1_acceptance offline/standard, processus réels locaux, refus périmé, timeout et artefacts après reprise |
| Contexte générique F2 | oui : `putContextSource`, `contextRequest`, `prepareContext`, `useContext` sur le store/assembleur commun | `nimagent` pour agent et helpers ; `nimagent/context` seul pour préparation sans runtime | [targeted_context_recipe.md](targeted_context_recipe.md) | oui : wave1_acceptance, preuve tardive, révisions/snapshots, budgets et schémas ; suites source complémentaires |
| Procédures courtes F3 | API existante suffisante : conditions, étapes déterministes/modèle, checkpoints et réconciliation | `nimagent` | [procedure_recipe.md](procedure_recipe.md) | oui : exemple et 5 contrats offline/standard, arrêt de processus réel ; décisions modèle simulées |
| Fichiers : liste, lecture, écriture, recherche | oui, `core/workspace` + adaptateurs `tools/builtin/workspace_tools` | `nimagent`, profils standard/cli avec builtins ; import spécialisé `nimagent/tools/builtin/workspace_tools` si voulu hors de la sélection de façade | `tools.md`, manuel QA | compilation de façade mesurée ; comportements par suites source `test_builtin_tools`, `test_core_and_cli` |
| Lecture code, recherche dans mandat, patch | oui : `readWorktreeFile`, `searchWorktree`, `recordPatchProposal`, `patch_guard` | `nimagent/codezero` ; peut accompagner `nimagent` | manuel QA, exemples Code Zero | imports/types : sdk_capabilities_acceptance ; missions et protections testées depuis source |
| Commandes/processus | oui, `executeApprovedCommand`, `runSubprocessArgv`, environnement épuré, timeout/groupe de processus | `nimagent/codezero` ou `nimagent/codezero/runner` ; pas d’outil shell général implicite | manuel Code Zero, commentaires runner | namespace compilé ; exécution, timeout, verrou : suites source Code Zero |
| Contexte et pagination | oui, `ContextFragmentStore`, `AutonomousContextStore`, `assembleDecisionContext`, manifeste et `registerContextPaginationTool` | `nimagent` ; pagination à enregistrer là où requise | `context_selection.md` | fragments autorisés/refusés : sdk_capabilities_acceptance ; pagination/assemblage : suites source |
| Passages ciblés | oui, `selectionPolicy`, `selectBestPassage` | politique via `nimagent` ; fonction spécialisée : `nimagent/context/passages` | `context_selection.md` | sélection : sdk_capabilities_acceptance ; chevauchements/troncature : test_context_selection_deep |
| Relations observées | oui, registre borné, scope/subject/révision à chaque saut | paramètres de `DecisionContextRequest` via façade ; helpers : `nimagent/context/relations` | `context_selection.md` | persistance/relecture : sdk_capabilities_acceptance ; traversée : test_context_relations |
| Artefacts, sources, preuves | oui, artefacts de stockage, `EvidenceLedger`, révisions, dépendances, contradictions | `nimagent` | `context_selection.md`, manuel | budget/diagnostic par sdk_convergence_acceptance ; ledger/citations : suites source |
| Mémoire/session éditable | oui, `setGoal`, `setFact`, contraintes/décisions/questions, `resolveOpenQuestion`, `MemoryHistory.replaceMessages`, historique et résumés | `nimagent` ; toutes mutations ne sont pas exposées comme outils au modèle | getting_started, cette carte ; futur exemple utilisateur à simplifier | faits persistés/repris et questions résolues : sdk_capabilities_acceptance ; budgets : sdk_convergence_acceptance |
| Cartes d’expérience | oui, stockage par fragments, droits, applicabilité live et handoff borné | CodeZeroTaskConfig via `nimagent/codezero` ; édition/sérialisation spécialisée : `nimagent/context/experience` | `context_selection.md` | sérialisation carte : sdk_capabilities_acceptance ; mandats/revalidation/handoff : test_code_zero_experience_cards |
| Méthodes/planification | oui, `Procedure`, étapes dépendantes, `TaskState`, `DeterministicPolicy`, `LLMProcedurePolicy`, `HybridFallbackPolicy` et reprise | `nimagent` ; pas de second planner nécessaire | manuel, commentaires procedure, exemples déterministes | vraie procédure locale installée : sdk_profile_acceptance ; reprise/politiques : suites source |
| Journal/décisions/hooks | oui, journal par exécution, exports de diagnostic projetés, traces, `RuntimeHooks` | `nimagent` ; SQL opt-in `nimagent/runtime/journal_sql` | `runtime_hooks.md`, manuel | diagnostics : sdk_convergence_acceptance ; SQLite/reprise : test_sql_resume_and_capture |
| Deep : enquête et synthèse sourcée | oui, découverte, inspection, plan de travail, vérification indépendante, reprise sur changement de corpus | `nimagent/deep` | manuel, `context_selection.md`, deep_cli | imports/types : sdk_capabilities_acceptance ; workflows : test_deep_v0, source_discovery, resume_corpus_changes |
| Contexte SQLite/FTS5 | oui, adaptateur sur le même contrat de fragments et les mêmes artefacts | `nimagent/context/sql_store`, jamais dans la façade par défaut | commentaires du module, manuel | import vérifié depuis paquet installé ; comportements source : test_context_storage_profiles |
| CLI | oui, arguments, confirmation terminal, code de sortie, sélection fournisseur/modèle | `nimagent` + `-d:withCli` / `-d:nimagentProfile=cli` | getting_started, compiled_agents | oui, PTY et sorties/processus : sdk_cli_acceptance et sdk_convergence_acceptance |
| Banc de comparaison | oui, six modules opt-in récupérés sous `nimagent/lab` | imports spécialisés décrits dans le rapport de récupération | `context_selection.md`, rapport | hors façade ; suite source et exemples exécutables, pas de revendication de campagne modèle |
| MCP | absent : pas de transport/adapter MCP dans `src` | aucun import public MCP | seulement candidat de roadmap | aucun ; contrat à décider avant réalisation |
| Délégation d’agents | handoff de cartes oui ; ordonnanceur inter-agents non implémenté | `nimagent/context/experience` pour export/import contrôlés | context_selection | handoff source testé ; aucune orchestration installée revendiquée |

## Mesures et recette de la première vague

La [recette consommateur](qa/wave1_consumer.md) et son
[relevé machine](qa/wave1_consumer_evidence.json) qualifient sept programmes dans
chacun des profils offline et standard, après installation et déplacement de la
source. Le premier agent conserve neuf lignes et un import SDK. La composition
outils/contexte/procédure utilise deux imports : `nimagent`, `nimagent/worktools`.

| Parcours | Imports SDK explicites | Modules SDK transitifs offline / standard |
|---|---|---|
| Agent et contexte lié | `nimagent` | 37 / 56 (base avant vague : 35 / 54) |
| Outils ou composition complète | `nimagent`, `nimagent/worktools` | 44 / 63 |
| Préparation de contexte seule | `nimagent/context` | 25 / 25 |

Il s’agit de modules analysés, pas du poids binaire. Ces parcours ne chargent
aucune application Code Zero/Deep, lab ou unité SQL. Offline ne charge ni
fournisseur concret, ni mémoire vectorielle, ni HTTP/OpenSSL. Standard conserve
les fournisseurs et la mémoire vectorielle préexistants de la façade ; les helpers
n’ajoutent pas ces dépendances. Le contexte pur n’importe pas ces fournisseurs ni
la mémoire vectorielle, mais en standard il analyse
encore `std/httpclient` via la compatibilité async historique : il n’est pas présenté
comme dépourvu d’unités HTTP. Aucun service externe ni paquet tiers obligatoire
n’est ajouté. Les commandes F1 utilisent Git et les exécutables explicitement
approuvés par l’hôte ; capture bornée/séparée et arrêt du groupe qualifiés sur POSIX.

`useContext` recalcule la sélection avant chaque inférence ; l’hôte réingère les
sources modifiées. Les anciens tours complets sont facultatifs lorsque les preuves
requièrent du budget ; le tour actif et ses paires d’outils restent indivisibles.
Les préparations antérieures restent immuables. Il n’y a ni surveillance automatique
des fichiers ni comptage exact du tokenizer d’un modèle réel promis.

## Dépendances réellement observées

Package : **Nim >= 2.4.0, aucune dépendance Nim tierce obligatoire**.
`jsony` et `chronos` restent des choix explicites `-d:useJsony` / `-d:useChronos`,
non ajoutés par la récupération. Chronos reste non qualifié (limite antérieure
décrite dans la livraison async). Les outils natifs requièrent un compilateur C.
HTTP/TLS utilise les unités stdlib et OpenSSL suivant les profils. Les adaptateurs
SQL chargent SQLite lorsqu’utilisés ; le cœur des fragments n’en dépend pas.
Deep importe son adaptateur SQLite, donc ne doit pas servir de preuve d’un
parcours sans unités SQL ; NimRed est la recette séparée sans SQL.
Code Zero importe ses fixtures/runner/coûts et son bridge fournisseur explicitement :
il est spécialisé, plus lourd qu’un simple agent, sans poids implicite sur la façade.

Mesure **historique de récupération**, avant F1/F2/F3 : `nim check --processing:filenames --listFullPaths:on` sur des
consommateurs hors checkout d’un paquet réellement installé, sans `-d:ssl`
additionnel (le `config.nims` du checkout source n’est pas hérité). Compte des modules
analysés, pas taille du binaire ni temps d’exécution ; les symboles inutilisés peuvent
être éliminés au lien. La [liste transitive complète](qa/sdk_imports_20261117.json)
permet d’identifier chaque module SDK ; les autres modules observés sont la stdlib,
aucun paquet Nim tiers.

| Import seul mesuré | Modules SDK / total | Usage |
|---|---:|---|
| `nimagent` (standard) | 54 / 152 | agent courant, workspace, mémoire, procédures |
| `nimagent` + withCli | 55 / 154 | CLI explicite |
| `nimagent/codezero` | 52 / 147 | briques spécialisées de code |
| `nimagent/deep` | 47 / 141 | enquête/synthèse spécialisée |
| `nimagent/context/passages` | 16 / 106 | sélection seule |
| `nimagent/context/experience` | 16 / 106 | cartes seules |
| `nimagent/context/relations` | 9 / 98 | liens seuls |
| `nimagent/context/sql_store` | 16 / 106 | adaptateur SQLite explicite |
| `nimagent/runtime/journal_sql` | 8 / 97 | journal SQL explicite |

`nimble sdk_profile_acceptance` mesure séparément les profils standard, minimal,
offline, openai, ollama, anthropic, gemini, lmstudio, llamacpp et cli sur le **même
programme**, avec modules, unités C, bibliothèques et taille de binaire. Les profils
ciblés retirent les autres adaptateurs, RAG, skills et outils builtins par défaut ;
`offline` exclut HTTP/OpenSSL de la façade. `nimagentMinimal` est un retrait de
capacités historiques et conserve les adaptateurs réseau : ce n’est pas le synonyme
d’offline. Les captures de dépendances sont conservées avec les logs de recette.

Les prochains lots consomment les registres, dispatch, fragments/manifestes,
politiques, état des tâches, preuves, sessions et journal existants. Un import
interne déjà disponible ne justifie ni nouvelle macro, ni stockage parallèle,
ni exports globaux supplémentaires.

Le pont télémétrie Code Zero respecte désormais `NimAgentWithUsageCosts` : les
profils offline/openai qui retirent le champ fournisseur compilent le namespace
spécialisé et n’attachent aucun émetteur, sans créer de queue. La recette capacités
installe et exécute ce cas ainsi que le rattachement actif sous standard.
