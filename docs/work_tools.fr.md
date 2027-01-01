# Outils de travail réutilisables

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`work_tools.md`](work_tools.fr.md), le texte français fait foi.

Les outils de fichiers, édition et commandes sont disponibles indépendamment des
applications Code Zero, Deep et de leurs démonstrateurs. Sur la branche de
développement, le profil standard avec espace de travail expose `projectEditModule`
et `WorkToolLimits` via `import nimagent`. L’hôte choisit les outils à activer.
Aucun paquet Nim tiers, base SQL ou service externe n’est nécessaire.

```nim
import nimagent
import nimagent/tools/work_tools

let session = newSession()
let agent = newAgent(session = session, tools = newWorkTools("/path/to/checkout", session,
  modifiableFiles = @["src/main.nim"],
  commands = @[approvedCommand("tests", "nim", @["c", "-r", "tests/test_main.nim"], timeoutMs = 30_000)]))
# agent.runSync("Inspecte le défaut et propose une correction vérifiée")
```

Les trois lignes de construction utilisent le même `Session`, son stockage et le
dispatch habituel. L’exemple compilable [example_work_tools.nim](../examples/example_work_tools.nim)
est local/déterministe et n’appelle aucun modèle. Le bloc ci-dessus ne lance aucun
appel tant que `runSync` reste commenté ; fournir son propre provider ou `offline=true`
suit le parcours SDK habituel. Les outils se composent aussi avec `runProcedure`.

`newWorkTools(root, session, ...)` fixe le HEAD Git courant et crée un répertoire
d’état temporaire **extérieur** au checkout. Pour le stockage durable, fournir une
`Session` sur `newFileStorageBackend`, puis le même objet à l’agent et aux outils.
L’overload avancé `newWorkTools(mandate, session, limits, clock)` consomme directement
`WorkspaceMandate`. Le module exporte le mandat, les commandes approuvées et les limites nécessaires à cette composition.

## Contrats des outils

| Outil | Entrée | Résultat |
|---|---|---|
| `workRead` | `path`, `startLine=1`, `maxLines`, `maxBytes` | texte, SHA-256 **complet** du fichier courant, lignes/bytes et troncature explicite |
| `workSearch` | `query` (sous-chaîne littérale, insensible à la casse) | hits (chemin, ligne, révision, extrait), `examinedPaths` (fichiers autorisés effectivement ouverts), compteurs et troncature |
| `workEdit` | `path`, `expectedRevision`, `oldText`, `newText` | remplacement d’une occurrence unique, nouvelle révision, empreintes du checkout et artefact de preuve |
| `workCommand` | `commandId` | `status`, `stdout`, `stderr`, `exitCode`, durée, compteurs et `artifactId` |

Seuls des fichiers UTF-8 sans NUL, réguliers et suivis en mode `100644` à la base
sont lus/édités. Les fichiers modifiables sont lisibles ; `readableFiles` et
`readablePrefixes` ajoutent des droits de lecture. Le préfixe de lecture par défaut
est `.` : passer `readablePrefixes=@[]` pour limiter aux fichiers explicitement
nommés. Les fichiers cachés restent refusés par défaut (`allowHidden=false`).
`workSearch` fait une recherche littérale par ligne, pas une recherche sémantique.
Choisir un mot distinctif ou un passage qui apparaît réellement dans les fichiers.
Le plafond de résultats est configuré par l'hôte avec `WorkToolLimits.maxSearchResults`;
il n'est pas demandé au modèle. La recherche, ses octets et son nombre de fichiers
restent bornés par la politique hôte. Même sans hit, `examinedPaths` énumère les
fichiers autorisés ouverts pour cette requête afin qu'un `workRead` ultérieur puisse
viser un chemin concret sans l'inventer.

Chemins absolus, traversées, liens symboliques et changements de dépôt/HEAD sont
refusés par les contrôles communs de workspace et de mandat.

`expectedRevision` provient de `workRead` ou d’un résultat de recherche. Si les
bytes ont changé, l’édition renvoie `stale_revision` avant toute écriture. Les
éditions passent sous le verrou Code Zero existant, par son inspecteur de patch et
`git apply --check`, puis appliquent les mêmes bytes vérifiés. Le patch complet et
les révisions attendues sont stockés avant mutation. La réussite exige ensuite
la révision attendue et un état de checkout autorisé. Une dérive finale est
`indeterminate`, jamais une réussite implicite. Comme le verrou commun existant,
la sérialisation couvre les écrivains coopérants ; aucun CAS portable du système de
fichiers contre un éditeur arbitraire ignorant le verrou n’est revendiqué.

