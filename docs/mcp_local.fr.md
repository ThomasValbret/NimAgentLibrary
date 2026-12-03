# Un serveur MCP local dans un agent NimAgent

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`mcp_local.md`](mcp_local.fr.md), le texte français fait foi.

L’extension est optionnelle : `import nimagent` reste le parcours courant.
Ajouter `import nimagent/mcp` permet de connecter un serveur stdio approuvé par
l’hôte. Aucun paquet Nim tiers n’est nécessaire ; un agent sans cet import ne
compile pas le client MCP.

```nim
import nimagent
import nimagent/mcp

let client = waitFor connectMcpStdio("node", @[serverJs, allowedDirectory])
let tools = waitFor client.discoverMcpTools(@["read_text_file"], namespace = "files",
  permissions = {tpSafe, tpReadOnly, tpNoNetwork})
let agent = newAgent(tools = tools)
# L’agent utilise files__read_text_file par son registre/dispatch ordinaires.
# Après utilisation :
let closed = waitFor client.close()
doAssert closed.stopped
```

Le client ne choisit ni exécutable, arguments, environnement, allowlist ni permissions
à partir du texte du modèle. Par défaut, seul PATH et la locale sont transmis au
serveur ; les variables supplémentaires sont un choix explicite de l’hôte.
Les permissions par défaut des adaptateurs exigent une confirmation : l’exemple
ci-dessus est une déclaration explicite de lecture locale par l’hôte, pas une
confiance accordée à `readOnlyHint` du serveur.

Voir [le contrat et ses limites](contracts/mcp.md) et
[l’exemple sans inférence](../examples/example_mcp_local.nim). Version de protocole
**2025-06-18**, client capabilities vide ; les fonctions non prises en charge
sont refusées. Les descriptions et instructions distantes ne sont pas injectées
dans les instructions de l’agent.

## Vérifications reproductibles

`tests/test_mcp_client.nim` utilise un serveur Python local déterministe. Il vérifie
les vrais processus et octets : négociation, pagination, réponses hors ordre,
notifications, refus roots, erreurs connues distinctes d’un résultat négatif,
mandat commun, invalidation de schéma, processus absent, JSON invalide, mauvaises
révisions de protocole, stdout/stderr trop volumineux, délai, descendant arrêté,
et effet déjà écrit avant perte de réponse qui reste indéterminé sans rejeu.
Les mêmes cas regroupés couvrent aussi JSON valides incomplets/nuls, résultats
d’outil mal typés après effet et blocs de contenu invalides. Une réponse `{}`
après effet ne provoque ni crash ni échec terminal connu : elle reste indéterminée.

Interop indépendante : serveur officiel de référence
[`@modelcontextprotocol/server-filesystem@2025.8.21`](https://www.npmjs.com/package/@modelcontextprotocol/server-filesystem/v/2025.8.21),
installé dans un préfixe npm isolé. Dépendances d’exécution séparées : Node.js **22.21.1** qualifié (les dépendances du serveur demandent Node20 ou
>=22), le paquet serveur, `@modelcontextprotocol/sdk@1.17.0` et `zod@3.25.76`
verrouillés ; ce ne sont
pas des dépendances de compilation NimAgent. Le serveur est lancé directement
avec `node .../dist/index.js FIXTURE_DIRECTORY`, et seul `read_text_file` est exposé
à l’agent. Le test lit des octets attendus dans un répertoire synthétique et
confirme l’arrêt du processus. Aucun accès modèle ou service payant.

```sh
mkdir -p build/X/independent
cp tests/fixtures/mcp/independent/package*.json build/X/independent/
# Placer un Node >=22 qualifié sur PATH.
npm ci --prefix build/X/independent --ignore-scripts --no-audit --no-fund
NIMAGENT_MCP_FILESYSTEM_JS="$PWD/build/X/independent/node_modules/@modelcontextprotocol/server-filesystem/dist/index.js" \
  nim c --path:src -r tests/test_mcp_client.nim
```

Le test indépendant est marqué ignoré si cette variable n’est pas fournie ; sa
réussite ne doit pas être déduite de celle des fixtures. La version datée npm est
dépréciée par son éditeur au profit de son versionnement sémantique ; ce reçu
identifie une version d’interop testée, pas une recommandation de déploiement.
Le précheck de registre tenté par le coordinateur a expiré sans verdict : il ne
constitue donc aucune validation de ce serveur.

Le nom/version annoncé dans initialize est `secure-filesystem-server / 0.2.0` ;
il est distinct de la version du paquet npm. La première résolution npm non
verrouillée a échoué : Zod4 renvoyait un schéma réduit à `$schema` sans
`type:object`. Épingler SDK1.17.0/Zod3.25.76 restaure les schémas ; le client n’a
pas été assoupli. Une lecture a aussi réussi sous Node18.19.1, mais les contraintes
engines de dépendances le rendent non qualifié pour ce serveur en général.
Le lock de recette permet `npm ci` dans un préfixe neuf, sans paquets Node dans le SDK.
