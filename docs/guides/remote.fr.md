# Piloter un agent et lire sa télémétrie

Dans **Flotte**, cliquez sur **Ouvrir l’agent** pour consulter sa fiche. Chaque agent a son propre onglet. **Observer** accède directement à ses mesures sans prendre le contrôle. La console est un programme autonome sur le poste de l’opérateur. Le navigateur lui parle en local. Par défaut, l’agent se connecte aux adresses du contrôleur et du collecteur. L’hôte peut inverser ce sens pour chaque liaison.

## Changer le thème de la console

Dans le bandeau Web ou de bureau, choisissez **Dune**, **Indigo** ou **Papier**. Le thème s’applique à tous les onglets ouverts, y compris les tests et les vues de télémétrie disponibles. Les brouillons et les sessions restent en place. Dans la console distante `--tui`, sélectionnez **Thème** à la fin de la liste de la flotte ou **D** depuis le menu de l’agent, puis le numéro du thème.

Le choix reste local à la fenêtre ou au terminal jusqu’à sa fermeture. Il ne modifie ni les préférences de calibration, ni les agents pilotés. `NIMAGENT_THEME` fixe le thème initial du terminal. Le navigateur et l’application de bureau démarrent en Dune.

![Console distante sous Linux avec un agent d’atelier](../assets/expedition/fleet.png)

## Essayer sur une machine

Utilisez cette révision du dépôt, Nim 2.4+, Nimble, un compilateur C et Python 3. L’[atelier](../../examples/remote/workshop.nim) fournit 40 réponses simulées. Aucune clé de fournisseur n’est nécessaire.

Depuis la racine du dépôt, dans un terminal Bash privé, exécutez ces commandes. Les deux jetons restent dans l’environnement de cette session.

```bash
nimble agent examples/remote/workshop.nim
export NIMAGENT_CONTROL_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex())')"
export NIMAGENT_TELEMETRY_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex())')"
./build/workshop &
agent_pid=$!
./build/workshop.console examples/remote/fleet.json
```

1. Ouvrez l’adresse locale affichée. Copiez le jeton de la ligne suivante dans **Jeton de la console**. Ce troisième jeton change à chaque démarrage de la console. Gardez cette sortie hors des journaux partagés.
2. Ouvrez **Atelier**. La fiche réunit les modèles, la mémoire, les outils, les utilitaires, les skills et les liaisons que l’agent peut décrire. **Prendre le contrôle** déverrouille les réglages autorisés.
3. Choisissez **Run**. Passez le niveau à **Expert** puis cliquez sur **Appliquer**. Réduisez **Étapes par exécution** à 5. L’agent renvoie la valeur retenue. Envoyez une première instruction avec **Envoyer** ou Ctrl+Entrée.
4. Cliquez sur **Tests**. Ajoutez deux tours comme décrit ci-dessous, puis lancez la série. Ouvrez les résultats pour vérifier les réponses. Revenez à **Fiche** pour changer de profil ou de dossier.
5. Ouvrez **Télémétrie** et recherchez `ConfigUpdated`. Comparez **Chronologie**, **JSON détaillé** et **Par type**. Cliquez sur l’onglet de l’agent pour revenir à la vue précédente.
6. Déconnectez-vous. Arrêtez la console avec Ctrl+C puis exécutez `kill "$agent_pid"` pour terminer l’exemple en arrière-plan. Retirez les variables avec `unset NIMAGENT_CONTROL_TOKEN NIMAGENT_TELEMETRY_TOKEN`.

L’atelier utilise le contrôle HTTP et la télémétrie TCP sur la boucle locale. Pour utiliser un vrai modèle Ollama installé, compilez avec `nimble agent examples/remote/workshop.nim --define=liveModel`. Un tour peut alors consommer des ressources du fournisseur.

## Ouvrir la console graphique sous Linux ou Windows

**NimAgent Desktop** est une application séparée de la bibliothèque. Elle contient la console de flotte. Le module `tui()` de l’agent et les autres programmes de contrôle restent indépendants. Pour compiler l’application, consultez le [paquet Nimble](../../packages/desktop/README.md).

1. Sous **Windows x64**, extrayez le ZIP complet dans un dossier de confiance. Conservez les DLL et `cacert.pem` à côté de `NimAgent.exe`. Vérifiez la présence de [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/) puis ouvrez `NimAgent.exe`.
2. Sous **Linux x64**, installez le paquet Debian puis ouvrez **NimAgent Desktop** dans le menu des applications. Avec l’archive portable, décompressez-la et ouvrez `NimAgent`. Il faut GTK 3, WebKitGTK 4.1 version 2.40 ou ultérieure, OpenSSL 3 et les certificats racine.
3. Fermez toute autre console qui écoute déjà sur les mêmes ports. Sélectionnez votre fichier de flotte de confiance. Les fichiers d’exemple sont dans `exemples/` dans les archives et dans `/usr/share/doc/nimagent-desktop/exemples/` pour le paquet Debian. Ils décrivent les canaux de l’atelier. L’agent doit être lancé séparément.
4. Si les variables de liaison manquent, saisissez dans chaque boîte de dialogue le jeton correspondant sur l’agent. Chaque jeton est différent. Le jeton de la console locale est fourni automatiquement à la fenêtre. Une clé de fournisseur se saisit dans **Relais d’inférence**, une fois la flotte ouverte.
5. Ouvrez la fiche de l’agent et utilisez **Run**, **Tests** ou **Télémétrie** selon ses droits. Pour changer de flotte, terminez les opérations et fermez la fenêtre. Fermer l’application arrête aussi son relais et ses services de contrôle et de collecte.

Pour tester avec les réponses simulées de l’atelier, reprenez le premier exemple avec `nimble agent examples/remote/workshop.nim --desktop`. Lancez `./build/workshop.console examples/remote/fleet.json` depuis le même environnement. L’application ouvre sa fenêtre. Cette variante ne requiert ni fournisseur ni clé d’API.

## Piloter la flotte depuis un terminal

Choisissez une seule des deux commandes ci-dessous sur le poste opérateur. Les deux utilisent le même programme que le navigateur. Le module `tui()` embarqué dans un agent reste indépendant.

