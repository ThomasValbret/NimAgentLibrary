# Construction explicite et frontières d’exécution

La PR #41 est revue à `7188c62e3b5f6ce8be2b41189f89bfa4e5ebb221`. Ses neuf journaux Docker et les empreintes du paquet ont été relus. La PR #42 est exécutée à `abd69f832972dbfb3c2188d2184cb6142013f236`. Le candidat de #43 et de l’intégration est `c9f11d2f4c952f679ef9305f05d5b43e07803ff3`. Le commit de livraison suivant ajoute seulement ce reçu. Les deux PR sont empilées pour permettre une revue indépendante des changements d’autorité des outils.

## Constats et décisions

| Hypothèse transmise | Verdict et preuve |
| --- | --- |
| Protection réseau | Confirmée par lecture du chemin initial, corrigée. L’autorisation portait sur le nom initial et le client pouvait rediriger. Le GET public standard utilise une IPv4 validée et désactive les redirections. Test après correction sur une véritable connexion dans un namespace sans accès externe. |
| Chargement automatique de secrets | Réfuté sur les constructeurs exercés. Une variable témoin reste absente en présence de `.env` et `.envkey`. Le chargement explicite du fichier la rend disponible. Les fournisseurs lisent leur environnement. Les appels au chargeur dans les programmes hôtes relèvent de ces programmes. |
| Outil implicitement sûr | Confirmé pour les surcharges historiques sans permissions. La macro ne déduit pas les effets du code Nim. Le registre strict refuse les déclarations implicites ou contradictoires et conserve une confirmation obligatoire même si les contrôles changent. Les anciens registres gardent leur contrat. |
| Multiples constructeurs | Partiellement fondé. Huit déclarations source de `newAgent` couvrent deux familles conditionnelles et les variantes registre/liste, nom explicite/par défaut. Elles délèguent au même assemblage. `buildAgent` ajoute une signature commune. |
| Fournisseur et skills implicites | Confirmé sur les chemins historiques applicables. Le parcours explicite refuse un choix absent ou contradictoire, et accepte un gestionnaire de skills fourni sans explorer le répertoire courant. |
| Budget monétaire obligatoire | Réfuté. Aucune devise ni grille tarifaire n’est requise. Le suivi disponible est facultatif. Un plafond conservateur de POST peut porter un majorant d’argent établi par l’hôte. Il n’existe pas de portefeuille générique à tarifs variables. |
| Zéro pour toutes les limites | Partiellement fondé. Douze inférences ReAct ont abouti avec zéro comme plafond d’étapes. Les compteurs persistent. Une session ayant consommé 1/2 conserve son plafond à la réouverture avec zéro, consomme le reliquat, puis refuse à 2/2 même rouverte avec 20. Le contexte zéro demande une capacité technique. |
| Fenêtre annoncée inférieure au plafond hôte | Défaut reproduit. Le même témoin Direct sur #41 donnait `rsCompleted`, fenêtre 32 000, un envoi. Sur le candidat il donne `rsSuspended`, `indispensable_context_exceeds_budget`, fenêtre 512, zéro envoi. La capacité non connue localement et l’estimation du contenu restent des limites. |
| Parallélisme des effets | Confirmé avant correction par deux confirmations et deux opérations simultanées. Après correction, lectures indépendantes simultanées, écritures et groupes mixtes sérialisés. Un échec de stockage propage sa cause après l’achèvement de l’autre lecture. Une annulation en cours de groupe attend les deux lectures et prévient l’inférence suivante. |
| Schéma dynamique et cache | Confirmé et volontaire. Deux POST de 348 et 2 360 octets ont un préfixe commun de 139 octets dans la sérialisation de l’adaptateur de fixture. Le contenu système de 19 octets reste identique. Le second schéma contient aussi `artifactRead` après création de l’artefact. Aucune mesure de cache fournisseur. |
| Reprise exacte, répétitions et grands modules | Reprise durable de session et procédures déjà disponibles. Reprise exacte d’un run ReAct différée. La répétition seule ne caractérise pas une stagnation. Rôles, mandats, adaptation et mémoire restent optionnels. Aucun découpage entrepris sur le seul critère de volume. |

### Autorités distinctes sur les parcours avancés

Le zéro de `AgentConfig.maxSteps` s’applique à la boucle ReAct. Une procédure utilise son propre `TaskBudget`. Le constructeur `initTaskBudget` donne 20 étapes par défaut, avec un minimum de 1. Un budget de tâche construit automatiquement lorsque `AgentConfig.maxSteps == 0` reçoit 24 étapes. Son `maxTotalTokens` facultatif borne une consommation de tâche. `newDelegator` exige des plafonds positifs d’inférences, de POST et d’outils pour le parent. Il réserve des allocations finies pour les enfants. Ces deux modules optionnels peuvent donc refuser une exécution alors qu’un agent ReAct ordinaire peut fonctionner sans plafond d’appels. [Budget de procédure](../../src/nimagent/core/procedure.nim) · [Création des tâches](../../src/nimagent/core/task_runtime.nim) · [Délégation bornée](../../src/nimagent/delegation/bounded.nim)

## Recettes exécutées

