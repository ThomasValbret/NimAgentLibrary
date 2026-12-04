# Contrat des outils de programmation

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`coder_tools.md`](coder_tools.fr.md), le texte français fait foi.

## Périmètre des effets fichier

`newProjectTools(root, session, permissions)` lie les outils à un worktree Git Linux et à son répertoire Git. Un commit peut avancer pendant la session. Les révisions de fichier sont revérifiées à la publication et le champ `head` de `workChanges` identifie le commit utilisé pour la comparaison. Les quatre permissions `pfEdit`, `pfCreate`, `pfMove` et `pfDelete` sont indépendantes. L'ensemble vide expose la découverte, la lecture, la recherche et l'inspection des changements. Le profil sous mandat de `newWorkTools` conserve le commit fixé, les chemins déclarés et les commandes préapprouvées de `workCommand`. Hors Git, `newWorkspaceTools` fournit la liste, la lecture, la recherche et l’écriture du workspace. Le classement Git et le profil d’édition révisionnée de projet exigent un worktree avec un premier commit.

| Outil | Précondition et témoin |
| --- | --- |
| `workspaceList`, `workSearch`, `workRead` | Liste bornée, recherche littérale dans les fichiers suivis et nouveaux non ignorés, lecture UTF-8 bornée avec SHA-256 des octets complets. Un chemin inexistant renvoie `absent`. |
| `workCreate` | Destination absente, création exclusive et éventuellement des parents. Retourne la révision relue. Une destination existante renvoie `destination_occupied`. |
| `workEdit` | Révision observée et remplacement exact d'une occurrence unique. La publication native vérifie la préimage et relit la postimage. |
| `workMove`, `workDelete` | Révision attendue obligatoire. Le déplacement requiert un parent existant et un renommage sans écrasement sur le même système de fichiers. Une préimage obsolète renvoie `stale_revision`. |
| `workChanges` | Sans chemin, statut Git court, y compris les noms des fichiers nouveaux. Avec un chemin de fichier, diff borné contre HEAD, ou contre `/dev/null` pour un nouveau fichier. Les pilotes externes de diff, textconv, moniteur de fichiers et filtres de nettoyage sont désactivés pour la prévisualisation. |

`ProjectFilePolicy` exclut par défaut les fichiers ignorés et les chemins cachés. Les actions sur le contenu excluent les traversées, liens symboliques, fichiers spéciaux, liens physiques multiples et contenu binaire. L'énumération peut montrer des noms sans donner accès au contenu. Les écritures utilisent le verrou de worktree entre écrivains coopérants. Les opérations natives emploient des descripteurs de répertoire et revérifient source et destination avant publication. Un écrivain extérieur hostile qui déplace des répertoires simultanément exige une isolation OS. L'hôte doit contrôler les métadonnées Git, la racine et le stockage. Les opérations concurrentes entre un shell et un éditeur externe sont soumises aux mêmes limites.

Un résultat d'outil contient son statut métier. L'événement de fin d'appel atteste que le SDK a reçu ce résultat. Une publication dont l'effet a pu commencer et dont l'issue reste inconnue laisse l'action à réconcilier. L'artefact d'intention indique chemins et révisions attendus. Plusieurs créations de répertoire et de fichier peuvent laisser un état partiel.

## Autorité de fichiers et confirmations

`newProjectTools` accepte `policy`, `permissions` et `confirmations`. La politique distingue les chemins inscrits dans l’index Git (`pcTracked`), nouveaux (`pcNew`) et ignorés (`pcIgnored`). Chaque catégorie a un ensemble de droits de liste, recherche, lecture, création, édition, déplacement et suppression. La liste respecte aussi la visibilité des répertoires parcourus. Une recherche autorisée révèle les noms et extraits correspondants. L’inspection globale des changements filtre les noms selon le droit de liste et un diff individuel demande le droit de lecture.

```nim
import nimagent/tools/work_tools

var files = defaultProjectFilePolicy()
files.hiddenPaths = @[".gitignore", ".github/workflows"]
files.hiddenGrants = {paList, paRead, paSearch}
files.reservedPaths = @["secrets"]
files.grants[pcIgnored] = {paList}
let tools = newProjectTools(root, session, permissions = {pfCreate, pfEdit},
  policy = files, confirmations = {pfEdit})
```

