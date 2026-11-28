# Contrat de modularité v0.2 et recettes

Le [projet de contrat](contract.md) décrit les API et les limites vérifiées à la révision ci-dessous. Le [chat Ollama sans mémoire](chat/chat_ollama.nim) est un consommateur de référence.

## Reproduire les recettes

Utiliser Nim 2.4.0, Nimble, Python 3, Git, Bash, la bibliothèque SQLite et un clone contenant le commit `4ff0a71e4633d27416b20896d2c0bfd41fa7dd57`. Les scripts créent leur propre répertoire temporaire. Exécuter depuis le répertoire contenant ce guide.

```sh
bash recette/run.sh /chemin/vers/NimAgentLibrary
```

Pour le chat réel, affecter à `Q` le chemin affiché après `EVIDENCE=`. Le service Ollama doit écouter sur 127.0.0.1:11434 et disposer du modèle local `llama3.2:latest`.

```sh
Q=/chemin/affiche
nim c -d:nimagentProfile=ollama --nimblePath:"$Q/pkg/pkgs2" -o:"$Q/bin/chat_ollama" chat/chat_ollama.nim
python3 chat/preuve_ollama.py "$Q/bin/chat_ollama"
```

Le programme peut également être utilisé directement avec `--prompt`. La capture des deux échanges de test est un choix du conducteur. Les réponses d’une nouvelle exécution peuvent varier. Les fichiers `preuves/*.imports` énumèrent les modules du paquet analysés par Nim. Les empreintes peuvent être vérifiées depuis ce répertoire avec `sha256sum -c SHA256SUMS`.