Les commandes sont déclarées par l’hôte avec `approvedCommand(id, executable,
args, workingDir=".", timeoutMs=30000, envAllowlist=[])`. Le modèle choisit seulement
l’identifiant : des arguments JSON supplémentaires sont refusés. `workingDir` est
relatif au checkout et contrôlé ; aucun `/bin/sh` implicite ni interprétation d’une
chaîne de shell n’est ajouté. Une commande peut écrire des sorties dans le répertoire
d’état extérieur ; modifier les sources pendant son exécution rend le résultat
`indeterminate`. Un checkout contenant des changements hors mandat, des fichiers
non suivis ou ignorés est refusé avant lancement, conformément au runner Code Zero.
Utiliser un checkout propre/dédié et les chemins `TMPDIR`/cache imposés par le runner.

Le runner commun fournit environnement épuré, HOME/cache temporaires, limites de
processus, groupe POSIX et verrou exclusif. Il ne constitue pas une isolation réseau
ou un conteneur complet : l’hôte approuve le programme et ses arguments. La capture
séparée et bornée échoue explicitement sur un système non POSIX ; elle ne prétend
pas fournir des garanties absentes de cette plateforme.

## Édition déclarative et lecture avec ancres

Les quatre configurations du harnais sont `esExact`, `esPatch`,
`esHashline` et `esDeclared`. Dans le dernier cas, une seule invocation de
`workEdit` choisit `strategy: "exact" | "patch" | "hashline"` et fournit
uniquement les champs du format correspondant. Aucun appel de sélection
intermédiaire n'est requis. Une combinaison de champs incompatible est refusée
avant mutation.

`workRead(path, startLine, maxLines, maxBytes)` expose automatiquement
les ancres numérotées des seules lignes complètes retournées, quel que soit
le format d'édition. Aucun argument ni appel supplémentaire.
Chaque ancre est le numéro de ligne et les huit premiers caractères du
SHA-256 de son contenu (hors LF final). Une édition conserve l'obligation
d'indiquer le SHA-256 complet du fichier courant dans `expectedRevision`.

Avec `projectSearchModule(..., catalogueEditAnchors=true)`, un catalogue
adressable peut exposer, pour les harnais de travail, les deux
ancres de la plage de déclaration déjà vérifiée et la révision du fichier.
Ce ne sont pas nécessairement les bornes du corps complet de la fonction.
Les éditions non-LF n'affichent pas ces ancres de catalogue ; la vérification
de lecture, les limites de budget et les autorisations restent inchangées.
L'option ne confère aucun droit d'écriture. Lire le passage si son contenu
n'est pas suffisamment connu pour une modification sûre.

## Bornes et artefacts

`defaultWorkToolLimits()` fixe :

| Limite | Défaut | Portée |
|---|---:|---|
| `maxReadBytes` | 4 096 | bytes UTF-8 du contenu lu / somme des extraits de recherche |
| `maxReadLines` | 80 | lignes complètes au maximum dans une lecture |
| `maxFileBytes` | 1 048 576 | bytes lus par fichier avant révision/édition ; un fichier plus grand est refusé, aucune révision partielle annoncée |
| `maxSearchFiles` | 100 | payloads de fichiers examinés ; l’énumération des métadonnées utilise l’arbre Git commun |
| `maxSearchResults` | 25 | lignes correspondantes au maximum |
| `maxInlineOutputBytes` | 1 024 | somme des previews stdout/stderr dans le résultat |
| `maxCommandOutputBytes` | 1 048 576 | somme capturée stdout/stderr avant arrêt du groupe |

Les valeurs demandées par le modèle sont plafonnées aux limites de l’hôte. Les
bornes portent sur les bytes de contenu ; l’enveloppe JSON et l’échappement ajoutent
leur propre taille. Les vérifications de snapshot du runner/patch inspectent le
checkout suivi complet et ne sont pas présentées comme une lecture paginée de fichier.

Chaque sortie de commande est conservée dans un artefact structuré du **même
StorageBackend** puis enregistrée dans la session. La réponse inline donne ses
previews et `artifactId`; `artifactRead` est le lecteur standard de la session.
Le résultat complet contient les captures, pas une sortie illimitée : au dépassement
de `maxCommandOutputBytes`, le groupe est arrêté, `status="output_limit"`,
`outputLimitExceeded=true` et le suffixe perdu n’est jamais prétendu archivé.
Les champs `stdoutBytes`/`stderrBytes` comptent les bytes observés avant arrêt.
L’ordre combiné historique suit le drainage des pipes ; aucun ordre exact entre
stdout et stderr n’est promis. Les artefacts connus des messages d’outils de la
session sont réenregistrés lors de la reconstruction des outils ; ils ne deviennent
pas lisibles par une autre session.

