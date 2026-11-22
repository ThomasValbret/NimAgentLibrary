# Qualification du pilote intégré

Le paquet exécuté est `0939689b618c4318cc1410526baa4e3a2f3d636c`.
La livraison cible la branche de la PR #25, à partir de
`f704bd717c63483a0b21f3b74de4bb0d8ced1928`. La référence de production du SDK
reste `main@651b5caf9e7490005bc9ed8f83983e09fa0d8103`.
Le commit de reçu ajoute uniquement les deux fichiers de qualification sous
`docs/qa/`. [PR #26](https://github.com/ThomasValbret/NimAgentLibrary/pull/26)

## Choix d’intégration

| Besoin | Brique réutilisée | Extension livrée |
|---|---|---|
| Observer le résultat d’une édition | Dispatch, mandat, verrou, empreintes et artefacts d’intention de workEdit | Feedback facultatif construit à partir du fichier relu après application. Suggestions d’ancres bornées à une cible et une révision. |
| Exécuter une commande approuvée | workCommand, argv fixé par l’hôte et lanceur de processus borné | Backend Docker Linux optionnel, contrôles cgroups et noyau avant le lancement, identifiant durable pour le nettoyage. |
| Vérifier et publier un ensemble de changements | Git, ExecutionJournal, StorageBackend fsync, oracle fourni par l’application | Candidat isolé, projection privée, manifeste d’arbre Git, création atomique d’une ref locale, récupération sur la session propriétaire. |
| Optimiser la mutation d’un fichier | Même workEdit et mêmes contrôles communs | Prototype Linux par intervalles, writev et relecture du fichier temporaire mappé. Git reste le défaut. |
| Comparer deux assemblages | ComparisonTrial, runTowardGoalSync, session, réservations de POST et événements d’inférence | Deux checkouts préparés avant la première publication, feedback et format contrôlables séparément, mesures d’édition, de contexte, de vérification et de publication. |

Le choix Docker réutilise le moteur Linux déjà présent. Les contrôles ont porté
sur le système et l’image épinglée disponibles. Le backend par clones garde une
base Git immuable et représente ajouts et suppressions par un arbre vérifié.
La publication crée une ref dédiée et laisse le checkout de départ disponible.
OverlayFS reste une alternative étudiée. Le chemin natif conserve le calcul
du postimage commun et ajoute une publication optionnelle. La façade minimale
conserve son import et son constructeur habituels. [Confinement](../confinement.md) ·
[Contrat du candidat](../contracts/candidate.md) · [Édition](../work_tools.md)

## Régressions reproduites

- Sur #25, la séquence rouge, édition, vert, nouvelle édition laissait la première
  preuve verte active. La qualification finale exécute cette séquence sur deux
  candidats. Les entrées cachées passent, le test public final échoue, le SDK
  refuse la publication et le dépôt initial conserve ses octets.
- La revue a reproduit une publication après un run à consommation incomplète.
  Le vérificateur peut attester l’arbre candidat. L’absence de consommation
  connue, un run interrompu ou une action indéterminée suspendent la publication.
- La première CI du pilote, à `4d0830d`, a échoué sur le contrôle d’arrêt du
  processus MCP. Une fixture dont le thread principal termine avant son worker
  reproduit un PID encore observable avec `stopped=true` et `exitCode=-1`.
  La correction exige la collecte du statut du fils et l’inactivité du groupe.

## Mesures et limites

Dans la fixture déterministe à deux éditions, le profil minimal demande une
seconde lecture et le profil enrichi réutilise l’observation du premier retour.
Les deux branches aboutissent aux mêmes octets. Exact et Patch passent de
1 389 à 1 721 octets cumulés de résultats d’outils pour deux propositions.
Hashline passe de 1 649 à 2 304 octets pour trois propositions, dont le même
refus volontaire d’ancre dans les deux conditions. Cette règle de relecture est
codée dans le scénario. Le comportement d’un modèle réel reste à mesurer.

Le benchmark natif comprend quatre fixtures, trois répétitions et deux
backends. La médiane du temps total diminue de 0,56 à 12,24 ms selon la fixture.
Le pic mémoire médian du processus augmente légèrement. La comparaison conserve
les coûts d’indexation et de vérification. Les compteurs absents restent nuls au
sens JSON (`null`). [Mesures et protocole natifs](native_edit/qualification.md)

Le pilote est livré avec un budget nul. Les six tâches réservées restent
distinctes des contrôles de développement. Le snapshot configuré prend en
charge Chat Completions et les fonctions. Le tarif public relevé est de
0,75 USD par million de tokens d’entrée et 4,50 USD par million de tokens
de sortie, hors conditions particulières du compte. La configuration réserve
21,931776 USD pour 72 POST éventuels. À un POST par essai, le plafond imposé
réduit cette réservation à 3,655296 USD. Les POST fournisseur de cette
qualification sont au nombre de zéro. [Protocole et commandes](../../examples/comparison/README.md) ·
[Fiche du modèle](https://developers.openai.com/api/docs/models/gpt-5.4-mini)

Les garanties de confinement supposent un hôte, un daemon et une image de
confiance, avec des sources de montage stables. Un nettoyage après interruption
peut confirmer l’arrêt des processus. Les écritures déjà effectuées sur un
montage autorisé doivent être réconciliées séparément. La suite de publication
couvre les interruptions de processus. La panne physique d’un disque et les
noyaux d’autres plateformes restent en dehors de la qualification.

## Résultats sur le paquet livré

| Contrôle | Résultat observé |
|---|---|
| CI Docker indépendante, Linux amd64, Nim 2.4.0 et Nimble 0.26.2 | PASS. Checkout propre, diff vérifié, licence et métadonnées contrôlées. |
| Suite exhaustive `nimble test` | PASS, code 0. 70 exécutables, 821 contrôles marqués OK. Le serveur de fichiers MCP Node indépendant est SKIPPED, sa fixture facultative est absente. |
| Recette A1 | 19 étapes PASS, dont 28 exemples compilés et reprise durable entre deux processus. |
| Recette A2 et paquet installé | 24 étapes PASS. Profils offline, standard et openai, installation isolée, compilation extérieure du pilote et de sa CLI, contrôles de dépendances et 33 cas du banc d’édition. |
| Confinement sur l’hôte Linux | PASS sur des processus réels. Lectures et écritures accordées ou refusées, réseau du serveur hôte inaccessible, environnement explicite, limites de durée et de capture, descendants, arrêt et réconciliation. Les statuts de sortie candidats 124 à 127 ont été distingués des pannes du lanceur. |
| Campagne de développement installée | Quatre sessions indépendantes, deux stratégies, deux tâches de développement. Vérification et publication de deux corrections. Deux régressions refusées malgré un oracle caché vert. Zéro POST fournisseur. |
| Campagne réservée | Six paires préparées. L’inférence réelle reste SKIPPED, budget autorisé nul. |

Les deux réussites ont demandé cinq tours scriptés chacune. Les deux contrôles
négatifs en ont demandé sept. Les mesures par tour, les références des preuves,
les durées de préparation, vérification et publication, les commandes et les
empreintes de logs figurent dans le [reçu machine](integrated_pilot.json).

Pour reproduire, utiliser le SHA du paquet ci-dessus dans un checkout propre,
lancer `bash scripts/qa/integration_ci.sh`, puis
`bash scripts/qa/pilot_host_ci.sh /chemin/vers/work` sur le même hôte Docker.
Les logs complets et les reçus des essais du VPS sont conservés en dehors
de Git dans `/opt/NimAgentLibrary-qualification/nimagent-pilot-qualification-0939689.tar.gz`.
Son SHA-256 est `770c6cba994bdf7901c9004de0bfead5b1cc8b03df61dc79994f3c434302362a`.
