# Contrat MCP local de la vague 2

Le namespace optionnel `nimagent/mcp` implémente la version **2025-06-18** sur
stdio, avec des messages JSON-RPC 2.0 UTF-8 délimités par LF. Il ne change ni les
messages NimAgent, ni le stockage, ni le runtime d’exécution des outils.

Sources normatives consultées : [transport](https://modelcontextprotocol.io/specification/2025-06-18/basic/transports),
[cycle de vie](https://modelcontextprotocol.io/specification/2025-06-18/basic/lifecycle),
[outils](https://modelcontextprotocol.io/specification/2025-06-18/server/tools),
[formes JSON normatives](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/main/schema/2025-06-18/schema.ts).
Le client exige cette version exacte ; une autre version ferme la connexion.

## Interface publique

- `connectMcpStdio(executable, args, workingDir, limits, environment)` : lance un
  exécutable explicitement choisi par l’hôte, sans shell, négocie puis initialise.
- `listMcpTools(client)` : métadonnées détachées, non fiables, pagination bornée.
- `discoverMcpTools(client, allowedTools, namespace, permissions, securityLevel)` :
  renvoie des `Tool` ordinaires. Allowlist non vide obligatoire, permissions de
  l’hôte ; les annotations du serveur ne les infèrent jamais.
- `serverInfo`, `drainMcpNotifications`, `pid` : inspection côté hôte.
- `await client.close()` : résultat typé `McpCloseResult`, notamment `stopped`.

Les outils exposés passent par le registre, schéma, sécurité, mandat, hooks,
budgets et journal habituels de l’agent. La couche de transport ne réessaie
aucune invocation. Il n’existe pas de fonction publique d’invocation privilégiée.
Les appels de découverte/initialisation sont des opérations de protocole côté
hôte, pas des actions du modèle.

## Capacités et refus

Client `capabilities={}` : pas de roots, sampling, elicitation ou expérimentation.
Le serveur doit déclarer `tools`. `ping` entrant reçoit `{}` ; toute autre requête
entrante reçoit `-32601`. Les notifications rencontrées sont conservées dans une
file bornée, comme données ; elles ne deviennent pas des instructions.
`notifications/tools/list_changed` invalide les adaptateurs jusqu’à une nouvelle
inspection explicite par l’hôte. Une liste modifiée pendant sa découverte échoue.

Pas de HTTP/SSE, prompts, accès aux ressources, abonnements, authentification,
chargement de ressources liées, conversion multimodale ou reconnexion automatique.
Les contenus d’outil et `structuredContent` sont transportés dans du JSON borné ;
les URI/images/audio restent des données passives. L’outputSchema reste une
métadonnée consultable, sans revendication de validation JSON-Schema intégrale.
Les schémas d’entrée utilisent le validateur commun de NimAgent.

Les descriptions et `instructions` du serveur ne sont pas injectées dans le prompt.
La description du `Tool` est fixe ; les descriptions et annotations originales
restent disponibles uniquement comme métadonnées non fiables. Les annotations
textuelles des schémas (`description`, `title`, exemples, défauts, commentaires)
sont retirées récursivement des schémas transmis ; les noms de propriétés et
contraintes/littéraux de validation restent des données. Noms d’adaptateur
ASCII alphanumériques, `_` ou `-`, de 64 caractères maximum, préfixe compris.

## Résultats et effets

| Situation | Représentation | Action commune |
|---|---|---|
| Résultat MCP valide, y compris résultat fonctionnel négatif | `status=ok`, résultat intégral borné | `asCompleted` signifie réponse reçue ; les critères du but interprètent le contenu |
| Résultat `isError=true` | `McpToolError`, `status=tool_error` | échec connu |
| Erreur JSON-RPC | `McpRemoteError`, `status=protocol_error`, code serveur | échec connu |
| Transport indisponible avant émission | `McpTransportError`, `status=transport_error` | échec connu |
| Délai, fermeture ou réponse inexploitable après émission d’un appel | `ToolOutcomeUnknownError`, `status=indeterminate` | action du journal reste indéterminée jusqu’à réconciliation explicite |

Un succès de transport n’est pas une réussite automatique du but utilisateur.
Une notification d’annulation est consultative : le client ferme aussi le groupe
processus. Fermer ou tuer le serveur ne prouve jamais l’absence d’un effet déjà
produit. Une consommation/issue inconnue n’est ni un succès ni un droit à rejouer.

## Bornes et fermeture

Défauts : message entrant/sortant **1 048 576 octets**, LF compris ; stderr capturé
**65 536 octets** par connexion ; **128 notifications en attente**, **4 096 messages
de contrôle sur la durée de connexion**, **128 outils**, **8 pages**, **16 requêtes
simultanées**, profondeur JSON **64**, délai **5 000 ms** par requête. Les messages
multioctets sont comptés en octets UTF-8, pas en caractères. Le JSON d’enveloppe de
la réponse SDK peut ajouter des octets au message MCP reçu ; le dispatch applique
ensuite sa projection/son artefact de sortie habituels.

Le délai couvre attente du writer, écriture et réponse. Une expiration de
l’initialisation ferme la connexion sans envoyer de notification d’annulation,
conformément au protocole. Il ne se réarme pas sur
une notification de progrès. Après expiration, la fermeture ajoute ses grâces
bornées : EOF puis 500 ms, SIGTERM puis 500 ms, SIGKILL puis au moins 1 000 ms de
confirmation. `stopped=false` indique une limite réelle, jamais un arrêt confirmé.
La file RPC corrèle les identifiants même quand les réponses arrivent dans un
ordre différent. Une réponse non corrélée ou malformée ferme la connexion. Les objets JSON
valides mais incomplets, champs nuls et enveloppes mixtes sont refusés sans
accès mémoire invalide. Un résultat d’outil inexploitable, y compris ses blocs de
contenu ou `isError`/`structuredContent` mal typés, reste indéterminé après émission ;
il ne devient pas un échec connu autorisant un rejeu. Les blocs sont vérifiés au
niveau de leurs champs requis/types, sans décodage des blobs ni validation de format URI.

V1 qualifiée sur Linux/POSIX avec Nim 2.4 et le `posix_spawn` de la stdlib.
`poDaemon` isole le groupe ; le client vérifie son PGID. Une plateforme/compilation
qui ne l’isole pas est refusée. Ce contrôle et le helper partagé de présence de
groupe ne sont pas un sandbox réseau ou de fichiers. Les descendants qui quittent
volontairement ce groupe ne sont pas couverts par l’arrêt du groupe.
L’hôte choisit un serveur local et son périmètre d’accès ; les permissions SDK ne
constituent pas une isolation système d’un exécutable hostile.

Le client et ses futures appartiennent à un seul event-loop asyncdispatch ;
plusieurs appels concurrents dans cette boucle sont pris en charge. Partage entre
threads et backend Chronos non qualifiés. Les descripteurs parent sont nonblocking
et close-on-exec pour ne pas fuiter dans un autre processus lancé ensuite.
