# Développements parallèles : règles et missions

L’état opérationnel des attributions, contrats, chevauchements et livraisons a une
source unique : [l’issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).
Le coordinateur seul modifie son corps. Les checkouts conservent les preuves, pas
un second registre synchronisé. Aucun service d’orchestration n’est ajouté au SDK.
Lire aussi [la carte des capacités](sdk_capabilities.md) avant de reconstruire une
brique existante. Code Zero désigne les briques d’agent codeur du SDK.

## Première vague : périmètres et contrats

Base commune figée : `bf22665ece77d7149dbe61df959a6024bf6b26f3` (PR #11,
CI de main réussie). Les cinq missions ont réellement été lancées. Les raccordements
communs sont intégrés séparément par le coordinateur ; chaque dépendance reçue est
consignée dans #10 avant son utilisation. Les branches d’auteur ne sont pas
réécrites pendant leur travail.

| Lot / valeur utilisateur | Acquis réutilisés | Checklist livrée | Chemins d’auteur | Contrats / dépendances | Réception et suite |
|---|---|---|---|---|---|
| F1 outils de travail | mandat, workspace, patch_guard, runner/processus, dispatch, journal et artefacts de session | [x] read/search bornés ; [x] édition CAS ; [x] argv/cwd/délai approuvés ; [x] stdout/stderr/statut/artefact | `src/nimagent/worktools.nim`, `src/nimagent/tools/work_tools.nim`, `tests/test_work_tools.nim`, `examples/example_work_tools.nim`, `docs/work_tools.md` | extraction des gardes et capture bornée : coordinateur ; interface opt-in, pas de réexport dans la façade | consommateur installé, édition périmée sans effet, code non nul/timeout/limite distingués, artefacts relus après reprise ; détail dans reçu Q |
| F2 contexte pertinent | store versionné, passages/sélecteurs, manifeste, ledger, assembleur existants ; lab conservé séparément | [x] helpers courts ; [x] liaison agent générique ; [x] budget et omissions ; [x] révision renouvelée et snapshot immuable | `src/nimagent/context.nim`, `context/{selection,agent_binding}.nim`, `tests/test_context_selection_api.nim`, `examples/example_targeted_context.nim`, `docs/targeted_context_recipe.md` | callbacks/schémas/budget/history et exports communs : coordinateur ; aucune base vectorielle | preuve tardive, source modifiée au prochain appel, compteur documenté, ancien tour facultatif sacrifiable ; pas de watcher automatique |
| F3 procédures simples | Procedure, TaskState, conditions, politiques, budgets/checkpoints et réconciliation existants | [x] exemple court public ; [x] contradiction change la suite ; [x] reprise sans effet confirmé répété ; [x] indéterminé reste ouvert | `examples/example_procedure_resume.nim`, `tests/test_simple_procedures.nim`, `docs/procedure_recipe.md` | aucune nouvelle API ni DSL/runtime | exemple et cinq contrats installés ; décision de modèle simulée, arrêt de processus réel |
| Q recette consommateur | installation isolée, source déplacée, profils et recettes existantes | [x] premier agent court ; [x] imports publics ; [x] composition F1/F2/F3 ; [x] mesures transitives | `tests/wave1_acceptance.py`, `tests/consumers/wave1/`, `docs/qa/wave1_consumer*` | aucun `src/` autorisé ; dépend seulement des candidats livrés | sept programmes × deux profils, fixtures, pas d’appel modèle payant |
| H héritage | inventaires et restaurations de récupération précédents | [x] comparaison des écarts ; [x] archives définitives restaurées ; [x] reçus par empreinte ; [x] retrait limité de cinq clones vérifiés | `docs/qa/heritage_wave1*`, archive privée hors build | aucune écriture dans les worktrees actifs ; proposition à l’intégrateur si code utile | 150 sources closes ; quatre sources introuvables restent explicitement non couvertes |

Les limites exactes et les nouvelles preuves sont dans
[le reçu de livraison](qa/wave1_delivery.md), [Q](qa/wave1_consumer.md) et
[H](qa/heritage_wave1.md). Aucun lot clos n’est rouvert sans défaut nouveau reproduit.

## Attribution et isolation reproductibles

| Mission | Branche créée | Worktree créé | Ressources privées |
|---|---|---|---|
| Intégrateur | `wave1/integration` | `/tmp/nimagent-wave1-20261117/I` | `build/I/` |
| F1 | `wave1/work-tools` | `/tmp/nimagent-wave1-20261117/F1` | `build/F1/` |
| F2 | `wave1/context` | `/tmp/nimagent-wave1-20261117/F2` | `build/F2/` |
| F3 | `wave1/procedures` | `/tmp/nimagent-wave1-20261117/F3` | `build/F3/` |
| Q | `wave1/consumer` | `/tmp/nimagent-wave1-20261117/Q` | `build/Q/` |
| H | `wave1/heritage` | `/tmp/nimagent-wave1-20261117/H` | `build/H/` |

