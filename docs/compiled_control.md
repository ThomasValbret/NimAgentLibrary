# Contrôler un agent compilé

Le binaire appelle `runCliMain` sur l’agent qu’il vient de construire. Sa session, ses outils et ses callbacks restent ceux de l’hôte. L’import explicite de `nimagent/cli/agentcli` ou le profil `-d:nimagentProfile=cli` fournit l’adaptateur terminal. Un hôte embarqué peut importer uniquement `nimagent`.

```nim
import nimagent
import nimagent/cli/agentcli

let first = newOllamaProvider(model = "small", lockProvider = true)
let second = first.copyWithModel("large")
let policy = ControlPolicy(
  modes: {cmArguments, cmInteractive, cmEmbedded},
  features: {cfgModel},
  selections: @[LLMProvider(first), second])
let agent = newAgent(first, config = AgentConfig(
  workspaceRoot: "/srv/agent/work", control: some(policy)))
when isMainModule:
  quit(waitFor agent.runCliMain())
```

L’hôte doit fournir un serveur et des modèles effectivement disponibles pour exécuter cet exemple. Un binaire à identité fixe utilise `ControlPolicy(modes: {cmArguments, cmInteractive})`. Un binaire exclusivement embarqué choisit `modes: {cmEmbedded}`. Une déclaration vide ferme tous les canaux de contrôle. L’appel ordinaire à `runResult` demeure disponible à l’application.

| Décision de l’hôte | Comportement |
| --- | --- |
| Import, profil et définitions Nim | Les gardes `when` sélectionnent les adaptateurs et modules exposés par la façade. Le code hôte choisit les imports spécialisés. |
| Fournisseur et modèle | `selections` énumère les adaptateurs préparés par l’hôte. `cfgModel` permet la sélection de modèle sur la connexion active. Avec `cfgProvider` et `cfgModel`, on peut sélectionner un autre fournisseur de la liste. Les verrous d’adaptateur et de session s’appliquent aussi. |
| Réglages ordinaires | `features` autorise des catégories entre deux runs. Le callback optionnel `acceptsValue(field, value)` restreint les valeurs de workspace, sécurité globale ou par outil, exécution, vision et heartbeat. Les réglages de sécurité restent soumis au mandat. |
| Clés, endpoint, outils, hooks, permissions d’effet, instructions, skills, contexte et mémoire | Attachements fournis par l’hôte. Même avec un terminal, un hôte sous politique explicite doit fournir son propre callback de confirmation pour autoriser un outil qui en exige un. Le contrôle ne reçoit aucune commande pour injecter une clé, remplacer la connexion ou enregistrer un outil. Les outils rattachés à un mandat gardent leurs propres racines et permissions. |
| Budgets, stockage et journal | Le constructeur fournit le stockage, l’identité de session, les plafonds et les sinks. Une réouverture recharge les réservations durables. Le nouvel hôte reconstruit la politique, les adaptateurs, les stratégies et callbacks requis. |
| Objectifs | Les commandes de cycle de vie des objectifs demandent aussi `allowGoals: true` sous politique explicite. |

Le point d’entrée affiche l’aide de l’agent avec `--help`. Un prompt positionnel ou `--prompt` lance un run. `-i` ouvre le terminal interactif. `--stream` présente les fragments provisoires sur stderr. En mode une commande, stdout reçoit le résultat du run, tandis que stderr porte son statut, les diagnostics et les actions de l’outil. Utiliser `cliExitCode` ou `runCliMain` pour distinguer les codes 0 (terminé), 1 (échec), 2 (partiel), 3 (bloqué), 4 (suspendu) et 64 (configuration refusée). L’API typée et le journal restent consultables par l’hôte.

Le contrôle embarqué utilise `agent.applyRuntimeConfig`, `setModel` ou `setProvider`. Au démarrage comme en interactif, la CLI soumet les changements à la même validation. La configuration exige une session libre et réconciliée. Le workspace de l’agent peut être partagé avec ses outils par `newWorkspaceTools(agent.workspace)`. Un changement CLI du workspace est local à cet agent.

**Migration.** Sans politique explicite, les canaux historiques demeurent disponibles pour les hôtes qui les appellent. Le réglage historique `allowedRuntimeConfigs` autorise par défaut les seules sélections fournisseur/modèle. Les anciens appels utilisant `respectLocks = false` doivent désormais autoriser explicitement leurs réglages. Le paramètre est conservé pour la compatibilité source. Dans l’ancienne API, `lockProvider` fixe la famille d’adaptateur, `lockModel` fixe l’identité modèle/endpoint. Sous une politique explicite les credentials et endpoints appartiennent aux connexions de l’hôte. Le contrôle gouverne la surface exposée par le binaire. Le code Nim hôte garde accès à ses propres objets.

