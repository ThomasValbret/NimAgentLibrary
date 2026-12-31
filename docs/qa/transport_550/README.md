# C08a.2 · Recette Omnitest 550

La section B du protocole examine la fidélité du transport sur des épisodes courts. La campagne ajoute un contraste par politique de raisonnement et un contraste de continuité. Les résultats d’un serveur synthétique qualifient le harnais. Les conclusions sur un modèle réel exigent une exécution séparée, avec quatre répétitions exploratoires par cellule. [Issue #282](https://github.com/ThomasValbret/NimAgentLibrary/issues/282) · [Protocole #280](https://github.com/ThomasValbret/NimAgentLibrary/pull/280)

| Bloc | Comparaison | POST maximum |
|---|---|---:|
| B | Client natif indépendant projeté et client SDK sur trois épreuves, par modèle et répétition | 192 |
| C | SDK avec effort `none` face à l’effort omis du témoin B apparié | 96 |
| D | Une réponse initiale commune et deux continuations natives en mémoire, avec et sans `thinking` | 48 |

Quatre alias historiques sont inscrits au plan. La fenêtre est de 32 768 jetons et la sortie est plafonnée à 16 384 jetons. Température zéro, aucune relance de POST et aucun travailleur modèle concurrent. Les réservations maximales de chaque POST valent respectivement 29 492, 28 509, 13 108 et 11 142 micro-USD. Le plan refuse un écart sur ces réservations. Le maximum théorique pour 336 POST est de 6,909084 USD sous une enveloppe de 8 USD. Ces taux historiques servent au calcul de conception. L’opérateur doit attester les taux et capacités applicables avant une exécution réelle.

## Qualification sans inférence

La branche intègre `948cdcae3c6ffeac3a67f659040f403f0281d8d7` de la PR #281. Le kit Python est vérifié avant chargement et épinglé à la révision Omnitest `a79b57fa23557a3fe3b9fe7845144c16458e518b`. La recette exacte est sous la clé `recipe` de l’exemple. La préparation avec Omnitest compile le consommateur depuis le checkout propre, exécute les 336 POST synthétiques sur la boucle locale et scelle le binaire et le reçu. [Exemple de fiche](omnicard.example.json) · [CI de préparation](../../../.github/workflows/transport-550-preflight.yml)

```bash
export STATE="$(mktemp -d)"
python3 -c 'import json; print(json.dumps(json.load(open("docs/qa/transport_550/omnicard.example.json"))["recipe"]))' > "$STATE/550.recipe.json"
omnitest --state "$STATE" register "$PWD" --name nimagent550
omnitest --state "$STATE" config nimagent550 model_parallelism 1
omnitest --state "$STATE" prepare nimagent550 --recipe "$STATE/550.recipe.json" --number 550 --budget-usd 8 --key-file "$STATE/no-credentials" --json > "$STATE/prepared.json"
export C08A2_PREPARED_OUTPUT="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["output"])' "$STATE/prepared.json")"
python3 -m unittest discover -s tests -p test_transport_550.py -v
```

Le reçu `qualification.json` contient l’empreinte du binaire, la révision, le coût simulé de pire cas et les verdicts B/C/D. Le générateur vérifie aussi le format réel des options Omnitest, la cohérence du numéro, du profil, du budget et de l’empreinte et la présence des artefacts scellés. [Runner](../../../scripts/qa/transport_550.py) · [Générateur](../../../scripts/qa/transport_550_omnicard.py)

### Rejeu hors ligne des appels d’outil

Le rejeu sert la même suite de réponses Ollama synthétiques, octet pour octet, au client natif et au worker SDK de la 550. Le gateway local capture les requêtes canoniques des deux clients et le test vérifie leur égalité à chaque tour. Les fixtures couvrent deux appels d’outil au même tour, les identifiants absents, une collision avec un identifiant explicite et la réutilisation d’un rang au tour suivant. Les résultats d’outil sont renvoyés dans l’ordre des appels puis dans l’ordre inverse, avec vérification de leur contenu, de leur nom et de leur identifiant sur le fil.

Le rejeu avec plusieurs appels injecte des retours d’outil synthétiques. Le contrôle de mission applique ensuite l’oracle séquentiel existant à un double appel et vérifie que les deux clients s’arrêtent au premier tour sans effet. Un identifiant explicite dupliqué est aussi refusé au décodage. Le transport amont est injecté en mémoire et les clients contactent uniquement le gateway sur la boucle locale. Ces tests figurent dans la commande de qualification ci-dessus. Pour les isoler après préparation, ajouter `-k replay`. [Fixtures de rejeu](../../../tests/campaigns/transport_550_fixture.py) · [Contrôles de la 550](../../../tests/test_transport_550.py)

## Exécution et reprise

Le plan d’exemple ne contient pas d’attestation de service. Un plan réel doit déclarer dans les paramètres de recette `service-profile-json`, une chaîne JSON compacte canonique dont les clés correspondent aux quatre alias du plan. Par alias, `input_rate` et `output_rate` attestent les tarifs en micro-USD par million de jetons, `context` et `output` les plafonds demandés, les booléens `omit`, `false` et `thinking` les capacités attestées et `digest` l’identité publiée ou null. Une divergence de taux, de fenêtre ou de plafonds requiert une nouvelle conception et un nouveau gel. Un digest divergent ou devenu absent/présent bloque la voie. Le catalogue amont sert à vérifier l’identité disponible. Les dimensions que le serveur ne publie pas restent attestées par l’opérateur, puis le gateway et le registre appliquent les plafonds à la requête et à son relevé.

L’empreinte approuvée lie aussi le répertoire préparé par une empreinte privée. Une copie du plan dans un autre répertoire ne recrée pas l’enveloppe. Le runner exige l’empreinte exacte, le grant Omnitest et la section locale avant lecture des clés. Le travailleur SDK ne reçoit que la capacité locale. L’hôte vérifie le budget du bloc entier dans une transaction du registre financier, puis prend le bail nommé. Chaque POST est réservé par le gateway dans le même registre avant l’envoi. Une reprise conserve les reçus achevés, clôture les réservations incertaines à leur coût maximal et censure le reste du bloc interrompu. Cette règle préserve notamment la réponse commune en D, qui vit uniquement en mémoire. Chaque bloc suivant conserve son budget et son ordre d’origine.

La preuve de parité porte sur le JSON canonique au gateway, par type et présence, pour l’historique que le client doit rendre à chaque tour. Les épisodes libres indiquent aussi la longueur du préfixe commun après comparaison en mémoire. Une divergence n’identifie une frontière de sérialisation que pour une même entrée. En D, les deux continuations partagent l’appel et le retour initiaux, avec la même absence d’identifiant si le serveur n’en fournit aucun. `reasoning_content` reste exclu. Sans champ compatible, la paire est non applicable.

Les reçus séparent les verdicts du client, du modèle et de l’hôte. L’oracle vérifie le nombre, l’ordre et les arguments des appels prévus, la réponse exacte et le motif terminal. Une troncature ou un refus n’ajoute aucun effet au tour. La projection publique conserve les tailles, types, motifs admis, compteurs, rangs et identités figées. Cache et raisonnement non exposés restent nuls. Le registre conserve seulement l’empreinte du corps pour la réservation. Aucun corps, champ de raisonnement, chemin de travail ou identifiant d’accès n’entre dans les preuves publiques. [Contrôles](../../../tests/test_transport_550.py)

L’intégrateur publiera une fiche réelle à partir de la révision fusionnée et qualifiée. Une preuve locale de préparation ne vaut ni autorisation de dépense ni validation des modèles.
