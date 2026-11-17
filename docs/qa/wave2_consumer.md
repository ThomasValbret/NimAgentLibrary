# Recette consommateur — mémoire, MCP et délégation

**20 exécutions installées réussies**, dix programmes dans les profils offline
et standard, avec Nim 2.4.0 sur Linux amd64. L’interop indépendante MCP est
explicitement activée dans ce reçu. Aucun appel modèle réel ou payant : les
décisions sont scriptées, tandis que fichiers, stockage, processus, interruption,
transport MCP et reprise sont réels. Ce n’est ni un benchmark de raisonnement ni
un pilote utilisateur.

Le [relevé machine](wave2_consumer_evidence.json) qualifie le snapshot
`0124f0f1240b00ae75b633625f79f3bd036f6787`, dérivé de la base figée
`10deff20f0ca3215676f31a629aa7d71c932da92`. Le runner résout le SHA complet puis
prend SDK, consommateurs et contrats dans cette unique archive Git. Il installe
avec un répertoire Nimble isolé, déplace la source d’installation et compile dans
un projet extérieur, sans `--path:src`. Chaque import public doit effectivement
se résoudre dans ce paquet installé. Le JSON consigne empreintes, modules,
bibliothèques, tailles, durées et sorties. Cette qualification locale ne remplace
pas les contrôles combinés de l’intégrateur ou la CI du main final.

## Imports et dépendances réellement observés

Le [premier agent](../../tests/consumers/wave2/quickstart.nim) conserve neuf lignes
et un import SDK, `nimagent`. Sa fixture fournisseur appartient au consommateur.
Chaque extension a un namespace public opt-in ; aucune n’est chargée par ce
premier agent ou par les parcours isolés des autres extensions.

| Programme installé | Imports SDK explicites | Modules SDK / totaux offline | Standard |
|---|---:|---:|---:|
| Premier agent | 1 : `nimagent` | 37 / 125 | 56 / 158 |
| Mémoire CRUD seule | 1 : `nimagent/memory` | 26 / 112 | 26 / 120 |
| Mémoire + préparation de contexte | 2 : `nimagent/context`, `nimagent/memory` | 27 / 117 | 27 / 125 |
| Cinq contrats mémoire avec agent | 2 : `nimagent`, `nimagent/memory` | 39 / 134 | 58 / 162 |
| Réouverture du quota partagé | 1 : `nimagent` | 37 / 126 | 56 / 158 |
| MCP : contrats consommateur | 2 : `nimagent`, `nimagent/mcp` | 40 / 131 | 59 / 160 |
| MCP : sept contrats auteur | 2 | 40 / 133 | 59 / 162 |
| Délégation : six contrats auteur | 2 : `nimagent`, `nimagent/delegation` | 39 / 132 | 58 / 161 |
| Délégation : contrats consommateur | 2 | 39 / 126 | 58 / 159 |
| Composition mémoire + MCP + délégation | 4 : façade et trois namespaces | 44 / 137 | 63 / 165 |

Les mesures comptent les modules analysés, pas les seuls symboles liés. Les
extensions ajoutent respectivement deux modules SDK à la façade pour la mémoire,
trois pour MCP et deux pour la délégation ; la composition ajoute sept modules.
La mémoire seule ne charge ni Agent ni son runtime. Aucun parcours ne charge
SQL, Deep, lab ou l’application Code Zero. Offline exclut HTTP/OpenSSL et mémoire
vectorielle ; `ldd` exclut libssl et libsqlite. Standard conserve les fournisseurs
et le vectoriel historiques de la façade. La mémoire et le contexte seuls peuvent
analyser la compatibilité HTTP stdlib existante en standard. Les graphes complets
sont dans le JSON ; les tailles et durées locales ne sont pas des garanties.

Aucun paquet Nim tiers, base vectorielle ou service mémoire n’est ajouté.
Les fixtures MCP déterministes exigent seulement Python 3 et les processus POSIX.
Le serveur officiel impose séparément Node et ses paquets npm ; il n’est jamais
installé automatiquement par le runner et ne constitue pas une dépendance Nim.

