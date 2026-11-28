# NimAgent — Contrat de modularité et d’intégration externe v0.2

**Projet soumis à discussion, conservé sur une branche dédiée.** Référence examinée le 28 novembre 2026 : `main@4ff0a71e4633d27416b20896d2c0bfd41fa7dd57`. Le numéro v0.2 désigne ce projet de contrat. Les méthodes ci-dessous sont disponibles à cette révision, sauf mention explicite d’une PR ouverte.

## Cas de référence — un chat Ollama sans mémoire

Le contrat demande que l’on puisse construire un chat qui répond avec un modèle Ollama local et traite chaque question indépendamment. Ce choix définit un consommateur de référence. Le SDK autorise également des configurations plus dépouillées, dont une instance hors ligne sans fournisseur.

L’exemple `chat_ollama.nim` sélectionne explicitement le fournisseur Ollama, le mode Direct et la CLI par arguments. Il instancie un agent neuf pour chaque question. La session de travail transitoire vit en RAM pendant cet appel. L’hôte ne configure ni stockage durable ni mémoire complémentaire. Avec le paquet Nimble installé et le modèle local disponible, on peut le lancer depuis un autre projet.

```sh
nim c -d:nimagentProfile=ollama chat_ollama.nim
./chat_ollama --prompt "Combien font deux plus deux ?"
```

Pour poser plusieurs questions au terminal avec cette même sémantique, Bash peut lancer le binaire à chaque saisie. Ctrl-D termine la saisie.

```bash
while IFS= read -r -p 'Vous > ' question; do
  ./chat_ollama --prompt "$question"
done
```

L’oracle examine les messages envoyés à Ollama. Au second POST, le corps contenait exactement la consigne système et la seconde question. Le premier échange en était absent. L’adaptateur interactif ordinaire du SDK conserve les tours récents lorsqu’il réutilise une même session. Le test ci-dessus qualifie l’isolation par invocation. Il ne mesure ni la rétention interne d’Ollama ni celle du système d’exploitation.

## 1. Ce que choisit le développeur

NimAgent fournit une bibliothèque de construction et d’exécution. Un hôte peut créer un ou plusieurs agents et les employer depuis son propre programme. Les applications, configurations préassemblées, terminaux et moteurs de graphes consomment les interfaces publiques. Le retrait d’un de ces consommateurs doit préserver les capacités intrinsèques du SDK.

| Moment du choix | Contrat proposé | Réalisation observée |
|---|---|---|
| Compilation du programme | L’hôte choisit les modules incorporés, directement ou par profil. Une configuration ultérieure ne peut charger un adaptateur exclu du binaire. | Les imports publics et `NimAgentProfile` déterminent les adaptateurs disponibles. Le profil `offline` exclut les fournisseurs réseau concrets de la façade. Une implémentation Nim locale de `LLMProvider` reste possible. |
| Construction d’une instance | L’hôte choisit le fournisseur ou le mode sans fournisseur, les outils, la session, le stockage, les callbacks et les limites. Chaque instance peut isoler ses ressources. Un partage doit être explicite. | `newAgent` et `newOfflineAgent` permettent l’injection directe. `buildAgent(name, AgentOptions(...))` fournit une voie de commodité avec choix explicite fournisseur/offline et contrôle des permissions déclarées. Ces voies aboutissent au même assemblage. Aucun gestionnaire d’agents n’est requis. |
| Utilisation de l’instance | Un canal ne peut modifier que les paramètres autorisés par l’hôte, dans les limites et aux moments admis par l’opération. | `ControlPolicy`, les verrous du fournisseur/modèle et les contrôles typés gouvernent les opérations exposées. `constructionManifest()` permet d’inspecter le profil, les fournisseurs disponibles, le fournisseur sélectionné, les outils, les contrôles, les limites et le type de stockage. |

