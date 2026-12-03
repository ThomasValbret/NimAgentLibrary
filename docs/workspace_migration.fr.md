# Composer un agent de programmation

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`workspace_migration.md`](workspace_migration.fr.md), le texte français fait foi.

Le développeur choisit le fournisseur, les permissions, les fichiers accessibles et les commandes autorisées. `newWorkTools` construit des outils que le registre et le dispatch du SDK exécutent dans le run ordinaire. Le consommateur `file_worker` montre une édition proposée par un fournisseur simulé, protégée par la révision de `workRead`, puis une lecture après réouverture de la session dans un autre processus. [Consommateur](../tests/consumers/runtime_composition/file_worker.nim)

| Besoin | Import public | Contrat |
| --- | --- | --- |
| Agent et session | `nimagent` | `newAgent`, procédures, reprise, événements, actions indéterminées et stockage des artefacts |
| Outils de travail | `nimagent/tools/work_tools` | `newWorkTools` avec fichiers modifiables et lisibles, stratégie d’édition et commandes approuvées choisies par l’hôte |
| Mandat et périmètre Git | `nimagent/workspace/[types, access, fingerprint]` | `WorkspaceMandate`, `prepareDedicatedWorktree`, contrôle du dépôt et du commit, empreinte du contenu suivi |
| Proposition de patch et reprise | `nimagent/workspace/[fingerprint, patch_guard]` | Contrôle des chemins réels dans le diff, prévisualisation de l’empreinte après application, comparaison d’une intention persistée aux octets du patch et à l’état Git observé |
| Vérification | `nimagent/workspace/[runner, verification]` | `executeApprovedCommand`, captures et limites. `RevisionChecks` relie les vérifications aux révisions éditées |
| Collecte d’usage facultative | `nimagent/runtime/provider_usage` | `attachUsageCostsEmitter` attache la collecte à un fournisseur compatible OpenAI. Le profil compilé décide de sa disponibilité |

Pour une application sous mandat, conserver avant écriture l'identité de l'opération, le digest du patch et l’empreinte après modification calculée par `computeExpectedPostPatchFingerprint`. Pendant la réconciliation, l’hôte retrouve cette intention par l'identité de l'action et de la proposition. `confirmAppliedPatch` vérifie le digest, le périmètre réel du patch, l'identité du dépôt, son commit de base et l’empreinte du worktree. Un résultat absent laisse la décision de réconciliation ouverte. Cette observation ne déclenche aucune écriture ni relance.

## Migration des imports

Les consommateurs de `nimagent/codezero` importent les modules de workspace du tableau ci-dessus et utilisent `WorkspaceMandate`. Pour les anciens imports `deep` et `deep/verifier`, utiliser `context/corpus` et `context/corpus_files`. Le calcul des empreintes conserve le préfixe historique `codezero-source-v1`.

Autres imports publics modifiés, relatifs à `nimagent/` :

| Ancien import | Import actuel |
| --- | --- |
| `worktools` | `tools/work_tools` pour les outils et leur attachement, `workspace/session_binding` pour l’identité durable du projet |
| `candidate`, `localgit`, `confinement` | modules de même nom sous `workspace/` |
| `shell` | `tools/shell` |
| `controls` | `controls/declarations` |
| `session_controls`, `tool_controls`, `shell_controls` | modules de même nom sous `controls/` |
| `config`, `inspection` | `core/config`, `runtime/inspection` |
| `roles`, `adaptation`, `normalization` | `roles/profiles`, `adaptation/behavior`, `normalization/normalizer` |
| `composition`, `comparison` | `context/presentation`, `lab/comparison` |

Pour les attachements de modules et de comportements, le contrôle partagé est `agent.requireModuleIdle()` (`core/runtime`).

Les procédures de diagnostic et de décision de livraison sont des exemples sous `examples/procedures/`. Les constructeurs génériques de procédures restent disponibles via `import nimagent`. Les scénarios génériques du laboratoire de contexte se trouvent sous `examples/context_lab/`.

L’application de démonstration complète se trouve sous `examples/codezero/`. Pour continuer à exploiter ce workflow dans un projet, prendre ce répertoire comme code applicatif et importer son module `application`. Il comprend les anciens modules `agent_app`, `types` applicatifs, `fixture`, `campaign_fixtures` et `costs_recipe`. Le scénario de laboratoire dépendant de cette application est désormais `examples/codezero/scenarios.nim`. Le dépôt continue de compiler les deux anciens points d’entrée de démonstration. [Application](../examples/codezero/application.nim) · [CLI de démonstration](../examples/code_zero_cli.nim)
