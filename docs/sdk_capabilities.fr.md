# Capacités réelles et imports du SDK

Pour la référence par module, voir le [catalogue des modules de composition d'agents](agent_modules.fr.md).

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`sdk_capabilities.md`](sdk_capabilities.fr.md), le texte français fait foi.

Base historique `a5d98ac`, récupération intégrée dans `bf22665`, puis première
vague F1/F2/F3 puis vague M/X/D qualifiées le 17 novembre 2026 (voir les reçus ci-dessous). Les mandats Git, les empreintes, les contrôles de patch et les commandes
approuvées sont des primitives optionnelles du SDK sous `nimagent/workspace/`.
Les applications illustratives sous `examples/codezero/` et `examples/deep/` composent ces briques. Les imports actuels sont `nimagent/tools/work_tools` et `nimagent/context/corpus`. [Migration des imports](workspace_migration.fr.md#migration-des-imports)

Le parcours usuel reste un seul import :

```nim
import nimagent
llmTool "Additionne deux entiers":
  proc add(a, b: int): int = a + b
let agent = newAgent(tools = [addTool()])
# Fournisseur local configuré selon getting_started.md ; aucun appel ici.
# let result = agent.runSync("Calcule 20 + 22 avec add")
```

## Composer la préparation, les hooks et les outils

La configuration de l’hôte peut passer une liste ordonnée de `PreparationStep` à
`composePreparations`, puis affecter le résultat à `TaskExecutionOptions.prepare`.
Chaque capacité garde ses limites. L’observateur reçoit son identifiant et son
`PreparationReceipt`. Une suspension explicite arrête la liste. Un reçu partiel
permet à la capacité suivante de démarrer.

`nimagent/runtime/hooks` expose `attachTool` et `attachUtility` sur les événements
`beforeTool` et `afterTool` d’un outil nommé. La liste est vide au départ.
Une utilité est du code local de l’hôte, par exemple marquer un index à actualiser.
`installDiscovery` accepte ainsi `refreshAfter` et un prédicat `changed` sur le
reçu de mutation. La prochaine recherche effectue une préparation bornée.
Un outil attaché passe par le dispatch habituel avec ses propres arguments,
contrôles et événements de journal. Dans une tâche, l’invocation publique et
chaque appel enfant consomment le budget d’appels. Les utilités locales
n’incrémentent pas ce compteur.

`nimagent/tools/metatools` expose `installMetatool`. L’hôte donne un nom à la
composition, désigne l’outil `owner` et énumère les `MetaStep` dans l’ordre.
L’agent appelle le nom public de l’owner avec sa description habituelle ou celle
définie par l’hôte. Utiliser `fixedArgs` pour des paramètres constants ou
`arguments` pour les calculer à partir de la cible initiale, de la réponse de
l’agent et des reçus précédents. Un schéma `ask` sur une étape rend la main à
l’agent avant cette étape. La réponse expose un jeton à usage unique et le
schéma attendu pour continuer. L’agent peut aussi annuler ou terminer son tour.

Le [consommateur editsecur](../tests/consumers/metatools/review_edit.nim) lie la
cible à la révision de l’aperçu, puis vérifie la révision après l’édition.
Le reçu `ownerCompleted` permet de reconnaître une écriture réussie suivie
d’une relecture refusée. La configuration conserve un aperçu en mémoire par
owner, lié à la session et au run. Une nouvelle demande ou un redémarrage
exige un nouvel aperçu.

### Ouverture et fermeture de session

`nimagent/runtime/hooks` accepte des utilités et des outils sur quatre événements.

| Événement | Déclenchement |
|---|---|
| `sessionStart` | Première ouverture d’une session neuve. |
| `sessionResume` | Réouverture après fermeture confirmée, ou ouverture d’un historique antérieur à ces hooks. |
| `sessionRecover` | Le journal contient une ouverture ou une fermeture commencée sans marque de fin. |
| `sessionEnd` | Fermeture demandée par l’hôte, pendant que le stockage est encore accessible. |

```nim
agent.attachUtility(sessionRecover, proc(event: HookInput) =
  echo event.previousOpeningId, " / actions à vérifier : ", event.indeterminateActions)
discard await agent.beginSession()
try:
  discard await agent.runResult("Première demande")
  discard await agent.runResult("Demande suivante")
finally:
  discard await agent.endSession()
```

Le premier tour ou la première tâche peut ouvrir la session automatiquement.
Une tâche vérifie ses actions indéterminées avant cette ouverture implicite.
Le terminal interactif la garde ouverte entre les tours et la ferme à la sortie
ou à la fin de l’entrée. Un hôte embarqué choisit le moment de la fermeture,
puis libère son stockage. Les listes de hooks sont vides par défaut.

Avec le stockage fichier, le marqueur d’ouverture précède les callbacks et le
marqueur de fermeture suit leur réussite. Une interruption pendant un outil de
fin laisse son action dans le journal avec son dernier état connu. À la prochaine
ouverture, l’hôte peut examiner cet état depuis `sessionRecover`. Une fermeture
incomplète peut aussi provenir d’une exception ou d’une fermeture omise par
l’hôte. En mémoire seule, l’observation s’arrête avec le processus.

## Disponibilité et preuves

« Public » signifie exporté par la façade ou un namespace importable du paquet,
pas simplement présent dans un fichier source. « Installé » indique exactement
la portée du test, distincte des tests source. Les commandes de référence sont
les tâches Nimble, sans appel distant à un modèle.

| Capacité | Implémenté | Accès public / imports nécessaires | Documenté | Test depuis paquet installé |
|---|---|---|---|---|
| Agent, outils sync/async, résultat typé | oui, `Agent`, `llmTool`, `ToolRegistry`, `dispatchToolCall`, `RunResult` | `import nimagent` | `sdk_simple_api.md`, `tools.md` | oui : sdk_acceptance, sdk_async_acceptance, sdk_cli_acceptance |
| Édition et comparaison A2 | un seul workEdit, remplacement exact, patch Git et Hashline | `nimagent/tools/work_tools`, essais isolés via `nimagent/lab/comparison` | [contrat et exemples](work_tools.fr.md#choisir-et-changer-le-format-dédition) | recette Docker `bash scripts/qa/a2_ci.sh` |
| Outils de travail composables F1 | oui : lecture/recherche bornées, édition CAS, commande structurée, captures séparées et artefacts | `nimagent` + `nimagent/tools/work_tools` ; aucun import interne | [work_tools.md](work_tools.fr.md) | oui : wave1_acceptance offline/standard, processus réels locaux, refus périmé, timeout et artefacts après reprise; V3-R1 recherche littérale sans maxResults modèle; retour `examinedPaths` après recherche |
| Découverte locale (Linux) | Inventaire de chemins et symboles multi-langages (registre d’adaptateurs) avec révision, plage et couverture. Recherche gouvernée par `discover` et `readFile` à chaque requête. | `nimagent/discovery` et `nimagent/workspace/scopes`. `installDiscovery` enregistre `searchDiscovery` et renvoie le hook pour `TaskExecutionOptions(prepare: ...)`. Défaut: `defaultLanguageRegistry()` (Nim + filtres ligne Python/TS/JS/Go/Rust). | Chemin exact, glob POSIX par segment, regex POSIX étendue ou nom qualifié. Les modes `contentLiteral` et `contentRegex` cherchent ligne par ligne dans le texte UTF-8 autorisé, avec un filtre facultatif `pathGlob`. Les aperçus sont bornés et la plage épinglable identifie la ligne entière. Nim: déclarations explicites en colonne 1 (`nim-routine-docs-v2`). Autres langues: filtrage borné de lignes (defs/imports/appels locaux). | [Consommateur hors ligne](../tests/consumers/discovery/scoped_search.nim) ; registre: [test_language_registry](../tests/test_language_registry.nim) ; [récépissé C1](qa/language_registry.md) |
| Recherche hybride de passages (Linux) | Classements lexical et vectoriel indépendants sur les mêmes déclarations autorisées, fusion RRF, révocation et contrôle de révision avant restitution. | `nimagent/retrieval` · `newPassageRetriever`, `prepareEmbeddings` (facultatif), `installRetrieval`. Le profil hors ligne offre la recherche lexicale. Avec `admitPassages = true`, les résultats d’outil gardent les références et l’assembleur relit les plages avant chaque inférence. `maxAdmissionTokens` borne leur place. | L’outil `searchRelevantPassages` renvoie les plages, les rangs par voie, le mode effectif et la couverture. | [Consommateur et reproduction des embeddings](../tests/consumers/retrieval/README.md) |
| Contexte générique F2 | oui : `putContextSource`, `contextRequest`, `prepareContext`, `useContext`, `localCalibratedContextRequest` sur le store/assembleur commun | `nimagent` pour agent et helpers ; `nimagent/context` seul pour préparation sans runtime | [targeted_context_recipe.md](targeted_context_recipe.md) | oui : wave1_acceptance, preuve tardive, révisions/snapshots, budgets et schémas ; suites source complémentaires ; contexte local calibré déterministe |
| Composition de dépôt (C3) | oui : recette intégrateur (scopes → index C1 → pins → `prepareContext` / manifeste) ; aucun binaire ni agent | documentation seule ; APIs existantes `discovery` + assembleur | [repo_composition_recipe.md](repo_composition_recipe.fr.md), [qa/repo_composition.md](qa/repo_composition.md) | exécution consignée sur fixtures `language_registry` (pas de test nouveau) |
| Mission de code + oracle relancé (F4) | oui : recette intégrateur (mandat / familles d’édition → C3 → D2 → D1 opt-in → édition → `prepareCandidate` → `verifyCandidate` oracle après dernière édition → `publishCandidate` → `GoalVerifier` → `gaVerifiedSuccess`) ; aucun binaire ni agent produit | documentation seule ; APIs existantes `work_tools` + `candidate` + objectifs | [coder_mission_recipe.md](coder_mission_recipe.fr.md), [qa/coder_mission_recipe.md](qa/coder_mission_recipe.md) | fixture jetable hors ligne + vrai oracle `nim c` consigné (pas de test SDK nouveau) |
| Estimation de tokens (C2) | oui : contrat `TokenEstimator` (chaîne + message), défaut `content-class-v2` sur-conservatif (E4), injection externe opt-in ; budget/compaction branchés | `nimagent` (via `compaction` / `LLMProvider.tokenEstimator`) ; module `nimagent/utils/token_estimator` | [qa/token_estimator.md](qa/token_estimator.md), [qa/estimator_calibration.md](qa/estimator_calibration.md), recette contexte | `test_token_estimator` ; `countTokens` dans `test_providers` |
| Calibration estimateur (E4) | oui : écart estimation↔usage sur `jekInferenceCompleted` quand l’usage est rapporté ; bornes ajustées une fois depuis D3 (`content-class-v2`) ; pas de boucle auto | journal d’exécution (attributs scalaires) ; défaut via `TokenEstimator` | [qa/estimator_calibration.md](qa/estimator_calibration.md), [qa/d3_campaign_report.json](qa/d3_campaign_report.json) | aucun test nouveau (écart dans le récépissé) |
| Procédures courtes F3 | API existante suffisante : conditions, étapes déterministes/modèle, checkpoints et réconciliation | `nimagent` | [procedure_recipe.md](procedure_recipe.fr.md) | oui : exemple et 5 contrats offline/standard, arrêt de processus réel ; décisions modèle simulées |
| Fichiers : liste, lecture, écriture, recherche | oui, `core/workspace` + adaptateurs `tools/builtin/workspace_tools` | `nimagent`, profils standard/cli avec builtins ; import spécialisé `nimagent/tools/builtin/workspace_tools` si voulu hors de la sélection de façade | `tools.md`, manuel QA | compilation de façade mesurée ; comportements par suites source `test_builtin_tools`, `test_core_and_cli` |
| Lecture code, recherche dans mandat, patch | oui : `workRead`, `workSearch`, `workEdit`, vérification de patch et réconciliation | `nimagent/tools/work_tools` et `nimagent/workspace/patch_guard` | manuel QA, exemples Code Zero | imports/types : sdk_capabilities_acceptance ; missions et protections testées depuis source |
| Commandes/processus | oui, `executeApprovedCommand`, `runSubprocessArgv`, environnement épuré, timeout/groupe de processus | `nimagent/workspace/runner` ; pas d’outil shell général implicite | manuel Code Zero, commentaires runner | namespace compilé ; exécution, timeout, verrou : suites source Code Zero |
| Contexte et pagination | oui, `ContextFragmentStore`, `AutonomousContextStore`, `assembleDecisionContext`, manifeste et `registerContextPaginationTool` | `nimagent` ; pagination à enregistrer là où requise | `context_selection.md` | fragments autorisés/refusés : sdk_capabilities_acceptance ; pagination/assemblage : suites source |
| Passages ciblés | oui, `selectionPolicy`, `selectBestPassage` | politique via `nimagent` ; fonction spécialisée : `nimagent/context/passages` | `context_selection.md` | sélection : sdk_capabilities_acceptance ; chevauchements/troncature : test_context_selection_deep |
| Relations observées | oui, registre borné, scope/subject/révision à chaque saut | paramètres de `DecisionContextRequest` via façade ; helpers : `nimagent/context/relations` | `context_selection.md` | persistance/relecture : sdk_capabilities_acceptance ; traversée : test_context_relations |
| Artefacts, sources, preuves | oui, artefacts de stockage, `EvidenceLedger`, révisions, dépendances, contradictions | `nimagent` | `context_selection.md`, manuel | budget/diagnostic par sdk_convergence_acceptance ; ledger/citations : suites source |
| Mémoire durable éditable M | oui : fiches sur FileStorageBackend/fragments/ledger, CAS, portées explicites, retrait et invalidation ciblée | `nimagent/memory` seul ; avec agent : `nimagent` + ce namespace | [editable_memory.md](editable_memory.md) | oui : wave2_acceptance, cinq contrats source dans chaque profil et consommateur indépendant, autre processus/deux écrivains réels |
| Candidats mémoire / porte / commit (DEM-5) | oui : proposition, motif, portée, révision, décision ; commit = écriture réelle (editable / personal / history) ; pas d’id fabriqué ; prospective (échéance/annulation) ; protocole hub sans HTTP | `nimagent/memory` | [memory_candidates.md](memory_candidates.md), [contrat](contracts/memory_candidates.md) | `test_memory_commit_adapter`, `test_personal_memory_store`, `test_prospective_memory`, `test_memory_store_gaps` |
| Jobs de fond (DEM-5) | oui : enqueue, isolation session, persistance, running→interrupted, reprise explicite, approbation one-shot ; plan/loop origine exclus (remplacés Goal/checkpoints) | `nimagent/jobs` | [background_jobs.md](background_jobs.md), [contrat](contracts/background_jobs.md) | `test_background_job_resume_after_restart`, `test_background_jobs_session` |
| Mémoire/session éditable | oui, `setGoal`, `setFact`, contraintes/décisions/questions, `resolveOpenQuestion`, `MemoryHistory.replaceMessages`, historique et résumés | `nimagent` ; toutes mutations ne sont pas exposées comme outils au modèle | getting_started, cette carte ; futur exemple utilisateur à simplifier | faits persistés/repris et questions résolues : sdk_capabilities_acceptance ; budgets : sdk_convergence_acceptance |
| Cartes d’expérience | oui, stockage par fragments, droits, applicabilité live et handoff borné | édition et sérialisation via `nimagent/context/experience` | `context_selection.md` | sérialisation carte : sdk_capabilities_acceptance ; mandats/revalidation/handoff : test_code_zero_experience_cards |
| Méthodes/planification | oui, `Procedure`, étapes dépendantes, `TaskState`, `DeterministicPolicy`, `LLMProcedurePolicy`, `HybridFallbackPolicy` et reprise | `nimagent` ; pas de second planner nécessaire | manuel, commentaires procedure, exemples déterministes | vraie procédure locale installée : sdk_profile_acceptance ; reprise/politiques : suites source |
| Objectifs durables A1 | oui : `startGoal` / `advanceGoal` / `GoalAttainment`, stratégie révisable, reprise session | `nimagent` ; pas de GoalStore obligatoire | [autonomy_goals.md](autonomy_goals.fr.md) | suites source `test_autonomy_goals` ; CI externe `scripts/qa/ci_external.sh` |
| Outils de mission côté modèle (D1) | oui : `installMissionModelTools` enregistre `recordContradiction` / `reviseStrategy` / `supplyGoalInformation` ; activation par `GoalStartOptions.enableModelMissionTools` (défaut false) ; mêmes bornes que les API hôte | `import nimagent` ; jamais actifs par défaut | [autonomy_goals.md](autonomy_goals.fr.md), [qa/mission_model_tools.md](qa/mission_model_tools.md) | `test_mission_model_tools` (3 dispatch + 1 rejet hors opt-in) |
| Briefing de mission (D2) | oui : `MissionBriefing` borné (requested immuable, stratégie ≤ 8, contraintes, budget, apports `host_information`) reconstruit depuis `_nimagent.goals` ; taille via `TokenEstimator` | `import nimagent` ; pas de nouvelle persistance | [autonomy_goals.md](autonomy_goals.fr.md), [qa/mission_briefing.md](qa/mission_briefing.md) | `test_mission_briefing` (1 reconstruction fixture) |
| Qualification hors ligne (D3) | oui : fixtures + boucle scriptée ; campagne réelle sous enveloppe (`gpt-4o-mini`, 7 requêtes, ≈0.00048 EUR) consignées | `import nimagent` ; pas de bump de version | [qa/offline_qualification.md](qa/offline_qualification.md), [qa/d3_campaign_report.json](qa/d3_campaign_report.json) | `test_d3_offline_qualification` (3 assertions hors ligne) ; campagne réelle hors suite CI |
| Ordonnanceur durable (0.4.0) | oui : `defineSchedule` / `runScheduled`, bails POSIX `O_EXCL`, libération avec vérification d’identité (T3), enveloppe de mission, horloge injectable ; hors POSIX → refus explicite (`NimAgentCapSchedulerLeases`) ; pas de boucle résidente ni second journal | `nimagent/scheduler` seul (jamais la façade) | [durable_scheduler.md](durable_scheduler.fr.md), [contrat](contracts/durable_scheduler.fr.md), [qa/leases_toctou_posix.md](qa/leases_toctou_posix.md) | suite source `test_durable_scheduler` (+ rejet propriétaire étranger) ; exemple `example_durable_scheduler` |
| Reprise emblématique sans rejeu (F9) | oui : composition objectifs + politique bornée + approbation corrélée + ordonnanceur/baux + horloge injectable + fournisseur scripté + candidats ; crash après démarrage d’effet avant résultat → redémarrage → absence de rejeu → réconciliation par preuve indépendante → reprise → `gaVerifiedSuccess` → publication artefacts/journal/coût déclaré ; second échec deadline | primitives existantes seulement (pas de nouveau runtime) | [qa/emblematic_resume_proof.md](qa/emblematic_resume_proof.md) | `test_emblematic_resume` (2 vecteurs hors ligne) |
| Enveloppe de coûts ordonnanceur (E2) | oui : `costPerExecution` + `costCeiling` obligatoire ; dépassement → `seDone` / `cost_ceiling_exceeded` sans relance silencieuse | `nimagent/scheduler` seul (jamais la façade) | [durable_scheduler.md](durable_scheduler.fr.md), [qa/scheduler_cost_envelope.md](qa/scheduler_cost_envelope.md) | `test_scheduler_cost_envelope` (1 arrêt au plafond stubbé) |
| Compaction orientée code (E3) | oui : conserve chemins / signatures / citations ; résume la prose ; seuils via `TokenEstimator` (C2) ; ancrages réinjectés si le résumé les omet | `import nimagent` (`context/compaction`) | [qa/code_oriented_compaction.md](qa/code_oriented_compaction.md) | `test_code_oriented_compaction` (1 fixture code, références conservées) |
| Projection d’états planifiés (D4) | oui : `projectSchedules` / `renderScheduleProjection` depuis `_nimagent.schedules` + baux existants (missions, états, baux, âge, prochaine échéance) ; horloge injectable obligatoire ; texte stable / diffable ; pas de second journal | `nimagent/scheduler` seul (jamais la façade) | [durable_scheduler.md](durable_scheduler.fr.md), [qa/schedule_projection.md](qa/schedule_projection.md) | `test_schedule_projection` (1 projection sur fixture de baux) |
| Mise en page cache-aware (E1) | oui : préfixe invariant système + briefing D2 + `toolsSchema` ; conversation et preuves en suffixe mutable ; `missionBriefing` sur `DecisionContextRequest` | `import nimagent` (assembleur existant) | [qa/cache_aware_prompt_layout.md](qa/cache_aware_prompt_layout.md), [repo_composition_recipe.md](repo_composition_recipe.fr.md) | `test_cache_aware_prompt_layout` (1 ordre sur deux tours) |
| Journal/décisions/hooks | oui, journal par exécution, exports de diagnostic projetés, traces, `RuntimeHooks` | `nimagent` ; SQL opt-in `nimagent/runtime/journal_sql` | `runtime_hooks.md`, manuel | diagnostics : sdk_convergence_acceptance ; SQLite/reprise : test_sql_resume_and_capture |
| Composition runtime (org / transmission / résultat / observation) | oui : `executionMode`, `onChunk` sans remplacer l’org, `observe`, `resolveRunDimensions`, réservation SSE+JSON | `import nimagent` | [runtime_composition.md](runtime_composition.fr.md), [matrice](qa/runtime_composition_matrix.md) | suite `test_runtime_composition` ; consommateurs `tests/consumers/runtime_composition/` |
| Corpus, citations et fraîcheur | découverte bornée et vérification indépendante, reprises composées dans l’exemple ; composition courte opt-in | `nimagent/context/corpus` ; opt-in `nimagent/context/citation_compose` | manuel, `context_selection.md`, [qa/citation_short_form.md](qa/citation_short_form.md), deep_cli | example_corpus_inquiry installé, test_corpus_evidence, test_citation_short_form et tests de reprise de l’application |
| Instantané citable (F6) | oui : enregistre un corps URL/chemin déjà acquis dans le magasin de fragments existant avec provenance, horloge d’acquisition injectée, révision calculée, bornes du passage cité ; vérifie à révision fraîche / refuse après changement de source | opt-in `nimagent/context/citable_snapshot` (jamais la façade) | [contrat](contracts/citable_snapshot.md), [qa/citable_snapshot.md](qa/citable_snapshot.md), `context_selection.md` | `test_citable_snapshot` (1 acquisition stubée + refus après changement) |
| Ingestion documentaire (F7) | oui : extracteur texte remplaçable (sans OCR) ; admission locale bornée via découverte corpus existante + `observeMemorySource` ; catalogue extrait à l’admission ; sync modification→revalidation / suppression→retrait ; artefact de notices dédié | opt-in `nimagent/context/documentary_ingestion` (jamais la façade) | [contrat](contracts/documentary_ingestion.md), [qa/documentary_ingestion.md](qa/documentary_ingestion.md), `context_selection.md` | `test_documentary_ingestion` (4 : admission / modification / suppression / extracteur injecté) |
| Contexte SQLite/FTS5 | oui, adaptateur sur le même contrat de fragments et les mêmes artefacts | `nimagent/context/sql_store`, jamais dans la façade par défaut | commentaires du module, manuel | import vérifié depuis paquet installé ; comportements source : test_context_storage_profiles |
| CLI | oui, arguments, confirmation terminal, code de sortie, sélection fournisseur/modèle | `nimagent` + `-d:withCli` / `-d:nimagentProfile=cli` | [contrôle du binaire](compiled_control.fr.md) | oui, PTY et sorties/processus : sdk_cli_acceptance et sdk_convergence_acceptance |
| Banc de comparaison | oui, comparaisons génériques sous `nimagent/lab`, scénarios applicatifs dans les exemples | imports spécialisés décrits dans le rapport de récupération | `context_selection.md`, rapport | hors façade ; suite source et exemples exécutables, pas de revendication de campagne modèle |
| MCP local X | oui : protocole 2025-06-18, stdio borné, négociation/list/call/close, statut inconnu préservé | `nimagent` + `nimagent/mcp`, jamais chargé par la façade | [mcp_local.md](mcp_local.fr.md), [contrat](contracts/mcp.md) | oui : sept contrats regroupés offline/standard et interop serveur officiel filesystem2025.8.21/Node22.21.1 |
| Délégation bornée D | Constructeur `newSubagent`, modèle de l’hôte ou secondaire, question par API ou outil, retour UTF-8 borné. Un niveau, sessions distinctes, lecture locale, quotas durables et reprise conservatrice | `nimagent` + `nimagent/delegation` ; handoff spécialisé reste dans `nimagent/context/experience` | [bounded_delegation.md](bounded_delegation.md), [contrat](contracts/delegation.md) | oui : six contrats dans chaque profil, vrais crashs, délais/demande vs arrêt après drain, parent/enfants sous mêmes plafonds |
| Workers documentaires A.1 | Deux mini-exécutables texte/Markdown (outline/stats), protocole NDJSON stdin/stdout borné, diagnostics stderr séparés, annulation demandée ≠ arrêt confirmé, résultat corrélé à l’enfant | `nimagent/docworkers` seul ; pas de pandoc ; distinct de `echo_tool` et de `nimagent/delegation` | [docworkers.md](docworkers.md), [contrat](contracts/docworkers.md) | oui : `tests/test_docworkers.nim` compile les deux binaires, interrompt l’un, conserve le texte de l’autre |
| Routeur fournisseurs | oui : `RouterLLMProvider`, `addRole`, `getTargetProvider`, sélection explicite par rôle, repli avec attribution des deux tentatives, pas de repli après premier chunk | `nimagent/providers/router` (hors façade) | [provider_setup.md](provider_setup.md), exemple `example_provider_router` | suites source `test_provider_router` |
| Extraction appels d’outils texte | oui : fences JSON / tags Cogito → `ToolCall` purs ; citation narrative reste texte ; args via `normalization` | `nimagent/providers/tool_call_adapter` | commentaires module | `test_provider_tool_call_adapter` |
| Aptitude modèle (pré-vol) | oui : fail-fast 0 token (`toolCalling`, fenêtre contexte, jobs non supervisés) ; erreur typée `ModelSuitabilityError` | `nimagent/adaptation/suitability` via `selection` | commentaires module | assertions `accept_behavior_switch` |
| Rapport d’architecture | oui : résumé déterministe budgeté depuis l’index discovery (pas de parcours disque redondant) | `nimagent/discovery` → `arch_report` | [contrat mission_trace](contracts/mission_trace.fr.md) n/a ; guidance via `project_guidance` | `tests/consumers/discovery/scoped_search` |
| Config packs skills/prompts/profiles | oui : trois racines distinctes, sans boucle autonome | `nimagent/skills/config_packs` (hors façade) | [optional_tools.md](optional_tools.fr.md) | `test_optional_config_packs` |
| Mission trace hors ligne | oui : redaction, compare (absent ≠ faux), replay/validateur journal ; format inconnu → non vérifié | `nimagent/mission_trace` (hors façade) | [mission_trace.md](mission_trace.fr.md), [contrat](contracts/mission_trace.fr.md) | `test_mission_trace_*`, `test_trace_export_redaction` |
| Outils optionnels A.5/A.10 (**gelés**) | oui : lecture MD/texte, OCR/voix séparés (runners injectables), Gmail ops + bridge hôte, Obsidian vault autorisé, missions via Goal, configs skills/prompts/profiles distinctes ; pandoc/SQL/gmail Google API suspendus ; web_search scrape / browser / AutonomyEngine / MCP agent-spawned exclus. Futures intégrations via MCP client ou paquet externe | `nimagent/optional_tools` + `nimagent/skills/config_packs` (hors façade) | [optional_tools.md](optional_tools.fr.md), [contrat](contracts/optional_tools.fr.md) | `test_optional_*` ; exemple `example_optional_tools` |

## Mesures et recette de la première vague

La [recette consommateur](qa/wave1_consumer.md) et son
[relevé machine](qa/wave1_consumer_evidence.json) qualifient sept programmes dans
chacun des profils offline et standard, après installation et déplacement de la
source. Le premier agent conserve neuf lignes et un import SDK. La composition
outils/contexte/procédure utilise deux imports : `nimagent`, `nimagent/tools/work_tools`.

| Parcours | Imports SDK explicites | Modules SDK transitifs offline / standard |
|---|---|---|
| Agent et contexte lié | `nimagent` | 37 / 56 (base avant vague : 35 / 54) |
| Outils ou composition complète (ancien import mesuré) | `nimagent`, `nimagent/worktools` | 44 / 63 |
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

## Mesures et recette de la deuxième vague

La [recette M/X/D](qa/wave2_consumer.md) et son
[relevé installé](qa/wave2_consumer_evidence.json) exécutent vingt programmes
(10 × offline/standard), avec serveur MCP indépendant explicitement fourni.
L’arbre source qualifié correspond au candidat d’intégration ; les contrôles
communs finaux et leur CI sont consignés dans #10 et le reçu de livraison.

| Parcours | Imports publics SDK | Modules SDK offline / standard |
|---|---|---|
| Premier agent, neuf lignes | `nimagent` | 37 / 56 |
| Mémoire CRUD seule | `nimagent/memory` | 26 / 26 |
| Mémoire avec agent | `nimagent`, `nimagent/memory` | 39 / 58 |
| MCP avec agent | `nimagent`, `nimagent/mcp` | 40 / 59 |
| Délégation avec agent | `nimagent`, `nimagent/delegation` | 39 / 58 |
| Composition M/X/D | façade et les trois namespaces | 44 / 63 |

La façade ne charge aucune de ces extensions. Mémoire seule : pas d’Agent/runtime,
fournisseur concret, vectoriel ou SQL. Comme le contexte pur, elle conserve la
compatibilité HTTP stdlib historique en standard ; offline l’exclut. Les parcours
standard via la façade conservent ses fournisseurs et son vectoriel préexistants.
Aucun paquet Nim tiers obligatoire ajouté. Les nombres sont des modules analysés,
pas un poids binaire ou une promesse de temps d’exécution.

M requiert un répertoire durable et les verrous du backend existant ; ses grants
session/mission/projet sont une autorité hôte explicite. D réserve avant lancement
les plafonds finis d’inférences, POST et démarrages d’outils du parent et des enfants.
Aucune réservation inconnue n’est libérée. Ce n’est pas un plafond monétaire ou
un tokenizer global exact. Les outils restent locaux en lecture seule ;
`secCognitif` est refusé dans cette première version. Une annulation ferme les
gardes avant nouvel effet ; l’arrêt n’est confirmé qu’après fin des Futures.
`awaitStopped` peut attendre un callback hôte qui ignore son délai.

Le client MCP compile sans Node et n’ajoute aucune dépendance Nim ; un serveur
stdio nécessite son propre exécutable. Les fixtures demandent Python 3.
L’interop indépendante qualifiée utilise Node22.21.1, filesystem2025.8.21,
SDK1.17.0 et Zod3.25.76, verrouillés dans une recette npm de développement.
La CI installe explicitement ce serveur hors checkout et active ses tests ;
le runner par défaut ne fait aucune installation npm implicite. Aucun transport
HTTP, sampling, roots ou elicitation n’est implémenté dans ce client minimal.
Les décisions sont simulées, les processus/fichiers/reprises réellement observés.
Voir [le rapport de vague 2](qa/wave2_delivery.md) pour garanties et limites.

## Parcours d’usage de la troisième vague

Les [exemples du guide](getting_started.md#compose-working-tools-memory-mcp-and-a-bounded-reader)
assemblent les API précédentes, sans nouveau runtime ni export global.
`example_usage_repair.nim` emploie deux imports (`nimagent`, `nimagent/tools/work_tools`) ;
`example_usage_revision.nim` en emploie quatre (façade, mémoire, MCP et délégation).
Le premier agent reste neuf lignes et un import. Le [reçu consommateur](qa/wave3_consumer.md)
distingue compilation des branches Ollama et exécution des fournisseurs simulés,
après installation isolée et déplacement de la source. Les vrais effets locaux
(diff, vérification extérieure, MCP, mémoire et processus) y sont observés.

Mesure de cette vague, modules analysés offline/standard : façade37/56,
réparation45/64, révision44/63. Il ne s’agit ni de poids binaire ni de latence modèle.
La réparation ne charge pas les extensions mémoire éditable/MCP/délégation ;
aucun parcours ne charge SQL, Deep, lab ou application Code Zero. Les dépendances
opérationnelles sont Nim2.4/C, Git/Python pour les exemples, et les poids/serveur
Ollama locaux déjà installés pour leurs branches réelles. Aucun paquet Nim tiers
obligatoire ajouté ; aucun téléchargement implicite de modèle.

La [qualification réelle](qa/wave3_delivery.md) publie séparément les tentatives,
leurs SHA, vérifications et limites. Une recette fixture réussie ou un résultat
`rsCompleted` n’établit pas un diagnostic correct. L’annulation reste coopérative,
la délégation en lecture, les plafonds en opérations, la qualification Linux/stdio.
Ni pilote humain ni qualité générale de raisonnement n’est déduite de ces essais.

## Plateformes (compile-time)

Point unique : `nimagent/utils/platform.nim` (constantes `NimAgentPlatform*` et
capacités `NimAgentCap*`). Les modules concernés testent ces capacités au lieu de
`defined(linux|posix|…)` dispersés. CI `compile-platforms` : façade offline +
sous-ensemble portable sur Ubuntu, Windows et macOS. Les suites POSIX complètes
(sudo, transport web, confinement, MCP stdio, docworkers) restent qualifiées sur
Linux seulement. JS hors matrice CI. Détail : [qa/platform_matrix.md](qa/platform_matrix.md).

## Dépendances réellement observées

Package : **Nim >= 2.4.0, aucune dépendance Nim tierce obligatoire**.
Le dispatcher standard est pris en charge. Le backend Chronos 4.4.1 est exclu à la compilation en raison des contrats d’effets de ses callbacks. JSONy conserve son activation explicite par `-d:useJsony`.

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

Le module `nimagent/runtime/provider_usage` respecte `NimAgentWithUsageCosts` : les
profils offline/openai qui retirent le champ fournisseur compilent le namespace
spécialisé et n’attachent aucun émetteur, sans créer de queue. La recette capacités
installe et exécute ce cas ainsi que le rattachement actif sous standard.

Le [contrat de télémétrie](qa/manuel_utilisateur_provisoire.md) décrit le réglage de projection Q/R par émetteur et la reprise des lots persistés.

## Suivi V3-R1

Le [diagnostic V3-R1](qa/v3r1_delivery.md) explique les deux échecs initiaux de
réparation, le correctif ciblé du schéma de recherche et le résultat réservé
60→45 de reprise mémoire. La recette mémoire déterministe passe sur le paquet
`279034873c1db34783740b1d22574f876cbbe707`; l’unique POST mémoire réel s’est
arrêté avant toute mutation parce que le modèle a cité un label documentaire
erroné. Aucun taux de réussite de raisonnement ne mélange des révisions de
paquet.

La politique optionnelle de sélection et de feedback est accessible depuis
`nimagent/adaptation/behavior`. Le pont vers l'éditeur est un import distinct.
[Contrat, reprise et exemple consommateur](adaptation.md)

Optional corrective behavior, offline protocol qualification, domain-neutral lookup and guarded goal revision are documented in [the adaptation contract](adaptation.md).

La composition de la présentation, la normalisation des appels structurés et
les préréglages B2 sont des imports optionnels. Le contrat, les limites de
réparation et un exemple installé figurent dans [Composition et messages](composition.fr.md).

Le consommateur installé exécute une édition vérifiée puis rouvre le stockage
dans un second processus avec Patch et Hashline. Le correctif B3 est qualifié
sur `13111f8` au-dessus de B2. [Consommateur exécuté](../tests/accept_composed_editor.nim) · [Qualification](qa/composition-fidelity-ci.json) · [Intégration de la pile](qa/b2_b3_integration.md)
