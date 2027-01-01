# Catalogue des modules de composition d'agents

> Référence développeur · 4 décembre 2026  
> Source : [main @ `c8d8b77f`](https://github.com/ThomasValbret/NimAgentLibrary/commit/c8d8b77fdd780eebfc0602bf0c2736f2fc9257ba) · version publiée de comparaison : [v0.5.1](https://github.com/ThomasValbret/NimAgentLibrary/tree/v0.5.1).

**Catalogue descriptif des modules de composition**, regroupés par répertoire. Ce document répond à « de quelles briques puis-je composer mon agent ? ». Pour l'installation et les recettes, voir [Getting started](getting_started.md) et [Assistant recipes](assistant_recipes.md). Pour les preuves de qualification, voir [SDK capabilities](sdk_capabilities.fr.md) et [DevOps](DEVOPS.md).

## Entrées de développement

Le [manuel](guides/sdk.fr.md) décrit les ajouts postérieurs au relevé ci-dessous. `applicationConfig` et `baseConfig` sont définis dans [core/config](../src/nimagent/core/config.nim). [workspace/modules](../src/nimagent/workspace/modules.nim) fournit `projectSearchModule` et `projectEditModule`, également accessibles via `nimagent/recipes`. [nimagent/testing](../src/nimagent/testing.nim) fournit le fournisseur simulé sur import explicite.

## Comment lire les tableaux

- **Façade** : réexporté directement ou transitivement par l'API principale. **Profil** : disponible suivant les options de compilation. **Opt-in** : import et/ou composition explicite (pas nécessairement absent de tous les réexports). **Gelé** : intégration historique optionnelle, à ne pas étendre.
- **Lien LLM** : *Inférence* = dialogue avec un fournisseur (éventuellement optionnel) ; *Outil* = capacité de tool calling ou de dispatch exposable ; *Contexte* = données destinées à l'inférence ; *Pilotage* = configuration/coordination de ces mécanismes ; *Déterministe* = opération sans inférence requise. Plusieurs rôles peuvent coexister. « Déterministe » ne signifie pas exempt de dépendances externes, et « Outil » n'accorde aucun droit implicite.
- **Édition** : `0.5.1` = fichier identique au tag ; `main modifié` = présent au tag mais modifié depuis ; `main nouveau` = absent du tag. Ce sont des comparaisons de blobs Git, pas des labels de stabilité, de qualification ou de disponibilité sur toutes les plateformes.
- Une brique intégrée n'est pas forcément active par défaut. Les outils doivent être enregistrés, les droits attribués, les fournisseurs configurés et les sources admises par l'hôte.

### Périmètre et travaux en cours

L'arborescence Git contient 220 fichiers Nim sous `src/`. [Inventaire complet et comparaison au tag](reference/module-index.md). Le catalogue retient les briques publiques ou configurables participant à la construction, au contexte, aux effets, à l'exécution ou au contrôle d'un agent, y compris façades et contrats de composition. 28 fichiers de plomberie (implémentations privées, transports auxiliaires, compatibilité, version, rendu TTY, bancs d'essai et autres fonctions non sélectionnables) sont exclus. Les tests, exemples et exécutables hors SDK sont également hors périmètre.

À la date et au SHA indiqués, aucune PR ouverte n'a été trouvée. Les recettes assistant/projet/codeur/frontière de la PR #110, la recherche web, l'OCR et le contrôleur d'autonomie sont déjà intégrés à main : ils ne sont donc pas étiquetés « en travail » comme des modules non fusionnés. Les branches anciennes de documentation/audit ou les branches déjà fusionnées ne constituent pas une seconde version active du catalogue. Ce constat ne couvre pas d'éventuels travaux locaux non poussés.

**En travail / à compléter** (sur la base du plan publié, pas des modules fictifs) : les capacités natives de raisonnement et de continuation de fournisseurs frontières (`providers/openai_compatible`, `providers/anthropic`, `providers/gemini`), la qualification des capacités (`adaptation/profiles`, `adaptation/protocol`) et l'enrichissement des recettes (`agent`, `recipes`). Voir [plan de travail](qa/assistant_recipes_frontier_plan.md). Les lignes de ces modules décrivent ce qui est déjà présent ; les extensions envisagées restent distinctes.

## Modules, par répertoire

### `src` (1)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`nimagent.nim`](../src/nimagent.nim) | Façade | 0.5.1 | Pilotage | Façade principale : expose constructeurs, types, outils et contexte selon le profil de compilation. |

### `src/nimagent` (14)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`agent.nim`](../src/nimagent/agent.nim) | Façade | main modifié | Pilotage | Assemble registre, session, journal et fournisseur. Constructeurs historiques, explicites et recettes assistant/offline/frontière avec budgets. **Extension prévue.** |
| [`context.nim`](../src/nimagent/context.nim) | Opt-in | 0.5.1 | Contexte | Façade légère des fragments, budgets, preuves et assemblage, utilisable sans charger le runtime. |
| [`delegation.nim`](../src/nimagent/delegation.nim) | Opt-in | 0.5.1 | Inférence | Façade de délégation bornée et sous-agents, réutilise sessions et quotas existants. |
| [`discovery.nim`](../src/nimagent/discovery.nim) | Opt-in | main modifié | Outil | Installe searchDiscovery et la préparation bornée, rafraîchissement configurable après mutation sous autorité du workspace. |
| [`docworkers.nim`](../src/nimagent/docworkers.nim) | Opt-in | 0.5.1 | Déterministe | Façade des mini-exécutables documentaires, protocole local borné sans inférence. |
| [`jobs.nim`](../src/nimagent/jobs.nim) | Opt-in | 0.5.1 | Déterministe | Façade des jobs différés, permissions, persistance et approbations, sans démarrage implicite d'un service de fond. |
| [`mcp.nim`](../src/nimagent/mcp.nim) | Opt-in | 0.5.1 | Outil | Façade du client MCP local, intégration des outils découverts sous contrôle de l'hôte. |
| [`memory.nim`](../src/nimagent/memory.nim) | Opt-in | 0.5.1 | Contexte | Façade de mémoire éditable, candidats, gate, préférences et intentions, sans mémoire globale automatique. |
| [`messages.nim`](../src/nimagent/messages.nim) | Façade | 0.5.1 | Pilotage | Types des messages, rôles, appels d'outils et usages, contrat des échanges runtime/fournisseurs. |
| [`mission_trace.nim`](../src/nimagent/mission_trace.nim) | Opt-in | 0.5.1 | Déterministe | Façade d'export, comparaison et validation hors ligne des traces, sans réexécution des actions. |
| [`optional_tools.nim`](../src/nimagent/optional_tools.nim) | Gelé | 0.5.1 | Outil | Façade historique gelée des outils externes, import explicite distinct du noyau. |
| [`recipes.nim`](../src/nimagent/recipes.nim) | Opt-in | main nouveau | Pilotage | Modules de configuration Linux : découverte/recherche en lecture seule et mandat d’édition Git distinct. Aucun constructeur par rôle. **Extension prévue.** |
| [`retrieval.nim`](../src/nimagent/retrieval.nim) | Opt-in | 0.5.1 | Contexte / Outil | Enregistre searchRelevantPassages et l'admission optionnelle des passages ; références compactes en historique, relecture des sources autorisées. |
| [`scheduler.nim`](../src/nimagent/scheduler.nim) | Opt-in | main modifié | Déterministe | Façade du scheduler durable et du contrôleur d'autonomie, avances bornées pilotées par l'hôte. |

