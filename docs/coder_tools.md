# Contrat des outils de programmation

## Périmètre des effets fichier

`newProjectTools(root, session, permissions)` lie les outils à un worktree Git Linux et à son HEAD pour la durée du processus. Les quatre permissions `pfEdit`, `pfCreate`, `pfMove` et `pfDelete` sont indépendantes. L'ensemble vide expose la découverte, la lecture, la recherche et l'inspection des changements. Les mandats existants conservent `newWorkTools` et `workCommand` pour leurs commandes préapprouvées.

| Outil | Précondition et témoin |
| --- | --- |
| `workspaceList`, `workSearch`, `workRead` | Liste bornée, recherche littérale dans les fichiers suivis et nouveaux non ignorés, lecture UTF-8 bornée avec SHA-256 des octets complets. Un chemin inexistant renvoie `absent`. |
| `workCreate` | Destination absente, création exclusive et éventuellement des parents. Retourne la révision relue. Une destination existante renvoie `destination_occupied`. |
| `workEdit` | Révision observée et remplacement exact d'une occurrence unique. La publication native vérifie la préimage et relit la postimage. |
| `workMove`, `workDelete` | Révision attendue obligatoire. Le déplacement requiert un parent existant et un renommage sans écrasement sur le même système de fichiers. Une préimage obsolète renvoie `stale_revision`. |
| `workChanges` | Sans chemin, statut Git court, y compris les noms des fichiers nouveaux. Avec un chemin de fichier, diff borné contre HEAD, ou contre `/dev/null` pour un nouveau fichier. Les pilotes externes de diff, textconv, moniteur de fichiers et filtres de nettoyage sont désactivés pour la prévisualisation. |

Les actions sur le contenu excluent les composants cachés, traversées, liens symboliques, fichiers spéciaux, liens physiques multiples et contenu binaire. L'énumération peut montrer des noms sans donner accès au contenu. Les écritures utilisent le verrou de worktree entre écrivains coopérants. Les opérations natives emploient des descripteurs de répertoire et revérifient source et destination avant publication. Un écrivain extérieur hostile qui déplace des répertoires simultanément exige une isolation OS. L'hôte doit contrôler les métadonnées Git, la racine et le stockage. Les opérations concurrentes entre un shell et un éditeur externe sont soumises aux mêmes limites.

Un résultat d'outil contient son statut métier. L'événement de fin d'appel atteste que le SDK a reçu ce résultat. Une publication dont l'effet a pu commencer et dont l'issue reste inconnue laisse l'action à réconcilier. L'artefact d'intention indique chemins et révisions attendus. Plusieurs créations de répertoire et de fichier peuvent laisser un état partiel.

## Exécution de processus

`newShellTool(root, session, policy)` exige les modes exposés et un callback hôte `authorize(ShellRequest)`. La CLI ne peut attacher cet outil. Le mode `argv` transmet un exécutable et ses arguments séparés. Le mode `shell` interprète le script avec `/bin/sh -c`. La demande peut désigner un sous-répertoire ordinaire si `allowSubdirectories` est activé. Le processus peut ensuite effectuer lui-même un `chdir`.

La politique fournit les variables transmises (seul `PATH=/usr/bin:/bin` est fourni par défaut), le délai, les plafonds de capture et d'aperçu, un éventuel quota de processus et le callback d'autorisation. La confirmation SDK est obligatoire par défaut. Si sa voie de confirmation est désactivée, le dispatch refuse l'opération. Un hôte automatisé peut explicitement fixer `requireConfirmation=false` et appliquer son autorisation exacte dans le callback.

Le résultat associe commande, répertoire, identifiant d'opération, durée, code de sortie, stdout et stderr, troncature et identifiant d'artefact. L'artefact conserve la capture dans la limite totale fixée. Les octets non UTF-8 sont encodés en base64. Un code non nul, un timeout, un excès de sortie et un échec de lancement ont chacun un statut distinct. Le timeout et l'excès de sortie interrompent le groupe de processus. Des modifications déjà faites peuvent subsister. Une exception de l'exécuteur après sa prise en charge entraîne une action indéterminée.

L'exécuteur local requiert Linux avec `close_range(CLOSE_RANGE_CLOEXEC)`. Il lance la commande sous l'UID du programme, filtre l'environnement et ferme les descripteurs hérités à l'exécution. Il applique `no_new_privs` et utilise un groupe de processus. Le quota facultatif `maxProcesses` emploie `RLIMIT_NPROC` par UID réel. L'exécuteur refuse une demande de ce quota sous UID 0. La valeur zéro conserve la limite héritée.

**Le shell local dispose des accès aux fichiers et au réseau de l'UID hôte.** Il peut lancer le code du projet, écrire ailleurs et engendrer des descendants qui quittent son groupe. Pour du code non fiable, fournir `ShellPolicy.executor` relié à un environnement isolé, avec montages, réseau, ressources et terminaison maîtrisés par l'hôte. Ce callback doit respecter le délai et les limites de sortie, restituer les deux flux et signaler une issue incertaine par une exception. Le SDK conserve le dispatch, la confirmation, le journal et le stockage.