La granularité effective mérite d’être précisée dans le texte normatif. Le profil standard est une sélection groupée qui inclut plusieurs adaptateurs. Même en offline, `import nimagent` analyse notamment session, backend, journal, trace, registre d’outils et procédures. Désactiver l’écriture durable ou les sorties de diagnostic ne retire pas ces modules du graphe d’imports. De même, le constructeur historique `newAgent()` peut choisir Ollama si cet adaptateur a été compilé. Pour exprimer explicitement une absence de fournisseur, utiliser `newOfflineAgent` ou `AgentOptions(offline: true)`. Un agent ainsi construit peut employer une procédure déterministe ; une inférence requiert un fournisseur. L’isolation mesurée concerne les instances sur une boucle événementielle. Les réglages historiques du logger et le hook de capture brute propre au thread exigent une attention distincte. [Façade](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent.nim) · [Profils](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/core/features.nim) · [Constructeurs](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/agent.nim) · [Inspection](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/inspection.nim)

## 2. Interface d’hôte et CLI

| Besoin | API publique et préconditions |
|---|---|
| Exécuter, recevoir un résultat | `runResult` retourne un `RunResult` portant le statut, le code et les identifiants disponibles. `runStructured[T]` ajoute la validation de la forme attendue. Le canal traite aussi les issues partielles, suspendues, bloquées ou en échec. |
| Observer ou autoriser | `observe` fournit une souscription aux événements du journal. L’approbation passe sur main par le callback de confirmation de l’hôte. L’appel d’un outil sous les politiques de l’agent passe par `agent.dispatchToolCall`. Sur cette révision, `registry.callTool` est une primitive native de confiance avec validation des arguments. |
| Exposer des paramètres | `nimagent/controls` fournit les déclarations typées. L’hôte choisit les canaux, la validation, la lecture et la mutation. Une application embarquée peut les appeler sans importer le terminal. |
| Incorporer un terminal | L’hôte importe `nimagent/cli/agentcli`, ou choisit un profil/drapeau qui l’exporte, puis utilise `runCliMain`. Les commandes de base de l’adaptateur et les contrôles déclarés composent l’aide. Le mode interactif et `--stream` dépendent des canaux admis et du chemin d’inférence. Les fragments sont provisoires jusqu’à l’issue du run. |
| Offrir un historique durable | La surcharge de `runCliMain` acceptant un `CliSessionHost` requiert un répertoire, une politique de contrôle et une fabrique qui rattache la session sélectionnée. `--session=ID` crée, `--resume=ID` rouvre et `--resume=ID --history` consulte. Une identité inconnue en reprise est refusée. |
| Changer de modèle, de fournisseur ou de permissions | Les choix de fournisseur/modèle dépendent des adaptateurs disponibles, des sélections autorisées et des verrous. Chaque autre mutation a besoin d’un contrôle permis. L’import CLI n’attache ni outil Git ni shell et ne confère aucun droit d’extension du workspace. Les permissions restent opposables au moment de l’effet. |

Ces interfaces conviennent aussi à une API embarquée, un serveur ou un contrôleur externe. Elles n’exigent pas de façade réunissant toutes ces responsabilités. [CLI](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/cli/agentcli.nim) · [Contrôles](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/controls.nim) · [Exécution](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/core/execution.nim)

## 3. Ce qui peut être rouvert, restauré ou réconcilié