### `src/nimagent/adaptation` (8)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`behavior.nim`](../src/nimagent/adaptation/behavior.nim) | Opt-in | 0.5.1 | Pilotage | Lie une politique au runtime ReAct non streamé : sélection d'outils, instructions et réactions selon les faits déclarés. |
| [`correction.nim`](../src/nimagent/adaptation/correction.nim) | Opt-in | 0.5.1 | Déterministe | Classifie refus, erreurs de format, révisions périmées et effets inconnus ; règles de correction ou suspension. |
| [`editing.nim`](../src/nimagent/adaptation/editing.nim) | Opt-in | 0.5.1 | Outil | Relie l'adaptation au WorkEditor ; choix Exact, Patch ou Hashline à une frontière inactive, sans contourner les permissions. |
| [`presets.nim`](../src/nimagent/adaptation/presets.nim) | Opt-in | 0.5.1 | Pilotage | Suggère conversation, appels structurés ou mode guidé à partir de la tâche et des faits qualifiés ; peut activer la normalisation. |
| [`profiles.nim`](../src/nimagent/adaptation/profiles.nim) | Opt-in | 0.5.1 | Déterministe | Profils du modèle et de la tâche, faits de capacité et provenance ; aucune découverte automatique des capacités par réseau. **Extension prévue.** |
| [`protocol.nim`](../src/nimagent/adaptation/protocol.nim) | Opt-in | 0.5.1 | Déterministe | Qualifie hors ligne un échange d'outils préparé et enregistre le résultat dans le profil ; n'exécute pas les appels observés. **Extension prévue.** |
| [`selection.nim`](../src/nimagent/adaptation/selection.nim) | Opt-in | 0.5.1 | Déterministe | Sélection pure de techniques et réactions selon politiques et preuves ; abstention si les faits ne suffisent pas. |
| [`suitability.nim`](../src/nimagent/adaptation/suitability.nim) | Opt-in | 0.5.1 | Déterministe | Préflight déterministe des capacités déclarées/testées : appels d'outils, fenêtre, jobs non supervisés ; peut refuser avant inférence. |

### `src/nimagent/cli` (4)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`agentcli.nim`](../src/nimagent/cli/agentcli.nim) | Profil | 0.5.1 | Pilotage | Adaptateur de commandes et arguments, exécution et codes de sortie ; accès aux contrôles autorisés, même runtime. |
| [`confinecli.nim`](../src/nimagent/cli/confinecli.nim) | Opt-in | 0.5.1 | Déterministe | Entrée CLI du confinement pour clients non Nim, traduit la politique JSON en contrat d'exécution. |
| [`interactive.nim`](../src/nimagent/cli/interactive.nim) | Opt-in | 0.5.1 | Pilotage | REPL interactif, commandes, streaming ReAct et session ; pilote l'agent existant. |
| [`interrupt.nim`](../src/nimagent/cli/interrupt.nim) | Opt-in | 0.5.1 | Déterministe | Interruption coopérative SIGINT et heuristique d'urgence des entrées ; demande d'arrêt distincte de l'arrêt confirmé. |

