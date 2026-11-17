# Recette consommateur — vague 2

Qualification intermédiaire M et socle commun : **10 exécutions installées
réussies**, cinq programmes dans les profils offline et standard, avec Nim 2.4.0
sur Linux amd64. MCP, délégation et composition seront qualifiés séparément après
réception de leurs candidats ; cette preuve intermédiaire ne clôt pas la vague.

`tests/wave2_acceptance.py` résout une révision complète, prend SDK, fixtures et
contrats dans cette unique archive Git, installe avec un répertoire Nimble isolé,
déplace la source d’installation puis compile dans un projet extérieur, sans
`--path:src`. Les [mesures](wave2_consumer_evidence.json) portent sur
`656910aa0e79d3ba249456c9ffcddc205ad0b671`. Les empreintes des consommateurs, modules analysés,
tailles, durées, bibliothèques et sorties sont consignées. Aucune inférence réelle
ni service payant. Les fixtures ne démontrent pas un gain de raisonnement.

## Réception et revue M

Q a relu le candidat `3f64b1f9ccccda2a1fb845768734820a450946e0`, ses cinq
contrats, son exemple et ses documents ; aucun défaut bloquant établi. Les cinq
contrats auteur passent depuis le paquet installé dans les deux profils. Ils
couvrent les deux vrais processus concurrents, dont un seul peut modifier la
révision attendue (l’autre est explicitement occupé ou périmé), les portées,
l’invalidation ciblée, les retraits, le retour à d’anciens octets et l’agent générique.

Un consommateur indépendant vérifie reprise dans un autre processus avec grant
projet explicite et refus du scope privé, CAS périmé sans écrasement, dérivés directs
et transitifs périmés après correction d’une source, conservation d’un indépendant,
retrait avec historique fidèle et refus de réutiliser une ancienne sélection.
Les messages et manifestes préparés restent inchangés ; la nouvelle préparation
porte la nouvelle révision. Modifier le ledger retourné par `memoryEvidence` ne
modifie pas les preuves persistées. L’hôte fournit explicitement les sources ;
aucune surveillance automatique des fichiers n’est revendiquée.

## Imports et dépendances

| Programme | Imports SDK explicites | Modules SDK / totaux offline | Standard |
|---|---:|---:|---:|
| Premier agent, neuf lignes | 1 (`nimagent`) | 37 / 125 | 56 / 158 |
| Mémoire CRUD seule | 1 (`nimagent/memory`) | 26 / 112 | 26 / 120 |
| Contrats mémoire + contexte seul | 2 (`nimagent/context`, `nimagent/memory`) | 27 / 117 | 27 / 125 |
| Cinq contrats mémoire auteur avec agent | 2 | 39 / 134 | 58 / 162 |
| Réouverture du quota partagé | 1 (`nimagent`) | 37 / 126 | 56 / 158 |

La mémoire seule n’analyse ni Agent ni son runtime. Le premier agent n’analyse
aucune des extensions mémoire éditable, MCP ou délégation. Aucun parcours mesuré
n’analyse SQL, Deep, lab ou l’application Code Zero. Offline exclut HTTP/OpenSSL
et mémoire vectorielle ; `ldd` exclut libssl et libsqlite. Standard conserve les
fournisseurs et le vectoriel historiques de la façade. La mémoire et le contexte
seuls peuvent analyser la compatibilité HTTP stdlib existante en standard.
Aucun paquet Nim tiers, base vectorielle ou service mémoire n’est nécessaire.
Les tailles et durées locales ne sont pas des garanties de performance.

## Fondation commune et limites

Le raccordement `801e6806d3cf61c2aa1f424561aeeebd4c6241cf` a aussi été relu.
La recette publique de quota réserve un slot sur deux, ferme le backend, récupère
la session dans un nouveau contrôleur, puis lui attribue un registre neuf de cinq
slots : le plafond durable de deux et la réservation précédente restent l’autorité.
Un deuxième slot est accepté, un troisième refusé. Le risque supposé à la lecture
de `bindBudget` n’a pas été confirmé : `newAgent` restaure déjà le registre partagé.
Aucune correction commune supplémentaire n’a été demandée pour ce cas.

Les garanties de mémoire sont celles du verrou et du backend fichier existants,
qualifiés ici sur POSIX ; les grants applicatifs ne sont pas une sandbox contre
l’hôte. Le catalogue est reconstruit à chaque opération, sans preuve de performance
sur de grandes collections. La conservation historique n’est pas un effacement
sécurisé. Les tests anciens F1/F2/F3 et la CI verte de la base `10deff2` restent des
preuves historiques et ne sont pas comptés comme nouvelles exécutions de Q.

```sh
# Nim >= 2.4 sur PATH, TMPDIR extérieur au checkout
python3 tests/wave2_acceptance.py
python3 tests/wave2_acceptance.py --only memory
python3 tests/wave2_acceptance.py --source-repo /chemin/candidat --revision SHA --report build/Q/candidate.json
```

L’état opérationnel partagé reste exclusivement dans
[l’issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).
