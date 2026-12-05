# Workspaces candidats Git

L'import optionnel `nimagent/workspace/candidate` prépare un checkout à partir d'un
commit complet. Le mandat énumère séparément les chemins modifiables,
ajoutables et supprimables. Les outils de l'agent continuent à utiliser
`newWorkTools` et les contrôles du runtime. La publication relève de l'hôte.

```nim
import nimagent
import nimagent/workspace/candidate

let candidate = prepareCandidate(repo, sha, trialDir / "workspace",
  @["src/main.nim"], publishRef = "refs/nimagent/candidates/experiment-1",
  requiredChecks = @["oracle"])
let proof = candidate.verifyCandidate(agent.journal, "oracle", checkApplication)
if proof.passed:
  let receipt = candidate.publishCandidate(agent.journal, proof)
  echo receipt.reason
```

`checkApplication` reçoit une projection privée des octets du candidat avec
le HEAD et l'index à la base. Il peut examiner les fichiers ou utiliser un
backend d'exécution confiné pour vérifier le programme. Les fichiers de
travail temporaires d'un compilateur doivent rester hors de la projection.
Le journal de l'agent reçoit le nom du vérificateur, son verdict, l'identité
du candidat, l'arbre Git exact et le manifeste des chemins, modes et objets
avant/après. Une mutation du candidat ou de la projection pendant la
vérification invalide le résultat si leur arbre final diffère. Même une
mutation transitoire du candidat ne peut changer les entrées de l'oracle
dans sa projection privée. Les données Git du checkout modifiable ne
servent pas à construire la proposition publiée.

L'hôte peut fixer plusieurs noms dans `requiredChecks`. La publication exige
le dernier verdict positif de chaque vérificateur prescrit sur le même arbre,
ainsi que l'identifiant de la dernière preuve de la session. Par défaut, le
verdict de l'oracle fourni suffit. L'application choisit les critères métier,
la qualité de l'oracle et les permissions des commandes. Le SDK contrôle la
liaison entre l'état vérifié et l'état publié.

## Publication et reprise

La destination est une **nouvelle ref locale** sous
`refs/nimagent/candidates/`. Un nom vide laisse le candidat en vérification
seule. Une transaction Git vérifie le HEAD de destination et crée la ref
sur un commit enfant de la base. Le checkout et l'index de destination
restent disponibles durant le pilote. L'identité physique du répertoire
Git commun, le SHA, la destination, les chemins autorisés et les critères
font partie de l'identité du candidat. Les modifications non committées
du checkout de destination ne sont ni lues ni incorporées à la publication.

La première vérification lie le candidat à la session au moyen d'une ref de
métadonnées immuable dans le clone privé. Avec FileStorageBackend, cette
liaison inclut l'identité physique du répertoire de session. Une session
différente ne peut reprendre l'intention avec un journal vierge.

La publication exige le journal opérationnel existant sur un stockage
durable ouvert avec synchronisation `sspFsync`. Le moteur persiste
`jekToolStarted` avant la transaction et `jekToolCompleted` après relecture
de la ref. Après interruption, rouvrir le stockage et le journal avec
`recoverJournal`, puis appeler `reopenCandidate` avec les mêmes paramètres
et `recoverPublication(candidate, journal)`. Une ref correspondant exactement
au commit attendu établit l'effet et produit un événement de réconciliation.
Une intention sans cette preuve reste indéterminée et tout nouvel appel
à `publishCandidate` s'abstient de retenter la transaction. Conserver le
journal complet et le répertoire privé du candidat durant cette période.
L'identifiant d'action apparaît dans le reçu. Les objets Git transférés avant
une transaction refusée peuvent rester inaccessibles depuis les refs.

## Choix du backend et portée qualifiée

Le backend utilise Git et le lanceur de processus borné du SDK. Le processus
Git reçoit un environnement minimal, une durée et une capture limitées.
Un clone bare privé voisin du candidat garde la base et les objets produits
à partir des octets réels. Un index éphémère reconstruit l'arbre sans filtre
de contenu ni exclusion des fichiers ignorés. Le modèle ne reçoit aucun
outil d'accès à cet espace hôte. L'hôte doit le conserver, avec le dépôt de
destination et le journal, **hors des montages accessibles au code candidat**.
Le répertoire parent du candidat relève de l'hôte de confiance.

Le profil Linux admet des fichiers réguliers, des modes Git 100644/100755
conservés et des ajouts en 100644. Il refuse les liens, les modes Unix
spéciaux, les répertoires vides et les sous-modules. La lecture ouvre chaque
composant par des descripteurs avec refus des liens symboliques et impose un
maximum de 8 192 entrées, 16 Mio par fichier et 128 Mio au total. Les modes
Git représentent le bit d'exécution. Les ACL, propriétaires et attributs
étendus ne font pas partie du format de publication. Aucune commande du
programme candidat n'est lancée par ce module.