### `src/nimagent/context` (21)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`agent_binding.nim`](../src/nimagent/context/agent_binding.nim) | Façade | 0.5.1 | Contexte | Attache ou remplace la source primaire de contexte ; sélection en direct à chaque inférence, autres contributions préservées. |
| [`builder.nim`](../src/nimagent/context/builder.nim) | Façade | 0.5.1 | Contexte | Assemble historique, instructions, schémas et budget ; manifeste de ce que voit effectivement le modèle. |
| [`citable_snapshot.nim`](../src/nimagent/context/citable_snapshot.nim) | Opt-in | 0.5.1 | Contexte | Enregistre contenu acquis, source, révision, provenance et plages ; vérification de citations, distincte de l'acquisition. |
| [`citation_compose.nim`](../src/nimagent/context/citation_compose.nim) | Opt-in | 0.5.1 | Contexte | Recette courte de corpus et citations vérifiables ; compose magasin, ledger et agent fournis par l'hôte. |
| [`compaction.nim`](../src/nimagent/context/compaction.nim) | Façade | main modifié | Contexte / Inférence | Budget de contexte et compaction non destructive ; conserve ancres et références, peut appeler un modèle pour résumer. |
| [`contributors.nim`](../src/nimagent/context/contributors.nim) | Opt-in | 0.5.1 | Contexte | Attache des contributions de contexte par callbacks, épingles et magasins distincts ; portées déclarées et budget commun. |
| [`corpus.nim`](../src/nimagent/context/corpus.nim) | Opt-in | 0.5.1 | Contexte | Adaptateur de corpus textuel local : recherche, identités, révisions et portées pour le magasin de fragments. |
| [`documentary_ingestion.nim`](../src/nimagent/context/documentary_ingestion.nim) | Opt-in | main modifié | Contexte | Admission/extraction de documents, catalogue persistant, actualisation/retrait ; décodeur binaire optionnel, sans rescanner chaque vue. |
| [`evidence.nim`](../src/nimagent/context/evidence.nim) | Façade | main modifié | Contexte | Ledger de preuves, contradictions et dépendances ; invalide des conclusions après modification ou retrait des sources. |
| [`experience.nim`](../src/nimagent/context/experience.nim) | Opt-in | 0.5.1 | Contexte | Cartes d'expérience vérifiées : symptôme, essai, résultat, conditions d'applicabilité ; réutilisation et passation bornées. |
| [`ocr_chain.nim`](../src/nimagent/context/ocr_chain.nim) | Opt-in | main nouveau | Contexte | OCR de PNG bornés via moteur fourni ou Tesseract approuvé ; texte extrait et empreinte source reliés à l'ingestion, pas de rendu PDF. |
| [`passages.nim`](../src/nimagent/context/passages.nim) | Opt-in | 0.5.1 | Contexte | Sélection et dimensionnement de fenêtres de lignes ; repère les extraits destinés à l'assembleur. |
| [`practices.nim`](../src/nimagent/context/practices.nim) | Opt-in | 0.5.1 | Contexte | Catalogue et sélection déterministe de pratiques Markdown ; admet les documents au contexte, ne les exécute pas. |
| [`prepared_sources.nim`](../src/nimagent/context/prepared_sources.nim) | Opt-in | 0.5.1 | Contexte | Prépare un lot borné de sources versionnées ; réutilise le snapshot tant que données et périmètre restent identiques. |
| [`presentation.nim`](../src/nimagent/context/presentation.nim) | Opt-in | 0.5.1 | Contexte | Réglages de présentation et substitutions autorisées d'instructions ; choisit les fragments et outils présentés. |
| [`project_guidance.nim`](../src/nimagent/context/project_guidance.nim) | Opt-in | 0.5.1 | Contexte | Admet les instructions hiérarchiques du projet selon chemins ciblés ; relit les sources et impose leur revue avant effets concernés. |
| [`relations.nim`](../src/nimagent/context/relations.nim) | Opt-in | 0.5.1 | Contexte | Registre de relations observées, parcours borné des liens ; indique où chercher, ne remplace jamais une preuve. |
| [`selection.nim`](../src/nimagent/context/selection.nim) | Façade | 0.5.1 | Contexte | API de dépôt et sélection ciblée de fragments ; prepareContext avec portées, budget, révisions et manifeste. |
| [`sql_store.nim`](../src/nimagent/context/sql_store.nim) | Opt-in | 0.5.1 | Contexte | Backend SQLite/FTS5 optionnel pour fragments et recherche ; pas de DB obligatoire pour le reste du SDK. |
| [`store_contract.nim`](../src/nimagent/context/store_contract.nim) | Façade | 0.5.1 | Contexte / Outil | Contrat de magasin, métadonnées et lecture par plages ; outil de pagination autorisé pour passages tronqués. |
| [`task_assembler.nim`](../src/nimagent/context/task_assembler.nim) | Façade | 0.5.1 | Contexte | Assembleur de décision : indispensables d'abord, candidats, autorisation, données non fiables isolées et manifeste. |

### `src/nimagent/controls` (4)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`declarations.nim`](../src/nimagent/controls/declarations.nim) | Opt-in | 0.5.1 | Déterministe | Déclarations typées des commandes opérateur et modules de contrôle ; canaux et paramètres indépendants du terminal. |
| [`session_controls.nim`](../src/nimagent/controls/session_controls.nim) | Opt-in | 0.5.1 | Déterministe / Inférence | Contrôles de session, diagnostics et compaction demandée ; journal et API existants, résumé éventuellement inféré. |
| [`shell_controls.nim`](../src/nimagent/controls/shell_controls.nim) | Opt-in | 0.5.1 | Outil | Expose à l'opérateur un shell déjà enregistré et ses sorties ; politiques et dispatch de l'agent inchangés. |
| [`tool_controls.nim`](../src/nimagent/controls/tool_controls.nim) | Opt-in | 0.5.1 | Outil | Expose un outil enregistré sous forme de commande opérateur typée ; même dispatch que pour le modèle. |

### `src/nimagent/core` (12)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`config.nim`](../src/nimagent/core/config.nim) | Façade | main modifié | Pilotage | Configuration, budgets, canaux et choix de modèle ; valide paramètres et charge secrets locaux sous contrôle de l'hôte. |
| [`execution.nim`](../src/nimagent/core/execution.nim) | Façade | main modifié | Inférence | API d'exécution directe, ReAct, plan/exécution, asynchrone ou streaming ; coordonne inférence, outils et résultats. |
| [`features.nim`](../src/nimagent/core/features.nim) | Façade | 0.5.1 | Déterministe | Profils et dépendances à la compilation ; sélection des adaptateurs et exclusions explicites dont le profil offline. |
| [`goal.nim`](../src/nimagent/core/goal.nim) | Façade | main modifié | Pilotage | Objectifs durables, stratégie, avances, révisions et vérification de l'atteinte ; décisions éventuellement inférées. |
| [`mission_briefing.nim`](../src/nimagent/core/mission_briefing.nim) | Façade | main modifié | Contexte | Briefing borné de l'objectif, contraintes, stratégie et informations fournies ; continuité sans nouveau stockage. |
| [`procedure.nim`](../src/nimagent/core/procedure.nim) | Façade | main modifié | Pilotage | Contrats de procédures, étapes, propositions d'action et vérificateurs ; déterministes, pilotés par modèle ou hybrides. |
| [`run_result.nim`](../src/nimagent/core/run_result.nim) | Façade | 0.5.1 | Déterministe | Résultats typés et codes de fin ; distingue texte généré, état complet, partiel, bloqué, suspendu ou échec. |
| [`runtime.nim`](../src/nimagent/core/runtime.nim) | Façade | main modifié | Pilotage | Objet Agent, contrôles, quotas de fournisseur et liaisons de contexte ; porte l'état commun du runtime. |
| [`security.nim`](../src/nimagent/core/security.nim) | Façade | 0.5.1 | Déterministe | Niveaux et validateurs de sécurité, confirmation des effets ; applique les règles dans le code. |
| [`sudo_auth.nim`](../src/nimagent/core/sudo_auth.nim) | Opt-in | 0.5.1 | Déterministe | Authentification sudo locale au terminal ; aucun mot de passe transmis au modèle, outil ou journal. |
| [`task_runtime.nim`](../src/nimagent/core/task_runtime.nim) | Façade | main modifié | Pilotage | Exécuteur de procédures, politiques et budgets d'étapes ; coordonne preuves, suspensions, actions et reprise persistée. |
| [`workspace.nim`](../src/nimagent/core/workspace.nim) | Profil | main modifié | Déterministe | Workspace de base, périmètre filesystem et limites ; à distinguer du confinement OS renforcé. |

