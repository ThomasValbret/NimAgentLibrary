# Développements parallèles : règles et missions

Cette règle s’applique aux prochains travaux. Si le checkout de la mission précède
ce document, lire la version publiée sur main via GitHub ou
`git show origin/main:docs/parallel_development.md` avant de commencer. L’état des attributions, contrats,
chevauchements et livraisons est centralisé dans
[l’issue de coordination #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).
Le dépôt conserve les règles et contrats durables ; les checkouts ne maintiennent
pas de tableaux d’état concurrents. Il n’y a pas de service d’orchestration ajouté
au SDK.

## Lots ajustés aux capacités présentes

Cases `[x]` : acquis vérifié. Cases `[ ]` : résidu proposé, pas capacité déjà livrée.
La carte de référence est [sdk_capabilities.md](sdk_capabilities.md).

| Lot / valeur utilisateur | Acquis réutilisés | Travail résiduel / checklist | Chemins d’écriture proposés | Contrats consommés / modifiés | Dépendances | Réception | Démarrage |
|---|---|---|---|---|---|---|---|
| W outils de travail : coder avec un jeu cohérent | [x] workspace list/read/write/search, patch_guard, commandes approuvées, dispatch/permissions | [ ] adaptateurs étroits pour édition et commandes approuvées réutilisant runner ; [ ] exemple de registre explicite ; pas de shell libre par défaut | `src/nimagent/tools/work_tools.nim`, `tests/test_work_tools.nim`, `tests/consumers/work_tools/`, `docs/work_tools.md` | `Tool`, schéma, mandat Code Zero/runner, `dispatchToolCall` consommés ; nouvel adaptateur opt-in | aucune modification de cœur ; contrat de signatures accepté avant code | commande refusée hors allowlist, patch vérifié/refusé, timeout, compilation consommateur ; aucun ajout à la façade imposé | oui, cadrage et tests existants immédiatement ; signatures à valider avant nouvelle API |
| C contexte ciblé : choisir la preuve utile en peu de lignes | [x] passages, required ranges, pagination, manifeste, Deep selectionPolicy ; banc comparatif récupéré | [ ] exemple court avec façade et une politique ; [ ] pagination documentée là où réellement enregistrée ; ne pas reconstruire moteur | `examples/example_targeted_context.nim`, `docs/targeted_context_recipe.md`, `tests/consumers/targeted_context/` | `DecisionContextRequest`, `ContextFragmentStore`, manifeste consommés ; aucun changement prévu | base récupération | exemple installé : preuve tardive visible, refus hors scope, range tronqué expliqué ; réutiliser tests overlap existants | oui |
| M mémoire éditable : corriger les faits et questions d’une session | [x] setters session, replaceMessages, fragments versionnés, carte/handoff validés | [ ] adaptateur d’édition limité et traçable ; [ ] exemple correction/reprise ; définir suppression/invalidation avant API | `src/nimagent/tools/memory_tools.nim`, `tests/test_memory_tools.nim`, `docs/memory_tools.md` | `Session`, `EvidenceLedger`, registre/dispatch consommés ; contrat supprimer/corriger à demander | droits/autorité et sémantique d’invalidation approuvés | correction persiste, ancienne révision identifiable, conclusion affectée invalidée, hors scope refusé ; pas de deuxième mémoire | cadrage oui ; implémentation après contrat |
| P méthodes/planification : dérouler une procédure reprenable | [x] Procedure, TaskState, politiques déterministe/LLM/hybride, budgets et preuves | [ ] recette publique courte d’étapes dépendantes et reprise ; pas de planner/runtime parallèle | `examples/example_procedure_resume.nim`, `docs/procedure_recipe.md`, `tests/consumers/procedure_resume/` | contrats procedure/task_runtime consommés ; aucune extension de macro | base récupération | résultat et étapes vérifiées identiques après reprise, pas de réexécution indéterminée silencieuse, pas d’appel réel | oui |
| R recette consommateur : valider l’expérience SDK | [x] install clone/ZIP, déplacement source, profils, outils/CLI/budgets, nouvelle recette capacités | [ ] unique scénario court reliant outils/contexte/mémoire ; vérifier imports/tailles ; s’appuyer sur recettes existantes | `tests/consumers/parallel_recipe/`, `tests/parallel_recipe_acceptance.py`, `docs/parallel_recipe.md` | façade uniquement pour parcours courant ; spécialisés explicitement séparés | socle existant suffit ; étendre après W/M | installation isolée, source déplacée, profil offline et sélection fournisseur, aucune clé nécessaire | oui pour socle ; extensions après W/M |
| X MCP : réutiliser des outils externes | [x] ToolRegistry, schémas, permissions, dispatch et journaux | [ ] contrat opt-in JSON-RPC/transport, lifecycle et budgets ; [ ] un transport après accord ; dépendances optionnelles | `docs/contracts/mcp.md`, puis `src/nimagent/mcp/`, `tests/test_mcp_*.nim` | adapter `Tool` existant ; annulation/processus/errors à convenir ; pas de dispatch bis | revue de contrat avant code transport | serveur fixture local, schéma rejeté, timeout/arrêt propre, aucune dépendance chargée sans import | contrat seul lançable ; transport ensuite |
| D délégation : transmettre un travail vérifiable | [x] export/readExperienceHandoff borné/versionné/hashé, mandats et budgets | [ ] définir un vrai besoin non couvert ; [ ] expérience explicite, pas d’ordonnanceur anticipé | `docs/experiments/delegation.md` ; code éventuel après décision | handoff + TaskState + preuves consommés ; partage live et budget parent restent à décider | problème utilisateur et contrat approuvés | droits du receveur, conditions revalidées, résultat corrélé, budget non dupliqué | recherche/contrat uniquement ; pas de développement de runtime |

SDK simple, annotation async, installation, profils, résultats CLI et qualification
réelle déjà clos : **hors lots**, sauf défaut nouveau reproduit. Les cadences fixes
et variantes de sélection sont des expériences du lab, pas de nouvelles politiques
à installer par défaut.

## Attribution concrète

Base de référence immuable préparée :
`e735d8f1cea59a17e59ba9404c6609a8ea9223a6` (lot de code récupéré, testé) + dépendance explicite à la PR de
récupération. À l’attribution, le coordinateur remplace cette base par le **SHA complet
de main après fusion** dans l’issue, une seule fois pour la vague. Les missions
peuvent commencer immédiatement sur la base inspectée si leur périmètre n’utilise
pas le banc récupéré ; leur PR attend la récupération si elle en dépend. Aucun agent
ne commence sur un `main` flottant.

| Mission | Branche réservée proposée | Worktree propre proposé | Révision de départ / dépendance |
|---|---|---|---|
| W | `parallel/work-tools` | `/tmp/nimagent-parallel/W` | SHA de base ci-dessus ; intégration après récupération |
| C | `parallel/context-guide` | `/tmp/nimagent-parallel/C` | SHA de base ci-dessus ; intégration après récupération |
| M | `parallel/memory-tools` | `/tmp/nimagent-parallel/M` | base ci-dessus ; code après accord contrat, intégration après récupération |
| P | `parallel/procedure-recipe` | `/tmp/nimagent-parallel/P` | base ci-dessus ; intégration après récupération |
| R | `parallel/consumer-recipe` | `/tmp/nimagent-parallel/R` | base ci-dessus pour socle ; main intégrant W/M pour leur recette combinée |
| X | `parallel/mcp-contract` | `/tmp/nimagent-parallel/X` | base ci-dessus pour contrat ; code après accord dans #10 |
| D | `parallel/delegation-study` | `/tmp/nimagent-parallel/D` | base ci-dessus ; document expérimental uniquement |

Avant attribution, le coordinateur vérifie que branche et destination n’existent
pas et sont libres ; les noms sont des réservations, pas des worktrees précréés.
Création par l’intégrateur :

```bash
# SHA doit être le SHA complet consigné pour cette mission dans #10.
git worktree add -b parallel/work-tools /tmp/nimagent-parallel/W "$SHA"
```

Périmètres d’écriture : exactement les chemins de la table des lots. Les correctifs
hors périmètre sont signalés à l’intégrateur, qui tranche ou les prend dans un lot
séparé. Réservés à l’intégrateur : `src/nimagent.nim`, `nimagent.nimble`,
`.github/workflows/ci.yml`, `config.nims`, `AGENTS.md`, `README.md`, `docs/qa/README.md`,
`docs/sdk_capabilities.md`, ce document, les contrats communs sous `core/`,
`memory/session.nim`, `context/{evidence,store_contract,task_assembler}.nim`,
`storage/` et `tools/registry.nim`. Aucun export global ou changement de schéma
persisté, signature partagée, budget, permission ou erreur sans demande **avant
implémentation** dans #10, précisant compatibilité et migration nécessaires.

Chaque mission utilise ses propres `build/<mission>/`, `build/<mission>/nimcache`,
`build/<mission>/tmp`, répertoire Nimble, bases SQLite, ports éphémères, sessionId,
runDir et fixtures Git. Exemple dans son propre worktree :

```bash
mkdir -p build/W/tmp build/W/cache
export TMPDIR="$PWD/build/W/tmp"
export XDG_CACHE_HOME="$PWD/build/W/cache"
# Le binaire Nim 2.4.0 est placé explicitement sur PATH.
nim c --nimcache:build/W/nimcache --path:src -o:build/W/test -r tests/test_work_tools.nim
```

Pas de mutation du checkout d’un autre agent, de cache compilateur partagé, de
session ou de worktree Code Zero commun. Les fichiers de livraison privés et clés
restent hors des commits et de l’issue. Les preuves synthétiques publiques peuvent
être jointes par chemin de PR.

## Vagues et intégration

1. **Socle** : fusion de récupération et publication de la carte. Le coordinateur
   tient #10 ; aucun lot clos n’est rouvert sans nouveau défaut.
2. **Vague 1** : W, C, P et R-socle sont parallélisables dans leurs chemins disjoints.
   M démarre son contrat en parallèle puis son adaptateur après accord. X et D peuvent
   produire leurs contrats/documents sans bloquer ces travaux. Le coordinateur réserve
   immédiatement tout fichier commun demandé par plusieurs missions.
3. **Intégration** : C et P, puis W et M dans l’ordre des contrats réellement approuvés,
   puis R étendu ; l’intégrateur seul raccorde exports opt-in, tâches et CI. Rebaser
   chaque candidat sur le SHA courant, rejouer ses tests et les contrôles communs.
4. **Vague 2** : transport MCP après revue de son contrat et tests d’un serveur fixture.
   D reste expérimental tant qu’un besoin distinct du handoff n’est pas établi.

Un auteur livre SHA complet, résumé utilisateur, origine/dépendances, chemins
modifiés, commandes + version + résultats des contrôles, limites et PR. Chaque mission
a un **relecteur distinct de l’auteur** attribué dans #10 avant intégration ;
la CI et l’auto-relecture ne sont pas décrites comme cette revue. L’intégrateur
vérifie ensuite le chevauchement et fusionne par PR sans contourner les protections.
Le manque d’un relecteur bloque la fusion de cette mission, pas les autres.

## Sessions indépendantes : transmission réelle

Le coordinateur remet explicitement à chaque session ce message, par l’interface
qui lance la session (copier/coller autorisé), en renseignant chaque champ :

```text
Mission <ID> — lire l’issue https://github.com/ThomasValbret/NimAgentLibrary/issues/10
et docs/parallel_development.md. Base <SHA complet>, branche <nom>, worktree <chemin>.
Écriture autorisée : <chemins exacts>. Contrats déjà approuvés : <liens>.
Livrer une PR ciblant main et retourner ici : SHA, résumé, chemins, tests, limites.
Toute nouvelle interface commune doit être demandée dans #10 avant implémentation.
```

La session confirme la mission dans son canal de lancement et consulte #10 avant
un changement partagé. Elle retourne sa PR et son reçu au coordinateur dans ce même
canal. Le coordinateur consulte effectivement `gh issue view 10`, `gh pr list` et
`gh pr view <N> --json headRefOid,files,statusCheckRollup,reviews`, puis met à jour
**le corps de #10**. Une divergence fait suspendre uniquement les fichiers concernés.

À la livraison présente, une seule session Codex est active : aucune autre session
n’a été lancée ni abonnée. Après sa fin, le propriétaire doit lancer une session
coordinateur et lui remettre #10 ; il n’existe ni lecteur permanent, ni notifications
consommées automatiquement, ni synchronisation magique entre notes de checkouts.
La règle de relecture distincte vise les prochaines missions attribuées ; la livraison
initiale indique honnêtement ses contrôles et l’absence de revue externe lorsqu’applicable.
