# Outils de travail réutilisables

Les outils de fichiers, édition et commandes sont disponibles indépendamment des
applications Code Zero, Deep et de leurs démonstrateurs. Le namespace public
`nimagent/worktools` est optionnel ; `import nimagent` seul ne le charge pas.
Aucun paquet Nim tiers, base SQL ou service externe n’est nécessaire.

```nim
import nimagent
import nimagent/worktools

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
`CodeZeroMandate`. Le namespace spécialisé expose uniquement le mandat, les
commandes approuvées et les types des limites nécessaires à cette composition ;
il n’importe pas le barrel d’application Code Zero.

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
Les erreurs durables du backend remontent comme `StorageError` au dispatch ; elles
ne sont pas converties en un résultat de commande réussi. Après réouverture,
reconstruire les outils avec la même session réenregistre les références depuis
les messages complets persistés, même lorsque leur projection inline était courte.
