# Recette consommateur — vague F1/F2/F3

Les **14 exécutions installées passent**, soit sept programmes dans les profils
offline et standard, avec Nim 2.4.0 sur Linux amd64. La recette installe un snapshot
Git dans un répertoire Nimble isolé, déplace les sources d’installation puis
compile les consommateurs dans un projet extérieur, sans `--path:src`.
Les [preuves mesurées](wave1_consumer_evidence.json) donnent les imports,
modules analysés, tailles, bibliothèques liées, durées, sorties et empreintes des
programmes réellement exécutés. Aucun service modèle ou appel payant n’intervient.

Le snapshot SDK testé est `a19e190dfe7175f8b8d416f2f9ef49d7a428b3cd` sur la
branche de recette Q, issue de `bf22665ece77d7149dbe61df959a6024bf6b26f3`.
Son arbre `src/` est identique au candidat intégrateur
`7c707fe24c2fc06372014ad38b8bbf5e130df79c`. Les consommateurs Q sont copiés
séparément ; leur empreinte exacte figure dans chaque résultat. Ce reçu décrit
cette qualification locale, sans préjuger de la fusion ou de la CI finale.

## Imports et dépendances mesurés

Le [premier agent](../../tests/consumers/wave1/quickstart.nim) reste en neuf lignes
avec un seul import SDK, `nimagent`. `provider_fixture.nim` appartient au projet
consommateur : il émet une demande d’outil puis confirme `42`. Le parcours des
outils ajoute le point d’entrée public opt-in `nimagent/worktools`. Le contexte
se compose depuis `nimagent`, ou seul depuis `nimagent/context` sans Agent/runtime.
Aucun consommateur n’utilise de sous-module interne.

| Programme installé | Imports SDK explicites | Modules SDK / totaux offline | Standard |
|---|---:|---:|---:|
| Premier agent + outil addition | 1 | 37 / 125 | 56 / 158 |
| Exemple de procédure F3 | 1 | 37 / 124 | 56 / 157 |
| Cinq contrats F3 | 1 | 37 / 131 | 56 / 160 |
| Contrats outils F1 | 2 | 44 / 135 | 63 / 164 |
| Contexte seul, namespace public | 1 | 25 / 109 | 25 / 118 |
| Contrats contexte F2, agent générique | 1 | 37 / 124 | 56 / 157 |
| Composition F1 + F2 + F3 | 2 | 44 / 135 | 63 / 164 |

La mesure de départ Q/F3 était de 35 modules SDK offline et 54 standard pour
`import nimagent` : le raccordement de contexte ajoute deux modules SDK légers.
L’opt-in outils ajoute sept modules SDK à cette façade. Aucun parcours mesuré ne
charge l’application Code Zero, Deep, `lab` ou SQLite. Le profil offline exclut
HTTP/OpenSSL et mémoire vectorielle ; `ldd` exclut aussi libssl et libsqlite.
Le profil standard conserve les capacités existantes du SDK. En particulier,
`nimagent/context` peut analyser `std/httpclient` via `async_compat` en standard :
son nom de namespace ne prouve pas l’absence de HTTP. L’absence est vérifiée en
offline. Aucun paquet Nim tiers, base vectorielle ou service extérieur n’est
nécessaire à ces recettes. Les outils et leurs fixtures utilisent Git, Python 3
et les processus POSIX locaux ; la compilation requiert la chaîne C habituelle.
Les tailles et durées consignées ne constituent pas des seuils de performance.

## Réception et revue indépendante

**F1 — outils.** Le consommateur extérieur vérifie lecture/recherche bornées,
offset de ligne `high(int)`, CAS périmé refusé sans écraser le fichier, puis édition
valide. Il distingue succès, code de sortie 9, délai dépassé et limite de sortie ;
il vérifie stdout/stderr séparés, aperçus bornés et artefacts complets. Un enfant
de processus interrompu ne peut effectuer une écriture différée. La modification
des arguments approuvés et la lecture d’un artefact d’une autre session échouent.
Après une vraie exécution procédurale dont le résultat englobant est externalisé
à 64 octets, fermeture/réouverture du FileStorageBackend et reconstruction de
`newWorkTools` permettent la lecture standard de l’artefact autorisé. Une panne
de stockage provoquée sur le backend public lève `StorageError`, sans édition.

La revue Q du candidat `6519bfd2251ff905ad40b7f46de18c2a035fec6a` a reproduit
un débordement pour `startLine = high(int)`, corrigé par
`3103bbb2350b014cf42bbc9b4419d62603efc4e9`. La composition a ensuite établi
qu’une lecture complète omettait le LF final malgré la révision du fichier complet.
Le correctif `7c707fe24c2fc06372014ad38b8bbf5e130df79c` conserve ces octets et
compte leur coût ; Q vérifie désormais que l’ingestion des octets complets porte
exactement la révision annoncée. Ce correctif propage aussi les erreurs durables
de stockage. Les recettes vertes ci-dessus portent sur le résultat corrigé.

