# Livraison de vague 2 — mémoire, MCP local et délégation bornée

Les trois extensions sont composables depuis le paquet installé, sur les messages,
stores, fragments, budgets, dispatch et journal existants. Le premier agent reste
neuf lignes et `import nimagent`. La composition utilise quatre imports publics,
sans chargement implicite des extensions inutilisées ni dépendance Nim tierce ajoutée.

Base inspectée et figée : `10deff20f0ca3215676f31a629aa7d71c932da92`.
La [CI distincte de main de la vague 1](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44122397520)
a été vérifiée **réussie**, clôturant le reçu qui la signalait encore en cours.
Les travaux ont utilisé `wave2/integration` et les worktrees isolés de M/X/D/Q.
Clôture relevée au démarrage de vague 3 : main `74c8336fe51fdcd8b5443b1694d9ed21c19283d7`,
[run distinct44158782191](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44158782191)
terminé avec succès ; la réussite est vérifiée séparément de la CI de PR.
Le SHA de fusion, la PR et les résultats finaux des contrôles communs sont consignés
par l’intégrateur dans [l’issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10),
source opérationnelle unique. Ce rapport conserve les contrats et preuves de la vague.

## Fonctionnalités et API

| Lot | Point public et fonctions | Implémentation réutilisée / comportement vérifié |
|---|---|---|
| M mémoire durable | `nimagent/memory` ; `openMemory`, `observeMemorySource`, `createMemory`, `readMemory`, `searchMemory`, `updateMemory`, `withdrawMemory`, `invalidateMemory` | même FileStorageBackend/verrou/catalogue de fragments et EvidenceLedger ; CAS interprocessus, provenance, portées session/mission/projet explicitement accordées, retrait/historique et invalidation ciblée |
| M contexte actuel | `memoryContextStore`, `memoryScopes`, `memoryContextRequest`, `memoryEvidence` ; agent via `nimagent` | adaptateur du contrat existant, sélection F2 ; une ancienne révision ne revient pas silencieusement, les préparations antérieures restent fidèles |
| X client MCP | `nimagent` + `nimagent/mcp` ; `connectMcpStdio`, `listMcpTools`, `discoverMcpTools`, `close` | stdio interactif borné, outils du registre/dispatch communs, allowlist et permissions hôte ; résultats/erreurs/effets inconnus distincts, fermeture vérifiée |
| D délégation | `nimagent` + `nimagent/delegation` ; `newDelegator`, `startDelegation`, `awaitDelegation`, `requestCancellation`, `awaitStopped`, `resumeDelegation` | Agent/runResult, sessions et journal existants ; un niveau/deux enfants, contexte F2 explicite, lecture locale, résultats/preuves/limites typés et reprise sans relance |

Les guides et contrats sont [mémoire](../editable_memory.md),
[MCP](../mcp_local.md), [délégation](../bounded_delegation.md), et
`docs/contracts/{editable_memory,mcp,delegation}.md`.
Les ExperienceCard restent les essais vérifiés spécialisés existants. Une fiche
mémoire peut les citer par observation explicite de `cardToText` et provenance ;
aucune seconde implémentation d’applicabilité n’est créée ni imposée à la mémoire.

## Imports et dépendances mesurés

| Parcours installé | Imports SDK explicites | Modules SDK offline / standard |
|---|---:|---:|
| Premier agent | 1 : `nimagent` | 37 / 56 |
| Mémoire CRUD seule | 1 : `nimagent/memory` | 26 / 26 |
| Mémoire avec agent | 2 | 39 / 58 |
| MCP avec agent | 2 | 40 / 59 |
| Délégation avec agent | 2 | 39 / 58 |
| Composition M/X/D | 4 | 44 / 63 |

Ces nombres comptent les modules analysés, pas le poids lié. Aucun parcours ne
charge SQL, Deep, lab ou l’application Code Zero. Mémoire seule n’importe pas
Agent/runtime, fournisseur concret ou vectoriel. Standard via la façade conserve
ses fournisseurs/vectoriel préexistants et la compatibilité HTTP stdlib ; offline
vérifie l’absence de HTTP/OpenSSL et de vectoriel. Les namespaces ne remplacent
pas une mesure : les listes transitives sont dans les
[preuves installées](wave2_consumer_evidence.json).

Le client MCP ne nécessite pas Node pour compiler. Le serveur est une dépendance
opérationnelle distincte ; les fixtures déterministes utilisent Python 3.
L’interop locale qualifiée emploie **MCP2025-06-18**, serveur npm officiel
**filesystem2025.8.21**, SDK **1.17.0**, Zod **3.25.76**, Node **22.21.1**.
Les versions réellement installées, le lock et le JS exécuté sont contrôlés.
Le serveur annonce `secure-filesystem-server/0.2.0` : ce n’est pas sa version npm.

