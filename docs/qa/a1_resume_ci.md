# Lot A1 · Qualification du SDK installé, 21 novembre 2026

La base d'audit était `c59e0a1` (paquet 0.2.0). Les PR [18](https://github.com/ThomasValbret/NimAgentLibrary/pull/18) et [19](https://github.com/ThomasValbret/NimAgentLibrary/pull/19)
étaient déjà intégrées au démarrage de ce complément. La branche
`feat/a1-goal-resume-ci` part du main intégré `06aa6d80cf33da5f49e6245dc984bfb70a4bf59d`.
La [décision d'architecture](../architecture/a1_resume.md) décrit la réutilisation
du runtime et la [documentation publique](../autonomy_goals.md) décrit la migration.

## Résultats de la campagne indépendante

**PASS · 19 étapes sur 19**, code de sortie 0, sur le checkout propre
`bbfa650aa68cb1fa19de0a6fac70bdbb8fd81ecb`. Sur le VPS Linux, Docker a exécuté
le bundle du commit dans une image Nim épinglée, avec UID 65534, capacités Linux
retirées, système de fichiers racine en lecture seule et réseau limité à la
boucle locale. Les deux montages contiennent le bundle et un répertoire de
travail neuf. Le paquet compile avec Nim 2.4.0, Nimble 0.26.2 et GCC 12.2.
Les fournisseurs utilisés pour les scénarios sont simulés. Aucun fournisseur
réel ni service de production ne participe à la campagne.

| Contrôle | Résultat observé |
|---|---|
| Objectifs | 24 scénarios réussis, dont budgets de deux tâches, refus, annulation, erreur de vérification après écriture, preuve périmée, reprise v1 et checkpoint endommagé |
| Suites communes | 5 scénarios de procédures, 5 d'API simple et 8 de résultats typés réussis |
| Exemples existants | 28 binaires compilés par la tâche Nimble |
| Installation | Nimble a installé le paquet dans une arborescence vide. Un projet extérieur a compilé les deux exemples depuis `pkgs2` en profils offline, standard et openai |
| Reprise dans deux processus | Le premier processus écrit un reçu et suspend l'objectif. Le second recharge le même ID, atteint `verified_success` et contrôle que le compteur vaut toujours 1 |
| Comparaison | Même addition, même outil et même résultat 42. Deux inférences simulées et une exécution de l'outil sur chacun des parcours. L'objectif conserve en plus la référence d'action et le statut de réponse finale |
| Révision | Après une première réponse insuffisante, le vérificateur fournit la contradiction. La décision suivante reçoit ce constat, appelle l'outil et finit avec une référence d'action vérifiée. Trois inférences simulées au total |
| Campagne LLM réelle | SKIPPED, hors qualification déterministe |

Les régressions ajoutées échouaient sur `06aa6d8`. Deux objectifs empruntaient
le même identifiant de tâche, le deuxième héritait de deux étapes vérifiées et
de deux appels au lieu d'un. Relire une réponse finale faisait passer le compteur
d'inférences de un à deux. Le premier essai CI sur `05abaf2` a aussi échoué à
l'amorçage du catalogue Nimble dans le conteneur sans réseau. Le catalogue local
vide et le compilateur système suffisent à cette installation.

## Coût du parcours public

Un import, un constructeur, un appel. La déclaration de l'outil addition occupe
deux lignes Nim. En mode persistant, le backend de fichiers est un argument du
constructeur. Les vérificateurs métier et les procédures restent facultatifs.
L'exemple utilise un fournisseur simulé pour être exécutable hors ligne.

| Profil du consommateur simple installé | Modules SDK analysés | Total des modules importés analysés |
|---|---:|---:|
| offline | 38 | 125 |
| standard | 57 | 155 |
| openai | 40 | 134 |

Le décompte porte sur les chemins distincts des lignes `import: ... [Processing]`
du compilateur. Les dépendances Nim obligatoires ajoutées sont au nombre de zéro.

## Reproduction et portée

Depuis un checkout propre du candidat, exécuter `bash scripts/qa/ci_external.sh`
sur un VPS Linux muni de Docker. Pour une source à examiner, utiliser un lanceur
hôte préalablement revu. Le chemin des logs complets est affiché au lancement.
Le [reçu versionné](a1_resume_ci.json) donne le SHA, les commandes, les codes
de sortie et les empreintes SHA-256 des logs de chaque étape. Les binaires,
caches et répertoires de travail temporaires restent sur le VPS.

La fixture démontre l'acheminement du retour de vérification et le changement
d'action. La qualité du diagnostic d'un modèle réel reste à mesurer. Une
référence fournie par un vérificateur relève de l'application. La reprise après
un effet conversationnel incertain demande une réconciliation par l'hôte. Les
quotas de session et l'historique restent partagés. La CI a exercé les suites
touchées et compilé les exemples. La suite exhaustive `nimble test` et les
services distants ne font pas partie de cette campagne.
