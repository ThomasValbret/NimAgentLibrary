# Développements parallèles : règles et missions

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`parallel_development.md`](parallel_development.fr.md), le texte français fait foi.

L’état opérationnel des attributions, contrats, chevauchements et livraisons a une
source unique : [l’issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).
Le coordinateur seul modifie son corps. Les checkouts conservent les preuves, pas
un second registre synchronisé. Aucun service d’orchestration n’est ajouté au SDK.
Lire aussi [la carte des capacités](sdk_capabilities.fr.md) avant de reconstruire une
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

## Deuxième vague : contrats, périmètres et réception

Base commune figée : `10deff20f0ca3215676f31a629aa7d71c932da92` ; la CI distincte
de main44122397520 a été vérifiée réussie. Les quatre missions ont effectivement
été lancées : M/X/D simultanément, puis Q (session réutilisée) à la libération
d’une place, coordinateur compris dans les quatre slots. Les archives et les
150 sources closes de la vague 1 restent protégées ; aucune recherche sans piste
nouvelle ni nettoyage de branche/worktree n’a été lancé.

| Lot / valeur | Acquis consommés | Checklist livrée | Chemins d’auteur | Contrats et réception |
|---|---|---|---|---|
| M conserver/corriger un acquis | FileStorageBackend/verrou, catalogue/fragments, ledger et contexte F2 ; expérience spécialisée composable | [x] CRUD/CAS ; [x] grants explicites ; [x] retrait ; [x] invalidation directe/transitive ; [x] historique | `src/nimagent/memory.nim`, `memory/editable.nim`, `tests/test_editable_memory.nim`, exemple/guide/contrat dédiés | cinq cas dans deux profils ; autre processus/session, deux écrivains, indépendant préservé, contexte frais/snapshot ancien |
| X connecter des outils locaux | ToolRegistry/dispatch, politiques/mandat, artefacts et journal ; liveness du groupe extrait du helper existant | [x] MCP2025-06-18 stdio ; [x] init/list/call ; [x] bornes/close ; [x] inconnu sans retry | `src/nimagent/mcp.nim`, `mcp/client.nim`, `tests/test_mcp_client.nim`, `tests/fixtures/mcp/`, exemple/guide/contrat | sept cas regroupés dans deux profils, réponses malformées sans crash, effet avant rupture indéterminé, interop indépendante versionnée |
| D déléguer une vérification | Agent/runResult, contexte F2, Session/storage/journal et ProviderSendRegistry | [x] un niveau/deux enfants ; [x] autorité intersectée ; [x] budgets préalloués ; [x] demande vs arrêt confirmé ; [x] reprise sans relance | `src/nimagent/delegation.nim`, `delegation/bounded.nim`, `tests/test_bounded_delegation.nim`, exemple/guide/contrat | six cas dans deux profils, concurrence et vrais crashs, plafonds parent/enfants durables, aucun workspace partagé en écriture |
| Q parcours consommateur | installation isolée/source déplacée, recettes existantes, toutes les API publiques | [x] premier agent ; [x] extensions isolées ; [x] dépendances mesurées ; [x] fichier41→42 à travers MCP puis mémoire ; [x] reprise | `tests/wave2_acceptance.py`, `tests/consumers/wave2/`, `docs/qa/wave2_consumer*` | vingt exécutions installées ; décision fixture, effets locaux réels ; aucun `src/` modifié par Q |

Les signatures et refus précis sont dans `docs/contracts/{editable_memory,mcp,
delegation}.md`. Ces contrats de vague 2 remplacent les cadrages antérieurs qui
ne proposaient encore qu’une étude. Les nouvelles capacités sont opt-in via
`nimagent/memory`, `nimagent/mcp`, `nimagent/delegation` ; la façade reste simple.
Les garanties sont celles des [preuves installées](qa/wave2_consumer.md), pas une
qualification de raisonnement réel.

| Mission | Branche créée | Worktree créé | Ressources propres |
|---|---|---|---|
| Intégrateur | `wave2/integration` | `/tmp/nimagent-wave2-20261117/I` | `build/I/` |
| M | `wave2/memory` | `/tmp/nimagent-wave2-20261117/M` | `build/M/` |
| X | `wave2/mcp` | `/tmp/nimagent-wave2-20261117/X` | `build/X/` |
| D | `wave2/delegation` | `/tmp/nimagent-wave2-20261117/D` | `build/D/` |
| Q | `wave2/consumer` | `/tmp/nimagent-wave2-20261117/Q` | `build/Q/` |

