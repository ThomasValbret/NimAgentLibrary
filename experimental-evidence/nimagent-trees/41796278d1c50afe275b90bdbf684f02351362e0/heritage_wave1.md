# Héritage — première vague, 17 novembre 2026

La première vague reprend la récupération livrée par #11 sans relancer son audit.
Révision de comparaison : `bf22665ece77d7149dbe61df959a6024bf6b26f3`.
Le [relevé des sources et reçus par empreinte](heritage_wave1_sources.json) complète
le [rapport initial](recovery_20261117.md). L’état partagé des missions reste
[l’issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10), tenue par
l’intégrateur.

## Écarts examinés

Les 6 569 fichiers/liens connus ont été comparés à leur contenu sauvegardé :
6 562 inchangés, aucun disparu, sept différences dans le dépôt principal seulement.
Ces sept contenus correspondent exactement aux blobs intégrés par #11 : manifeste
Nimble, guide de contexte, index QA, CI, test des cartes sous budget serré, contrôle
des profils et bridge de coûts Code Zero. Ils sont conservés séparément dans
`current-delta.tar.gz`. Les sources extérieures n’ont pas changé depuis leur revue.
Les références des 52 emplacements Git historiques autres que le dépôt principal
sont également inchangées.

Une recherche bornée aux 48 racines liées au projet déjà recensées n’a découvert
aucun nouveau source, patch, bundle ou fichier de preuve utile hors inventaire.
Les répertoires de compilateurs/caches et les ressources des agents actifs ne sont
pas assimilés à des sources à récupérer. Aucun nouvel apport F1/F2/F3 n’est retenu
depuis ces copies : leurs meilleures fonctions ont déjà été intégrées, ou leurs
variantes relèvent de fixtures/diagnostics conservés. La revue sémantique initiale
est réutilisée parce que le contenu est conforme ; l’équivalence n’est pas déduite
de la seule présence ou absence d’un SHA.

Les copies installées restent regroupées par paquet avec leurs empreintes de
contenu. Le registre diagnostic Chronos, moins complet que le registre actuel sur
les alias, `void` et les pragmas async, reste archivé. Cela ne transforme pas
Chronos en backend qualifié et ne rouvre pas ce lot.

## Archive définitive vérifiée

Archive privée hors `build/`, des caches et des répertoires temporaires :
`/opt/NimAgentLibrary-archives/20261117-wave1`.
Le répertoire parent protège les données privées ; les données finales sont en
lecture seule après vérification. Aucun contenu privé, bundle ou secret n’est
ajouté au dépôt.

L’archive contient une copie indépendante de
`/opt/NimAgentLibrary/build/recovery-20261117` sous `recovery-20261117`, ainsi que
le delta et les reçus privés. Empreinte SHA-256 du snapshot copié avant les
changements de permissions :
`f76b89502504c5cce7ef8b563a8fff4be2a2ed858ccb56b141020a33b3d8affa`.
Les 24 337 fichiers/liens du dossier de preuve ont été recopiés puis comparés,
sans hardlink vers les originaux. Les liens symboliques conservent leur cible
textuelle ; aucune permission n’est appliquée en suivant ces liens. Le dossier
initial sous `build/` reste conservé.

Contrôles H nouvellement exécutés :

- 53 bundles de dépôts/worktrees clonés dans un emplacement isolé ; toutes les
  références restaurées comparées aux références annoncées par les bundles.
- Diffs staged puis unstaged contrôlés et réappliqués au HEAD de chaque origine
  concernée, y compris les diffs binaires.
- `files.tar.gz` et `delta-files.tar.gz` extraits de nouveau : 6 569 fichiers/liens
  conformes, par SHA-256 ou cible de lien symbolique.
- Bundles finaux main et candidat restaurés séparément ; quatre anciens bundles
  restaurés dans une base contenant leurs prérequis, références comparées par SHA.
- Sept fichiers du delta actuel extraits et comparés au contenu de main.

Ces vérifications testent la restauration, pas le raisonnement d’un modèle. La CI
main verte de la base (718 contrôles source et recettes) est une preuve historique
réutilisée, explicitement séparée des nouveaux contrôles H. Aucune campagne réelle
ni requête modèle payante n’a été lancée.

## Clôture des sources

Chaque reçu conserve origine, empreinte précise, révision de comparaison, décision,
commits d’intégration lorsqu’applicables, contrôle et emplacement de l’archive.
Les descripteurs détaillés susceptibles de contenir des données privées restent
dans `receipt/source-descriptors.private.json` de l’archive.

| Marqueur | Signification |
|---|---|
| `revu:intégre` | Apports retenus intégrés ; commit et contenu de comparaison renseignés |
| `revu:équivalent` | Apports déjà présents, directement ou par réécriture ; preuve de contenu réutilisée et delta contrôlé |
| `revu:écarté` | Aucun apport SDK retenu, notamment fixtures métier ou diagnostics moins complets ; raison et archive conservées |
| `introuvable` | Copie non examinée : pas d’empreinte de contenu inventée et pas de clôture |

Les marqueurs portent sur l’instantané décrit, pas sur les futurs travaux d’un
dépôt actif. Le dépôt principal, son `.git` commun et les références des agents
actifs ne sont pas des candidats de nettoyage. `/opt/nimagent-cz-mission` est le
répertoire Git commun de plusieurs anciens worktrees : il reste préservé, tout
comme le worktree de récupération et tous les worktrees de la vague.

Après une seconde restauration et revue indépendante par le coordinateur,
l’archive a été scellée en lecture seule, puis les cinq clones autonomes suivants
ont été retirés. Leur HEAD, leurs références, leur état propre et chaque fichier
non-Git ont été vérifiés une dernière fois immédiatement avant le retrait.
Aucun processus n’avait son répertoire courant dans ces racines.

| Copie retirée | Fichiers non-Git restaurés/comparés |
|---|---:|
| `/opt/bNimAgent.back` | 63 |
| `/tmp/nimagent-cli-real-6ku5x1wz/source` | 225 |
| `/tmp/nimagent-cli-real-8g0533y6/source` | 225 |
| `/tmp/nimagent-cli-real-l23viu6c/source` | 225 |
| `/tmp/nimagent-cli-real-qvj69p4c/source` | 227 |

Ces dépôts n’avaient aucun worktree ni répertoire Git commun utilisé par une autre
source. Aucun fichier non-Git de ces copies n’était exclu de l’archive. Les parents
des quatre répertoires temporaires, leurs preuves et leurs paquets restent en
place. Les reçus finaux portent l’heure, l’empreinte, la restauration et cette
revue distincte ; `receipt/retirements-actual.private.json` est ajouté en lecture
seule à l’archive. Aucune suppression globale Git, branche, prune, reset ou
suppression de l’unique sauvegarde n’est effectuée.

## Copies encore introuvables

Ces quatre origines restent non examinées comme copies de travail :

- `/opt/nimagent-cz-compat` ;
- `/opt/nimagent-cz-sdk` ;
- `/opt/NimAgentLibrary/.worktrees` ;
- `/tmp/nimagent-wt/validate-deep-source-discovery`.

Les répertoires liés, métadonnées Git, patches, bundles et inventaires connus ont
été consultés. Des apports équivalents existent dans les sources sauvegardées,
mais cela ne prouve pas le contenu particulier de ces copies disparues. La piste
manquante reste leur emplacement déplacé ou un snapshot de leurs fichiers.
Ces cas n’empêchent ni F1/F2/F3 ni la recette consommateur et ne justifient pas une
déclaration d’exhaustivité globale.