- Sous Nim 2.4.0, `bash scripts/qa/explicit_consumers.sh` est sorti avec le code 0. Les trois sources ont été écrites dans un projet extérieur, puis versionnées pour reproduction. La recette les compile hors checkout, à partir du paquet installé, sans `--path:src`. Les 139 sources SDK installées concordent avec le candidat. Le fournisseur OpenAI-compatible de Metronome a reçu exactement deux POST sur loopback et un résultat d’outil de 180. La préférence persiste entre processus, le modèle verrouillé est préservé. Atlas sélectionne un rôle, prépare une source révisionnée et exécute le seul outil local optionnel sur demande.
- `bash scripts/qa/local_controls.sh` est sorti avec le code 0 sur le même candidat. Les scénarios de #41 avec pseudo-terminal, six POST locaux, interruptions, Git, shell et revalidation des droits sont conservés.
- `nim c -r -d:ssl --path:src tests/test_builtin_tools.nim` a exécuté huit cas sur #42. En complément, trois serveurs dans un conteneur `--network none` ont vérifié l’adresse et le Host de la requête admise, deux refus 302 et zéro réception par les deux destinations privées. Les capacités réseau utilisées pour configurer la boucle locale appartiennent uniquement au conducteur de recette.
- Chronos 4.4.1 a été installé dans un répertoire de dépendances isolé. Sur #41 **et** #42, `nim check -d:useChronos` sur l’outil web s’arrête à `http_compat.nim:194` lors de la vérification des exceptions de `noteProviderExchange`. Le refus du mode public Chronos est établi par lecture. Ce transport n’a pas exécuté de test GET.
- `bash scripts/qa/integration_ci.sh` est sorti avec le code 0. Les neuf étapes Docker passent, y compris A1 et A2. Le journal exhaustif compte **950 cas réussis et un cas sauté**. Le cas sauté concerne le serveur de référence MCP externe qui nécessite Node et sa dépendance de test. L’inférence réelle est hors mandat. Le réseau du conteneur d’intégration est limité à loopback.
- GitHub Actions ne déclenche pas le workflow sur les bases de ces PR empilées. Aucun test GitHub n’est comptabilisé ici. Pour #41, le job GitHub `test (2.4.0)` du [run 46118323950](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/46118323950) porte `runner_id=0` et une liste vide d’étapes. Aucune compilation GitHub démontrée.

| Binaire | Profil | Modules SDK observés à la compilation | Octets du binaire release | Dépendances ELF NEEDED |
| --- | --- | ---: | ---: | --- |
| slate | offline | 42 | 1059800 | ['libc.so.6'] |
| metronome | openai | 49 | 3832296 | ['libm.so.6', 'libc.so.6'] |
| atlas | offline | 47 | 1763272 | ['libm.so.6', 'libc.so.6'] |

Paquet installé `nimagent-0.2.0-fa4274c2802e4886c48f6f6c1a4153bddf2a6a92`. Les traces excluent le Git local, le shell et la mémoire vectorielle pour ces trois constructions. Seul Metronome compile la CLI et l’adaptateur OpenAI-compatible. Le module historique `core/workspace` peut être analysé par la façade. La taille d’un binaire reflète l’ensemble de la construction. Quatre compilations/exécutions additionnelles vérifient les champs conditionnels sous les combinaisons offline+skills seul, offline+RAG seul, Ollama et standard.

## Conservation des preuves

Archive locale `/opt/NimAgentLibrary-qualification/20261128-explicit-c9f11d2`. Les sources des sondes complémentaires y figurent. Le conducteur de namespace est `public-fetch/run.py` et le lecteur compilé depuis le candidat sécurité est `public-fetch/public_reader.nim`. Le relevé des POST sérialisés utilise `additional/schema_wire.py` et `additional/schema_wire.nim`. Les journaux ne contiennent aucune inférence LLM payante.

| Fichier relatif | SHA-256 |
| --- | --- |
| `additional/package.log` | `ba7cdbd2caf3de9e441c66c8ae678c3b9d0f370e015998aff33fdefea8399138` |
| `installed/hashes` | `b66db113294069dfc9070612ab73924acec10a74a77dfc1840112d8fac73db2b` |
| `control-compat/logs.sha256` | `94b4af9ca55d6200eecddb840bcba150b4c4773d58beb71d41893b12c0a2986d` |
| `additional/security.log` | `92d2ae330769d671568ca6490a7292a8488a7e45dc6b65f5f566e91779b42447` |
| `public-fetch/test.log` | `8b48621c5d563a32a94311646238c1b508c082197592d8dac5fb1565a346fef3` |
| `additional/profiles.log` | `7b006584fc2cde3635068f10947bbbdcff364c5c2c9bdbdb01c4a984fdb34d47` |
| `additional/chronos-pinned.log` | `9104d3d83d78913a62c80772405e4e4f30d1be6ba10574597427c13212eb1593` |
| `baseline/explicit-before-batch.log` | `6f4ab94dc9f18b1e2532c90057471b3debc9f25955896d5dff78fad49c6794a5` |
| `baseline/explicit-window-before.log` | `3dec9bc7e2879f1dcf7e38e2669133d271c657c3bccd2a14eeb6914caa714b6b` |
| `baseline/explicit-window-after.log` | `4ec6970a6e0b0344bdd7a642eee47e153345e50164439ab66d51d8cc64c0a72c` |
| `additional/wire.log` | `cbc933636ac465754e3243cb331fa4ddd68fa65f79eeb3d4902b6baa97209c1f` |
| `integration-receipt/logs.sha256` | `117fcf7c3b1d7e4b7cf339a13be4a73546273b8a3eab18cf9ea113d5dfa144e1` |
| `integration-receipt/exhaustive.log` | `cf99d523a0b775fc886335dde2311ab51bbb8f6ff04544e5318628d47f3ba7c4` |
| `receipt/summary.md` | `0beadf78cf80f0c8006a2f153c24ff26b4dc8421cb23c478a9ef3032a9d6146f` |
| `receipts/summary` | `1853838fc0b61d240ec416ab7468dd988202ad23177824b7708bca8f0e54c18c` |

[Guide de construction](../getting_started.md) · [Autorités et limites](../explicit_execution.md) · [Politique de sécurité](../../SECURITY.md)