Le lock de développement est sous `tests/fixtures/mcp/independent/`. Une première
résolution non verrouillée avait produit des schémas invalides ; les versions ont
été fixées sans affaiblir le client. Le précheck de registre a expiré sans verdict,
ce qui n’est aucune certification. La version serveur datée est une fixture
d’interop identifiée, pas une recommandation de déploiement.

La CI installe explicitement Node et ce serveur hors checkout, puis active l’interop.
`nimble wave2_acceptance` utilise par défaut les fixtures sans installation npm
cachée ; l’option `--interop-server` active la recette indépendante. Hors variable
explicite du serveur, son test source est marqué ignoré et ne constitue pas une preuve
d’interop. Aucun de ces outils n’est ajouté aux dépendances obligatoires du paquet Nim.

## Garanties et limites effectivement vérifiées

**Mémoire.** Une autre session dans un autre processus retrouve une fiche sous
grant explicite. Deux écrivains sur la même révision ne se remplacent pas : un
réussit, l’autre est périmé ou occupé. Corriger/réobserver invalide les dépendants
directs/transitifs, préserve l’indépendant et conserve les anciennes révisions.
Retrait et invalidation enlèvent la fiche des recherches/contexte actuels.
Revenir aux anciens octets ne ressuscite pas une conclusion silencieusement.
Les snapshots préparés restent immuables. L’hôte réobserve les sources ; aucun
watcher/consolidateur permanent. Collections modestes, reconstruction synchrone,
texte de fiche 32 KiB maximum ; retrait n’est pas effacement sécurisé.