**Démarrer sans navigateur.** Reprenez l’atelier ci-dessus avec les mêmes jetons. Remplacez la commande de lancement de la console par celle-ci.

```bash
./build/workshop.console --tui examples/remote/fleet.json
```

**Rejoindre une console Web déjà en marche.** Remplacez `49152` par le port affiché au démarrage de cette console. Entrez son jeton temporaire à l’invite masquée. Seules les adresses locales sous la forme `http://127.0.0.1:PORT` sont acceptées. L’adresse de l’agent distant reste dans la flotte.

```bash
./build/workshop.console --tui http://127.0.0.1:49152
```

Choisissez le numéro de l’agent puis validez chaque commande avec Entrée. Une ligne vide revient au menu précédent dans les listes numérotées. Avant de passer du Web au terminal, terminez le tour et cliquez sur **Libérer le contrôle**. Un agent n’a qu’un pilote actif. Une ancienne version de l’agent peut ignorer le signalement d’un contrôle déjà occupé.

| Touche | Utilisation |
|---|---|
| **F** puis **A** | Sélectionner un agent, puis lire sa fiche, ses outils, sa mémoire et ses modules. |
| **L** | Choisir le canal HTTP ou socket et, si la flotte le permet, le sens et l’adresse de la liaison. |
| **G** | Consulter ou modifier les réglages que l’agent expose à distance. |
| **+** puis **A** | Créer un profil d’inférence sur la console. **+** puis **C** remplace une clé quand le relais est arrêté. |
| **I** | Choisir l’inférence sur l’agent ou sur la console et valider le profil. |
| **R** | Échanger avec l’agent. Entrée sur une ligne vide termine la conversation. Sous POSIX, si l’hôte le permet, `/stop` demande l’interruption et `/intervenir nouvelle consigne` propose une correction. Confirmez le nouveau tour après le reçu précédent. |
| **T** | Écrire une consigne par tour, terminer par une ligne vide et confirmer la série. Maximum 12 consignes, 30 tours avec les répétitions. Une demande d’approbation est refusée en mode test. |
| **V** | Consulter les derniers événements. La console les affiche aussi après un tour ou une série si la télémétrie est disponible. |
| **P** | Régler l’affichage et les valeurs de calibration de ce terminal. |
| **Q** | Quitter. En mode attaché, la console Web continue de fonctionner. |

Le terminal suit un agent à la fois. Revenez à **F** pour passer au suivant. Une console de collecte seule ne propose aucune commande de contrôle. Sans télémétrie, **V** disparaît. Pour travailler dans plusieurs onglets ou importer et exporter des plans de test, utilisez l’interface Web.

## Sauvegarder les réglages de chaque interface

- **Bureau ou Web** — Ouvrez **Tests** pour régler les valeurs numériques, les répétitions et le comportement en cas d’écart. Choisissez aussi la vue de télémétrie souhaitée. Dans **Mes réglages de console**, cliquez sur **Enregistrer**. Lors de la prochaine connexion, ouvrez **Tests** puis **Restaurer**. Pour une console de collecte seule, vous pouvez enregistrer et restaurer la vue directement.
- **Terminal** — Utilisez **P** puis **M** pour choisir la vue, le nombre d’événements et les paramètres de test disponibles. **P** puis **S** les enregistre. **P** puis **R** les restaure. Un champ numérique de calibration laissé vide reprend le défaut du modèle.
- **Portée** — Chaque interface a son propre fichier par agent et par chemin de flotte sur le poste opérateur. Sous Linux, les fichiers `desktop-….json`, `gui-….json` et `tui-….json` se trouvent dans `$XDG_CONFIG_HOME/nimagent/console/` ou, par défaut, `~/.config/nimagent/console/`. Déplacer la flotte donne un nouveau jeu de préférences.

Les champs numériques de calibration sont la température, le top P, les jetons de sortie, le délai et les réessais. Le modèle garde ses limites. Ces fichiers excluent les consignes, les résultats, les clés, les jetons, les adresses, le profil actif et les réglages de l’agent. Une restauration n’envoie rien au fournisseur. Pour conserver une session de l’agent, utilisez **Sauvegarder maintenant** dans sa fiche.

## Garder plusieurs agents ouverts

La flotte vérifie les liaisons déclarées à l’ouverture puis toutes les 15 secondes. **Actualiser** force une nouvelle vérification. La carte présente le nom, le rôle éventuel, l’emplacement public, le transport et la protection de chaque liaison. **Partiel** indique qu’une partie seulement des liaisons répond. Des identités incompatibles bloquent l’ouverture de la fiche.

Ouvrez un deuxième agent depuis **Flotte** ou le sélecteur. Sa fiche s’ajoute à côté de la première. Revenez au premier onglet pour retrouver sa consigne, ses résultats et ses filtres. Vous pouvez suivre une série pendant que vous travaillez sur un autre agent. La console ne diffuse jamais une consigne à toute la flotte. Une même fiche ne s’ouvre qu’une fois.

| Services présents sur la fiche | Ce que vous pouvez faire |
|---|---|
| Contrôle seul | **Run** et, si autorisé, **Tests** occupent toute la largeur. L’onglet et le panneau de télémétrie sont absents. |
| Télémétrie seule | **Observer** et filtrer les mesures sans commandes ni prise de contrôle. |
| Les deux | **Run** et **Tests** ouvrent les mesures de la session sur le côté, en dessous sur petit écran. **Télémétrie** agrandit la vue de cet agent. |

**Libérer le contrôle** conserve la fiche ouverte. **×** ferme uniquement l’agent concerné et supprime ses brouillons. **Déconnexion** ferme tous les onglets internes. Une fermeture en cours de travail demande une interruption coopérative. Vérifiez le reçu avant toute nouvelle tentative. Fermer la page, la recharger ou perdre le bail peut arrêter la série. Les brouillons et les résultats affichés restent en mémoire dans la page jusqu’à sa fermeture ou leur remplacement.

## Run et Tests

**Run** prend le contrôle si nécessaire. Les boutons suivent les droits de cet agent. Consultez **Activité récente**, changez les réglages autorisés et lisez le **dernier reçu**. Pendant un tour, **Intervenir** propose une nouvelle instruction et demande une interruption. Attendez la fin réelle avant de choisir **Continuer** ou d’abandonner la modification. Les actions dont l’effet reste incertain doivent être vérifiées sur l’hôte.