## Réception et revue indépendantes

**M — mémoire.** Q a relu `3f64b1f9ccccda2a1fb845768734820a450946e0`, ses
contrats, son exemple et ses documents. Les cinq tests auteur passent depuis le
paquet installé dans les deux profils. Un autre consommateur vérifie reprise dans
un autre processus avec grant projet explicite et refus du scope privé, CAS périmé
sans écrasement, dérivés directs/transitifs périmés après changement d’une source,
indépendant conservé, retrait et historique fidèle, ancienne sélection refusée et
nouveau contexte frais. Modifier le ledger retourné ne modifie pas la preuve
persistée. Les tests auteur ajoutent deux vrais écrivains simultanés : un seul
réussit, l’autre est explicitement occupé ou périmé ; le retour à d’anciens octets
ne réactive pas silencieusement une conclusion.

**D — délégation.** Q a relu les trois candidats initiaux puis le correctif
`482aac7ff2084196d011792422fb750447e0dbb8`. Les six contrats installés vérifient
concurrence réelle des Futures, contextes/sessions distincts, résultat corrélé au
parent, échec/partiel visibles, permissions limitées, mandat et validateur du
parent, confirmation refusée et refus explicite de `secCognitif` dans cette v1.
Le consommateur indépendant contrôle aussi un niveau `secAlways` rehaussé par
l’API publique : confirmation appelée avec l’identité parent, aucun effet exécuté.
Les résultats retournés sont détachés. Les plafonds finis sont préalloués avant
lancement, jamais remboursés après usage inconnu, et restent après reprise.

Les délais distinguent demande d’annulation et arrêt confirmé après fin réelle
des Futures, y compris un callback de lecture déjà en cours. Un callback hôte
arbitraire qui ignore les délais ne peut être tué sûrement dans ce processus :
la durée d’attente de `awaitStopped` n’est pas alors bornée. Les tests interrompent
aussi réellement un processus : reprise sans relance, effet/usage indéterminés
conservés ; une réponse reçue avant interruption reste disponible même si l’arrêt
n’avait pas encore été confirmé. Aucune écriture de workspace n’est déléguée.

**X — MCP.** Les sept contrats auteur élargis du candidat corrigé
`952bc7b0b614decdacbd8160431f65266ad87e85` et le consommateur indépendant
passent dans les deux profils. Ils couvrent protocole **2025-06-18**, initialisation,
découverte/pagination, réponses hors ordre corrélées, notifications, mandat commun,
erreurs connues distinctes d’un résultat négatif, invalidation des outils, processus
absent, messages incomplets/maltypés, bornes JSON/stdout/stderr et délais. L’arrêt
du groupe et l’absence d’effet différé d’un descendant sont testés. Un effet écrit
avant perte de réponse reste indéterminé, sans rejeu. La revue de source X relève
de M ; Q qualifie ici ses consommateurs et le résultat corrigé de cette revue.

L’interop indépendante lit les octets attendus via
`@modelcontextprotocol/server-filesystem@2025.8.21`, avec Node **22.21.1**,
`@modelcontextprotocol/sdk@1.17.0` et `zod@3.25.76`. Q a effectué un `npm ci`
isolé à partir du lock versionné, vérifié les versions réellement installées,
l’empreinte du lock de cette installation et celle du JS exécuté. Seul
`read_text_file` est exposé, aucune écriture ; fermeture confirmée. Le serveur
annonce `secure-filesystem-server / 0.2.0`, distinct de la version du paquet npm.
Ce serveur daté est une fixture d’interop identifiée, pas une recommandation de
déploiement ; le précheck de registre antérieur avait expiré sans verdict.

