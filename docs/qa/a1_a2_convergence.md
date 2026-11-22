# Intégration A1 et A2

| Candidat exécuté | Tâche exhaustive Nimble | Recettes complémentaires |
|---|---|---|
| A1 `a911b02c3edd224a2eef0dbe8946edf75b2df442` | 64 exécutables terminés, 798 groupes marqués OK, code 0 | 19 étapes A1 réussies, dont 28 exemples compilés et la reprise entre processus |
| A1 + A2 `4c2b340272541b9bad973cd1f946f664eecaa4a1` | 65 exécutables terminés, 806 groupes marqués OK, code 0 | 19 étapes A1 et 19 étapes A2 réussies, profils offline, standard et openai, consommateurs installés |

Dans chaque exécution, le cas facultatif du serveur de fichiers MCP Node est
`SKIPPED`. Le chemin `NIMAGENT_MCP_FILESYSTEM_JS` était absent de l’image. Les
autres contrôles MCP déterministes ont été exécutés. Les inférences payantes
sont `SKIPPED` faute de budget autorisé. Le premier essai de convergence a
échoué au chargement de SQLite. La recette finale fournit la bibliothèque à
partir de l’image Python épinglée.

La commande `bash scripts/qa/integration_ci.sh` sur un checkout propre de chacun
des deux SHA produit les journaux dans un répertoire neuf annoncé par le lanceur.
Les commandes enfants, profils, codes de sortie et empreintes SHA-256 figurent
dans le [reçu machine](a1_a2_convergence.json). La recette qualifie un bundle Git
dans un conteneur Linux amd64 sous UID 65534 avec réseau limité à la boucle
locale. Les fixtures utilisent des fournisseurs simulés. Les résultats de la
compilation installée et des essais par stratégie sont joints au reçu.

## Régressions et corrections

* A1 suspend les deux objectifs historiques qui revendiquent un même taskId.
  Sur le candidat initial, le premier héritait des étapes et concluait à la réussite.
* La réconciliation de B ne peut plus consommer une action de A ayant le même
  nom d’outil. Le callback étranger reste à zéro et l’action reste en attente.
* Un arrêt du processus après l’événement de fin d’action et avant le checkpoint
  de l’étape faisait passer un compteur à deux. Deux reprises successives gardent
  désormais le compteur à un et rendent une suspension explicite.
* Sur A2 initial, le rattachement et le changement de stratégie étaient acceptés
  avec une action non réconciliée. La réouverture récupère maintenant le refus.
* Le défaut reproduit sur la commande approuvée enregistrait son action comme
  terminée si son reçu ne pouvait être écrit. La correction laisse l’effet
  indéterminé et refuse un nouvel essai. La revue indépendante a retrouvé le
  compteur à un. Les tests couvrent également l’absence de reçu après édition.

## Dépendances et interprétation des mesures

Les consommateurs utilisent les modules de workspace via la façade opt-in.
Les nombres d’unités C du SDK compilées avant et après extraction sont les mêmes.

| Consommateur | Minimal | Offline | Standard |
|---|---:|---:|---:|
| Codeur | 42 | 32 | 45 |
| Convertisseur de durées | 34 | 24 | 37 |

Le graphe du codeur passe de cinq modules Code Zero à cinq modules de workspace.
Le convertisseur ne charge aucun d’entre eux. Les empreintes et les noms persistés
restent compatibles avec les imports historiques.

Les 33 oracles d’édition passent sur le candidat combiné. Ils inspectent les
octets des fichiers, l’index, les modes et les chemins supplémentaires. Aucun
essai n’a produit d’écriture partielle. Pour interpréter les mesures historiques
de `388c606`, les médianes suivantes distinguent les écritures et les refus.

| Stratégie | Écritures / refus | Proposition médiane en octets, écriture / refus | Temps médian en ms, écriture / refus |
|---|---:|---:|---:|
| Exact | 6 / 5 | 145 / 142 | 73,02 / 14,55 |
| Patch | 7 / 4 | 301 / 289 | 78,17 / 16,47 |
| Hashline | 7 / 4 | 193 / 191 | 69,41 / 14,15 |

Le temps CPU et les allocations concernent le processus Nim. Le temps écoulé
inclut les sous-processus. La taille du schéma initial est distincte des octets
de la proposition et du schéma projeté à chaque inférence. Ces essais à actions
imposées ne mesurent pas la qualité des propositions d’un modèle.