| Source | Opération et données récupérables | Limite du contrat |
|---|---|---|
| Stockage de session compatible | Avec une identité stable et un backend intact, `recoverSession` relit les entrées, les résumés, les faits de travail et les références disponibles. Le constructeur auquel on passe le stockage seul sait aussi rouvrir la session. | Un hôte qui promet « rouvrir uniquement » vérifie l’identité et `hasStoredState()` avant construction. Outils, fournisseur et callbacks se rattachent dans le nouveau processus. Les octets d’artefacts dépendent du backend et de sa rétention. |
| Journal opérationnel | `recoverJournal` reconstruit événements, checkpoints et état des actions. `indeterminateActions()` expose les effets commencés sans terminal. Après vérification indépendante, `markActionReconciled` enregistre l’attestation de l’hôte. | Un accusé d’approbation ou une entrée de trace ne prouve pas qu’un effet externe a eu lieu. L’attestation ne relance pas l’outil. Les réservations durables de fournisseur sont gérées par les registres de session ; la présence d’un événement visible ne les remplace pas. |
| Trace JSONL | `exportJsonl` et le sink JSONL publient une projection diagnostique. Le mode par défaut est `demMetadata`. | La fidélité dépend des champs capturés. Même une trace détaillée n’embarque pas par contrat tous les artefacts, le stockage de session ou les callbacks. Aucune restauration universelle de session depuis JSONL n’a été identifiée. |
| Journal SQLite facultatif | `recoverJournalFromSqlite` reconstruit le journal. Pour une reprise opérationnelle avec arguments d’action nécessaires, écrire avec `demFull` et garder `requireOperationalResume=true`. | Une projection incomplète pour une action indéterminée peut être refusée avec `ckProjectedIncomplete`. Changer le mode à la lecture ne recrée pas les arguments manquants. Cette fonction restaure le journal, avec sa propre portée. |
| Instantané JSON de `MemoryHistory` | `saveToDisk` puis `loadHistoryFromDisk` rétablissent notamment le prompt et les messages projetés. Le format contient aussi l’identifiant et des résumés. | Les faits de travail sont absents du JSON malgré le commentaire de `saveToDisk`. Le format ne sauvegarde pas tout le stockage, les artefacts ou les registres. Un fichier absent donne un nouvel historique vide. |
| Checkpoint de procédure | `exportTaskCheckpoint`, `importTaskCheckpoint` et `resumeFromCheckpoint` traitent une procédure identifiée avec une définition compatible et les attachements requis. | Le format portable exclut le registre des POST de session et l’export refuse les plafonds de session incompatibles. La reprise exacte d’un run ReAct interrompu et le rejeu d’un effet externe arbitraire requièrent des garanties supplémentaires. |

Pour corréler les données, utiliser les identifiants disponibles et accepter l’absence de relation explicite. Dans le parcours Direct mesuré, le message assistant a un `messageId` durable mais son entrée ne porte pas de `runId`. Le consommateur a vérifié séparément le message exact et le terminal du run dans le journal. [Session](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/memory/session.nim) · [Instantané](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/memory/basic_memory.nim) · [Journal](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/runtime/journal.nim) · [Trace](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/runtime/trace.nim) · [SQLite](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/runtime/journal_sql.nim) · [Procédures](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/core/task_runtime.nim)

## 4. Mémoires complémentaires et consommateurs externes

Un hôte peut fournir une mémoire par les interfaces publiques de contexte. Par exemple, `openMemory` reçoit un répertoire et des portées explicites. `memoryContextStore()` et `agent.useContext(...)` permettent à l’assembleur commun de sélectionner ces éléments sous budget. Des contributeurs peuvent aussi fournir des fragments. L’accès au corpus, l’autorité du développeur et les permissions d’outils restent distincts. Une mémoire de connaissances peut être indisponible alors que la session durable, enregistrée dans un autre backend, reste consultable. Une nouvelle inférence exigeant cette mémoire demeure soumise à son contrat d’admission. [Mémoire éditable](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/docs/contracts/editable_memory.md) · [Raccordement au contexte](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/src/nimagent/context/agent_binding.nim)

