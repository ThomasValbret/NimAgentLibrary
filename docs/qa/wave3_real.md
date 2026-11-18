# Vague 3 — parcours avec modèle local

Cette campagne distingue les décisions du modèle des opérations déterministes du
banc. Le contrôle natif réussit ; les deux réparations A échouent. Le parcours B
aboutit après correction du banc. Une comparaison de lecture révèle un défaut
SDK d'identité de session, corrigé puis soumis à une nouvelle qualification.
Les résultats exacts, tentatives et révisions sont dans le
[relevé machine](wave3_real_evidence.json). La [revue indépendante Q](wave3_verification.md) et son
[audit machine](wave3_verification_real.json) vérifient ces résultats. Aucun gain général de raisonnement ou de
délégation, essai humain ou garantie monétaire n'est déduit de ces cas.

## Installation, modèle et critères

Les premiers essais utilisent le paquet installé
`74c8336fe51fdcd8b5443b1694d9ed21c19283d7`. La requalification utilise
`59807e0dfd0155d5ba6adcff9a818204f200d926`, après le correctif SDK décrit ci-dessous.
Chaque série compile les consommateurs hors checkout avec Nimble isolé, puis
avec la source d'installation déplacée. Aucun `--path:src` ni import interne
n'est utilisé pour ces consommateurs. Les sources et exécutables de la dernière
série sont hashés avant toute requête et contrôlés à nouveau au lancement.

Les critères initiaux Q sont figés en `b9e1f07c207ecb95990f2c7675e5f186e0db250e`.
Les extensions d'audit ne changent pas les réponses attendues. Le checker utilisé
pour les dernières séries est figé en
`7ca52e1a7e6c7beb9b082cfda3f2eeee296a419d`, avec un worktree détaché de lecture
pour éviter une modification pendant la campagne. Les assertions indépendantes
A restent hors du workspace modifiable et ne sont pas fournies au modèle.
Le [design de comparaison](wave3_real_comparison_design.md) est committé avant
ses deux premiers appels, puis réutilisé après le correctif SDK.

Le seul modèle est **llama3.2:latest, 3.2B GGUF Q4_K_M** :

- digest de tag : `a80c4f17acd55265feec403c7aef86be0c25983ab279d83f3bcd3abbcb5b8b72` ;
- SHA-256 du GGUF effectivement chargé : `dde5aa3fc5ffc17176b5e8bdc82f587b24b2678c6c66101bf7da77af9f7ccdff` ;
- version annoncée par le serveur : Ollama `0.40.13` ; SHA-256 du binaire : `ac31348ce57115579d57d16c7d914829199dfb281b5d43b943817cfe82f19fc1`.

Le SHA du fichier manifeste local est distinct du digest de tag, et reste identifié
séparément dans la preuve. Le hash de tout le GGUF correspond au blob du manifeste.
Le processus enfant possède exactement ce chemin `--model`, `--offline`, une
adresse loopback et zéro VRAM annoncé. Le serveur de campagne est possédé,
indépendant des serveurs préexistants, avec `OLLAMA_NO_CLOUD=1`. Le client utilise
un socket direct loopback, sans proxy d'environnement ni redirection HTTP.
Aucun poids n'a été téléchargé et aucun endpoint cloud n'a été utilisé. La version
serveur est déclarative ; son commit source n'a pas été attesté.

Paramètres fixes : température 0, `num_ctx=8192`, sortie maximale768 jetons,
retries SDK 0, transport natif `/api/chat`. Le garde sérialise les POST physiques,
réserve durablement 90 secondes avant chacun, limite chaque requête par un
watchdog 85 secondes et confirme l'arrêt du groupe possédé. Les appels de
préchauffage sont inclus dans le contrôle natif ou la première requête de série.
Les GET de version/tags/état et le hash des fichiers n'utilisent pas le modèle.

## Rôle de l'hôte et rôle du modèle