**Tests** sert à calibrer un modèle sur un agent. Cette fonction est absente par défaut. L’hôte l’autorise avec `interactiveGrant(calibration = true)`. Les tests de non-régression du SDK restent dans le dépôt.

1. Saisissez une consigne commune, par exemple « Réponds en français, en deux phrases maximum ». La console la rappelle au début de chaque tour.
2. Saisissez « Résume ce projet » puis **Ajouter un tour** et « Propose une vérification de ce résumé ». Le **texte attendu** est facultatif. La console vérifie sa présence exacte, majuscules comprises. Avec l’atelier, utilisez `simulée`. Choisissez de continuer ou de vous arrêter au premier écart.
3. Choisissez jusqu’à 12 tours et 10 répétitions, dans la limite de 30 envois par série et 4 096 octets par envoi avec la consigne commune. Les tours et répétitions utilisent la **même session**. Pour comparer à contexte identique, repartez de sessions équivalentes.
4. Dans **Génération pour cette série**, laissez les champs vides pour conserver les valeurs de l’agent. Comparez par exemple 0,2 et 0,7 de température. La température va de 0 à 2, le Top P de plus de 0 à 1. Le nombre de jetons, le délai et les réessais sont bornés par l’hôte. L’effort de raisonnement apparaît si le modèle le propose. Le fournisseur peut ignorer certains paramètres.
5. Les **Réglages de l’agent** comprennent tous les niveaux autorisés, y compris les limites de mémoire et de cycle de vie. Utilisez **Appliquer** par champ. Ces changements restent actifs après la série. Les paramètres de génération saisis au point 4 sont propres à la série.
6. **Lancer la série** demande une seule confirmation. Le modèle peut être facturé et les outils déjà autorisés peuvent agir. Toute demande de confirmation d’outil est refusée automatiquement pendant un test. Le modèle peut poursuivre après ce refus. Chaque nouveau tour attend le reçu du précédent. Un échec du tour, une perte de liaison ou un effet à réconcilier interrompt la suite. **Arrêter la série** bloque les envois suivants et demande l’interruption du tour actuel si le droit est présent.
7. Ouvrez chaque résultat pour lire le texte, la durée et les jetons déclarés par le fournisseur. Exportez le rapport JSON pour comparer vos essais. **Exporter le plan** conserve les instructions, critères et paramètres de génération. **Ouvrir un plan** les valide et remplit le formulaire sans lancer d’appel. Les réglages persistants de l’agent restent sous votre contrôle.

## Lire les mesures et l’historique

Dans **Run** ou **Tests**, la vue initiale cible la session active. Vous pouvez vous limiter aux événements depuis l’ouverture du mode ou à une exécution particulière. **Historique disponible** relit les observations en mémoire, jusqu’à 300 événements par onglet dans la limite du tampon de l’agent. **Pause** suspend la lecture dans la page, **Effacer** vide la vue locale et **Exporter en JSON** reprend la sélection filtrée. Les compteurs reflètent cette sélection. Un tiret indique une valeur non rapportée. Les omissions du flux sont cumulatives.

**Lire une archive** ouvre un export JSON ou un diagnostic JSONL sur le poste opérateur, jusqu’à 4 Mio et 2 000 événements. L’archive reste séparée du direct. Elle ne déclenche aucun rejeu, même si elle vient d’une autre session. Revenez à **Session active** pour le direct. Traitez les plans, les traces et les résultats exportés comme des données sensibles.

## Enregistrement et dossiers

Ces options sont réservées aux hôtes qui les déclarent. Sur la **Fiche**, prenez le contrôle, choisissez le niveau et cliquez sur **Appliquer**.

| Niveau | Nouveaux événements facultatifs |
|---|---|
| Anonyme | Suspend la capture du flux et les diagnostics gérés par ce module. Les sauvegardes manuelles sont bloquées. |
| Résumé | Début et issue des exécutions, suspensions. |
| Actions | Résumé, outils, décisions d’autorisation, réconciliation et changements de configuration. |
| Détaillé | Tous les événements que l’hôte a autorisés. Le contenu reste limité aux métadonnées par défaut. |

**Anonyme ne garantit pas l’anonymat du fournisseur.** La session, les reçus de contrôle, le journal opérationnel et les preuves de reprise et de rejeu restent actifs. Les enregistrements existants ne sont pas effacés. Les autres systèmes de l’hôte ou du fournisseur peuvent avoir leurs propres journaux. L’agent refuse une modification incompatible avec un export indépendant ou obligatoire. Les niveaux ne peuvent jamais élargir les types ou contenus explicitement autorisés par l’hôte.

**Parcourir…** ouvre la liste des dossiers que l’hôte a autorisés sur sa machine. La console envoie leur alias. L’espace de travail concerne les outils qui suivent la racine modifiable. Le binaire et les sources attachées à des dossiers fixes restent en place. Les diagnostics enregistrent les métadonnées futures dans un nouveau fichier JSONL. Choisissez un dossier de sauvegarde puis **Sauvegarder maintenant** pour copier les enregistrements de session et leurs fichiers joints référencés. L’atelier utilise `build/workshop-data/` dans le dossier de lancement de l’agent.

Pour ajouter ces fonctions dans votre agent, importez `nimagent/remote/locations` et ajoutez les modules suivants à côté du contrôle distant. Préparez des dossiers privés et protégés en écriture, sans liens symboliques. Gardez traces et sauvegardes hors des racines accessibles aux outils.

```nim
recording(),
remoteFolders(
  workspaces = @[("Projet", "/srv/projet"), ("Essai", "/srv/essai")],
  traces = @[("Diagnostics", "/srv/traces")],
  backups = @[("Archives", "/srv/archives")])
```

`recording()` seul est disponible avec `import nimagent/remote`. Chaque liste de dossiers est facultative. Une sauvegarde crée un nouveau dossier `session-…`, limité à 50 000 enregistrements et 64 Mio de fichiers joints. Utilisez uniquement les copies avec un fichier `COMPLETE` contenant l’identifiant de session. Ouvrez la copie à son emplacement d’origine avec `newFileStorageBackend(dossier, identifiant)`. Les chemins des fichiers joints y sont absolus. La copie couvre le stockage natif de session. Elle exclut le modèle, le binaire, les fichiers de travail et les services externes.