[Agent de programmation](workspace_migration.md) · [Agent documentaire composé](../examples/example_corpus_inquiry.nim) · [Deux binaires de contrôle qualifiés](../tests/consumers/sdk_cli/controlled.nim)

## Point d’entrée durable commun

`runCliMain(name, provider, config, host)` reçoit une politique de contrôle explicite et un `CliSessionHost`. L’aide utilise la déclaration du constructeur en mémoire. Elle fonctionne hors projet, sans ouvrir le stockage, appeler la fabrique, envoyer une requête ou réserver un POST. La fabrique d’agent n’intervient que pour exécuter une commande, après l’ouverture de la session choisie. Le constructeur doit lui rattacher le même fournisseur et la même déclaration de contrôle. Les verrous restaurés peuvent encore restreindre les choix. La surcharge historique `agent.runCliMain()` reste disponible aux hôtes qui gèrent déjà leur cycle de vie.

```nim
let cfg = AgentConfig(control: some(ControlPolicy(modes: {cmArguments})))
let host = CliSessionHost(directory: privateStateDir,
  build: proc(s: Session): Agent =
    newAgent("assistant", provider, config=cfg, storage=s.storage, session=s))
quit(waitFor runCliMain("assistant", provider, cfg, host))
```

Avec ce constructeur, `assistant --help` propose le prompt, la session et son historique. Le canal interactif et la mutation du modèle sont absents. `--session=ID` crée, `--resume=ID` exige un état existant, et `--resume=ID --history` exporte les entrées et événements en JSONL. L’hôte peut fournir `openSession` pour vérifier une identité de workspace avant la consultation ou l’exécution. Il doit protéger son répertoire de stockage. Cet export local contient le contenu des messages et les arguments des outils.

Hors terminal, `nimagent/runtime/session_history` expose le même itérateur `sessionHistory(session, journal)`. La réponse projetée conserve la référence à l’artefact. Les nouvelles entrées de réponse portent les identifiants durables de run et d’action. Pour les entrées anciennes, l’export utilise les métadonnées des artefacts ou une correspondance unique dans la session entre appel et outil. Une association ambiguë est marquée `unresolved`. Les entrées elles-mêmes restent consultables. [Exécutable documentaire complet](../tests/consumers/sdk_cli/researcher.nim)

## Rôles de l’exécutable

Le constructeur importe `nimagent/roles` pour attacher un ou plusieurs `RoleProfile`. Un profil peut être une constante compilée ou une valeur choisie au lancement. Dans les deux cas, les instructions fixes sont définies par l’hôte. La politique du canal et les droits du rôle doivent tous deux autoriser le changement.

```nim
let cfg = AgentConfig(control: some(ControlPolicy(
  modes: {cmEmbedded, cmInteractive, cmArguments},
  roles: RoleControls(inspect: true, selectable: @["read", "review"],
    editableFields: @["style"], maxUserBytes: 256, persist: true))))
let agent = newAgent("assistant", provider, config=cfg, systemPrompt="Respectez la confidentialité.")
agent.attachRoles([
  RoleProfile(id: "read", instructions: "Localisez les passages pertinents."),
  RoleProfile(id: "review", instructions: "Vérifiez les citations.",
              fields: @[RoleField(name: "style")])], "read")
discard agent.controlRole("select", "review")
discard agent.controlRole("edit", "style", "Réponse courte")
```

`--role=review` choisit un rôle pour le run. La sélection du rôle et les autres mutations de configuration sont soumises séparément. En interactif, `/role show` affiche l’identifiant et la révision, `/role list` les choix accordés et `/role select ID` sélectionne. `/role edit style` lit la valeur à l’invite suivante. La valeur peut être visible sur le terminal. L’aide expose les contrôles déclarés. Pour un rôle fixé, omettre les droits de rôle. Un hôte autorisant `allowCustom` et au moins un champ éditable peut aussi proposer `/role create custom`. Ce rôle possède uniquement les préférences fournies par l’utilisateur.

Les changements se font entre runs sur une session réconciliée. Ils gardent la même identité d’agent, le même fournisseur, les mêmes outils et le même registre de réservations. Le mode persistant utilise le stockage privé de session. À la réouverture, l’application rattache ses profils et callbacks. Le SDK valide la déclaration du constructeur et les champs restaurés avant utilisation. Une déclaration incompatible refuse la restauration. Avec `persist: false`, chaque construction repart de son choix initial. Les manifestes conservent l’identifiant et l’empreinte des instructions utilisées. [Exemple à rôle fixe](../examples/example_compiled_role.nim) · [Programme à rôles sélectionnables](../tests/consumers/sdk_cli/researcher.nim)