### `src/nimagent/delegation` (2)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`bounded.nim`](../src/nimagent/delegation/bounded.nim) | Opt-in | 0.5.1 | Inférence | Délégation à sessions enfants séparées, quotas et outils autorisés ; l'hôte reçoit un résultat borné. |
| [`subagent.nim`](../src/nimagent/delegation/subagent.nim) | Opt-in | 0.5.1 | Inférence / Outil | Configuration réutilisable d'un spécialiste, missions courtes déclenchées par l'hôte ou un outil ; réponses compactes, pas de flotte libre. |

### `src/nimagent/discovery` (6)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`arch_report.nim`](../src/nimagent/discovery/arch_report.nim) | Opt-in | 0.5.1 | Contexte | Rapport d'architecture borné depuis l'index préparé ; réutilise les symboles autorisés sans synthèse LLM. |
| [`commands.nim`](../src/nimagent/discovery/commands.nim) | Opt-in | 0.5.1 | Outil | Expose grep et find sur la même découverte gouvernée ; recherche limitée au périmètre et à la couverture examinée. |
| [`content.nim`](../src/nimagent/discovery/content.nim) | Opt-in | 0.5.1 | Déterministe | Contrats et limites de recherche de contenu littéral/regex ; paramètres du module de découverte. |
| [`index.nim`](../src/nimagent/discovery/index.nim) | Opt-in | main modifié | Contexte / Outil | Index de chemins, déclarations, révisions et couverture ; préparation et recherche sous autorité du workspace, relecture des épingles. |
| [`language_adapters.nim`](../src/nimagent/discovery/language_adapters.nim) | Opt-in | 0.5.1 | Déterministe | Registre d'adaptateurs de langages ; détection Nim et filtres de lignes pour Python/JS/TS/Go/Rust, pas un LSP universel. |
| [`symbols.nim`](../src/nimagent/discovery/symbols.nim) | Opt-in | 0.5.1 | Déterministe | Contrats et extraction déterministe de symboles/déclarations, signatures et plages ; alimente index et passages. |

### `src/nimagent/docworkers` (4)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`host.nim`](../src/nimagent/docworkers/host.nim) | Opt-in | 0.5.1 | Déterministe | Lance les workers documentaires, contrôle stdin/stdout, taille et arrêt ; distingue annulation demandée et confirmée. |
| [`protocol.nim`](../src/nimagent/docworkers/protocol.nim) | Opt-in | 0.5.1 | Déterministe | Protocole NDJSON borné, identifiants, statuts et contrôle ; diagnostics stderr distincts des résultats. |
| [`transform.nim`](../src/nimagent/docworkers/transform.nim) | Opt-in | 0.5.1 | Déterministe | Transformations texte/Markdown stdlib, plan et statistiques ; pas de modèle ni de dépendance à Pandoc. |
| [`worker_loop.nim`](../src/nimagent/docworkers/worker_loop.nim) | Opt-in | 0.5.1 | Déterministe | Boucle locale d'un travail documentaire à la fois, annulation et retour d'état ; réutilisable pour construire un worker. |

### `src/nimagent/jobs` (4)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`approval.nim`](../src/nimagent/jobs/approval.nim) | Opt-in | 0.5.1 | Déterministe | Demandes et jetons d'approbation pour étapes sensibles ou mémoire ; décision hôte, pas permission inventée par le modèle. |
| [`kinds.nim`](../src/nimagent/jobs/kinds.nim) | Opt-in | 0.5.1 | Déterministe | Types, statuts et permissions des jobs ; catégorisation des opérations et risques. |
| [`persistence.nim`](../src/nimagent/jobs/persistence.nim) | Opt-in | 0.5.1 | Déterministe | Sauvegarde/rechargement des jobs ; travail en cours devient interrompu à la restauration plutôt que réputé achevé. |
| [`store.nim`](../src/nimagent/jobs/store.nim) | Opt-in | 0.5.1 | Déterministe | File et magasin de jobs en mémoire, quotas par session et validation des demandes ; l'hôte fournit l'exécution. |

### `src/nimagent/mcp` (1)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`client.nim`](../src/nimagent/mcp/client.nim) | Opt-in | 0.5.1 | Outil | Client MCP stdio local, négociation, inventaire et appels bornés ; permet les outils de serveurs explicitement configurés. |

### `src/nimagent/memory` (11)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`basic_memory.nim`](../src/nimagent/memory/basic_memory.nim) | Façade | 0.5.1 | Contexte | Historique adossé à Session et vues bornées ; pas de seconde source de vérité. |
| [`candidate.nim`](../src/nimagent/memory/candidate.nim) | Opt-in | 0.5.1 | Déterministe | Propositions d'écriture mémoire, portée et décisions de gate ; sépare information proposée et information enregistrée. |
| [`commit_adapter.nim`](../src/nimagent/memory/commit_adapter.nim) | Opt-in | main modifié | Déterministe | Commit réel des candidats autorisés dans EditableMemory ou backends de repli ; aucun faux identifiant sans écriture. |
| [`context_provider.nim`](../src/nimagent/memory/context_provider.nim) | Opt-in | 0.5.1 | Contexte | Contrat extensible de récupération de faits mémoire pour contexte ; backend de récupération fourni par l'hôte. |
| [`editable.nim`](../src/nimagent/memory/editable.nim) | Opt-in | main modifié | Contexte | Mémoire éditable durable, portées, révisions/CAS, retrait et dépendances ; corrige les données sans réécrire silencieusement l'historique. |
| [`hub_protocol.nim`](../src/nimagent/memory/hub_protocol.nim) | Opt-in | 0.5.1 | Déterministe | Contrat neutre d'un hub distant de mémoire et actions ; aucun transport HTTP ni scheduling de synchronisation intégré. |
| [`personal_store.nim`](../src/nimagent/memory/personal_store.nim) | Opt-in | 0.5.1 | Contexte | Préférences personnelles en JSON local léger ; refuse les secrets, distinct du contexte global implicite. |
| [`prospective.nim`](../src/nimagent/memory/prospective.nim) | Opt-in | 0.5.1 | Déterministe | Intentions futures et déclencheurs temporels/événementiels ; modèle de données et contrôles, pas exécution planifiée automatique. |
| [`session.nim`](../src/nimagent/memory/session.nim) | Façade | 0.5.1 | Pilotage | Source de vérité de la conversation, faits, résumés, artefacts, budgets et état durable ; restauration par le runtime. |
| [`vector_memory.nim`](../src/nimagent/memory/vector_memory.nim) | Profil | 0.5.1 | Contexte / Inférence | Découpage, vecteurs, similarité cosinus et persistance JSON sans base dédiée ; embeddings fournis/précalculés ou via fournisseur. |
| [`write_gate.nim`](../src/nimagent/memory/write_gate.nim) | Opt-in | main modifié | Déterministe | Classification heuristique et évaluation des propositions mémoire ; applique une politique avant commit réel. |