**A.** L'hôte prépare un petit dépôt Git et accorde un seul module en écriture.
README initialise le contexte borné. Le modèle choisit ses appels natifs
`workSearch`, `workRead`, `workEdit` et `workCommand`. Une lecture publique complète
peut alimenter le store de contexte existant ; le banc ne choisit ni patch ni
arguments à la place du modèle. Le vérificateur extérieur inspecte ensuite les
vrais octets, même quand le modèle n'a pas lancé la vérification.

**B.** L'hôte effectue une lecture MCP publique autorisée, ferme le serveur et
retire les outils de la phase de conclusion. Il projette le contexte, persiste
littéralement le constat du modèle avec la provenance observée, crée une fiche
dérivée de test et une fiche indépendante, puis ferme le premier processus.
Il change la source de fixture. Le second processus relit MCP, observe sa nouvelle
révision et applique une politique de délégation annoncée : un enfant sans outils,
en lecture/analyse, au contexte explicitement projeté. L'enfant et le parent
produisent leurs propres textes avec le même modèle. Le banc enregistre le texte
corrigé par CAS ; aucune conclusion numérique attendue n'est codée dans le
consommateur réel. Un troisième processus reprend le reçu sans relancer l'enfant.
Le choix de déléguer appartient ici à la politique hôte, pas au modèle.

Les identités de snapshots reposent sur les octets réellement transmis et leurs
SHA-256, pas seulement sur un manifeste reconstitué après coup. Les compteurs de
jetons de contexte sont des estimations ; les comptes renvoyés par le serveur
sont conservés à part. Une consommation absente serait inconnue et ne libérerait
aucune réservation.

## Résultats et enveloppe consommée

| Scénario | Paquet / essais | Résultat réellement observé |
|---|---|---|
| Contrôle natif | `74c8336`,1 cas / 2 POST |1/1 : appel `add(17,9)` puis résultat26, sans conversion de texte libre |
| A principal | `74c8336`,1 cas / 2 POST |0/1 : argument `maxResults` invalide, aucune correction ; vérificateur extérieur en échec |
| A variante réservée | `74c8336`,1 cas / 2 POST |0/1 : même erreur de type avec un autre module/problème ; aucun diff |
| B premier essai | `74c8336`,1POST |échec préservé : appel MCP mal formé, effet déclaré indéterminé, aucune fiche créée |
| B série2 de banc | `74c8336`,0POST |échec de provenance de canary avant inférence ; ne compte pas comme essai modèle réussi |
| B série3 | `74c8336`,3POST |1 parcours complet :12→7, nouvelle session/processus, enfant, CAS et reprise du reçu |
| Comparaison initiale | `74c8336`,2POST |réponses sur7 obtenues ; identité enfant/manifeste incohérente sur backend mémoire, qualification SDK refusée |
| B requalifié | `59807e0`,3POST |1 parcours complet après correctif, mêmes sources/prompts/options ; résultat12→7 et effets confirmés non rejoués |
| Comparaison requalifiée | `59807e0`,2POST |Q confirme les octets de requête identiques, les textes identiques et les ids enfant/manifeste cohérents ;1 POST par bras, aucun gain mesuré |

B réussit donc **2 fois sur 3 essais impliquant effectivement le modèle**, une fois
sur chaque révision de paquet ; la série de banc sans inférence reste un échec
supplémentaire conservé. En comptant les quatre démarrages B, même celui arrêté avant inférence, le résultat est **2/4**. A réussit **0 fois sur 2 cas**. Les succès B n'effacent ni
l'échec initial ni les défauts de préparation. Ils ne prédisent pas la réussite
sur d'autres corpus ou des réparations de code.

