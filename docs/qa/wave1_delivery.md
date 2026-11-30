# Livraison de la première vague parallèle — 17 novembre 2026

Les outils de travail, le contexte générique sous budget et la recette de
procédures sont composables sur le runtime existant. La recette installée combine
les trois, avec six appels d’outils et deux inférences simulées. Aucun modèle
payant, campagne réelle, nouveau runtime, release ou changement de licence.

Base inspectée et commune : `bf22665ece77d7149dbe61df959a6024bf6b26f3`.
Main et ses sauvegardes ont été préservés pendant les travaux dans le checkout
isolé `wave1/integration`. Le SHA de fusion, la PR et la CI finale sont consignés
par l’intégrateur dans [l’issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10),
source unique de l’état opérationnel. Le présent reçu décrit les apports et les
preuves obtenues ; il ne transforme pas une CI historique en CI de fusion.

## Résultat utilisateur et modules

| Capacité | Point d’entrée | Implémentation / comportement gagné |
|---|---|---|
| F1 outils | `nimagent` + `nimagent/worktools` | `newWorkTools`, `approvedCommand` : lire/rechercher avec bornes, éditer avec SHA attendu, exécuter uniquement cwd/argv/délai approuvés ; statuts, stdout/stderr et artefacts |
| F2 contexte lié à un agent | `nimagent` | `putContextSource`, `useContext` : sélectionner une preuve hors fenêtre récente, respecter le compteur documenté, renouveler les révisions et rendre les omissions inspectables |
| F2 préparation seule | `nimagent/context` | `contextRequest`, `prepareContext` : même store/assembleur/manifeste, sans runtime ni service vectoriel ; messages/schémas détachés |
| F3 procédures | `nimagent` | API existante : étapes, préconditions, réussite, décisions déterministes/modèle, révision après contradiction, checkpoint et réconciliation ; aucun nouveau module de production nécessaire |

Le premier agent reste neuf lignes et un import SDK. La composition complète
emploie seulement `nimagent` et `nimagent/worktools`.
[Exemples et contrats](../parallel_development.md) et
[mesures transitives](wave1_consumer.md) décrivent les profils : façade 37/56
modules SDK offline/standard, outils 44/63, contexte pur 25/25. Aucun paquet Nim
tiers obligatoire ajouté. Le contexte pur standard analyse encore les unités HTTP
historiques de compatibilité ; offline en vérifie l’absence, ainsi que celle
d’OpenSSL, SQL et mémoire vectorielle. Les applications Code Zero/Deep restent
hors de ces imports.

## Comparaison et choix d’implémentation

F1 extrait les gardes Code Zero existantes vers `codezero/access.nim`, réexportées
pour compatibilité par l’application historique. Le patch et la commande passent
par les mêmes contrôles, verrou, mandat, runner, dispatch et journal. La capture
processus séparée/bornée est ajoutée par paramètres facultatifs ; le comportement
historique combiné reste le défaut. Aucun second shell d’exécution.

F2 raccorde le store et l’assembleur actuels au runtime générique. Les six modules
de comparaison récupérés sous `lab/` restent des expériences opt-in ; ils ne sont
pas réexportés ni remplacés par un second système de contexte. Le schéma réellement
sélectionné compte avant le budget historique. Les anciens tours complets sont
facultatifs face aux preuves utiles ; le tour actif et ses paires restent intacts.
Les essais intermédiaires ne sont pas persistés comme des inférences transmises.

F3 a montré que le moteur procédural suffit déjà : la livraison apporte l’exemple,
la documentation et cinq contrats ciblés. H n’a trouvé aucun nouvel apport utile
absent dans les écarts des anciennes sources accessibles ; aucune réintégration
factice n’est revendiquée.

## Provenance et revue distincte

Les cinq sous-agents ont effectivement été lancés. F1/F2/F3 ont avancé simultanément ;
Q puis H ont démarré dès qu’une place s’est libérée, avec quatre agents maximum,
coordinateur compris. Branches et worktrees d’auteur sont conservés.

| Lot | Commit auteur principal | Commit intégré / correctifs | Relecteur distinct |
|---|---|---|---|
| F1 | `6519bfd2251ff905ad40b7f46de18c2a035fec6a` | `03e2290`, raccord `5ee5059`, correctifs `3103bbb`, `7c707fe` | Q, recettes réellement réexécutées |
| F2 | `b42314d346602a023ac6ec7330ab386097e784be` | `6017464`, raccord `726db0d`, corrections `1796ef9`, `e08dcdb`, test `0744a09` | F3, sept tests offline/standard et probes |
| F3 | `317761e0e378fd4a9d35741e4e33473a299c0937` | `195cb1e` | Q, exemple et contrats installés |
| Q | `daf2b5d`, `90a1fa8`, `3407697`, `c27415d` | `27c6c74`, `bc1118b`, `123115c`, `6fc91d0` | H, revue et 14 exécutions indépendantes |
| H | `f0ebd66168f004fa2ed1c119ca63222fc6d5e287` | `c8ace33` | coordinateur, références et fichiers restaurés |