Statuts de commandes : `ok`, `failed` (exit non nul), `timed_out`, `output_limit`,
`launch_failed`, `indeterminate` (dérive du checkout), ou `denied`. Un timeout et une
limite de sortie restent distincts, même s’ils ont tous deux `exitCode=-1`.
Le dispatch/journal standard conserve les événements et l’état indéterminé tant
que l’appel n’a pas terminé ; aucun second runtime de tâches n’est ajouté.

## Vérification

`tests/test_work_tools.nim` compose un agent indépendant avec les **deux imports
publics**, puis appelle le dispatch partagé. Il couvre scope/bornes, édition périmée
et valide, code 7, stdout/stderr, timeout, limite de capture, programme absent,
commande non approuvée, artefact standard et tentative d’override argv du modèle.
Le même fichier peut être compilé contre un paquet installé hors du checkout,
sans `--path:src`. Les fixtures Git/Python et fournisseurs simulés ne constituent
pas une preuve de meilleur raisonnement ni un pilote utilisateur.

Une lecture complète depuis la ligne 1 conserve le saut de ligne final : si elle
n’est pas tronquée, ses octets peuvent être réingérés tels quels avec
`putContextSource`, avec une révision identique. Le saut final compte dans la borne.
Pour les éditions utilisant uniquement LF, `workRead` ajoute
`catalogueSourceUriSha256`. Le catalogue progressif du même workspace peut
ainsi exploiter les lignes complètes effectivement renvoyées et leur révision,
sans ajouter le chemin absolu à la réponse de l’outil. Une ligne tronquée ne
compte pas comme lue. Aucun droit de découverte ou d’écriture supplémentaire
n’est accordé.
Chaque résultat de `workSearch` contient aussi ce condensat de localisation.
Le catalogue progressif explicitement activé exploite les huit premières
sources distinctes de la dernière recherche confirmée, dans une fenêtre bornée.
Une autre racine, une révision périmée ou une recherche vide/échouée ne
rétablit pas un résultat antérieur.
Les erreurs durables du backend remontent comme `StorageError` au dispatch ; elles
ne sont pas converties en un résultat de commande réussi. Après réouverture,
reconstruire les outils avec la même session réenregistre les références depuis
les messages complets persistés, même lorsque leur projection inline était courte.

## Choisir et changer le format d’édition

```nim
import nimagent
import nimagent/tools/work_tools

let agent = newAgent(offline = true)
let editor = agent.bindWorkTools(repo, @["src/module.nim"], esHashline)
editor.selectEditStrategy(agent, esPatch)
```

Dans cet extrait, `repo` désigne le chemin d’un checkout Git. Le branchement
conserve la session, les outils préexistants et les contrôles de l’agent.
Le changement se fait entre deux runs. Le modèle reçoit toujours une seule
fonction `workEdit`. Le constructeur historique `newWorkTools` accepte aussi
`editor = newWorkEditor(esHashline)`. Son défaut reste le remplacement exact.

| Stratégie | Champs supplémentaires à `path` et `expectedRevision` | Portée |
|---|---|---|
| `esExact` | `oldText`, `newText` | Une occurrence unique, éventuellement multiligne |
| `esPatch` | `patch` | Un diff Git unifié, avec en-têtes et hunks, pour le seul chemin déclaré |
| `esHashline` | `edits` | 1 à 128 opérations ordonnées sur la révision lue |
| `esDeclared` | `strategy` et champs du format retenu | Une édition concrète par appel |

Par défaut, `workRead.anchors` contient une ancre par ligne entièrement rendue,
dans l’ordre du contenu. Une ancre associe le numéro de ligne (base 1) aux huit
premiers chiffres hexadécimaux du SHA-256 des octets de la ligne avant LF. CR,
s’il est présent, fait partie de ces octets. Le numéro distingue les doublons
et les collisions de digest. La révision complète lie toutes les ancres au même
état du fichier. Pour un fichier vide, la première page fournit une ancre vide.

### Lire chaque ancre avec sa ligne

Sur la branche de développement, l’hôte peut choisir la présentation dans
le module de travail. Le modèle garde le même appel `workRead`.

```nim
import nimagent

let edits = projectEditModule("./workspace", @["src/main.py"], strategy = esHashline,
  limits = WorkToolLimits(pairedAnchors: true, enrichedFeedback: true))
```