Chaque mission possède son cache Nim, répertoire Nimble, sessions, bases, fixtures
Git, ports éphémères et sorties dans son worktree. `TMPDIR` est externe au checkout,
par exemple `/tmp/nimagent-wave1-runtime-F1-20261117`, afin que la recette prouve
réellement un consommateur extérieur. Placer explicitement Nim >= 2.4.0 sur PATH.
Ne jamais partager un cache compilateur ou une session d’exécution mutables.

Le coordinateur réserve `src/nimagent.nim`, `nimagent.nimble`, la CI, `config.nims`,
AGENTS/README, cette carte et les documents communs, les types/runtime sous `core/`,
les contrats du stockage, `memory/session.nim`, `context/{builder,task_assembler,
evidence,store_contract}.nim`, le dispatch et les primitives Code Zero communes.
Avant toute modification d’interface partagée, l’auteur demande dans #10 la
signature, la compatibilité et la migration attendues ; le coordinateur tranche
puis écrit ou attribue explicitement. Aucun export massif pour cacher une dépendance.

Pour une nouvelle mission, le coordinateur vérifie HEAD, état Git et occupation,
fige un SHA complet validé dans #10, puis crée branche et worktree propres :

```bash
git worktree add -b parallel/mission /tmp/nimagent-parallel/mission "$SHA"
```

Il transmet avant la première écriture : objectif/réception, SHA, branche/worktree,
chemins autorisés, contrats consommés, fichiers communs réservés et ressources
isolées. Une dépendance suspend seulement la partie qui l’utilise.

## Intégration et revue

F1/F2/F3 ont avancé simultanément. Avec quatre places réellement disponibles,
coordinateur compris, Q a commencé dès la première libération et H à la suivante.
Le classement F1/F2/F3 fixe la priorité d’arbitrage. Les raccordements communs et
lots prêts entrent dans l’intégration sans attendre toutes les archives.

Chaque livraison fournit SHA complet, résumé utilisateur, origine/dépendances,
chemins modifiés, commandes/version/résultats, limites et lien de PR. Revue distincte
pour cette vague : Q relit F1/F3 ; F3 relit F2 et ses raccordements ; H relit Q ;
le coordinateur relit H et ses restaurations avant les retraits autorisés. La CI
et l’auto-relecture ne remplacent pas cette revue. Le coordinateur vérifie les
chevauchements, exécute les contrôles combinés puis fusionne par PR selon les
protections, sans force ni modification des ressources d’un auteur actif.

## Prochaines missions : ce qui reste réellement ouvert

| Lot ultérieur | Valeur et acquis | Résidu / chemins proposés | Contrats et réception | Démarrage |
|---|---|---|---|---|
| Mémoire éditable | corriger les faits et questions ; setters/session/fragments/ledger existent | [ ] adaptateur limité et recette correction/reprise ; `tools/memory_tools.nim`, tests/doc propres | suppression, autorité et invalidation à convenir ; ancienne révision identifiable et conclusion affectée invalidée | cadrage lançable, code après contrat |
| MCP | outils externes sur registre et dispatch communs | [ ] contrat JSON-RPC, lifecycle/budgets puis un transport opt-in ; `docs/contracts/mcp.md`, ensuite `src/nimagent/mcp/` | schéma refusé, fixture locale, timeout/arrêt, aucune dépendance implicite | contrat lançable, transport après revue |
| Délégation SDK | handoff de cartes versionné/hashé déjà présent | [ ] besoin distinct et expérience documentée ; `docs/experiments/delegation.md` | droits, revalidation, budget parent et résultat corrélé ; pas d’ordonnanceur anticipé | étude seulement |

Ces lots ne font pas partie de cette vague. Les variantes du lab restent des
expérimentations ; aucune campagne réelle n’a été lancée pour les départager.

## Transmission aux sessions

Cette vague a utilisé les outils Codex `spawn_agent`, `send_message` et les retours
de commits dans le canal de chaque sous-agent. Le coordinateur reçoit réellement
ces messages, consigne les décisions dans #10 et attribue la revue. Ces outils
organisent le développement ; ils n’implémentent pas une délégation dans NimAgent.

Pour des sessions indépendantes sans ce canal, le propriétaire lance explicitement
une session coordinateur et remet à chaque session son attribution et le lien #10
via leur interface de lancement. Chaque session confirme puis retourne son SHA/PR,
preuves et limites au coordinateur dans ce même canal. Celui-ci consulte réellement
`gh issue view 10`, `gh pr list` et les contrôles/revues de chaque PR avant de mettre
à jour le corps de #10. Après fermeture des sessions, aucun lecteur permanent,
abonnement automatique ou service de coordination ne demeure actif.
