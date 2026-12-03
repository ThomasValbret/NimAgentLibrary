# Modules pour agents locaux

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`local_agent_modules.md`](local_agent_modules.fr.md), le texte français fait foi.

| Import public | Choix du constructeur | Opération |
| --- | --- | --- |
| `nimagent/controls/declarations` | Déclarations, canaux, contraintes | Appels embarqués et descriptions pour adaptateurs |
| `nimagent/controls/session_controls` | `sessionControls`, éventuellement `compactControl` | Diagnostic, journal et compaction sous budget |
| `nimagent/workspace/localgit` | `GitPolicy`, `newLocalGitTools`, `gitControls` | Outils Git et contrôles utilisateur sélectionnés indépendamment |
| `nimagent/workspace/scopes` | `ScopePolicy`, `newWorkspaceScopes`, `bindSession`, `scopeTools`, `scopeControls` | Fichiers locaux et décisions d’extension |
| `nimagent/tools/shell`, `nimagent/controls/shell_controls` | `attachShell`, `shellControls`, `attachShellOutput` | Processus local et sélection explicite d’un résultat |
| `nimagent/context/practices` | Règles portant des `Skill`, champs personnalisables, canaux | Contribution révisionnée, consultation et préférences |
| `nimagent/context/prepared_sources` | Un cache par attachement | Réutilisation d’un lot de fragments sous une portée explicite |

## Git local

`GitPolicy(operations:reads)` fournit statut, branche et HEAD, diff, historique, inspection par identifiant de commit complet, fichiers suivis et nouveaux, et liste des worktrees. Le statut comprend l’empreinte de l’index. Les résultats indiquent `status`, avec code Git et sorties bornées lorsqu’une commande a été exécutée. Une opération sur un dossier ordinaire peut retourner `no_repository`. L’initialisation est un droit distinct, soumis par défaut à confirmation.

Chaque écriture requiert son opération explicitement sélectionnée. `confirm` choisit les confirmations. Stage et unstage concernent un chemin littéral. Les écritures sur un dépôt existant exigent `expectedHead` et `expectedIndex`. Stage demande aussi la révision des octets lus. Unstage conserve le fichier sur disque. Commit vérifie les modes, objets et chemins de l’arbre indexé et la liste exacte des chemins approuvés. La mise à jour de la référence compare l’ancien OID. La création d’une branche et le changement de branche exigent un nom autorisé. Switch refuse les changements locaux. L’ajout d’un worktree requiert aussi une destination exacte, libre et autorisée. Le profil de référence sélectionne les lectures Git.

Le module utilise `runGit` et son exécuteur borné. Les protocoles de transport sont désactivés pour ces invocations. Les hooks, le fsmonitor et la signature de commits sont désactivés. Les opérations susceptibles d’exécuter un filtre Git sont refusées si des pilotes externes sont configurés. L’index non fusionné, une opération Git en cours, une révision changée ou un worktree sale produisent des motifs distincts. Une interruption ambiguë d’une écriture exige une inspection avant reprise. Les contrôles de révision précèdent l’effet. D’autres processus utilisant le même compte peuvent encore agir entre deux commandes Git. Le répertoire et sa configuration doivent être de confiance.

Les lectures Git portent sur le dépôt autorisé, y compris les données historiques. Leur périmètre diffère des droits fins de lecture des outils de fichiers. Les opérations réseau, de nettoyage, de réécriture et de suppression de branche n’ont aucune déclaration dans ce module.

## Périmètre des fichiers

Le mode `singleRoot` autorise une racine, `multipleRoots` une liste, `extensibleRoots` une liste initiale et un plafond d’extension. `processAccess` part de `/` avec les opérations choisies. Le noyau applique les droits du compte. Les contrôles indépendants de type de fichier, chemins cachés, métadonnées Git, stockage de session et octets maximum continuent de s’appliquer. Ces outils Linux travaillent aussi dans un répertoire sans Git. Les mandats liés à un commit conservent leur propre constructeur.

Une racine accorde séparément découverte, lecture, création de répertoire ou de fichier, édition, déplacement et suppression. La racine la plus spécifique gouverne chaque chemin. L’édition exige le hachage de la préimage et réutilise la publication native du SDK. La création de répertoire vise un seul composant dans un parent existant. Elle n’accorde aucun nouveau droit. Les opérations vérifient l’identité de la racine ouverte et travaillent depuis son descripteur. Liens symboliques, traversées, fichiers spéciaux et fichiers à liens physiques multiples sont refusés pour la lecture ou la mutation. Un déplacement entre deux racines est refusé.