Le résultat contient alors `anchoredLines`, une liste de couples
`[ancre, texte]`, à la place des deux champs `content` et `anchors`. Le modèle
recopie le premier élément dans `first` ou `last`. Le second conserve
l’indentation et le CR éventuel. Le champ facultatif `partialLine` contient
les octets UTF-8 restants sans ancre, y compris le LF de séparation éventuel.
Joindre les textes par LF puis ajouter ce suffixe restitue l’extrait lu.
`returnedBytes` mesure les octets source. Le contrôle de révision et les
limites de lecture restent identiques. Une ancre refusée ne déclenche
aucune réécriture automatique. Avec le retour enrichi, `anchorReason`
distingue le format, la position hors fichier, l’empreinte, l’ordre des
plages et les erreurs d’opération.

### Remplacer ou insérer

Chaque opération contient `op`, `first`, `last` et `text`. `replace` remplace
l’intervalle inclusif des deux ancres, terminateur de la dernière ligne compris.
Un texte vide supprime cet intervalle. `before` et `after` insèrent autour
d’une seule ligne et demandent la même ancre aux deux bornes. Le texte fourni
contient les terminaisons voulues. Les plages doivent être disjointes et
croissantes. Le SDK traduit la proposition entière avant publication de
l’intention d’écriture.

Le patch utilise `git apply` dans un répertoire temporaire pour calculer les
octets attendus. Toutes les stratégies traversent le même contrôle du mandat,
de HEAD, du mode Git, de la révision, de la taille et de l’UTF-8. Elles
partagent le verrou de travail, l’inspection du diff, les artefacts d’intention
et de résultat. Les lecteurs d’état d’un même worktree utilisent le même
chemin de verrou pour les outils mutateurs, même avec des répertoires d’état
distincts. Les processus externes qui ignorent ce verrou peuvent encore
intervenir. Un résultat `indeterminate` demande de confronter les preuves au
fichier courant.

## Comparer deux assemblages

Le module public optionnel `nimagent/lab/comparison` fige le commit de départ avec
`newComparison`. `prepareTrial` crée un clone indépendant et une session sur
backend de fichiers sous le répertoire choisi. Les modifications locales non
committées du dépôt initial restent hors des variantes. Une fabrique de
fournisseurs doit construire une instance neuve à chaque appel. L’hôte fixe
les limites de pas, d’inférences, de POST et d’outils pour le groupe entier de
variantes, avec une enveloppe identique par essai.

`compare` appelle le même exercice et le même oracle sur chaque variante.
L’exercice par défaut utilise `runTowardGoalSync`. Un exercice déterministe
peut appeler le dispatch public. Le callback de vérification reçoit le chemin
du checkout après l’exercice. Les lignes JSON distinguent son verdict, le
résultat d’exécution, les événements, les réservations fournisseur, les octets
de proposition, le temps écoulé et le CPU du processus parent. Compiler avec
`-d:nimAllocStats` pour compter les allocations Nim. Les coûts monétaires d’une
exécution avec fournisseur restent inconnus en l’absence de prix.

Le programme [prepare_comparison.nim](../examples/composition/prepare_comparison.nim)
prépare deux variantes OpenAI en mode configuration avec le même modèle.
Les exemples [coding.nim](../examples/composition/coding.nim) et
[duration.nim](../examples/composition/duration.nim) montrent deux assemblages
qui utilisent la même façade et des outils différents.

Avec la CLI activée, `runCliMain` accepte `--goal start "objectif"`, `--goal
list`, `--goal show ID`, `--goal advance ID` et `--goal cancel ID`. La sortie
est du JSON. Un processus distinct rouvre le même backend de session à chaque
invocation. La commande de progression conversationnelle renvoie le statut
métier dans `attainment`. Le code de sortie vaut 1 pour un échec, 4 pour un
arrêt suspendu ou annulé, 64 pour une commande invalide. Pour une procédure
applicative, le client embarqué fournit ses callbacks à `goalCommand`.

### Reprise d’une session et contrat actif

Après redémarrage, l’hôte rattache explicitement sa stratégie avec
`agent.bindWorkTools(repo, files, esPatch)`. Les arguments historiques restent
dans le journal et les messages de la session. Le dispatch valide tout nouvel
appel contre le schéma actif. Une action indéterminée empêche le changement
de stratégie et le rattachement par la façade. Le dispatch refuse aussi les
nouvelles éditions et commandes jusqu’à réconciliation, y compris pour les
outils assemblés par le constructeur de bas niveau.

Une écriture dont le reçu manque ou dont l’empreinte finale diverge peut déjà
avoir produit un effet. Le journal conserve son action en attente de
réconciliation. Les verrous sérialisent les écrivains coopératifs. Les commandes
autorisées par l’hôte s’exécutent avec les droits du processus. Une campagne
qui exécute du code fourni par un modèle doit isoler ce code au niveau système.