## Composer son agent

```nim
import nimagent
import nimagent/remote

let agent = newAgent(model = ollama(), modules = [
  memory(8), planning(), lifecycle(10),
  httpControl(grant = interactiveGrant()),
  socketTelemetry()
])
agent.serveRemote()
```

L’import spécialisé peut être remplacé par `-d:withRemote`. Le profil de compilation `offline` interdit les transports réseau. Un agent construit avec `offline = true` sous un profil réseau peut offrir des réglages et des mesures sans modèle.

| Module facultatif | Port par défaut | Autorité |
|---|---:|---|
| `httpControl()` | 9411 | Réglages publics des modules ajustables et consultation de l’activité |
| `socketControl()` | 9413 | Même contrat sur TCP |
| `httpTelemetry()` | 9412 | Lecture des métadonnées du journal par curseur |
| `socketTelemetry()` | 9414 | Même lecture sur TCP |

Déclarez **au plus un module par fonction et par agent**. Un module peut publier jusqu’à quatre liaisons. Les deux modules peuvent utiliser des transports différents. Donnez-leur le même `id`, par défaut `"agent"`, et des jetons différents de 32 à 256 caractères ASCII visibles. Utilisez des valeurs aléatoires indépendantes par agent et par canal. Les paramètres `host`, `port`, `tokenEnv` et `crypto` sont propres à chaque module. `port = 0` demande explicitement une écoute sur l’agent avec un port attribué par le système. L’hôte le retrouve avec `server.port(rkControl)` ou `server.port(rkTelemetry)`.

- **Lecture seule** — ne déclarez que la télémétrie. Elle n’active ni commande ni canal `cmRemote`.
- **Réglages** — `httpControl()` et `socketControl()` exposent les réglages publics de composition intégrés et ajustables. Les niveaux **Simple**, **Détaillé** et **Expert** règlent la présentation. Le serveur valide les valeurs, les modules présents et les droits. `memory(adjustable = false)` verrouille la fenêtre de mémoire. `settings = false` sur le contrôleur retire les réglages automatiques. Les providers nommés ne peuvent être choisis que dans le catalogue explicite de l’hôte, sous réserve de ses verrous.
- **Conversation** — `grant = interactiveGrant()` autorise les tours, le texte, l’interruption et l’intervention. Pour choisir les droits séparément, fournissez un `OperatorGrant`. Une commande personnalisée doit déclarer `cmRemote` et figurer dans `grant.controls`. Les commandes exclusivement locales, la saisie de secrets, les invites terminal et les paramètres réservés au démarrage restent hors du canal. Le droit d’ouvrir un terminal, une adresse de fournisseur arbitraire ou un outil supplémentaire ne découle jamais d’une connexion.
- **Confirmation** — l’hôte garde son mécanisme de confirmation. Une approbation distante exige un `approvalGate` spécifique et l’affichage fiable des arguments exacts par un moyen séparé. Les identifiants seuls ne permettent pas de décider. Les opérations sudo restent exclues.
- **Hébergement** — `newAgent` n’ouvre aucun port. `serveRemote()` occupe le premier plan. Une application asynchrone peut utiliser `let server = agent.startRemote()`, faire tourner le répartiteur Nim, puis appeler `server.close()` et `await server.waitClosed()`. Ces appels demandent l’arrêt et attendent la fin effective. Un même binaire peut inclure `tui()` et `cli()`. Choisissez un seul pilote actif entre `agent.start()` et le serveur de contrôle. Une télémétrie seule peut accompagner un hôte qui maintient la boucle asynchrone active.

## Choisir les binaires

La commande de construction du SDK s’utilise à la racine du dépôt. Remplacez `examples/remote/workshop.nim` par votre fichier.

| Commande | Sortie pour l’atelier |
|---|---|
| `nimble agent examples/remote/workshop.nim` | `build/workshop` et `build/workshop.console` |
| `nimble agent examples/remote/workshop.nim --separate` | `build/workshop`, `build/workshop.control` et `build/workshop.telemetry` |
| `nimble agent examples/remote/workshop.nim --desktop` | Agent et compagnon graphique natif, avec les modules déclarés |
| `nimble agent examples/remote/workshop.nim --gui-only` | Agent et compagnon Web sans le terminal distant |
| `nimble agent examples/remote/workshop.nim --agent-only` | `build/workshop` seul, avec ses modules internes |
| `nimble agent examples/remote/workshop.nim --setup` | Menu de connexion au démarrage de l’agent |
| `nimble agent examples/remote/workshop.nim --direction=agent` | Connexions sortantes de l’agent uniquement |
| `nimble agent examples/remote/workshop.nim --direction=controller` | Écoute sur l’agent, comme dans la version précédente |
| `nimble agent examples/remote/workshop.nim --define=viaConsole` | Atelier déléguant les appels à la console complète |
| `nimble agent examples/remote/workshop.nim --release --out-dir=build/dist` | Binaires optimisés dans `build/dist` |

Le [pilote de construction](../../scripts/build_agent.py) examine les marqueurs des fabriques conservées dans le binaire sans exécuter l’agent. Une seule capacité produit une console dédiée. Les deux réunies produisent une console commune par défaut. Sans module distant, aucun compagnon n’est construit. Un choix de modules effectué à l’exécution peut conserver plusieurs fabriques. Le fichier de flotte doit décrire les services effectivement démarrés. Utilisez un dossier de sortie distinct pour chaque variante afin d’éviter de distribuer les résultats d’une compilation précédente.

`nim c --path:src mon_agent.nim` reste une compilation directe de l’agent seul. Pour construire uniquement le poste opérateur, utilisez `nim c -d:release --path:src -o:build/console src/nimagent/remote/controller.nim`. Avec `-d:nimagentConsole=control` ou `-d:nimagentConsole=telemetry`, le programme ignore entièrement la configuration et les secrets de l’autre canal. Passez le fichier JSON de flotte en argument, avec `--tui` devant pour utiliser le terminal. La compilation directe avec `-d:nimagentGuiOnly` retire ce mode du compagnon.

## Choisir qui se connecte et où