### `src/nimagent/mission_trace` (3)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`compare.nim`](../src/nimagent/mission_trace/compare.nim) | Opt-in | 0.5.1 | Déterministe | Compare deux traces JSON, changements d'état et invariants ; distingue valeur absente et faux. |
| [`replay.nim`](../src/nimagent/mission_trace/replay.nim) | Opt-in | 0.5.1 | Déterministe | Vérifie hors ligne traces, sécurité et transitions ; n'exécute ni outils ni promotion, format inconnu non vérifié. |
| [`trace_export.nim`](../src/nimagent/mission_trace/trace_export.nim) | Opt-in | 0.5.1 | Déterministe | Produit la trace de mission depuis états et événements existants ; export inspectable sans récit du LLM. |

### `src/nimagent/normalization` (2)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`normalizer.nim`](../src/nimagent/normalization/normalizer.nim) | Opt-in | 0.5.1 | Déterministe | Normalise les appels structurés déjà décodés selon des règles déclarées ; enveloppes bornées, aucun droit additionnel. |
| [`regex.nim`](../src/nimagent/normalization/regex.nim) | Opt-in | 0.5.1 | Déterministe | Entrée compatible pour capture ancrée entre délimiteurs littéraux ; réutilise les règles de normalisation. |

### `src/nimagent/optional_tools` (7)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`doc_reader.nim`](../src/nimagent/optional_tools/doc_reader.nim) | Gelé | 0.5.1 | Outil | Lecture documentaire historique via adaptateurs externes ; moteur et périmètre à configurer, distincte de la nouvelle ingestion. |
| [`external_runner.nim`](../src/nimagent/optional_tools/external_runner.nim) | Gelé | 0.5.1 | Déterministe | Runner injectable des binaires externes, arguments directs ; distingue moteur absent, résultat vide et échec. |
| [`gmail.nim`](../src/nimagent/optional_tools/gmail.nim) | Gelé | 0.5.1 | Outil | Intégration historique Gmail via bridge/hôte ; authentification et permissions externes, pas de compte prêt à l'emploi. |
| [`mission_goal.nim`](../src/nimagent/optional_tools/mission_goal.nim) | Gelé | 0.5.1 | Outil | Outils historiques d'ajout, liste et annulation de missions ; utilisent Goal au lieu d'introduire un moteur autonome. |
| [`obsidian.nim`](../src/nimagent/optional_tools/obsidian.nim) | Gelé | 0.5.1 | Outil | Outils historiques pour le coffre de notes Obsidian ; accès et effets sous périmètre hôte. |
| [`ocr.nim`](../src/nimagent/optional_tools/ocr.nim) | Gelé | 0.5.1 | Outil | OCR historique via exécutable ; gelé, à distinguer de context/ocr_chain et de sa provenance documentaire. |
| [`voice.nim`](../src/nimagent/optional_tools/voice.nim) | Gelé | 0.5.1 | Outil | Transcription, synthèse et capture séparées via moteurs externes ; runners injectables, pas de dialogue audio natif unifié. |

### `src/nimagent/providers` (10)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`anthropic.nim`](../src/nimagent/providers/anthropic.nim) | Profil | 0.5.1 | Inférence | Adaptateur Messages de Claude, appels d'outils, streaming SSE et usage ; protocoles avancés de réflexion à compléter. **Extension prévue.** |
| [`base.nim`](../src/nimagent/providers/base.nim) | Façade | 0.5.1 | Inférence | Contrat LLMProvider, GenerationOptions, embeddings, streaming, capacités et copie de sélection ; interface commune, non un modèle. |
| [`gemini.nim`](../src/nimagent/providers/gemini.nim) | Profil | 0.5.1 | Inférence | Adaptateur Gemini generateContent, fonctions, SSE, embeddings et usage ; continuation pensée/signatures avancée à compléter. **Extension prévue.** |
| [`llamacpp.nim`](../src/nimagent/providers/llamacpp.nim) | Profil | 0.5.1 | Inférence | Adaptateur llama-server compatible OpenAI, santé et propriétés serveur ; permet un modèle local servi séparément. |
| [`lmstudio.nim`](../src/nimagent/providers/lmstudio.nim) | Profil | 0.5.1 | Inférence | Adaptateur du serveur local LM Studio compatible OpenAI ; le modèle et son chargement appartiennent au serveur. |
| [`ollama.nim`](../src/nimagent/providers/ollama.nim) | Profil | 0.5.1 | Inférence | Adaptateur Ollama, chat local et embeddings ; modèle et limites dépendent du serveur configuré. |
| [`openai_compatible.nim`](../src/nimagent/providers/openai_compatible.nim) | Profil | 0.5.1 | Inférence | Adaptateur Chat Completions compatible OpenAI, SSE, schémas, usage, embeddings et effort exposé ; pas d'API Responses native. **Extension prévue.** |
| [`router.nim`](../src/nimagent/providers/router.nim) | Opt-in | 0.5.1 | Inférence | Routeur par rôle, capacités et fallback explicite ; attribution séparée, pas de bascule après début du stream. |
| [`tool_call_adapter.nim`](../src/nimagent/providers/tool_call_adapter.nim) | Opt-in | 0.5.1 | Inférence | Adaptateur optionnel des appels d'outils selon protocole ; garde les contrôles du dispatch. |
| [`tool_call_formats.nim`](../src/nimagent/providers/tool_call_formats.nim) | Opt-in | 0.5.1 | Déterministe | Reconnaît et décode des formats d'appels d'outils ; aucun outil exécuté par le parseur. |