NimGraph possède ses nœuds, leur coordination et ses checkpoints. Il peut piloter une instance autorisée via les mêmes API qu’un autre hôte. NimFactory peut sélectionner des composants pour ses workflows. La délégation propre à NimAgent reste disponible par son import optionnel. Le SDK de référence et sa CLI se compilent en l’absence des deux projets. [Délégation](https://github.com/ThomasValbret/NimAgentLibrary/blob/4ff0a71/docs/contracts/delegation.md)

Une configuration préassemblée sélectionne les imports, les paramètres et les politiques que l’hôte pourrait écrire en Nim. Les prompts de programmation ou d’enquête appartiennent à leurs consommateurs. Un éventuel wizard peut rendre ces choix accessibles et accepter du texte pour les champs déjà prévus. Toute capacité affichée doit avoir un équivalent public reproductible avec la même autorité. Une capacité manquante relève d’abord d’une proposition SDK. Le runtime et les agents produits doivent continuer de fonctionner si l’on retire le wizard.

## 5. État des PR lors de la qualification

La PR #45 concerne le pilote. #46 propose la projection des chemins déclarés par les outils incorporés. #47 nomme l’invocation brute `invokeToolRaw`. #48 introduit les approbations corrélées à l’action. #49 ajoute les reçus de tentatives de transport et #50 leur qualification et une recette d’interopérabilité NimGraph. Ces PR étaient ouvertes lors des essais sur la référence indiquée. Ils ne constituent pas des prérequis au contrat minimal sur main. [PR en revue](https://github.com/ThomasValbret/NimAgentLibrary/pulls)

## 6. Exécutions depuis le paquet installé

Nim 2.4.0 sur Linux amd64. Le paquet Nimble isolé `nimagent-0.2.0-779d6dd4968aabbbcd423b7ffae52632281e8929` contenait 141 sources Nim identiques octet pour octet à celles de la référence examinée. Les programmes ont été compilés depuis un répertoire extérieur au checkout. Les listes d’imports du compilateur sont incluses dans le reçu.

| Recette | Oracle et résultat |
|---|---|
| Chat de référence | Deux exécutions réelles de `chat_ollama`, deux POST sur `/api/chat` en loopback, modèle `llama3.2:latest` déjà installé. Chaque réponse terminale a été affichée. La première consigne demandait un mot précis que le modèle n’a pas fourni. L’oracle de séparation porte sur le contenu transmis au second tour et a réussi. |
| 1. Sans CLI ni stockage durable | Slate a utilisé le profil offline et le backend en RAM. Le manifeste et les imports ont été contrôlés. |
| 2. CLI sans graphe | `cli_ephemere` a accepté une unité déclarée, rejeté une valeur interdite avec le code de sortie 64 et affiché l’aide attendue. |
| 3. Reprise par API sans CLI | `resume_api` a retrouvé le message sauvegardé et le terminal du run après redémarrage. |
| 4. CLI durable | Metronome a rouvert la session depuis un nouveau processus, retrouvé la préférence typée et exécuté un outil via le dispatch. Les réponses fournisseur de cette recette provenaient d’une fixture locale. |
| 5. Mémoire externe | La donnée révisionnée de `read_memory` a atteint la requête d’inférence. Après déplacement du corpus, un autre binaire a relu la session durable. |
| 6. Plusieurs agents | Office a exercé des sessions, effets et contrôles distincts sur une boucle événementielle ainsi qu’un registre parent explicitement partagé. Atlas a exercé les modules de rôles et de contexte. |
| 7. Restaurations existantes | Deux processus ont exercé l’instantané JSON. En SQLite, le lecteur a retrouvé une action indéterminée, refusé la projection incomplète et réconcilié en mémoire après contrôle de l’unique effet sur disque. La persistance de cette nouvelle attestation dans SQLite n’a pas été testée. |

La recette isole le paquet avec uniquement ses sources, sa description Nimble et sa licence. Les dix programmes compilent sans les applications, le wizard, NimGraph ou NimFactory. Cette vérification porte sur les chemins exercés. Elle ne démontre pas l’exclusion individuelle de tous les composants internes ni la sûreté multithread.

L’archive contient les consommateurs, le conducteur, les imports observés, les reçus et leurs empreintes SHA-256. La première commande du fichier `README.md` reproduit les consommateurs et les fixtures. La seconde exécute le chat réel sur un service Ollama local disposant déjà du modèle. Aucun téléchargement de modèle n’est requis par la recette.