La campagne consomme **17/40 requêtes**, toutes retournées, **285,150 secondes**
cumulées de requêtes d'inférence, et **1530/3600 secondes réservées**. Aucun résultat
d'inférence n'est inconnu ; le résultat de l'outil MCP du premier B demeure
indéterminé dans son ancien journal. Les appels réels R sont les seuls appels
modèle de cette vague. Les fournisseurs fixtures et compilations U/Q ne sont pas
des inférences. Les 17 réponses rapportent **11 078 jetons d'entrée et4 156 de sortie** ;
aucune de ces 17 consommations n'est manquante. Ces comptes serveur sont distincts
des estimations de contexte et ne constituent pas une facture.

Q confirme également que les cinq requêtes de requalification sont strictement
identiques à leurs équivalentes de la série3 : aucun ajustement de prompt,
modèle ou options entre ces deux séries.

Les latences par requête et par étape sont conservées, y compris les chargements
à froid. Le toolchain et les poids étaient préexistants ; leur installation n'est
pas mesurée. Chaque installation Nimble et compilation de série est chronométrée.
U mesure séparément copie/configuration et première exécution utile de ses
exemples. L'ordre et le cache, ainsi que la charge CPU locale, rendent impropre
une attribution des variations de latence à la délégation. La comparaison reste
un composant de lecture avec n=1 par bras et par révision, pas une comparaison de deux
parcours complets ni une preuve de gain de qualité/coût.

## Échecs conservés et corrections

| Observation | Classe | Décision et preuve |
|---|---|---|
| A principal et variante : `maxResults` natif est une chaîne, bien que le schéma exige un entier ; pas de lecture de source ni d'édition | modèle | le dispatch refuse ; aucun argument corrigé en cachette, aucun rejeu A, diffs vides et vérificateurs en échec conservés |
| B initial : le modèle demande un chemin relatif MCP malgré la phase sans outil annoncée ; la fixture `resolve(strict=True)` quitte | modèle + banc | résultat MCP indéterminé conservé ; fixture corrigée pour retourner `isError`, aucune action reprise aveuglément |
| Enrichissement d'un reçu B compilé trop tard ; preuve manuelle d'absence de PID insuffisante | banc/provenance | l'empreinte exacte du premier exécutable B n'est pas attestée ; rectification durable, aucune réussite revendiquée pour cet essai |
| Canary de portée créée sans provenance non vide | banc | le SDK refuse correctement ; série2 sans inférence, création corrigée par observation explicite puis préflight Q à fournisseur simulé |
| Outils MCP encore proposés après fermeture ; quota d'outil installé après la lecture | exemple/banc | retrait du registre après lecture, contrôleur de budget avant tout dispatch, régressions de recette et nouvelles installations |
| Enfant sur backend mémoire : id annoncé différent de l'id du manifeste | SDK | une session explicite avec l'id réservé est fournie à `newAgent` ; trois assertions ajoutées aux cas existants, requalification B/comparaison sur nouveau paquet |

Le changement SDK est une ligne de raccordement au runtime existant :

```diff
 let child = newAgent(name = "delegate:" & spec.id, provider = spec.provider,
+  session = newSession(storage = childStorage, sessionId = h.state.children[index].sessionId),
   tools = newToolRegistry(), config = cfg, storage = childStorage,
```

Les corrections d'assemblage utilisent aussi les API existantes :

```diff
 let parent = newAgent(...)
+let controller = newDelegator(parent, maxToolCalls = 2) # avant la lecture MCP
 ... # dispatch autorisé et fermeture confirmée
+parent.tools = newToolRegistry() # phase de conclusion sans serveur déconnecté
```

Aucun second runtime, stockage ou système de contexte n'a été ajouté. Le garde de
campagne reste dans le banc ; il n'étend pas les garanties monétaires du SDK.

## Reproduction et limites