`--direction=both` est le profil par défaut. Il compile les deux sens et démarre en **Agent → console**. Choisissez `--direction=agent` ou `--direction=controller` pour imposer un seul sens aux deux binaires. Le sens désigne le poste qui ouvre la connexion. Les droits restent les mêmes dans les deux cas. Aucun essai automatique dans l’autre sens en cas de panne.

| Sens | Adresse sur l’agent | Adresse dans la console |
|---|---|---|
| Agent → console | Destination du contrôleur ou du collecteur | Adresse locale d’écoute de ce service |
| Console → agent | Adresse locale d’écoute de l’agent | Destination de l’agent |

- **Au démarrage**, `--setup` ajoute un court menu terminal à `serveRemote()`. Pour chaque liaison, choisissez 1 ou 2 puis entrez une adresse, par exemple `http://127.0.0.1:9411` ou `127.0.0.1:9414` pour TCP. Entrée conserve le choix affiché. Une direction imposée n’est plus proposée.
- **Dans un agent équipé de `tui()`**, utilisez `/menu` ou les commandes `/control-direction agent`, `/control-address http://127.0.0.1:9411`, `/telemetry-direction controller` et `/telemetry-address 127.0.0.1:9414`. Elles préparent le prochain démarrage du service dans le même processus. Terminez d’abord la session de pilotage local. Les liaisons supplémentaires ajoutent un numéro, par exemple `/control-2-address`.
- **Dans la console**, allez dans **Flotte → Connexions**, même si l’agent ne répond pas. Libérez le contrôle de cette fiche avant de modifier sa liaison. Choisissez le sens et l’adresse puis **Appliquer**. Le changement ferme la fiche concernée et reste en mémoire jusqu’au redémarrage de la console. L’autre poste doit être configuré en conséquence. Le navigateur choisit parmi `host` et les adresses autorisées dans `addresses`. Il ne peut pas rediriger un jeton vers une adresse saisie librement.
- **Dans le code**, indiquez `direction = fromAgent` ou `direction = fromController` pour verrouiller une route. Dans la flotte, utilisez `"direction": "agent"` ou `"direction": "controller"`. Omettre ce champ laisse le choix au profil de compilation. Pour migrer une flotte qui écoutait déjà sur les agents, compilez les deux postes avec `--direction=controller`.

Les adresses acceptées sont des IPv4 numériques avec port facultatif. HTTP accepte aussi une URL racine `http://IPv4:port/`. Les noms DNS, chemins, redirections et identifiants dans l’URL sont refusés. Les adresses hors boucle locale exigent des clés épinglées dans les deux sens.

**Exemple de déploiement séparé.** Compilez avec `--separate`. Le poste local lance `workshop.control` avec uniquement le jeton de contrôle. Le serveur de collecte lance `workshop.telemetry` avec uniquement le jeton de télémétrie. Sur l’agent, donnez à `httpControl()` l’adresse du premier et à `socketTelemetry()` celle du second. Chaque service peut avoir ses propres clés et sa propre direction. La GUI Web reste sur la boucle locale de chaque poste. Plusieurs agents sur le même poste opérateur utilisent des ports d’écoute distincts par route.

## Déclarer la flotte

Le [fichier de démonstration](../../examples/remote/fleet.json) utilise les ports et noms de variables par défaut. Voici deux fiches sur une machine, la seconde en lecture seule.

```json
{
  "agents": [
    {
      "id": "agent", "label": "Atelier",
      "control": {"transport": "http", "addresses": ["http://127.0.0.1:9511"]},
      "telemetry": {"transport": "socket"}
    },
    {
      "id": "archives", "label": "Archives",
      "telemetry": {"transport": "http", "port": 9512, "tokenEnv": "ARCHIVES_READ_TOKEN"}
    }
  ]
}
```

Pour la seconde fiche, l’hôte déclare `httpTelemetry("archives", port = 9512, tokenEnv = "ARCHIVES_READ_TOKEN")`. Le fichier contient les **noms** des variables, jamais leurs valeurs. Limite de 32 points d’accès par console, soit 16 agents ayant les deux canaux. Le navigateur reçoit l’identité, le libellé, le type et le transport. Le poste opérateur fixe les adresses IPv4 et les clés. Les secrets ne sont pas transmis à la page. Pour des opérateurs ayant des droits différents, utilisez des consoles séparées avec des environnements séparés.

## Changer de liaison

Par exemple, pour proposer à la fois HTTP et socket au même contrôleur, déclarez sur l’agent `httpControl(alternatives = @[route(viaSocket, "ALT_CONTROL_TOKEN")])`. Le poste opérateur utilise le même second jeton indépendant. Son fichier de flotte contient les deux profils.

```json
{
  "agents": [{
    "id": "agent", "label": "Atelier", "location": "Poste local",
    "control": [
      {"transport": "http", "profile": "Local HTTP"},
      {"transport": "socket", "profile": "Local TCP", "tokenEnv": "ALT_CONTROL_TOKEN"}
    ]
  }]
}
```

Dans **Fiche → Liaisons**, choisissez une autre route joignable de la même instance puis confirmez. Attendez d’abord la fin de tout travail. Une bascule de contrôle libère la connexion précédente. Utilisez ensuite **Prendre le contrôle** ou **Run**. Les profils de télémétrie suivent le même principe, avec un curseur partagé. Le paramètre `crypto` de chaque `route` et les champs `incoming` et `outgoing` du profil permettent de proposer des protections différentes. Le choix change de liaison préconfigurée. Il ne modifie aucune clé ni aucun port sur l’agent. Les anciennes liaisons restent accessibles à leurs détenteurs tant que l’hôte les expose.

## Faire exécuter une inférence par la console

Par défaut, **l’agent appelle son fournisseur**. Pour inclure les adaptateurs du relais dans le compagnon, ajoutez une seule ligne `fullConsole(),` à la liste des modules à côté de `httpControl()` ou `socketControl()`. Cela ne change ni le modèle actif ni ses droits. Pour un compagnon réduit, utilisez par exemple `fullConsole({cpOpenAI, cpOllama})`. Sans modification du fichier, `--relay` inclut les adaptateurs sur le poste de contrôle. Avec `--separate`, le collecteur reste indépendant.