Le choix d'un clone et d'une ref transactionnelle permet de traiter les
suppressions et de publier un arbre cohérent avec Git ordinaire. OverlayFS
ajouterait des exigences de montage Linux et la traduction des suppressions
et métadonnées depuis un répertoire supérieur. Ce pilote conserve le coût
mesurable des clones et des lectures intégrales. Les essais d'interruption
couvrent la mort d'un processus et la perte du dernier reçu avec une ref
déjà visible. Ils ne simulent pas une panne physique du disque.

```sh
nim c -r --path:src tests/test_candidate.nim
```

## Exécution confinée multi-appels

Le module optionnel `nimagent/tools/disposable_shell` propose `newCandidateShellExecutor(candidate, journal, options)`. Il exige le journal fsync propriétaire et un cgroup v2 délégué ; le candidat privé est conservé entre appels, chaque commande possède un nouvel espace de noms et sa propre supervision. Le checkout original, le magasin d'objets indépendant et le journal restent hors des montages exposés ; le .git du candidat est masqué. Aucun résultat n'est publié automatiquement. La vérification et la publication refusent désormais un effet indéterminé non résolu (la récupération d'une publication déjà journalisée reste possible). Le mandat de chemins est contrôlé à la publication, pas à chaque écriture du shell dans le candidat. Voir docs/qa/disposable_shell.md pour les limites et la qualification réelle.

## Verrouillage natif Windows

`withWorktreeExclusiveLock` utilise désormais un handle Win32 non héritable, sans partage de suppression, ouvert sans troncature, puis `LockFileEx` exclusif et non bloquant. Il refuse un point de réanalyse terminal, un répertoire, un fichier non disque ou un fichier à plusieurs liens physiques. Le verrou couvre toute la plage du fichier, y compris au-delà de sa taille ; le fichier persiste après libération. Un autre appel concurrent est refusé, y compris depuis un autre handle du même processus. La fermeture du handle ou la mort du propriétaire libère le verrou noyau, sans signifier que les effets de la mission ont été réconciliés. Le répertoire parent reste sous contrôle de l'hôte ; pas de garantie contre une mutation hostile des ancêtres ni contre un programme qui ignore le protocole. Les journaux en mémoire ne sont pas automatiquement rafraîchis après acquisition. POSIX conserve son contrat fcntl existant (verrous par processus). Une plateforme non prise en charge refuse désormais au lieu d'exécuter sans verrou. La matrice Windows exécute des tests interprocessus réels et de libération sur exception/mort du propriétaire. Le verrou seul ne suffit pas à la publication : le profil Windows combine le runner Git et la lecture sûre des fichiers/modes décrits ci-dessous.

## Publication locale Windows

Le runner borné et le verrou Windows permettent désormais le même protocole de candidat, vérification, publication create-only et réconciliation sur Windows. Le chemin Git neutralise les configurations globales et hooks via des fichiers/répertoires temporaires hôte réels, désactive autocrlf et refuse un statut de processus indéterminé. La base est matérialisée depuis les blobs Git exacts sans checkout de contenu filtré. La lecture Windows part d'une racine privée et ouvre les ancêtres et le fichier final sans suivre les points de réanalyse, avec handles non partageables en écriture/suppression durant la lecture ; elle refuse fichiers spéciaux et liens physiques. Même lecteur pour l'export AppContainer. Le profil de noms est volontairement conservateur (ASCII, pas d'alias DOS/ADS, collisions de casse ou .git ; limite 4096 fichiers), les modes Git de la base sont conservés et les ajouts sont 100644. Les ACL, flux secondaires NTFS et bits de mode NTFS ne sont pas publiés. Le parent et le magasin d'objets doivent rester hôte de confiance, sans écrivain hostile concurrent. Le candidat de publication est un checkout hôte séparé de l'espace AppContainer : ne pas exposer ses métadonnées au modèle. Importer le bundle exporté dans un nouveau candidat, vérifier puis publier ; plus besoin d'un hôte POSIX. Tests ordinaires Windows : suite de candidat complète, modes, jonctions/liens physiques et récupération avant/après effet. La récupération de lease AppContainer relève du [contrat Windows](../qa/windows_sandbox.md), distinct de la publication.

### Reprise du journal Windows

La CI native a révélé que l'ancien stockage Windows conservait un simple marqueur writer.lock après crash. Le stockage utilise maintenant le verrou noyau Win32 sur un fichier persistant distinct .writer.win32.guard pendant toute la durée du backend ; le marqueur writer.lock est retiré sous verrou lors de la fermeture normale. La reprise stale est autorisée uniquement après acquisition du guard et si recoverStaleLock est vrai. Les anciennes marques sans guard sont refusées et nécessitent une inspection hors ligne. Ne pas mélanger d'anciens et nouveaux binaires sur un stockage vivant ; arrêter les anciens writers avant migration. Le guard ne doit jamais être supprimé pendant l'usage. La libération du verrou ne réconcilie pas l'effet : la ref Git est encore vérifiée par le protocole existant. Les témoins de liens NTFS utilisent les API natives FSCTL_SET_REPARSE_POINT, CreateHardLinkW et RemoveDirectoryW, sans cmd.exe ni PowerShell. Les erreurs Win32 sont affichées directement, sans délai de démarrage d'un interpréteur.