### `src/nimagent/retrieval` (1)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`hybrid.nim`](../src/nimagent/retrieval/hybrid.nim) | Opt-in | main modifié | Contexte / Inférence | Recherche lexicale et vectorielle sur passages autorisés, RRF et revalidation ; embeddings optionnels, lexique possible sans modèle ni DB. |

### `src/nimagent/roles` (2)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`interactive_bindings.nim`](../src/nimagent/roles/interactive_bindings.nim) | Opt-in | 0.5.1 | Déterministe | Projection compatible des commandes de rôle vers interface interactive ; ne crée ni catalogue ni permission. |
| [`profiles.nim`](../src/nimagent/roles/profiles.nim) | Opt-in | main modifié | Contexte | Profils et instructions versionnés, choix et champs autorisés ; roleConfig compose le profil et les modules explicitement déclarés sans octroyer de droits. |

### `src/nimagent/runtime` (14)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`command_output.nim`](../src/nimagent/runtime/command_output.nim) | Opt-in | 0.5.1 | Déterministe | Flux de progression éphémère des processus pour observateur hôte ; le reçu d'outil reste propriétaire de la sortie durable. |
| [`errors.nim`](../src/nimagent/runtime/errors.nim) | Façade | main modifié | Déterministe | Erreurs typées de configuration, fournisseur, stockage et effets inconnus ; refus et diagnostics précis. |
| [`hooks.nim`](../src/nimagent/runtime/hooks.nim) | Façade | 0.5.1 | Pilotage | Événements de session et d'outils, callbacks et utilitaires locaux ; les outils attachés passent par dispatch et budgets. |
| [`inference_receipts.nim`](../src/nimagent/runtime/inference_receipts.nim) | Opt-in | 0.5.1 | Déterministe | Exporte les reçus de tentatives fournisseur sans corps des requêtes ; distingue envois, retours et erreurs. |
| [`inspection.nim`](../src/nimagent/runtime/inspection.nim) | Opt-in | main modifié | Déterministe | Manifeste inspectable de l'agent construit : profil, outils, contrôles, stockage, limites et capacités ; ne sonde pas le modèle. |
| [`journal.nim`](../src/nimagent/runtime/journal.nim) | Façade | main modifié | Déterministe | Journal d'événements/actions, checkpoints et sinks ; capture et restauration indépendantes de la génération du LLM. |
| [`journal_http.nim`](../src/nimagent/runtime/journal_http.nim) | Opt-in | 0.5.1 | Déterministe | Sink HTTP optionnel vers une tour de contrôle ; transport séparé du journal, nécessite politique et endpoint. |
| [`journal_sql.nim`](../src/nimagent/runtime/journal_sql.nim) | Opt-in | 0.5.1 | Déterministe | Sink SQL optionnel du journal ; lie SQLite seulement dans les applications qui le sélectionnent. |
| [`preparation.nim`](../src/nimagent/runtime/preparation.nim) | Opt-in | 0.5.1 | Déterministe | Reçu partagé de préparation de tâche : couverture et état ; contrat de préparation locale avant décisions. |
| [`provider_usage.nim`](../src/nimagent/runtime/provider_usage.nim) | Opt-in | 0.5.1 | Déterministe | Relie l'usage des fournisseurs compatibles à l'émetteur de mesures ; ne suppose pas de compteurs manquants. |
| [`session_history.nim`](../src/nimagent/runtime/session_history.nim) | Opt-in | 0.5.1 | Déterministe | Accès local à l'historique complet ; l'hôte décide où présenter les contenus sensibles. |
| [`trace.nim`](../src/nimagent/runtime/trace.nim) | Façade | 0.5.1 | Déterministe | Configuration et projection des événements de traçage ; observabilité runtime sans demander au modèle de produire ses traces. |
| [`usage_costs.nim`](../src/nimagent/runtime/usage_costs.nim) | Profil | 0.5.1 | Déterministe | Mesures de consommation et coût selon données/tarifs disponibles ; pas un plafond monétaire fournisseur. |
| [`usage_costs_http.nim`](../src/nimagent/runtime/usage_costs_http.nim) | Opt-in | 0.5.1 | Déterministe | Transport HTTP distinct pour les mesures d'usage et coût ; optionnel pour le calcul local. |

### `src/nimagent/scheduler` (5)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`api.nim`](../src/nimagent/scheduler/api.nim) | Opt-in | main modifié | Pilotage | API des schedules persistés et passes dues, activation, reprise et avances via Goal ; inférences seulement si la mission l'exige. |
| [`autonomy.nim`](../src/nimagent/scheduler/autonomy.nim) | Opt-in | main nouveau | Pilotage | Contrôleur d'autonomie actif/dormant, construction et pilotage bornés ; aucun travail lancé à l'insu de l'hôte. |
| [`leases.nim`](../src/nimagent/scheduler/leases.nim) | Opt-in | 0.5.1 | Déterministe | Baux POSIX exclusifs O_EXCL, acquisition, libération et traitement des baux périmés ; support de reprise concurrente. |
| [`projection.nim`](../src/nimagent/scheduler/projection.nim) | Opt-in | 0.5.1 | Déterministe | Vue lisible de l'état des schedules depuis faits durables et baux ; aucune horloge ou persistance parallèle. |
| [`types.nim`](../src/nimagent/scheduler/types.nim) | Opt-in | main modifié | Déterministe | Types de schedules, budgets, états et résultats ; contrat commun du scheduler durable. |

### `src/nimagent/skills` (2)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`config_packs.nim`](../src/nimagent/skills/config_packs.nim) | Opt-in | 0.5.1 | Contexte | Charge séparément prompts, skills Markdown et catalogues de rôles ; aucune fusion implicite ou orchestration autonome. |
| [`skill_manager.nim`](../src/nimagent/skills/skill_manager.nim) | Profil | 0.5.1 | Contexte | Gestionnaire de skills, chargement, sélection et instructions ; documents pour contexte, pas exécuteur arbitraire. |

### `src/nimagent/storage` (2)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`artifacts.nim`](../src/nimagent/storage/artifacts.nim) | Façade | 0.5.1 | Déterministe | Contrats, métadonnées et lecture bornée des artefacts ; conserve les sorties hors contexte tant que non nécessaires. |
| [`backend.nim`](../src/nimagent/storage/backend.nim) | Façade | main modifié | Déterministe | Backends mémoire/fichier, append, lecture, snapshots, rétention et récupération ; support de la reprise sans inférence. |

