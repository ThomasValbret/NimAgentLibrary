# Exemples de programmes utilisant le SDK

Ces fichiers sont des points de départ indépendants. Aucun de ces programmes ne fait partie de la bibliothèque distribuée. [Manuel en français](../../docs/guides/composition.fr.md) · [SDK manual](../../docs/guides/sdk.md)

| Fichier | Dossiers à fournir | Usage |
|---|---|---|
| [expedition.nim](expedition.nim) | Créés au premier démarrage | Missions longues, code, documents, deux sous-agents, fenêtre et terminal · [Français](../../docs/guides/expedition.fr.md) · [English](../../docs/guides/expedition.md) |
| [window.nim](window.nim) | Aucun | [Fenêtre locale et terminal](../../docs/guides/gui.fr.md) avec réponses et compteurs simulés |
| [documents.nim](documents.nim) | `documents/` | Lire un corpus texte |
| [code_review.nim](code_review.nim) | `project/` | Examiner un projet en lecture seule |
| [deep.nim](deep.nim) | `project/` | Planifier et déléguer une question bornée |
| [workbench.nim](workbench.nim) | `documents/` et `project/` | Passer d’un rôle à l’autre dans la même session persistante |

## Expedition

Depuis le dépôt, compilez le programme puis ouvrez sa fenêtre. Pour le terminal seul, ajoutez `--tui` au lancement. Le fournisseur initial est Ollama.

~~~sh
mkdir -p build
nim c --path:src -d:release --opt:size -o:build/expedition examples/agents/expedition.nim
./build/expedition
~~~

Dans **Commandes**, choisissez `progress` pour retrouver les dossiers de travail. Les sources sont en lecture seule au départ. Seul cet exemple propose des modifications avec `--edit` et, sous Linux, une vérification facultative avec `--nim-check`. Consultez le [guide](../../docs/guides/expedition.fr.md) avant de les activer.

## Workbench

Depuis la racine du dépôt, choisissez le fichier à compiler. Cette commande prépare le dernier exemple avec le seul adaptateur Ollama.

```bash
mkdir -p build/atelier/documents build/atelier/project
nim c -d:release --opt:size -d:ssl -d:nimagentProfile=ollama -d:withComposition -d:withCli --path:src -o:build/atelier/agent examples/agents/workbench.nim
cd build/atelier
./agent --settings
./agent
```

Utilisez `/menu` dans le terminal. Pour poser des questions, Ollama doit servir `llama3.2` à l’adresse de `OLLAMA_HOST`, par défaut `http://localhost:11434`. Un même modèle peut recevoir des extraits de toutes les sources déclarées. Workbench n’accorde aucun droit de modification des sources. Le stockage `state/` et l’index `.nimagent-documents/` peuvent contenir des données privées. Conservez-les hors des dossiers partagés.