`requestWorkspace` enregistre une demande avec racine canonique, raison, opérations et durée (processus ou persistante). Seul le canal utilisateur déclaré peut approuver ou refuser l’identifiant exact. À la reprise les autorisations persistantes sont comparées à l’identité de la racine, au prédicat et au plafond actuels. Les autorisations devenues incompatibles sont retirées. Un stockage de session modifiable par des tiers sort de ce contrat.

Le shell local et Git ont leurs propres permissions. Un shell non isolé peut utiliser les droits de l’UID au-delà du périmètre des outils de fichiers. L’hôte choisit l’exécuteur, les limites et les confirmations. Le shell du modèle et la commande du terminal passent par le même dispatch. Le journal conserve `llm` ou `user:cmInteractive` / `user:cmArguments` comme origine. `/shell-context` autorise l’injection du dernier résultat borné comme donnée révisionnée ; `/shell` ne sélectionne aucune nouvelle sortie.

## Pratiques, contexte et cache

Une règle référence un `Skill` identifié. Le catalogue teste localement les mots de la demande, les extensions du chemin visé, le rôle, le profil et les outils présents. Le constructeur peut fournir les mots associés à une phase ou à un langage. Un outil sensible déclaré dans `beforeTools` requiert la révision complète dans le manifeste avant dispatch, puis à nouveau après confirmation. La règle correspondante reste verrouillée. Les fragments de pratiques et de projet sont des données sous la politique de l’hôte. La sélection ne consomme aucun POST.

`/practices` présente les identifiants, les choix et les préférences. `/practice {"op":"edit","id":"verify","value":"…"}` modifie une pratique éditable. `enable`, `disable`, `reset`, `profile` et `add` appliquent les droits du catalogue. Un identifiant ajouté par l’utilisateur commence par `local-`. Le stockage par défaut est la session. Pour une portée projet ou personnelle, l’hôte fournit les callbacks de lecture et de sauvegarde dans son magasin de préférences ; la sauvegarde reçoit la valeur attendue pour détecter une écriture concurrente.

Les sources de projet sont relues sous la politique applicable à chaque décision. Chaque attachement conserve un lot préparé sous sa portée tant que les sources sélectionnées et leurs octets sont identiques. Un changement invalide ce lot. Les autres attachements et les manifestes passés conservent leur état. La continuité conversationnelle conserve l’ordre des tours et des appels/réponses d’outils. L’assembleur place les données de décision avant la dernière demande utilisateur et conserve l’historique antérieur à sa place.

Le manifeste enregistre la taille et le SHA-256 du contenu système stable, une empreinte séparée du schéma des outils, et le résultat et la durée de préparation par contributeur instrumenté. Le budget couvre toujours l’ensemble des messages et des schémas. Les compteurs d’entrée et de cache du dernier reçu fournisseur apparaissent seulement lorsqu’ils sont déclarés. Les empreintes locales ne mesurent ni le préfixe sérialisé par l’adaptateur, ni un taux de cache fournisseur, ni un KV cache local. Les caches de préparation sont reconstruits au redémarrage.

## Terminal

`--help` décrit le binaire avant ouverture de la session. `/help` décrit les contrôles interactifs. Dans un terminal compatible, les flèches rappellent ou éditent les saisies de ce processus. Une barre oblique inverse en fin de ligne prolonge le prompt sur la ligne suivante. `/more` développe la sortie longue précédente. Les fragments restent provisoires jusqu’au statut du run. Les contrôles en arguments produisent leur résultat sur stdout.

L’hôte peut activer `terminalInterrupt` pour le terminal POSIX. Ctrl-C demande l’arrêt ; le runtime vérifie la demande avant une nouvelle inférence ou un nouvel effet et à la réception de la réponse. Une requête HTTP en cours peut attendre sa réponse ou son délai transport. Le shell local attaché à l’agent arrête son groupe de processus et attend la fin constatée. Les effets déjà réalisés subsistent. Un exécuteur hôte doit documenter sa propre sémantique d’arrêt. Les descendants qui se détachent du groupe exigent un confinement système si l’hôte doit aussi les maîtriser.