**Fondation.** Le consommateur de quota ferme le backend après un slot consommé
sur deux, rouvre la session et fournit un registre neuf de cinq slots : plafond
durable de deux et réservation antérieure restent l’autorité. Un slot supplémentaire
est accepté, le suivant refusé. La recette MCP a aussi reproduit un défaut du
premier raccordement : après une inférence reçue puis un effet sans réponse,
`RunResult` perdait l’usage pourtant connu. Le correctif
`4297d3e43f55dadf205803a634f945b9c7acd332` est qualifié indépendamment : tour
préalable de cinq tokens, nouveau tour de huit, cumul Agent treize mais résultat
du seul run huit/reporté, un seul effet et une action indéterminée au journal.
Ces tokens sont ceux de la fixture, sans facturation réelle.

## Composition utile dans deux processus et sessions

Le [consommateur composé](../../tests/consumers/wave2/composed.nim) écrit réellement
un fichier à 41, conserve le constat avec sa provenance, un dérivé et un indépendant,
puis ferme la première session. L’hôte modifie le fichier à 42. Un second processus
retrouve le constat projet et délègue deux vérifications bornées avec contextes
explicitement différents ; aucune histoire privée de session n’est transmise.
Les fournisseurs scriptés vérifient les octets reçus ; ils ne démontrent pas la
qualité d’un raisonnement réel.

Un outil MCP local lecture seule lit ensuite le fichier approuvé avec **le chemin
seul dans les arguments** : la valeur 42 provient des octets lus par le serveur.
Les mêmes octets sont réobservés, le constat corrigé par CAS et le dérivé périmé ;
l’indépendant demeure courant. Une nouvelle préparation porte 42, les anciennes
sélections et l’historique restent à 41. La reprise du journal de délégation ne
relance ni enfant ni effet MCP ; les réservations de deux inférences/deux POST et
un outil restent chargées. Pour réhydrater ce journal, la recette rattache
explicitement `storage = backend` au constructeur, en plus de la session récupérée.

D a relu les consommateurs Q et reproduit indépendamment mémoire/délégation/quota
et la composition à vrai fichier ; le dernier garde exige aussi une liste de
modules SDK non vide et la résolution de chaque import dans le paquet isolé.
Les vingt exécutions finales ci-dessus portent sur les correctifs combinés.

## Reproduction et limites

Avec Nim >= 2.4 sur PATH et TMPDIR extérieur au checkout :

```sh
python3 tests/wave2_acceptance.py
python3 tests/wave2_acceptance.py --only memory
python3 tests/wave2_acceptance.py --source-repo /chemin/candidat --revision SHA --report build/Q/candidate.json
```

Le premier appel utilise les fixtures Python et marque l’interop indépendante
ignorée ; il ne prétend pas l’avoir vérifiée. Pour reproduire le présent reçu,
installer explicitement le lock dans un préfixe neuf, sous Node >=22 :

```sh
mkdir -p build/Q/independent
cp tests/fixtures/mcp/independent/package*.json build/Q/independent/
npm ci --prefix build/Q/independent --ignore-scripts --no-audit --no-fund
python3 tests/wave2_acceptance.py --interop-server build/Q/independent/node_modules/@modelcontextprotocol/server-filesystem/dist/index.js
```

Les grants sont applicatifs, pas une sandbox contre l’hôte. La mémoire reconstruit
son catalogue à chaque opération et exige une réobservation explicite des sources ;
aucun watcher, consolidation cachée, effacement sécurisé ou performance sur de
vastes collections n’est promis. Les budgets de contexte restent estimés ; les
quotas de délégation comptent des opérations, pas un coût monétaire exact. Les
fournisseurs personnalisés doivent respecter le registre de POST fourni. Les
contrôles locaux POSIX ne sont pas présentés comme une qualification multiplateforme.
La CI verte de la base et les anciens contrôles F1/F2/F3 restent des preuves
historiques, sans être comptés comme rejoués par Q. Aucun nettoyage d’archives ni
modification de runtime, façade, Nimble ou CI par Q.

L’état opérationnel partagé reste exclusivement dans
[l’issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).