Cet hôte permet une création dans une catégorie autorisée, soumet l’édition à confirmation et laisse déplacement et suppression hors du registre. La liste de chemins cachés et le plafond `hiddenGrants` limitent ce que chaque opération peut faire sur ces chemins. Les règles Git sont lues à chaque décision. Autoriser une édition de `.gitignore` peut donc changer la catégorie des fichiers. Un préfixe sensible peut être réservé indépendamment de Git. Un chemin réservé prime sur toutes les autorisations et tout composant `.git` reste interdit. Le profil par défaut conserve la confirmation de création, déplacement et suppression. Une politique plus restrictive ou un contrôle commun du SDK peut encore refuser un appel. La politique est réévaluée avant l’effet, sous le verrou de travail. Elle s’applique aux outils de fichiers. Les accès OS d’un processus lancé par le shell dépendent de son exécuteur.

## Documents hiérarchisés

Le module opt-in `nimagent/context/project_guidance` attache une `ProjectGuidance` à l’agent. Le constructeur choisit les noms de documents, les chemins initiaux, l’ordre racine ou proximité en premier, les champs d’arguments qui désignent de nouvelles cibles, le plafond par source, le nombre de sources et le budget de contexte. Seuls les documents lisibles de la chaîne d’ancêtres des cibles entrent dans le magasin de fragments. L’inférence relit leurs octets. L’assembleur du SDK les présente comme données de projet et publie leurs révisions dans le manifeste.

Pour une cible marquée `beforeEffect`, le dispatch exige que le manifeste couvre intégralement les révisions applicables. Une proposition de création peut donc être différée avant confirmation afin que le prochain tour examine les consignes de la destination. Un déplacement prend les deux chemins en compte. Le contrôle est répété après la confirmation. Une limite de taille ou de contexte peut empêcher l’effet tant que les documents ne tiennent pas. L’attachement préserve le hook de préappel de l’hôte et contribue au même assemblage que la fabrique de contexte existante et les autres sources. [Consommateur documentaire](../tests/consumers/sdk_cli/researcher.nim)

## Exécution de processus

`newShellTool(root, session, policy)` exige les modes exposés et un callback hôte `authorize(ShellRequest)`. La CLI ne peut attacher cet outil. Le mode `argv` transmet un exécutable et ses arguments séparés. Le mode `shell` interprète le script avec `/bin/sh -c`. La demande peut désigner un sous-répertoire ordinaire si `allowSubdirectories` est activé. Le processus peut ensuite effectuer lui-même un `chdir`.

La politique fournit les variables transmises (seul `PATH=/usr/bin:/bin` est fourni par défaut), le délai, les plafonds de capture et d'aperçu, un éventuel quota de processus et le callback d'autorisation. La confirmation SDK est obligatoire par défaut. Si sa voie de confirmation est désactivée, le dispatch refuse l'opération. Un hôte automatisé peut explicitement fixer `requireConfirmation=false` et appliquer son autorisation exacte dans le callback.

Le résultat associe commande, répertoire, identifiant d'opération, durée, code de sortie, stdout et stderr, troncature et identifiant d'artefact. L'artefact conserve la capture dans la limite totale fixée. Les octets non UTF-8 sont encodés en base64. Un code non nul, un timeout, un excès de sortie et un échec de lancement ont chacun un statut distinct. Le timeout et l'excès de sortie interrompent le groupe de processus. Des modifications déjà faites peuvent subsister. Une exception de l'exécuteur après sa prise en charge entraîne une action indéterminée.

L'exécuteur local requiert Linux avec `close_range(CLOSE_RANGE_CLOEXEC)`. Il lance la commande sous l'UID du programme, filtre l'environnement et ferme les descripteurs hérités à l'exécution. Il applique `no_new_privs` et utilise un groupe de processus. Le quota facultatif `maxProcesses` emploie `RLIMIT_NPROC` par UID réel. L'exécuteur refuse une demande de ce quota sous UID 0. La valeur zéro conserve la limite héritée.

**Le shell local dispose des accès aux fichiers et au réseau de l'UID hôte.** Il peut lancer le code du projet, écrire ailleurs et engendrer des descendants qui quittent son groupe. Pour du code non fiable, fournir `ShellPolicy.executor` relié à un environnement isolé, avec montages, réseau, ressources et terminaison maîtrisés par l'hôte. Ce callback doit respecter le délai et les limites de sortie, restituer les deux flux et signaler une issue incertaine par une exception. Le SDK conserve le dispatch, la confirmation, le journal et le stockage.

