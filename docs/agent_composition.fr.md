# Composer un exécutable NimAgent

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`agent_composition.md`](agent_composition.fr.md), le texte français fait foi.

**Compiler le programme** détermine ses imports, son profil Nim et les adaptateurs disponibles. **Instancier un agent** choisit parmi ces capacités et crée ou injecte ses ressources. **Configurer une instance en cours d’utilisation** exige un contrôle exposé par son constructeur. Compiler deux fournisseurs rend leur code disponible. Le passage de l’un à l’autre demande aussi une sélection autorisée et le respect des verrous du fournisseur.

| Besoin du développeur | API publique |
|---|---|
| Fournir un registre, un journal, des hooks ou une session existante | `newAgent` accepte ces objets. Utiliser `offline = true, executionMode = emDirect` pour la voie directe sans fournisseur. |
| Construire avec des options typées | `buildAgent(name, AgentOptions(...))` demande un fournisseur ou le mode offline et vérifie par défaut les permissions déclarées des outils. Il utilise le même assemblage interne. |
| Ajouter une capacité facultative | Importer son module et appliquer son contrat à l’instance, par exemple `attachRoles`, `attachContributor` ou `attachProjectGuidance`. |
| Exposer un réglage | Déclarer ses canaux et ses bornes avec `hostSetting` ou `declareControl`. Un hôte embarqué peut appeler `invokeControl`. L’import facultatif de `cli/agentcli` donne accès à `runCliMain`. |
| Héberger plusieurs agents | Instancier chaque agent avec ses outils, son stockage et sa politique. Injecter expressément une ressource commune pour la partager. |

## Du contrat d’un outil au contexte de projet

Un outil peut publier dans `Tool.pathInputs` les noms de ses arguments chemin, leur forme absolue ou relative et l’exigence de revoir les consignes avant l’effet. Les outils de workspace déclarent ces champs au point de construction de leur schéma. Un hôte ayant choisi ses outils peut raccorder leurs déclarations ainsi :

```nim
import nimagent/context/project_guidance
import nimagent/workspace/project_policy

agent.attachProjectGuidance(root, defaultProjectFilePolicy(),
  ProjectGuidance(names: @["CATALOG.md"], targets: agent.tools.guidanceTargets()))
```

`guidanceTargets()` produit un instantané trié des outils effectivement enregistrés. Il vérifie que les champs déclarés sont des chaînes du schéma et que les champs conditionnant un effet sont obligatoires. Une lecture peut déplacer le point d’attention. Un déplacement de fichier déclare sa source et sa destination. Le module de contexte existant vérifie la révision et la présence intégrale des consignes applicables avant l’effet. L’hôte choisit le répertoire, les noms de documents et les règles d’admission. Il peut filtrer la liste ou fournir des `GuidanceTarget` manuels, y compris pour ses propres outils. Installer les outils avant ce raccordement et conserver leurs définitions pendant la vie de l’attachement. Des outils natifs et leurs annotations relèvent du contrat de confiance avec l’hôte.

Slate choisit uniquement le mode offline. Metronome expose un outil de durée et une préférence bornée au moyen de la CLI commune. Atlas compose rôle, préférence de présentation et entrée documentaire révisionnée. Le programme researcher conserve sa sélection par nombre de lignes et son contrôle de lecture du corpus. Records utilise le workspace pour un fichier de catalogue. Office héberge deux agents dans un seul processus.

Pour afficher les réponses des outils dans un terminal, le callback `afterToolCall` peut appeler `writeToolPreview(stderr, name, reply)` depuis [`nimagent/cli/tool_preview`](../src/nimagent/cli/tool_preview.nim). Il borne l’aperçu à 4 096 octets avant échappement des caractères de contrôle. La réponse intégrale reste disponible dans le résultat de l’outil.

### Budgets et propriété des ressources

`maxSteps = 0` retire le plafond d’étapes ReAct. `maxProviderPosts = 0` et `maxProviderSends = 0` n’ajoutent aucun plafond. Une limite durable déjà engagée ou un registre parent fourni explicitement continue de s’appliquer. `maxContextTokens = 0` demande le dimensionnement technique automatique. Aucune de ces constructions ne demande de monnaie ou de tarif. Office fait chevaucher deux runs sur une boucle événementielle avec deux adaptateurs et un registre parent commun. Ce scénario ne qualifie pas le partage d’une session, d’un journal ou d’un adaptateur mutable entre threads.

### Faisabilité d’un assistant de construction

Le sélecteur de recette énumère directement le type public `FileOperation` et émet les valeurs choisies en JSON. Le programme Records lit ces paramètres lors de la construction et applique `ScopePolicy` puis les validations ordinaires. La configuration de construction provient de l’hôte. Le sélecteur peut être supprimé, ses valeurs peuvent être fournies à la main et le binaire n’en importe aucun code. Il ne génère ni outil ni source Nim. Cette preuve porte sur le choix des opérations de fichiers.

Les types et les schémas d’outils décrivent des paramètres. Les déclarations de contrôle décrivent leurs canaux, leurs choix et leurs dépendances. Le manifeste inspecte une instance déjà construite. Un assistant couvrant aussi la construction avant compilation aurait besoin des imports et prérequis de profil de chaque module, de l’ordre de certains attachements et des callbacks que doit fournir l’hôte. Par exemple, la politique d’éligibilité d’une racine extensible est une procédure Nim fournie par l’application. Une interface peut sélectionner un attachement existant lorsque le constructeur le propose. Toute extension de ces métadonnées devrait être déclarée dans le module propriétaire. Aucun catalogue général supplémentaire n’est nécessaire pour cette recette.

Pour reproduire les consommateurs depuis une installation Nimble isolée avec Nim 2.4.0, lancer `bash scripts/qa/explicit_consumers.sh`. Pour vérifier les contrôles du terminal et la reprise de session depuis le paquet installé, lancer `bash scripts/qa/local_controls.sh`.