**F2 — contexte.** Le consommateur retrouve `LIVE_VALUE` à la ligne 132 d’une
source de 170 lignes, exclut sources hors scope et hors sujet, réserve le schéma
réellement sélectionné et expose inclusions/omissions/révisions. Il balaie quatre
budgets : succès borné ou refus explicite sans messages. Une mutation du schéma
initial ou de la source pendant une inférence préparée ne change pas cet
instantané. L’appel suivant de l’agent générique via `useContext` reçoit la nouvelle
révision. Le stockage partagé conserve manifestes et révisions historiques.

Ces preuves couvrent les helpers `b42314d346602a023ac6ec7330ab386097e784be`
et raccordements `726db0d18aa218eee0facc62dafab2b9dfbf5180` /
`1796ef9a652b37869f41351f619c4c51fd576c5d`, dont la correction de réservation
du schéma après sélection, également revue par l’auteur F3. Le budget est une
**estimation documentée** du SDK (octets UTF-8, enveloppes et schémas), pas un
comptage exact du tokenizer d’un fournisseur. Les tokens déclarés par la fixture
ne prouvent aucune facturation réelle. L’application publie explicitement les
octets autorisés et non tronqués dans `putContextSource` ; aucun observateur
automatique de tous les fichiers n’est revendiqué.

**F3 — procédures.** Q a relu les trois fichiers du candidat
`317761e0e378fd4a9d35741e4e33473a299c0937`, puis exécuté l’exemple public de
49 lignes et les cinq contrats dans les deux profils. Ils couvrent le chemin
direct sans modèle, le changement de branche après contradiction, une décision
scriptée uniquement à l’étape incertaine, l’arrêt/reprise sans répétition d’un
effet confirmé et un vrai crash laissant un effet indéterminé durant deux
reprises avant réconciliation explicite. Aucun runtime, stockage ou DSL ajouté.
Le reçu local ne garantit pas exactly-once sur un service extérieur.

**Composition.** Un même agent, registre/dispatch, session et backend effectuent
six appels d’outils et deux inférences scriptées : lecture autorisée complète,
sélection d’une preuve tardive valant 41, commande indépendante donnant 42,
réparation CAS, arrêt après confirmation, fermeture/réouverture, restauration du
checkpoint, relecture et décision sur la nouvelle révision 42. La réparation
confirmée n’est pas répétée. L’ancien instantané et ses fragments restent en 41 ;
les reçus d’usage ajoutés au manifeste conservent sa sélection. Les budgets de
tâche et d’inférence communs sont vérifiés. Ce scénario ne mesure ni amélioration
du raisonnement réel ni expérience utilisateur réelle.

## Reproduction et limites

Avec Nim >= 2.4.0 sur PATH et un TMPDIR extérieur au checkout :

```sh
python3 tests/wave1_acceptance.py
python3 tests/wave1_acceptance.py --source-repo /chemin/du/candidat --report build/Q/candidate.json
python3 tests/wave1_acceptance.py --only composed
```

`--baseline-only` et `--worktools-only` permettent de vérifier les phases
intermédiaires. Les preuves nouvelles sont ces 14 exécutions ; les 718 contrôles
historiques et les autres profils CI ne sont pas présentés comme rejoués par Q.
Le scénario de composition est volontairement plus détaillé que le quickstart
pour rendre les contrats observables. Les attributions et décisions communes
restent dans l’[issue #10](https://github.com/ThomasValbret/NimAgentLibrary/issues/10).

## Requalification de l’intégrateur

Après le correctif de priorité entre ancien dialogue facultatif et preuve utile
(`e08dcdb`) et son test de régression (`0744a09`), la recette complète a de nouveau
réussi **14/14** sur le snapshot `1496a594ee2ae0ee1752ce46f199c67b4dad4237`.
Les décomptes d’imports ci-dessus sont inchangés. Le relevé machine conserve
la preuve initiale Q et ce nouveau reçu séparément. La revue distincte H a aussi
réexécuté les 14 programmes sur `6fc91d0`, avant ce dernier correctif ; F3 a revu
et revalidé le correctif et les sept tests de contexte offline/standard.

La recette finale exige les sept programmes ; une suppression d’exemple F3 ne
peut plus réduire silencieusement la couverture. Installation et copies des
programmes proviennent du même SHA résolu, même si la branche avance ensuite.