### `src/nimagent/tools` (10)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`builtin.nim`](../src/nimagent/tools/builtin.nim) | Profil | 0.5.1 | Outil | Façade d'outils intégrés selon profil et imports ; disponibilité ne vaut ni enregistrement automatique ni autorisation. |
| [`composition_contract.nim`](../src/nimagent/tools/composition_contract.nim) | Opt-in | 0.5.1 | Déterministe | Contrats de callbacks de composition du dispatcher ; permet d'intégrer les métatools dans l'exécution existante. |
| [`edit_formats.nim`](../src/nimagent/tools/edit_formats.nim) | Opt-in | 0.5.1 | Déterministe | Contrats, schémas et application des éditions Exact, Unified Diff et Hashline ; les ancres servent à refuser des écritures ambiguës. |
| [`macros.nim`](../src/nimagent/tools/macros.nim) | Façade | 0.5.1 | Outil | Macros d'outils Nim, notamment agentTool ; transforme signatures en schémas et fonctions d'appel typés. |
| [`metatools.nim`](../src/nimagent/tools/metatools.nim) | Opt-in | 0.5.1 | Outil | Composition d'outils en étapes, arguments calculés, questions intermédiaires et reçus ; réutilise dispatch et quotas. |
| [`permissions.nim`](../src/nimagent/tools/permissions.nim) | Façade | 0.5.1 | Déterministe | Métadonnées et familles de permissions d'outils ; sécurité, lecture/écriture et réseau explicites. |
| [`registry.nim`](../src/nimagent/tools/registry.nim) | Façade | main modifié | Outil | Registre, schémas et inscriptions d'outils, llmTool ; définit la surface effectivement exposée au modèle. |
| [`shell.nim`](../src/nimagent/tools/shell.nim) | Opt-in | main modifié | Outil | Shell et exécution sous politique hôte, délais et sorties bornées ; ne doit pas équivaloir à un accès shell global. |
| [`web_search.nim`](../src/nimagent/tools/web_search.nim) | Opt-in | main nouveau | Outil / Contexte | Recherche via backend hôte/SearXNG et acquisition bornée de sources ; résultats de découverte distincts des snapshots citables. |
| [`work_tools.nim`](../src/nimagent/tools/work_tools.nim) | Opt-in | main modifié | Outil | Read/search/edit/command sous mandat Git, WorkEditor et révisions ; Exact/Patch/Hashline, artefacts et commandes approuvées. |

### `src/nimagent/tools/builtin` (6)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`calculator.nim`](../src/nimagent/tools/builtin/calculator.nim) | Profil | main modifié | Outil | Calcul déterministe proposé comme outil ; évite de confier l'arithmétique prise en charge au modèle. |
| [`computer_control.nim`](../src/nimagent/tools/builtin/computer_control.nim) | Profil | 0.5.1 | Outil | Automatisation locale X11 via xdotool, scrot et Tesseract ; argv direct, runner injectable et dépendances hôte explicites. |
| [`echo_tool.nim`](../src/nimagent/tools/builtin/echo_tool.nim) | Profil | 0.5.1 | Outil | Écho déterministe pour démonstrations et contrôle des appels ; utile aux tests du protocole. |
| [`time.nim`](../src/nimagent/tools/builtin/time.nim) | Profil | main modifié | Outil | Date et heure locales comme outils ; observations du runtime plutôt que suppositions du modèle. |
| [`web.nim`](../src/nimagent/tools/builtin/web.nim) | Profil | 0.5.1 | Outil | Lecture HTTP bornée avec contrôles d'URL et transport sécurisé ; acquisition de contenu, pas moteur de recherche par mot-clé. |
| [`workspace_tools.nim`](../src/nimagent/tools/builtin/workspace_tools.nim) | Profil | main modifié | Outil | Liste, lecture, écriture et recherche du workspace de base ; configuration et validations existantes. |

### `src/nimagent/utils` (2)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`provider_send_registry.nim`](../src/nimagent/utils/provider_send_registry.nim) | Opt-in | 0.5.1 | Déterministe | Registre partageable de réservations de requêtes/POSTs et budgets ; contrôle avant envoi et comptabilité des tentatives. |
| [`token_estimator.nim`](../src/nimagent/utils/token_estimator.nim) | Opt-in | 0.5.1 | Contexte | Estimateur par classes de contenu et interface injectable ; dimensionne le contexte, pas un tokenizer universel exact. |

### `src/nimagent/validation` (1)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`json_schema.nim`](../src/nimagent/validation/json_schema.nim) | Façade | 0.5.1 | Déterministe | Validation JSON Schema des arguments et réponses ; protège le contrat d'interface des erreurs de format. |

### `src/nimagent/workspace` (15)