TMPDIR externes `/tmp/nimagent-wave2-runtime-<ID>-20261117`, caches/Nimble/sessions,
préfixes npm et sorties séparés. Les relectures utilisent leurs propres caches et
ne modifient aucun fichier suivi d’auteur. Revue distincte : Q→M/D, M→X et les
raccordements communs, D→Q. Un défaut reproduit bloque uniquement le candidat
concerné ; M et D ont été intégrés au checkout commun sans attendre le correctif X.

L’intégrateur a écrit les seules évolutions communes demandées avant code :
réservation atomique d’un lot d’identifiants dans le registre existant,
`Agent`/backend partageant le plafond de démarrages d’outils, garde d’annulation
avant inférence/effet, erreur d’outil indéterminé conservée dans le journal et les
résultats, puis préservation des compteurs effectivement reçus. Aucun second pool
libre, backend, runtime ou bus de messages. Les changements de façade, types,
Nimble et CI restent réservés à l’intégrateur pour les prochaines missions.

La CI installe la fixture indépendante npm verrouillée dans RUNNER_TEMP avec
Node22.21.1 ; ce sont des dépendances de développement/exécution du serveur,
jamais des dépendances obligatoires du paquet Nim. L’interop est activée
explicitement ; une fixture seule n’est pas présentée comme cette interop.
Les détails de fusions, CI et SHA finaux restent dans #10 et
[le reçu de vague 2](qa/wave2_delivery.md).

## Suites possibles après qualification

Les premières versions ne prétendent ni à une mémoire de très grande taille,
ni aux transports MCP HTTP, ni à une délégation d’écriture/distribuée. Toute suite
part d’un défaut/besoin établi, avec un nouveau SHA validé, un périmètre propre et
une revue de contrat avant extension. Pas de campagne modèle ou budget API implicite.

## Transmission aux sessions

Ces vagues ont utilisé les outils Codex `spawn_agent`, `send_message` et les retours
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


## Troisième vague : qualification d’usage et simplicité

Base figée : `74c8336fe51fdcd8b5443b1694d9ed21c19283d7`, PR #13.
La CI distincte de main44158782191 est clôturée avec succès. Les capacités des
vagues précédentes restent acquises ; seuls des défauts nouveaux reproduits
justifient leur modification. Aucun ancien worktree, archive ou ledger n’est nettoyé.

| Mission réellement lancée | Branche / worktree | Écriture autorisée | Réception |
|---|---|---|---|
| R parcours réels | `wave3/real-usage`, `/tmp/nimagent-wave3-20261118/R` | `tests/wave3_real.py`, `tests/consumers/wave3_real/`, `docs/qa/wave3_real*` | A correction CAS et variante ; B mémoire/MCP/reprise/vérification déléguée ; tous essais conservés et décisions distinguées du raccordement déterministe |
| U ergonomie | `wave3/usability`, `/tmp/nimagent-wave3-20261118/U` | `examples/example_usage_*.nim`, `tests/wave3_acceptance.py`, `tests/consumers/wave3/`, guide existant et reçu consommateur | exemples installés hors checkout, imports publics, résultats vérifiés, dépendances et temps séparés |
| Q preuve indépendante | `wave3/verification`, `/tmp/nimagent-wave3-20261118/Q` | `tests/wave3_verify.py`, `tests/fixtures/wave3/`, critères et reçu vérification | critères avant essais, attentes figées, vérificateurs hors écriture du modèle, limites et échecs conservés |
| Intégrateur | `wave3/integration`, `/tmp/nimagent-wave3-20261118/I` | communs réservés, défaut SDK ciblé, configuration et reçus communs | arbitrage, revue distincte puis intégration par PR et CI |

Quatre places sont utilisées coordinateur compris. Les outils de collaboration
Codex transmettent réellement les tâches et résultats pendant la session ; après
clôture aucun lecteur permanent n’est supposé. L’issue #10 reste la seule source
opérationnelle commune, éditée par le coordinateur. Les fichiers privés contiennent
les preuves et non un registre d’attribution concurrent.