Les consommateurs réels sont sous `tests/consumers/wave3_real/` : smoke importe
`nimagent`, réparation ajoute `nimagent/worktools`, révision ajoute seulement
`nimagent/memory`, `nimagent/mcp`, `nimagent/delegation`, et la comparaison ajoute
`nimagent/delegation`. Les exemples plus courts et leurs commandes sont raccordés
au [guide](../getting_started.md) par U. Pré-requis : Nim >= 2.4, compilateur C,
Nimble, Git/Python3 selon le parcours, modèle GGUF déjà installé et serveur local.
Le serveur MCP de ce parcours est la fixture Python de lecture d'un fichier,
protocole 2025-06-18 ; aucune dépendance Node n'est requise. L'interop indépendante
filesystem de vague 2 reste une preuve distincte, non répétée ici.

Contrôles sans modèle : `python3 tests/wave3_real.py --self-test`,
`python3 tests/wave3_verify.py self-test` et la recette installée
`python3 tests/wave3_acceptance.py --revision SHA`. Les commandes réelles exigent
`--prepare`, une révision complète de paquet et de checker figée, puis
`--run-local`. Le registre déjà consommé est préservé et refuse un rerun implicite ;
`--continue-campaign` exige une précédente fermeture confirmée sans inférence
inconnue. Le répertoire de la nouvelle série doit être neuf.

Une répétition du banc commence par la préparation suivante, sans inférence.
Utiliser un checkout complet du dépôt (les branches d’auteur conservent les SHA
historiques), Nim2.4 sur PATH et des répertoires neufs hors checkout :

```bash
SDK_REV=59807e0dfd0155d5ba6adcff9a818204f200d926
CHECKER_REV=7ca52e1a7e6c7beb9b082cfda3f2eeee296a419d
WORK=/tmp/nimagent-wave3-repeat
DATA=/opt/NimAgentLibrary-qualification/wave3-repeat
CHECKER=/tmp/nimagent-wave3-checker-repeat
git worktree add --detach "$CHECKER" "$CHECKER_REV"
python3 tests/wave3_real.py --prepare --revision "$SDK_REV" \
  --criteria-sha "$CHECKER_REV" --workspace "$WORK"
```

Les POST demandent ensuite une enveloppe locale explicitement accordée. Ce
modèle de commande **n’a pas été lancé après les17 appels de cette mission** :

```bash
python3 tests/wave3_real.py --run-local --revision "$SDK_REV" \
  --criteria-sha "$CHECKER_REV" --verifier "$CHECKER/tests/wave3_verify.py" \
  --workspace "$WORK" --data "$DATA" --series series-1
python3 tests/wave3_verify.py audit-campaign \
  --ledger "$DATA/campaign.sqlite" --wire "$DATA/wire.jsonl"
```

Le runner utilise `/usr/local/bin/ollama` et, par défaut, les poids déjà présents
dans `/usr/share/ollama/.ollama/models` (`--models` choisit un autre emplacement
existant). Il ne télécharge pas les poids manquants. Il refuse un répertoire de
série déjà utilisé ; ne pas effacer un ledger pour recommencer. Une continuation
reste explicite et conserve tous les appels antérieurs. Le probe portable
`tests/fixtures/wave3/probe_consumer.py --help` permet de contrôler le consommateur
installé à fournisseur HTTP simulé avant tout POST réel.

Les preuves privées durables sont sous
`/opt/NimAgentLibrary-qualification/20261118-wave3` : SQLite commun, wire JSONL
fsync avant envoi/après résultat, rapports par série, journaux, états B et
rectification de provenance. Elles ne remplacent ni ne réinitialisent l'ancien
ledger de qualification. Les résultats publics expurgés sont dans ce dossier
documentaire, hors des seuls répertoires `build/`.

La qualification reste Linux/stdio, délégation de lecture, annulation coopérative
et plafonds d'opérations. La demande d'annulation ne prouve pas un arrêt forcé ;
Q réutilise les contrats installés pour cette limite. Quelques cas sources ne
prouvent aucune qualité générale, et cette recette Codex n'est pas un pilote
auprès de développeurs humains.
