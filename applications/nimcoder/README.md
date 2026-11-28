# Exemple de composition · nimcoder

Ce programme illustre l’assemblage d’un agent ReAct pour découvrir, corriger et vérifier un projet Git sous Linux. Le nom du binaire, le rôle et les plafonds sont des choix de cet exemple. Le modèle peut choisir son fichier, son édition et sa commande de compilation. Le SDK assure le dispatch, la vérification des révisions et la reprise.

## Lancer le codeur

Avec Nim 2.4.0, Nimble, Git et OpenSSL, installer depuis une copie autorisée de cette révision du dépôt.

```sh
nimble -y install
(cd applications/nimcoder && nimble -y install)
cd /chemin/du/projet
export NIMCODER_PROVIDER=ollama NIMCODER_MODEL=qwen2.5-coder:7b
export NIMCODER_SHELL=confirm
nimcoder --session=correction
```

Le serveur Ollama et un modèle capable d'appeler des outils doivent déjà être disponibles. Dans le terminal, saisir « Trouve pourquoi le programme ne compile plus, corrige-le et vérifie la compilation ». Examiner chaque commande et ses arguments avant de répondre à la confirmation. Le terminal affiche les fragments, les appels, leurs résultats et le statut final. Quitter avec `/quit`.

```sh
nimcoder --resume=correction --stream --prompt "Montre le diff et les vérifications restantes."
nimcoder --resume=correction --history
```

La racine par défaut est le répertoire courant. Le mode projet utilise la racine d’un worktree ayant un commit. Pour un dossier ordinaire, le constructeur propose aussi `NIMCODER_FILES=directory`. Le stockage par défaut est `~/.local/state/nimcoder`. L'historique JSONL comprend les identifiants de run, d'action, les appels et les réponses associées sans ambiguïté. Une reprise exige un état existant, le même workspace et la même identité de répertoire Git. L'hôte rattache les outils et les confirmations à chaque démarrage. Un identifiant de session est affiché même si l'utilisateur laisse le programme le choisir.

## Au terminal

`/git-status` affiche le HEAD, la branche et l’état local. `/session-info` donne l’identifiant et les réservations. `/context` indique la dernière sélection. Avec le shell autorisé, `/shell make check` présente la commande à confirmer. `/shell-context make check` sélectionne aussi sa sortie pour la prochaine inférence. Une commande seule fonctionne également depuis le shell du système avec `nimcoder --resume=correction --git-status`.

Pour une dépendance locale, définir `NIMCODER_EXTRA_ROOT` à son chemin absolu avant de lancer le programme. Le modèle peut la demander ; `/workspace-roots` montre le chemin, les droits, la durée et l’identifiant à passer à `/workspace-approve` ou `/workspace-deny`. Les préférences autorisées sont accessibles par `/practices` et `/practice`. Le réglage `NIMCODER_ROLE_CONTROL=editable` ouvre le champ de style et la sélection d’un rôle utilisateur. [Contrats des modules locaux](../../docs/local_agent_modules.md)

## Choix de l'hôte

| Réglage de construction | Effet dans ce binaire |
| --- | --- |
| `NIMCODER_PROVIDER`, `NIMCODER_ENDPOINT`, `NIMCODER_MODEL` | Adaptateur `openai` (défaut) ou `ollama`. Pour OpenAI, fournir `OPENAI_API_KEY` à l'hôte. Choisir explicitement une destination de confiance pour cette clé. |
| `NIMCODER_MODELS` | Liste finie séparée par des virgules. Avec un seul modèle, la sélection est verrouillée. Avec plusieurs, `--model` et `/model` sélectionnent un modèle sur la connexion fixée. |
| `NIMCODER_ROOT`, `NIMCODER_HOME` | Racine Git et répertoire privé des sessions, extérieur au projet. |
| `NIMCODER_CONTEXT`, `NIMCODER_POSTS` | Budget de contexte estimé (32 768 par défaut) et plafond durable de POST (64). Le budget doit correspondre au modèle choisi. Les retries sont désactivés. |
| `NIMCODER_SHELL=confirm` | Attache `workShell`, avec confirmation par commande. Défaut `off`. Une confirmation nécessite un terminal. |
| `NIMCODER_DELETE=confirm` | Attache la suppression avec confirmation. Par défaut, lecture, recherche, édition vérifiée, création et déplacement sont disponibles. Création et déplacement demandent confirmation. |

Les réglages d'environnement appartiennent au lanceur. La CLI expose uniquement les contrôles de la politique de l'agent. L'hôte peut importer la composition `codingAgent` du consommateur et lui passer son fournisseur SDK, un stockage, les instructions, les permissions ainsi qu'un `ShellPolicy` facultatif. Pour une autre application, `nimagent/tools/work_tools` et `nimagent/tools/shell` s'importent séparément.

Les adaptateurs présents dans le binaire dépendent de ses imports et du profil Nim. Cet exemple lit ses variables d’environnement au démarrage, construit une connexion puis fixe sa politique pour la session. Un changement de modèle depuis le terminal exige une sélection prévue par cette politique.

Le contexte relit les `AGENTS.md` applicables aux chemins actifs. Avant une création ou un déplacement, les nouveaux documents ou révisions doivent avoir été présentés au modèle. Les sources sont bornées à 8 Kio chacune. Les fichiers ignorés restent privés. Cet hôte autorise les chemins cachés `.gitignore`, `.editorconfig` et le sous-arbre `.github/workflows`. Un commit peut avancer sans interrompre la conversation. [Politique et contrat des outils](../../docs/coder_tools.md)
