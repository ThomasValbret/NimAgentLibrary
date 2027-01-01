# Piloter un agent et lire sa télémétrie

Depuis la **Flotte**, choisissez **Observer** pour lire les événements sans prendre la main, ou **Piloter** pour ouvrir une session de contrôle. La console est un programme autonome sur le poste de l’opérateur. Le navigateur lui parle en local. Seule la console se connecte aux adresses que vous avez inscrites dans le fichier de flotte.

## Essayer sur une machine

Utilisez cette révision du dépôt, Nim 2.4+, Nimble, un compilateur C et Python 3. L’[atelier](../../examples/remote/workshop.nim) fournit deux réponses simulées. Aucune clé de fournisseur n’est nécessaire.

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
2. Sur **Atelier**, cliquez sur **Piloter**. Choisissez **Expert** puis **Appliquer**. Réduisez **Étapes par exécution** à 5. Les valeurs sont relues sur l’agent. La limite choisie à la construction reste le maximum.
3. Écrivez un message puis cliquez sur **Envoyer** ou utilisez Ctrl+Entrée. Le **dernier reçu** indique le résultat. Pendant une demande, **Intervenir** propose une nouvelle instruction et demande une interruption coopérative. Attendez la fin réelle avant de choisir **Continuer** ou d’abandonner la modification.
4. Dans **Télémétrie**, recherchez `ConfigUpdated`. Comparez **Chronologie**, **JSON détaillé** et **Par type**. **Pause** suspend la lecture de cette page. **Effacer** vide la liste affichée. **Exporter en JSON** reprend les événements filtrés dans la fenêtre locale de 100 lignes.
5. Pour changer d’agent, revenez à **Flotte** ou choisissez son nom dans le sélecteur. Terminez d’abord la demande ou l’intervention en cours. Une fiche représente une destination configurée. Sa présence ne garantit pas que l’agent est joignable.
6. Déconnectez-vous. Arrêtez la console avec Ctrl+C puis exécutez `kill "$agent_pid"` pour terminer l’exemple en arrière-plan. Retirez les variables avec `unset NIMAGENT_CONTROL_TOKEN NIMAGENT_TELEMETRY_TOKEN`.

L’atelier utilise le contrôle HTTP et la télémétrie TCP sur la boucle locale. Pour utiliser un vrai modèle Ollama installé, compilez avec `nimble agent examples/remote/workshop.nim --define=liveModel`. Un tour peut alors consommer des ressources du fournisseur.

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

Choisissez **au plus un transport par fonction et par agent**. Les deux modules peuvent utiliser des transports différents. Donnez-leur le même `id`, par défaut `"agent"`, et des jetons différents de 32 à 256 caractères ASCII visibles. Utilisez des valeurs aléatoires indépendantes par agent et par canal. Les paramètres `host`, `port`, `tokenEnv` et `crypto` sont propres à chaque module. `port = 0` laisse le système attribuer le port. L’hôte le retrouve avec `server.port(rkControl)` ou `server.port(rkTelemetry)`.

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
| `nimble agent examples/remote/workshop.nim --agent-only` | `build/workshop` seul, avec ses modules internes |
| `nimble agent examples/remote/workshop.nim --release --out-dir=build/dist` | Binaires optimisés dans `build/dist` |

Le [pilote de construction](../../scripts/build_agent.py) examine les marqueurs des fabriques conservées dans le binaire sans exécuter l’agent. Une seule capacité produit une console dédiée. Les deux réunies produisent une console commune par défaut. Sans module distant, aucun compagnon n’est construit. Un choix de modules effectué à l’exécution peut conserver plusieurs fabriques. Le fichier de flotte doit décrire les services effectivement démarrés. Utilisez un dossier de sortie distinct pour chaque variante afin d’éviter de distribuer les résultats d’une compilation précédente.

`nim c --path:src mon_agent.nim` reste une compilation directe de l’agent seul. Pour construire uniquement le poste opérateur, utilisez `nim c -d:release --path:src -o:build/console src/nimagent/remote/controller.nim`. Avec `-d:nimagentConsole=control` ou `-d:nimagentConsole=telemetry`, le programme ignore entièrement la configuration et les secrets de l’autre canal. Ces programmes se lancent tous avec un seul argument, le fichier JSON de flotte.

## Déclarer la flotte

Le [fichier de démonstration](../../examples/remote/fleet.json) utilise les ports et noms de variables par défaut. Voici deux fiches sur une machine, la seconde en lecture seule.

```json
{
  "agents": [
    {
      "id": "agent", "label": "Atelier",
      "control": {"transport": "http"},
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

## Chiffrer les échanges entre machines

L’adresse par défaut est `127.0.0.1`. Sur la boucle locale de confiance, les jetons suffisent et le contenu circule en clair si vous omettez `crypto`. **Toute autre adresse requiert le chiffrement authentifié dans les deux sens** avec des clés publiques de pairs vérifiées. L’interface Web reste exclusivement sur la boucle locale du poste opérateur. N’exposez jamais son port au réseau.

L’adaptateur utilise `crypto_box_easy` de libsodium à travers [asymmetric_transfer](../../src/nimagent/experimental/asymmetric_transfer.nim). Installez une version fiable et désignez son chemin absolu dans `NIMAGENT_SODIUM` sur les deux hôtes. Générez les paires dans un environnement de confiance avec `sodium.generateTransferKeyPair()` ou un gestionnaire compatible libsodium. Les variables de clés attendent exactement 32 octets encodés en 64 caractères hexadécimaux. Gardez chaque clé privée sur sa machine. Vérifiez les clés publiques par un canal indépendant.

Exemple pour le contrôle HTTP. L’agent écoute sur sa propre adresse IPv4, ici une adresse de documentation à remplacer. La durée de vie de `sodium` doit couvrir toute la durée du serveur.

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
  lifecycle(), httpControl(host = "192.0.2.10", crypto = protection)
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
      "host": "192.0.2.10", "transport": "http",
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
- Si une fiche est inaccessible, comparez son identifiant, son transport, son port et les variables des deux hôtes. Un refus ne révèle aucun secret. Une panne de la télémétrie ne coupe pas la commande. Si le flux a redémarré et refuse le curseur, choisissez **Réessayer** pour relire son tampon.
- Pour vérifier la version locale, exécutez `nimble remote_acceptance`. Le test démarre deux agents simulés et des consoles distinctes. Avec Playwright installé, `NIMAGENT_TEST_CHROMIUM=/usr/bin/chromium nimble remote_acceptance` vérifie aussi le navigateur. `NIMAGENT_TEST_SODIUM_PATH=/chemin/absolu/libsodium.so nim c -r --path:src tests/test_remote.nim` teste les clés indépendantes sur les deux transports.

[Contrat des échanges](../architecture/remote-composition.md) · [Contrôle](../architecture/operator-link.md) · [Console locale](../architecture/browser-console.md)