Caches, Nimble, sessions et sorties sont séparés dans `build/<ID>/` ; TMPDIR
externes `/tmp/nimagent-wave3-runtime-<ID>-20261118`. Chaque série réelle fige le SHA
du paquet installé. Une correction conserve les anciennes preuves sous leur SHA
et exige de requalifier les parcours affectés. Revue distincte : Q→R, R→U, U→Q
et changements communs, sans inférence supplémentaire des relecteurs.

R est seul responsable des inférences : campagne distincte plafonnée à40 requêtes
et3600 secondes cumulées, zéro API payante, poids locaux déjà installés. Aucun
fallback cloud ni téléchargement. Toute préparation par modèle, préchauffage,
retry, enfant ou reprise est compté avant émission dans un ledger durable commun
hors `build/`. Les requêtes inconnues restent consommées ; elles ne sont pas
relancées automatiquement. L’ancien ledger de qualification est préservé. Ce
garde de campagne n’ajoute aucune garantie monétaire publique au SDK.

Les limites conservées sont Linux/stdio, délégation de lecture, annulation
coopérative et plafonds d’opérations. Les recettes déterministes ne sont ni des
pilotes humains ni une mesure de raisonnement réel. Les essais locaux peu nombreux
ne démontrent aucune qualité générale, ni un gain dû à la délégation sans comparaison
contrôlée. Les résultats et limites sont publiés dans le reçu de qualification.


La qualification de cette vague est terminée :17 requêtes locales,285,150s
observées et1530s réservées, aucun appel payant. R/U/Q ont livré et les revues
croisées sont terminées. Q a découvert le défaut d’identité enfant/manifeste sur
backend mémoire ; le coordinateur l’a corrigé en `59807e0` après reproduction,
puis Q a qualifié le paquet installé et R a requalifié B/la comparaison. Les
réparations réelles A restent0/2 ; B compte2 réussites sur4 démarrages, dont1/1
sur le paquet corrigé. Aucun gain général n’est revendiqué. Les critères et toutes
les tentatives sont dans [le rapport de qualification](qa/wave3_delivery.md) et les
reçus R/U/Q associés. Le garde et les processus de campagne sont fermés ; aucune
inférence supplémentaire n’est prévue. L’état d’intégration/CI reste tenu dans #10.

## Suivi V3-R1 — diagnostic ciblé

- Base inspectée : `116d38b420545e40190cca96f3c7a41685630778`; candidate de
  correction/recette : `279034873c1db34783740b1d22574f876cbbe707`.
- R a possédé tous les nouveaux appels réels; U a livré le consumer mémoire
  installé et Q a revu critères, gates et runner indépendamment. Le registre de
  campagne existant a été prolongé, jamais réinitialisé.
- A : le refus de schéma chaîne est corrigé par un schéma de recherche modèle
  query-only avec limite conservée côté hôte et sémantique littérale documentée.
  Les deux cas après correction restent sans réparation : le modèle n’a pas
  poursuivi après recherche sans résultat utile.
- Mémoire : recette déterministe extérieure installée, deux scénarios passants;
  parcours modèle réservé arrêté après un constat initial au label erroné. Aucun
  enfant ou parent n’a été invoqué.
- Voir [reçu V3-R1](qa/v3r1_delivery.md), critères gelés et reçus privés pointés
  depuis ce rapport. Les sessions Codex effectives ont transmis les SHA/revues au
  coordinateur; aucun agent ou abonné permanent n’est supposé après clôture.
  Clôture intégrée : PR #15/`4703a83`, reçu #16/`1ed44fc`.

## Suivi post V3-R1 — chaîne API et modèles locaux calibrés

- Base figée : `1ed44fc3449c4550b9cecf26db89c12ed06379b5`. Branche/worktree :
  `postv3/api-chain`, `/tmp/nimagent-postv3-20261119/I`.
- Correctifs structurels : `examinedPaths` sur `workSearch` ; constructeur
  `localCalibratedContextRequest` ; parcours complets sans basculement API→local.
- Enveloppe API payante absente au démarrage : alerte Quentin sur #10 ; aucun
  appel payant. Voir [reçu](qa/postv3_api_chain_delivery.md).