**MCP.** Le transport stdio UTF-8 délimité par lignes suit la
[version officielle choisie](https://modelcontextprotocol.io/specification/2025-06-18/basic/transports).
Initialisation/négociation stricte, pagination, corrélation concurrente et
notifications sont testées. Les descriptions/instructions/annotations serveur
ne confèrent aucune autorité ; l’hôte choisit noms, permissions et mandat.
Transport avant envoi, erreur JSON-RPC/outil et résultat fonctionnel négatif sont
exposés distinctement. Après envoi, une réponse perdue/inexploitable conserve un
effet indéterminé sans retry. Les bornes JSON, stdout/stderr, délais et fermeture
du groupe sont vérifiées, y compris un descendant qui devait écrire plus tard.

Cette première version ne fournit pas HTTP, ressources/prompts, roots, sampling
ou elicitation ; les requêtes non négociées sont refusées. Les résultats restent
des données passives ; validation complète d’outputSchema et interprétation métier
ne sont pas promises. Qualification Linux/POSIX et un event loop, sans sandbox OS
ni garantie contre un descendant sortant volontairement du groupe.

**Délégation.** Deux lectures/analyses progressent avec sessions/contextes distincts,
sans historique privé parent implicite. Les outils intersectent allowlist, mandat,
validateur et confirmation parent ; écriture/réseau et `secCognitif` sont refusés.
Les plafonds finis parent/enfants portent sur inférences, POST et démarrages d’outils.
Les quotas entiers sont réservés avant lancement, jamais remboursés après un inconnu,
et conservés après reprise/concurrence. Ce n’est pas un plafond monétaire ou un
pool global de tokens exacts. Les fournisseurs respectent le contrat existant de
réservation des envois ; aucune qualité de raisonnement réelle n’a été mesurée.

L’annulation ferme les gardes avant de nouveaux effets. Elle reste une demande
pendant un Future déjà actif ; l’arrêt est confirmé seulement après son drainage.
Un callback hôte qui ignore son délai peut prolonger `awaitStopped` ; aucun kill
arbitraire de code Nim dans le processus partagé n’est revendiqué. Les callbacks
détachés hors runtime ou faussement déclarés en lecture seule ne sont pas sandboxés.
Une reprise relit les résultats, preuves et compteurs reçus ; elle ne relance aucun
enfant/effet confirmé et conserve l’inconnu. Le backend doit être explicitement
rattaché au constructeur de reprise pour réhydrater aussi le journal.

## Livraisons et revues distinctes

Les quatre sous-agents ont réellement été lancés, dans la limite des quatre slots
coordinateur compris. Q a réutilisé sa session dans un nouveau worktree après M.
Les branches/worktrees restent préservés ; l’intégrateur seul pousse/fusionne.

| Lot | Commits auteur | Intégration / revue |
|---|---|---|
| M | `3f64b1f9ccccda2a1fb845768734820a450946e0` | `7b081b0` ; Q a relu et exécuté les contrats depuis le paquet installé |
| X | `bc89dc614b3ec0e2dd152654991d3b9ea52c488a`, `952bc7b0b614decdacbd8160431f65266ad87e85` | `176c561`, `70f992b` ; M a reproduit le défaut, puis approuvé le correctif avec probe inchangé et interop |
| D | `a064eb8`, `0af1276`, `0a58632`, `482aac7ff2084196d011792422fb750447e0dbb8` | `848754b`, `1542199`, `ad479b2`, `bbcf6fa` ; Q a relu/qualifié autorité, budgets, délais et crashs |
| Q | commits consommateurs puis `0f4439ca3853dd872999aeedc8bb1004915772b7` | `51a8acc`…`0c7156b` ; D a relu et exécuté huit recettes indépendantes, puis les correctifs de preuve |
| Commun | coordinateur `801e680`, `4297d3e` | M/Q ont relu et exécuté batch/quota/annulation/inconnu/usage conservé |

Les revues ont corrigé des défauts reproduits : JSON valide mais incomplet causant
un SIGSEGV MCP, résultat inexploitable faussement terminal, contrôle parent à
préserver, usage connu perdu après suspension, et composition dont un simple écho
ne démontrait pas un changement de source. Les suspicions infirmées par une recette
publique n’ont pas entraîné de modification inutile.

## Preuves et diff

- Première suite source combinée `nimble test` : **758 contrôles réussis, zéro échec**,
  avec le serveur indépendant explicitement installé et activé.
- M : cinq contrats dans chacun des profils offline/standard, vrais écrivains et
  reprise dans un autre processus ; exemple public exécuté deux fois.
- X : sept contrats regroupés dans chacun des profils, avec 17 variantes init,
  21 découverte et 38 effet/réponse ; interop indépendante et probe original rejoués
  par M après correction, sans crash, une action indéterminée et arrêt confirmé.
- D : six contrats dans chacun des profils, quatre exécutions installées auteur,
  puis revue/consommateur Q ; trois fenêtres de crash réelles et reprise sans replay.
- Commun : quatre contrats ciblés étendus. La consommation connue 8 et un zéro
  explicitement rapporté après un run antérieur restent fidèles ; Q vérifie aussi
  cumul Agent13, résultat du seul run8 après un tour5, effet réel unique.
- Q : **20/20 exécutions installées**, dix programmes × deux profils, snapshot
  `0124f0f1240b00ae75b633625f79f3bd036f6787`. L’arbre `src/` du résultat intégré est
  identique : `cc7d3ee1911b4773dce9062eb9d9d109e60bdbe9`.

La [composition](../../tests/consumers/wave2/composed.nim) conserve un constat41,
ferme la session, modifie réellement le fichier à42 puis démarre un autre processus.
Deux vérifications sont déléguées avec contextes distincts. MCP lit le fichier avec
le chemin seul, sans la valeur attendue dans ses arguments. La mémoire est corrigée
par CAS avec ces octets, le dérivé invalidé et l’indépendant préservé ; l’ancien
snapshot reste41. La reprise n’exécute à nouveau ni enfant ni effet MCP.

Le [diff de code complet](wave2_code.patch), base10deff20 → code5f4f9ba,
couvre **36 chemins** (sources/tests/exemples/Nimble/CI). SHA-256 :
`53e287732c8ebd55ff5e59b97f443afdffc4244d4919aa3aa4d87d56c089244a`.
Appliqué dans une extraction Git isolée de la base, les 36 fichiers ont été comparés
octet pour octet au candidat. Les documents de reçu ne changent pas ce code.

Les contrôles communs enregistrés sont `nimble test`, les recettes SDK/async/
installation/convergence/CLI/profils/capacités, les recettes vagues1/2, les exemples
et le binaire minimal. Leurs résultats exacts et la CI sont tenus dans #10 et la PR,
séparément des preuves historiques ci-dessus. Toutes décisions de fournisseur sont
simulées ; fichiers, stockage, transport, processus et interruptions sont réels.
Aucun appel modèle payant, campagne réelle, release ou changement de licence.

## Héritage et suites

Les archives vérifiées `/opt/NimAgentLibrary-archives/20261117-wave1` et
`/opt/NimAgentLibrary-archives/20261117-wave1-delivery` restent intactes et readonly.
Les 150 sources closes restent closes ; les quatre origines introuvables sont
inchangées dans [le reçu H](heritage_wave1.md). Aucune piste nouvelle n’a justifié
une réouverture ; aucune ancienne branche/worktree n’a été nettoyée.

Les suites éventuelles portent sur des besoins établis : grande mémoire, autres
transports MCP, outils d’écriture délégués ou qualification avec des modèles réels.
Elles exigent des contrats et preuves supplémentaires ; aucun budget API ni service
permanent n’est implicitement lancé par cette vague.