## Contributions au contexte d’une décision

Un hôte peut garder sa `contextRequestFactory` ou sa sélection `useContext` et y ajouter plusieurs sources indépendantes. `nimagent/context/contributors` expose les attachements. La fonction `collect` fournit une sélection actualisée à chaque décision. Le contenu reste dans le magasin choisi par l’hôte. L’assembleur commun ouvre les fragments sous leurs portées et vérifie la révision.

```nim
import nimagent
import nimagent/context
import nimagent/context/contributors

let store = newAutonomousContextStore()
let note = store.putContextSource("catalog:17", "Edition 2026, page 12", scope="catalog")
agent.attachContributor(ContextContributor(id: "catalog", collect:
  proc(active: Agent): FragmentContribution =
    FragmentContribution(store: store, allowedScopes: @["catalog"], maxTokens: 400,
      pins: @[PinnedFragmentRequest(fragmentId: note.fragmentId, revision: note.revision)])))
```

L’identifiant appartient au constructeur. Chaque lot de fragments déclare les portées admises, les sujets interdits, les références et éventuellement une priorité et un plafond. Le type de contenu vient des métadonnées du fragment. Une référence sans révision suit la révision courante. Une ancienne révision exige une admission historique explicite. Le registre s’ajuste entre runs avec `attachContributor` et `removeContributor`. Une contribution permanente, notamment liée à un garde d’effet, refuse le retrait isolé.

Tous les candidats concourent pour le même budget d’entrée, après réservation des instructions, de la conversation, des outils et de la sortie. Un plafond propre à un contributeur peut seulement réduire la place qui lui est accordée. Avec `requireComplete: true`, chaque référence doit être présente en entier dans la projection finale, sinon le run est suspendu avec `required_contribution_unavailable`. Le manifeste précise le contributeur, la source, la révision, la plage et les motifs d’omission. Les anciennes décisions conservent leur propre manifeste.

L’assembleur garde les instructions de l’hôte et les instructions fixes du rôle au niveau système. Les préférences éditables du rôle sont étiquetées dans un message utilisateur. Documents et résultats d’outils conservent leur statut de données. Un changement de texte ne peut pas enregistrer un outil, modifier la connexion ou approuver un effet. [Contrôle des rôles](compiled_control.fr.md)

### Effets du shell vérifiables sur contrat hôte

Par défaut, `workShell` est opaque et refusé par `requireVerifiedEffects`. Un hôte peut déclarer `ShellPolicy.effect = ShellEffectContract(id: ..., prepare: ..., probe: ...)` pour une famille de commandes étroitement autorisée. Les deux callbacks sont des observations en lecture seule, bornées, et la préparation doit être déterministe. Le témoin est enregistré avant exécution puis contrôlé à nouveau. Le reçu de processus est lié à l'identifiant stable de l'invocation ; seule la sonde de destination peut confirmer la postcondition. Un code zéro n'est pas une preuve et un résultat ambigu bloque les effets ultérieurs. Le contrat n'est pas une sandbox ni une garantie d'absence d'autres effets. Le mode vérifié requiert le dispatch gouverné, pas l'appel direct à Tool.action. Changer les sémantiques du contrat exige de changer son identifiant.

### Premier verrou noyau Linux (opt-in)

`ShellPolicy.kernelLock = KernelLockPolicy(enabled: true, readOnlyRoots: @["/usr", "/lib"], writableRoots: @[workspace])` active Landlock ABI >= 3 et un filtre seccomp natif avant execve. Les racines système sont choisies par l'hôte et doivent exister ; les racines inscriptibles restent dans le workspace. Le filtre refuse la création de sockets, y compris UNIX, et plusieurs interfaces noyau sensibles ; les descripteurs hérités sont fermés à l'exec. Le noyau ou l'architecture non pris en charge provoque un échec de lancement sans repli. Aucun effet de commande n'est certifié par ce mécanisme. Ce premier verrou n'isole pas le PID, les montages, les signaux, les quotas cgroup ou l'OverlayFS ; ne pas le présenter comme une sandbox complète pour code hostile. Il ne garantit pas la confidentialité des métadonnées ni des sorties explicitement autorisées.