Le harnais reste sur l’agent. Il compose le contexte et les schémas d’outils, contrôle le budget, vérifie les autorisations et exécute les outils. Le **processus de la console distante** appelle le fournisseur configuré et renvoie le message, les demandes d’outils et les compteurs disponibles. La page Web et le terminal de la console permettent de gérer ce relais.

### Changer de fournisseur entre deux tours

Dans l’agent, ajoutez `import nimagent/remote/relay` et choisissez `fullConsole(inference = consoleInference())`. Ce module autorise le passage au relais. Au démarrage, l’agent utilise encore son modèle local. Le premier tour sur l’agent fonctionne même si le relais est arrêté.

```nim
import nimagent
import nimagent/remote
import nimagent/remote/relay

let agent = newAgent(model = ollama(), modules = [
  memory(), lifecycle(), httpControl(grant = interactiveGrant()),
  fullConsole(inference = consoleInference())
])
agent.serveRemote()
```

1. Pour essayer les deux sens, compilez l’[atelier](../../examples/remote/workshop.nim) avec `nimble agent examples/remote/workshop.nim --define=switchable`. Préparez les jetons de contrôle, de télémétrie et de relais décrits ci-dessous. Lancez `./build/workshop` et `./build/workshop.console examples/remote/fleet-relay.json` dans les environnements correspondants.
2. Ouvrez la fiche de l’agent. Pour un fournisseur à clé, enregistrez-la dans **Relais d’inférence**. Cliquez sur **Prendre le contrôle** ou entrez dans **Run**. Envoyez une question au modèle de l’agent.
3. Quand la réponse est terminée, choisissez **Exécuter sur → Console**, puis le **Fournisseur** et le **Modèle**. Cliquez sur **Appliquer** et vérifiez la destination proposée. Le prochain appel transmettra le contexte utile au fournisseur de la console, y compris les échanges antérieurs retenus et les schémas des outils.
4. Attendez la confirmation sous **Inférence active**. Vous pouvez ensuite poser une autre question, choisir un autre profil ou passer à **Tests**. Une série en cours garde ses paramètres jusqu’à son arrêt.
5. Pour reprendre en local, choisissez **Agent**. L’interface présélectionne le dernier modèle local. Validez avec **Appliquer**. Le retour depuis un profil dynamique désactive le relais de cet agent. La session, les outils, les résultats précédents et les plafonds de requêtes sont conservés.

Le choix sur **Agent** reprend le modèle déclaré avec `model` ou les paires autorisées par `providers`. L’atelier propose `rapide` et `analyse`. Définissez `NIMAGENT_FAST_MODEL` et `NIMAGENT_DEEP_MODEL` avant son lancement pour adapter leurs identifiants. Le choix sur **Console** réunit les profils du fichier de flotte et ceux ajoutés en direct. Le navigateur et le terminal attaché à la même console partagent cette liste. La fenêtre de bureau utilise sa propre instance de console. Utilisez **Actualiser les profils** dans la fiche Web pour retrouver un profil ajouté depuis le terminal.

Pour réduire le compagnon et la liste autorisée par l’agent, utilisez par exemple `fullConsole({cpOllama}, inference = consoleInference(profiles = @["local"]))`. Pour TCP, choisissez `consoleInference(transport = viaSocket)` et `"transport": "socket"` dans le bloc `relay`. Un autre identifiant d’agent doit être identique dans `httpControl(id = ...)` ou `socketControl(id = ...)`, `consoleInference(id = ...)` et la flotte.

Un verrou du fournisseur ou du modèle interdit le passage au relais. Un tour actif, une action à réconcilier, une capacité de contexte inconnue ou insuffisante et un historique incompatible peuvent aussi empêcher la transition. En cas de refus, le choix précédent reste en place. Si la connexion se coupe entre le changement sur l’agent et l’activation du relais, vérifiez les deux états dans la fiche et réappliquez le profil avant de poursuivre. Aucun envoi automatique de secours ne part vers un autre fournisseur.