| Module | Accès | Édition | Rôle LLM | Fonction et spécificités |
|---|---|---|---|---|
| [`access.nim`](../src/nimagent/workspace/access.nim) | Opt-in | 0.5.1 | Déterministe | Contrôle des chemins lisibles/modifiables et inventaire autorisé selon mandat ; garde commune des outils. |
| [`candidate.nim`](../src/nimagent/workspace/candidate.nim) | Opt-in | main modifié | Déterministe | Prépare, vérifie et publie des arbres candidats ; sépare travail proposé et résultat accepté par oracle. |
| [`confinement.nim`](../src/nimagent/workspace/confinement.nim) | Opt-in | 0.5.1 | Déterministe | Backend Docker Linux pour argv approuvé et images immuables locales ; confinement explicite, aucun pull automatique. |
| [`fingerprint.nim`](../src/nimagent/workspace/fingerprint.nim) | Opt-in | main modifié | Déterministe | Empreintes et vérification de révision/worktree, opérations Git bornées ; soutient le contrôle de dérive. |
| [`localgit.nim`](../src/nimagent/workspace/localgit.nim) | Opt-in | main modifié | Outil | Outils Git locaux avec working tree et politique fournis par l'hôte ; pas d'options Git arbitraires du modèle. |
| [`native_edit.nim`](../src/nimagent/workspace/native_edit.nim) | Opt-in | 0.5.1 | Déterministe | Application native d'éditions avec vérification de l'état initial et résultat typé ; primitive d'écriture partagée par les outils. |
| [`patch_guard.nim`](../src/nimagent/workspace/patch_guard.nim) | Opt-in | 0.5.1 | Déterministe | Contrôle des patches et périmètres modifiables ; inspecte les changements avant leur application. |
| [`project_files.nim`](../src/nimagent/workspace/project_files.nim) | Opt-in | main modifié | Déterministe | Primitives gouvernées des fichiers projet, lecture et opérations bornées ; protection des chemins et des liens. |
| [`project_policy.nim`](../src/nimagent/workspace/project_policy.nim) | Opt-in | 0.5.1 | Déterministe | Politique des classes de fichiers Git et des droits de lecture/écriture ; exclusions, ignorés et chemins cachés explicites. |
| [`runner.nim`](../src/nimagent/workspace/runner.nim) | Opt-in | 0.5.1 | Déterministe | Exécution de commandes approuvées, argv, cwd, délais et sorties bornées ; résultats mesurables, sans demande au LLM. |
| [`scopes.nim`](../src/nimagent/workspace/scopes.nim) | Opt-in | main modifié | Outil / Déterministe | Scopes de workspace à racines explicites, extension approuvée et outils d'accès ; vérifie les droits à chaque opération. |
| [`session_binding.nim`](../src/nimagent/workspace/session_binding.nim) | Opt-in | 0.5.1 | Déterministe | Lie durablement une session à l'identité d'un worktree Git ; refus de restaurer sur un autre périmètre. |
| [`session_forks.nim`](../src/nimagent/workspace/session_forks.nim) | Opt-in | 0.5.1 | Déterministe | Fork d'une conversation achevée vers un ref Git explicite ; contrôle hôte et journal parent conservé. |
| [`types.nim`](../src/nimagent/workspace/types.nim) | Opt-in | 0.5.1 | Déterministe | Contrats de mandat, commandes approuvées et types de workspace ; configure le périmètre d'action. |
| [`verification.nim`](../src/nimagent/workspace/verification.nim) | Opt-in | 0.5.1 | Déterministe | Enregistre les preuves d'édition et de contrôle par révision ; détermine si la révision finale a effectivement été vérifiée. |

## Combinaisons de départ

| Besoin | Briques à privilégier |
|---|---|
| Conversation simple | `nimagent` + fournisseur explicite + `agent` |
| Assistant de projet en lecture seule | `roleConfig` + `workspaceModule` ou `workspace/scopes` + `discovery` + `retrieval` |
| Codeur | `roleConfig` + `workModule` ou `tools/work_tools` + `workspace/types` + `adaptation/editing` ; oracle et publication via `workspace/candidate` |
| Recherche documentaire | `context/corpus` + `context/selection` + `context/citable_snapshot` ; ingestion/OCR et web selon besoin |
| Mémoire persistante | `storage/backend` + `memory/session` + `memory/editable` ; recherche sémantique via `memory/vector_memory` |
| Agent autonome borné | `core/goal` + `core/procedure` + `scheduler` + `storage/backend` ; vérificateur indépendant et politique hôte |
| Agent principal + spécialiste | `delegation` + `providers/router` si nécessaire ; quotas séparés et retour compact |
| Contrôle opérateur et observabilité | `controls/declarations` + `runtime/journal` + `runtime/inspection` ; CLI ou sinks optionnels |

Ces combinaisons sont des repères de composition, pas des configurations complètes ni des promesses de succès. Le développeur n'a pas besoin d'importer chaque dépendance transitive.

## Maintenance

À chaque ajout, retrait ou déplacement de brique publique, actualiser la ligne et le SHA de référence, puis comparer la liste des modules retenus à l'arbre `git ls-tree -r --name-only HEAD src`. Ne pas déduire une qualification réelle d'un import ou d'un test de compilation. Les modules privés et les exemples ne doivent pas encombrer ce catalogue.


### Composition facultative du confinement

Importer explicitement `nimagent/tools/confinement` pour sélectionner un `ConfinementPlan` à la construction ou attacher `workShell` à un agent existant via `attachConfinedShell`. Linux Landlock/seccomp, Bubblewrap ou lanceur Nim natif (overlay/candidat), Windows AppContainer/LPAC (profil ou lease privée). Pas de sélection implicite ni de repli ; conserver les options et contrats natifs, dont journal/cgroup et témoin Windows. `cfNone` n'ajoute aucun outil. [Contrat et exemples](confinement.md).

## Ajouts de confinement sur main

Les modules suivants complètent le catalogue descriptif précédent ; consulter aussi l'inventaire exact.

| Module | Rôle |
|---|---|
| [tools/confinement](../src/nimagent/tools/confinement.nim) | Plan de composition explicite, sans fallback |
| [tools/disposable_shell](../src/nimagent/tools/disposable_shell.nim) | Exécution Linux par namespace, overlay/candidat |
| [tools/windows_shell](../src/nimagent/tools/windows_shell.nim) | Exécuteur Windows AppContainer/LPAC |
| [workspace/kernel_lock](../src/nimagent/workspace/kernel_lock.nim) | Landlock et seccomp |
| [workspace/native_namespace](../src/nimagent/workspace/native_namespace.nim) | Lanceur Nim natif Linux |
| [workspace/namespace_lock](../src/nimagent/workspace/namespace_lock.nim) | Second étage de verrouillage namespace |
| [workspace/cgroup_limits](../src/nimagent/workspace/cgroup_limits.nim) | Limites et cycle de vie cgroup v2 |
| [workspace/windows_process](../src/nimagent/workspace/windows_process.nim) | Runner Win32 et Job Object |
| [workspace/windows_workspace](../src/nimagent/workspace/windows_workspace.nim) | Lease privée, export, reprise et nettoyage |
| [workspace/windows_lease_journal](../src/nimagent/workspace/windows_lease_journal.nim) | Reçus et transitions durables |
| [workspace/windows_job_guardian](../src/nimagent/workspace/windows_job_guardian.nim) | Témoin natif facultatif de terminaison |
| [workspace/windows_bundle](../src/nimagent/workspace/windows_bundle.nim) | Transfert canonique borné de fichiers |
| [workspace/windows_snapshot](../src/nimagent/workspace/windows_snapshot.nim) | Lecture Win32 sans suivi des points de réanalyse |
| [workspace/windows_worktree_lock](../src/nimagent/workspace/windows_worktree_lock.nim) | Verrou exclusif noyau Windows |
| [workspace/subprocess_result](../src/nimagent/workspace/subprocess_result.nim) | Résultat de processus commun |