Les correctifs issus des revues traitent des défauts reproduits : grand index de
lecture, LF final/revision exacte, réhydratation après projection d’un message,
propagation des erreurs durables, budget du rendu final, schémas non sélectionnés,
et ancien tour facultatif affamant la preuve. Les ressources/caches/sessions et
périmètres sont décrits dans [les règles de coordination](../parallel_development.md).

## Diff publié et vérifié

Le [patch des éléments publics](wave1_code.patch) compare la base `bf22665` au code
`0536cdf` (les documents de reçu suivants n’en changent pas le contenu). Il couvre
30 chemins : sources, tests, exemples, Nimble et CI. Empreinte SHA-256 :
`c3f2f873f190f70aae9a7da437057faeba772bbaf3668760123a69f46cfe48e0`.
Appliqué à une extraction isolée de la base, chaque fichier résultant a été
comparé octet pour octet au candidat. Le diff de PR inclut aussi les documents et
reçus publics ; aucun bundle ou contenu privé n’est dans ces commits.

## Contrôles et portée des preuves

- Première passe combinée : `nimble test`, **734 contrôles réussis**, avant les deux
  derniers contrats ajoutés (échec du stockage et ancien tour facultatif).
- `sdk_acceptance`, `sdk_async_acceptance`, `sdk_installation_acceptance`,
  `sdk_convergence_acceptance`, `sdk_cli_acceptance`, `sdk_profile_acceptance`,
  `sdk_capabilities_acceptance` : réussis ; `nimble examples` et compilation native
  minimale réussis. Les derniers changements de contexte sont en plus qualifiés
  par les tests ciblés et la recette installée ci-dessous.
- Tests finaux ciblés : F1 six contrats ; F2 sept contrats offline/standard ;
  F3 cinq contrats. F3 a aussi recompté 3 329 budgets UTF-8 et revu le maintien des
  paires d’outils lors de l’éviction d’un ancien tour.
- Q : 14/14 programmes installés sur son candidat ; H : 14/14 indépendants sur
  `6fc91d0` ; coordinateur : 14/14 sur `1496a59`, après `e08dcdb`/`0744a09`.
  [Reçu et preuves](wave1_consumer.md), sans import interne ; source d’installation déplacée, sans dépendance à son emplacement initial.
- Contrôles complets et CI sont rejoués sur le résultat final ; leur reçu exact,
  distinct des passes précédentes, est tenu dans #10 et la PR.

Les décisions de modèle sont des fixtures. Les commandes, Git, stockage, arrêt de
processus, reprise et artefacts utilisent de vrais effets locaux. Cela ne prouve
ni amélioration du raisonnement d’un modèle ni résultat de pilote utilisateur.
F1 qualifie capture/arrêt de groupe POSIX et verrou coopératif, pas un sandbox
réseau général. L’hôte réingère explicitement les sources F2 modifiées et rattache
la configuration après reprise. Le budget est une estimation selon le compteur
documenté, pas une promesse sur un tokenizer réel.

## Héritage clôturé et limites

[Le reçu H](heritage_wave1.md) et son [inventaire](heritage_wave1_sources.json)
comptent 154 reçus : 150 sources closes par empreinte (8 intégrées, 68 équivalentes,
74 écartées avec raison) et quatre origines introuvables sans empreinte de contenu. Comparaison de 6 569 fichiers/liens,
restauration des bundles et fichiers ; 24 337 fichiers/liens d’archives vérifiés.
Archive définitive privée readonly : `/opt/NimAgentLibrary-archives/20261117-wave1`.
La sauvegarde originale `build/recovery-20261117` reste protégée.

Seuls cinq clones inactifs ont été retirés après restauration et revue distincte :
`/opt/bNimAgent.back` et les quatre `source` de fixtures CLI précisément nommés au
reçu. Dépôts Git communs, worktrees actifs et sauvegardes restent présents.
Les quatre chemins non examinés faute de présence restent : `/opt/nimagent-cz-compat`,
`/opt/nimagent-cz-sdk`, `/opt/NimAgentLibrary/.worktrees`,
`/tmp/nimagent-wt/validate-deep-source-discovery`. Aucune exhaustivité au-delà des
empreintes et emplacements accessibles n’est revendiquée.

Mémoire éditable, MCP et délégation SDK sont les missions ultérieures cadrables ;
leurs contrats restent à décider. Ils ne bloquent pas la livraison de cette vague.