Les commandes [locales du TUI et de la CLI](composition.fr.md#choisir-le-fournisseur-et-le-modèle-sur-lagent) fonctionnent indépendamment du contrôle distant.

### Ajouter un profil en direct

Un profil associe un nom à un fournisseur, un modèle et, si nécessaire, une clé. **Vous pouvez ajouter un profil sans modifier le fichier de flotte, redémarrer la console ou recompiler l’agent.** Il faut avoir déployé une console dotée du relais, avoir déclaré le canal `relay` et son jeton distinct, puis avoir autorisé la délégation côté agent. L’[exemple de flotte](../../examples/remote/fleet-relay.json) est déjà prêt. À la première installation, un bloc `"relay": {}` suffit avec les paramètres réseau par défaut. La liste `providers` peut démarrer vide.

1. Dans **Flotte**, ouvrez l’agent. Dans **Fiche → Relais d’inférence**, cliquez sur **+ Ajouter un profil**. Au terminal, utilisez **+** puis **A**.
2. Saisissez un nom comme `redaction`, choisissez le fournisseur et entrez l’identifiant exact du modèle. Choisissez son adresse standard ou une destination de la même famille déjà autorisée dans la flotte. Vérifiez l’adresse affichée avant de saisir la clé. Un serveur sur `127.0.0.1` se trouve sur le poste de la console.
3. Entrez la clé dans le champ masqué. Par défaut, elle porte le nom du profil. Vous pouvez donner un autre nom dans **Nom de clé**, par exemple `equipe-texte`. Au terminal, attendez l’invite de saisie masquée. Pour un serveur local sans authentification, laissez la clé vide si le champ est facultatif.
4. Adaptez au besoin les limites de contexte et de sortie au modèle. Validez **Créer le profil**. Le modèle actif reste en place. La création ne vérifie pas la clé auprès du fournisseur et n’effectue aucune inférence.
5. Pour utiliser le profil, ouvrez **Run** ou **Tests**, choisissez **Console**, le fournisseur et le modèle puis **Appliquer**. Au terminal, utilisez **I** et choisissez la ligne **Console** correspondante. Le premier tour réel peut être facturé.

**Où va le profil ?** Sans coffre, le profil et sa clé chiffrée restent en mémoire jusqu’à l’arrêt du processus de la console. Fermer puis rouvrir le navigateur ne les efface pas. Avec un coffre, la console retrouve les profils et les clés chiffrées au démarrage. Il faut réactiver le relais avant le prochain appel. Les métadonnées publiques, notamment le nom du profil, le nom de clé et le modèle, sont lisibles sur disque. Ne placez aucun secret dans ces champs.

Le formulaire indique le mode de conservation. Pour conserver les prochains ajouts sans modifier la flotte, fournissez au démarrage de la console `NIMAGENT_RELAY_VAULT`, le chemin absolu d’un répertoire privé existant, et `NIMAGENT_RELAY_MASTER_KEY` comme décrit plus bas. Le champ `relay.vault` de la flotte est prioritaire. Réservez un coffre distinct à chaque flotte. Un profil utilisant une destination de la flotte dépend de sa déclaration lors des prochains démarrages.

**Limites.** Chaque agent peut avoir 16 profils en comptant les profils préchargés. Les noms de profil et les alias de clé doivent être uniques dans leur catégorie, sur 1 à 48 caractères parmi `a-z`, `A-Z`, `0-9`, `_` et `-`. Seuls les adaptateurs compilés sont proposés. Une URL libre ou un protocole supplémentaire nécessite une configuration de l’hôte. Si l’agent filtre les noms de profils ou verrouille son fournisseur, la création d’un profil ne lève pas cette restriction.

### Utiliser un modèle fixe sur la console

Pour un agent qui délègue dès le premier tour, utilisez `relayModel`. Si le relais appartient à un catalogue de fournisseurs nommés, on peut revenir à un autre fournisseur déclaré. L’hôte peut imposer `lockProvider = true` ou `lockModel = true`.

```nim
import nimagent
import nimagent/remote
import nimagent/remote/relay

let agent = newAgent(model = relayModel("qwen3:8b"), modules = [
  memory(), lifecycle(), httpControl(grant = interactiveGrant()),
  fullConsole()
])
agent.serveRemote()
```

Le relais possède un troisième jeton `NIMAGENT_RELAY_TOKEN`, indépendant des jetons de contrôle et de télémétrie. Le port par défaut est 9415 en HTTP et 9416 en TCP (`transport = viaSocket`). Cette liaison part toujours de l’agent. Elle a ses propres paramètres `host`, `port`, `tokenEnv` et `crypto`. Les champs `incoming` et `outgoing` du fichier de flotte suivent les mêmes règles que pour le contrôle. Seule la génération de messages sans diffusion progressive est disponible. L’agent et la console doivent convenir du nom du modèle, de sa fenêtre de contexte et du plafond de sortie.

### Essai avec Ollama sur le poste de contrôle

1. Installez le modèle sur le poste de contrôle. Dans le [fichier d’exemple](../../examples/remote/fleet-relay.json), remplacez `qwen3:8b` par son identifiant au besoin.
2. Reprenez les deux jetons de l’atelier. Générez un troisième jeton avec `export NIMAGENT_RELAY_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex())')"` puis indiquez `export NIMAGENT_RELAY_MODEL="qwen3:8b"`. Pour une console distante, réglez aussi `NIMAGENT_RELAY_ADDRESS` et configurez le chiffrement dans le code.
3. Compilez `nimble agent examples/remote/workshop.nim --define=viaConsole`. Lancez l’agent puis `./build/workshop.console examples/remote/fleet-relay.json`.
4. Dans **Fiche → Relais d’inférence**, vérifiez le profil et l’adresse, puis cliquez sur **Activer le relais**. Utilisez **Run** ou **Tests**. **Désactiver** ferme l’accès aux prochains appels. L’activation est liée au processus de la console, elle peut survivre à la fermeture de l’onglet. Elle est perdue au redémarrage. Un relais arrêté ou un modèle incompatible provoque un échec sans repli automatique.

### Enregistrer une clé sous un nom

Créez un répertoire privé hors du dépôt et des dossiers accessibles aux outils. Sur le poste opérateur uniquement, fournissez `NIMAGENT_RELAY_MASTER_KEY`, une clé aléatoire de 32 octets représentée par 64 caractères hexadécimaux. Conservez-la dans un gestionnaire de secrets distinct du coffre. Une nouvelle clé maîtresse ne pourra pas déchiffrer les anciennes entrées. Pour précharger un profil lors du déploiement, vous pouvez aussi utiliser un bloc comme celui-ci dans la flotte, en adaptant les chemins et le modèle.

```json
{
  "relay": {
    "vault": "/srv/console/coffre",
    "providers": [{
      "name": "production",
      "family": "openai",
      "keyName": "equipe",
      "model": "gpt-4o-mini",
      "destination": "https://api.openai.com/v1/chat/completions",
      "contextTokens": 8192,
      "maxTokens": 2048
    }]
  }
}
```

Dans **Relais d’inférence**, sélectionnez le profil et vérifiez sa destination. Saisissez la clé uniquement dans le champ dédié puis choisissez **Enregistrer la clé**. La console chiffre l’entrée nommée avec le coffre AES-256-GCM du SDK. La saisie ne traverse ni le harnais ni les événements de contrôle de l’agent. Elle reste hors des traces, des plans et de la capture HTTP du fournisseur. Le navigateur et le processus opérateur manipulent brièvement la valeur en clair. N’enregistrez pas le trafic avec les outils de développement. Ne placez jamais la clé dans une instruction, un plan, le fichier de flotte ou une URL. Les messages ordinaires ne disposent pas de cette protection.

| Famille dans la flotte | Sélection à la compilation | Protocole |
|---|---|---|
| `openai` | `cpOpenAI` | OpenAI ou compatible, chemin finissant par `/chat/completions` |
| `allmodels` | `cpAllModels` | Chat Completions avec la politique de rétention par défaut du SDK |
| `anthropic` | `cpAnthropic` | `/v1/messages` |
| `gemini` | `cpGemini` | `/models/MODELE:generateContent` |
| `ollama` | `cpOllama` | `/api/chat` |
| `lmstudio` | `cpLMStudio` | Chat Completions de LM Studio |
| `llamacpp` | `cpLlamaCpp` | Chat Completions de llama.cpp |

Dans le fichier de flotte, l’absence de clé n’est permise que pour les serveurs locaux compatibles OpenAI, Ollama, LM Studio et llama.cpp, avec `allowLoopbackHttp` explicite et une destination littérale sur `127.0.0.1`. La console n’accepte aucun changement d’URL du fournisseur par le modèle. Le fournisseur reçoit les messages et schémas nécessaires à l’appel, y compris en mode anonyme. Aucun réessai automatique, une requête encadrée de 64 Kio au maximum et deux minutes de délai fournisseur au maximum. Une perte de réponse peut correspondre à un appel facturé.

## Chiffrer les échanges entre machines

L’adresse par défaut est `127.0.0.1`. Sur la boucle locale de confiance, les jetons suffisent et le contenu circule en clair si vous omettez `crypto`. **Toute autre adresse requiert le chiffrement authentifié dans les deux sens** avec des clés publiques de pairs vérifiées. L’interface Web reste exclusivement sur la boucle locale du poste opérateur. N’exposez jamais son port au réseau.

L’adaptateur utilise `crypto_box_easy` de libsodium à travers [asymmetric_transfer](../../src/nimagent/experimental/asymmetric_transfer.nim). Installez une version fiable et désignez son chemin absolu dans `NIMAGENT_SODIUM` sur les deux hôtes. Générez les paires dans un environnement de confiance avec `sodium.generateTransferKeyPair()` ou un gestionnaire compatible libsodium. Les variables de clés attendent exactement 32 octets encodés en 64 caractères hexadécimaux. Gardez chaque clé privée sur sa machine. Vérifiez les clés publiques par un canal indépendant.

Exemple pour le contrôle HTTP. Cet exemple impose le sens console vers agent. L’agent écoute sur sa propre adresse IPv4, ici une adresse de documentation à remplacer. La durée de vie de `sodium` doit couvrir toute la durée du serveur.

```nim
import std/os
import nimagent
import nimagent/remote

let sodium = openAsymmetricTransfer(getEnv("NIMAGENT_SODIUM"))
let protection = RemoteCrypto(
  incoming: peerKeysFromEnv(sodium, "AGENT_RX_PRIVATE", "CONSOLE_TX_PUBLIC"),
  outgoing: peerKeysFromEnv(sodium, "AGENT_TX_PRIVATE", "CONSOLE_RX_PUBLIC")
)
let agent = newAgent(offline = true, modules = [
  lifecycle(), httpControl(host = "192.0.2.10", direction = fromController, crypto = protection)
])
try:
  agent.serveRemote()
finally:
  sodium.close()
```

Côté console, la clé publique attendue en entrée est celle de la sortie de l’agent. La configuration inverse les directions.

```json
{
  "agents": [{
    "id": "agent",
    "control": {
      "host": "192.0.2.10", "transport": "http", "direction": "controller",
      "incoming": {"privateEnv": "CONSOLE_RX_PRIVATE", "peerEnv": "AGENT_TX_PUBLIC"},
      "outgoing": {"privateEnv": "CONSOLE_TX_PRIVATE", "peerEnv": "AGENT_RX_PUBLIC"}
    }
  }]
}
```

Pour une paire par machine et par canal, `duplex(peerKeysFromEnv(sodium, "LOCAL_PRIVATE", "PEER_PUBLIC"))` réutilise cette paire dans les deux sens. Déclarez alors la même paire dans les deux champs JSON du poste opérateur. Pour la télémétrie, utilisez les mêmes champs dans `telemetry` avec d’autres clés et un autre jeton. Le service reste en lecture seule, y compris quand il reçoit un curseur. Renouvelez les secrets en arrêtant les deux extrémités, en provisionnant les deux nouvelles configurations puis en redémarrant. Aucun repli automatique en clair.

L’enveloppe protège le contenu applicatif. Les adresses, la taille, le transport et l’identifiant du canal restent observables. Ce protocole expérimental ne fournit ni TLS, ni confidentialité persistante après compromission des clés, ni gestion centralisée des identités. Limitez les ports aux pairs autorisés par le pare-feu.

## Garanties et dépannage

- Le journal d’exécution, les garde-fous sur les effets, les budgets, les droits et le [rejeu](composition.fr.md#4-vérifier-ce-qui-sest-réellement-passé) restent ceux de l’agent. Un accusé de réception signale une acceptation. Attendez le reçu final avant de conclure. Un effet indéterminé doit être réconcilié par l’hôte.
- Une perte de connexion ne provoque aucune répétition d’une commande. Reconnectez-vous et examinez le dernier reçu et le journal. Le bail de contrôle expire par défaut après 30 secondes sans activité. Une interruption demandée peut prendre du temps.
- Le flux commence à l’abonnement. `capacity` vaut 128 par défaut. `gap` signale des événements perdus et `omittedRecords` compte les enregistrements trop volumineux. `kinds` filtre les types à la source. `fullKinds` autorise explicitement le contenu complet de types précis, potentiellement sensible. Les filtres de la page agissent après réception.
- Si une fiche est inaccessible, comparez son identifiant, son transport, son port et les variables des deux hôtes. Un refus ne révèle aucun secret. Une panne de la télémétrie ne coupe pas la commande. Après un redémarrage, fermez la fiche, actualisez la flotte puis rouvrez l’agent pour vérifier sa nouvelle identité.
- Pour vérifier la version locale, exécutez `nimble remote_acceptance`. Le test démarre deux agents simulés et des consoles distinctes. Avec Playwright installé, `NIMAGENT_TEST_CHROMIUM=/usr/bin/chromium nimble remote_acceptance` vérifie aussi le navigateur. `NIMAGENT_TEST_SODIUM_PATH=/chemin/absolu/libsodium.so nim c -r --path:src tests/test_remote.nim` teste les clés indépendantes sur les deux transports. `NIMAGENT_TEST_CHROMIUM=/usr/bin/chromium python3 tests/relay_acceptance.py` vérifie les sept familles avec un fournisseur HTTP simulé, la création en direct, le coffre, les préférences et les traces. Sous POSIX, la même commande pilote le terminal en mode autonome et en mode attaché.

[Contrat des échanges](../architecture/remote-composition.md) · [Contrôle](../architecture/operator-link.md) · [Console locale](../architecture/browser-console.md)