Les primitives de mandat Git, de lecture, de contrôle de patch, d’empreinte et
d’exécution sont sous `nimagent/workspace/`. Le type public du mandat est `WorkspaceMandate`. Les empreintes et les formats de stockage existants sont conservés.

Dans un résultat de comparaison, `schemaBytes` mesure le registre initial.
`schemaBytesByInference` décrit les schémas projetés aux inférences observées
et conserve une valeur inconnue pour les chemins non instrumentés.
`reportedTokenDelta` exige une consommation rapportée pour tous les envois de
l’essai. Un coût financier inconnu reste `null`.

La [campagne Patch / Hashline](../examples/comparison/README.md) fournit un
protocole réservé, ses oracles et une préparation sans clé. Elle s’appuie sur
`nimagent/lab/comparison` et le connecteur OpenAI du SDK.

## Retour d’édition et publication expérimentale

L’hôte active le retour enrichi avec `limits.enrichedFeedback = true` dans
`projectEditModule`, `newWorkTools` ou `bindWorkTools`. Les trois stratégies gardent le nom
`workEdit`. Le résultat contient le chemin, les SHA-256 avant/après, les
empreintes du workspace et les références des artefacts d’intention et de fin.
Après la vérification commune, l’éditeur relit les octets du fichier et les
compare au contenu attendu avant de construire `feedback`. Une divergence
après l’intention laisse une action indéterminée dans le journal.

Les `beforeRange` et `afterRange` sont des intervalles de lignes à origine
zéro et borne supérieure exclue. Les extraits numérotent les lignes à partir
de un comme `workRead` et incluent leurs fins de ligne. Une variation du nombre
de lignes produit une seule plage englobante. Le retour contient au plus
quatre plages et cinq lignes par extrait. Le budget des extraits source est
`maxInlineOutputBytes`, en plus des champs structurés. Une omission est signalée
par `truncated`. L’artefact d’intention conserve le patch complet.

Hashline joint les ancres courantes à ses extraits. Sur un digest invalide, le
diagnostic propose jusqu’à trois lignes voisines dans le fichier autorisé. La
révision complète demeure une précondition. Il faut soumettre une nouvelle
proposition explicite pour modifier le fichier.

Sur Linux, `limits.nativeEdit = true` active le chemin expérimental par
intervalles et `writev` au point de publication de l’édition. Le défaut
reste l’application Git. [Mesures par taille de fichier](qa/native_edit/qualification.md)

## Extensions envisagées du workspace

Le consommateur CLI de cette livraison utilise la lecture. Les éditions ciblées, la recherche et les commandes approuvées existent déjà dans `nimagent/tools/work_tools`. Pour créer un fichier dans un workspace classique, l’hôte peut enregistrer le builtin `workspaceWriteTool(ws)` avec sa politique de racine et d’écrasement. Un mandat exigeant aussi une preuve d’absence ou une révision attendue nécessite une primitive dédiée.

| Extension future | Contrat public à fournir |
| --- | --- |
| Création, suppression, déplacement et renommage sous mandat | L’hôte autorise explicitement les chemins source et destination. Le dispatch revalide la révision source, l’absence ou la révision de destination et le mandat juste avant l’effet. Le reçu conserve les deux chemins, les révisions et l’issue. Une interruption d’issue inconnue demande réconciliation. |
| Shell dynamique opt-in | Le modèle fournit la commande, l’hôte fournit la politique d’acceptation, la racine de travail, l’environnement, le délai, les limites de sortie et l’exécuteur isolé. Utiliser le même dispatch et les mêmes reçus d’effet. Le lancement, la fin observée et les sorties tronquées sont des états distincts. |
| Commandes préapprouvées | `workCommand` continue à accepter un identifiant de commande dont les arguments et le programme sont fixés par l’hôte. |

Le runner POSIX actuel dispose de groupes de processus, d’un environnement filtré, de limites de descripteurs et d’un timeout. Ces mesures et la validation des chemins du workspace laissent au processus ses droits système sur les autres fichiers et le réseau. Un hôte donnant au modèle une commande libre doit fournir l’isolation appropriée, par exemple un processus en conteneur à montages et réseau restreints. Aucun shell libre n’est enregistré par le profil CLI.

Hashline : un remplacement non vide sans fin de ligne préserve le LF (ou CRLF) consommé. `literalLineEndings: true` conserve le comportement littéral, y compris la suppression volontaire de cette fin de ligne. Les insertions restent littérales.
