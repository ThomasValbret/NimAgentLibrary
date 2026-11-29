# Recherche de passages dans NimAgent

Le consommateur copie les deux modules de `questions.json` dans un espace de travail temporaire et indexe toutes leurs déclarations en colonne 1. Il interroge le registre d’un agent et soumet la plage renvoyée à l’assembleur. Le chemin, la révision du fichier et les deux bornes de ligne identifient un passage. Une même révision peut donc fournir plusieurs plages.

```nim
import nimagent
import nimagent/discovery
import nimagent/retrieval

# agent et index partagent la même session. L’hôte configure encoder.
let prepare = agent.installDiscovery(index)
let retrieval = newPassageRetriever(agent, index, encoder,
  EmbeddingPrefixes(query: "query: ", passage: "passage: "))
agent.installRetrieval(retrieval)
discard index.prepare(taskId)
discard waitFor retrieval.prepareEmbeddings(maxCalls = 32)
# Les tâches suivantes peuvent réutiliser l’index avec TaskExecutionOptions(prepare: prepare).
```

Les préfixes sont configurés par l’hôte selon le modèle. La préparation vectorielle est un choix explicite qui envoie les passages autorisés à l’encodeur. Elle vérifie la révision avant et après chaque appel. Un hôte peut aussi charger ses vecteurs par `cacheEmbedding` sur les références de `authorizedPassages`. Le cache en mémoire appartient à une instance de recherche et à son encodeur. Un changement de modèle nécessite une nouvelle instance. Une révision périmée est exclue des deux classements. La réindexation rend la voie lexicale immédiatement disponible et les nouveaux vecteurs peuvent être préparés ensuite.

## Qualification reproductible

`questions.json` fige le corpus, les questions, les cibles et la profondeur des deux classements avant le premier calcul. La coupure est de huit candidats par voie et la constante de fusion vaut 60. La voie lexicale lit le nom qualifié, la signature et la documentation. Pour l’encodeur, le SDK extrait le texte du commentaire et sépare les mots du nom Nim. Les déclarations sans documentation conservent leur signature.

La première tentative de développement avec MiniLM multilingue sur les signatures et commentaires bruts n’a fait entrer aucune cible manquée en lexical dans les trois premiers résultats hybrides. L’encodeur de recherche E5 et la représentation textuelle décrite ci-dessus ont été sélectionnés sur les quatre questions de développement. Les trois questions réservées sont exécutées après ce choix. Un rang affiché à zéro signifie « hors des trois premiers résultats ».

```sh
nim c --path:src -o:/tmp/passage-ranking tests/consumers/retrieval/ranking.nim
/tmp/passage-ranking . development
/tmp/passage-ranking . heldOut
nim c -d:nimagentProfile=offline --path:src -o:/tmp/passage-lexical -r tests/consumers/retrieval/ranking.nim
```

Les exécutions standard rejouent les vecteurs calculés par ONNX Runtime sur CPU. Le profil hors ligne vérifie le repli lexical et l’absence de tout appel à l’encodeur. Le SHA-256 du texte d’entrée identifie chaque vecteur. Une entrée modifiée nécessite de régénérer la fixture. Les poids, le tokenizer et Python servent exclusivement à cette régénération. Les empreintes des deux fichiers et la révision du modèle sont dans `embeddings.json`.

```sh
nim c --path:src -o:/tmp/passage-inputs tests/consumers/retrieval/dump_inputs.nim
/tmp/passage-inputs . > /tmp/passage-inputs.json
python tests/consumers/retrieval/encode_fixture.py /chemin/vers/modele /tmp/passage-inputs.json /tmp/embeddings.json
cmp /tmp/embeddings.json tests/consumers/retrieval/embeddings.json
```

Le répertoire du modèle contient `model_quantized.onnx` et `tokenizer.json`. Versions de génération sous Linux x86-64 : ONNX Runtime 1.32.0, tokenizers 0.23.3, NumPy 2.5.5. [Modèle et tokenizer](https://huggingface.co/Xenova/multilingual-e5-small/tree/761b726dd34fb83930e26aab4e9ac3899aa1fa78)

## Admission des passages

1. L’hôte active l’admission avec `agent.installRetrieval(retrieval, admitPassages = true)`. L’outil renvoie les références, les rangs et la couverture. Dans la configuration autonome par défaut, il renvoie aussi le texte des passages.
2. Les recherches successives d’un même tour ReAct s’accumulent, y compris de part et d’autre d’un appel d’outil. Le meilleur rang pour chaque tuple (source, révision, début, fin) est conservé. Un nouveau tour utilisateur ou une nouvelle exécution de tâche ouvre une sélection. L’historique conserve les reçus.
3. Les exigences de l’hôte, les contradictions pertinentes et les épingles précèdent les candidats issus d’une recherche explicite. Viennent ensuite les résultats génériques du magasin. Dans la bande de recherche explicite, l’assembleur compare le rang entier à partir de 1, puis le score et enfin les coordonnées de source.
4. L’assembleur relit les sources avant chaque inférence. Il réunit les lignes par source et révision, même si les deux magasins utilisent des identifiants distincts. Un intervalle déjà couvert disparaît. Un intervalle partiellement couvert fournit les lignes manquantes de chaque côté.
5. `maxAdmissionTokens` fixe un plafond facultatif dans la fenêtre disponible. Le manifeste explique les omissions. Les pointeurs tiennent dans l’espace restant et `read_context_fragment` permet de redemander une plage exacte. Une révocation ou une nouvelle révision retire le passage. Une exigence explicite de l’hôte devenue invérifiable suspend l’inférence.
6. La sélection vit en mémoire pour la décision. Le préfixe d’instructions, le dialogue antérieur conservé et le schéma d’outils précèdent les données variables ou sont sérialisés séparément. Le consommateur compare leurs octets hors ligne. En production, les compteurs de jetons en cache des reçus d’inférence renseignent la réutilisation lorsque le fournisseur les transmet.

```sh
nim c -d:nimagentProfile=offline --path:src -r tests/consumers/retrieval/admission.nim
```
