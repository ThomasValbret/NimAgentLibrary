# C08a · Qualification hors ligne du transport Ollama

Base Git `b014a18897c0b2c1c471a223f904431dfb71731b`. La section A du protocole fixe les témoins et les critères avant exécution. Le serveur HTTP est limité à la boucle locale et les secrets, réponses et compteurs de la fixture sont synthétiques. Le client de référence Python utilise directement le contrat JSON natif et la bibliothèque standard. Le client SDK utilise l’adaptateur Ollama et, pour les épreuves d’effets, l’agent générique. [Protocole de la PR #280](https://github.com/ThomasValbret/NimAgentLibrary/blob/726bc1c251f6cb075a9da43d0e931338d7e7a33f/analysis/549/protocole.md)

| Contrôle | Critère vérifié |
|---|---|
| A0 · transport | Même corps JSON pour les deux clients. Entrée 101, sortie 7, total calculé 108. Corps, réponse et nombre de POST identiques quand la télémétrie est coupée, active ou quand son callback SDK lève une exception. |
| A1 · choix de raisonnement | Omission, booléens et trois niveaux distingués sur le fil direct. La passerelle admet omission ou `false` selon le profil figé. Les profils discordants ne réservent ni n’expédient de POST en amont. |
| A2 · métadonnées et continuité | Les deux noms de champ sont reconnus comme métadonnées. Absence, chaîne vide et 64 octets sont distincts. Aucune valeur n’atteint l’historique SDK, le journal ordinaire ni la télémétrie. Le client indépendant peut relayer le champ synthétique `thinking` au tour suivant via la passerelle. `reasoning_content` est relayable sur la voie directe et refusé comme champ de requête par la passerelle. |
| A3 · appels et retours | Corps comparés sur trois tours avec collision simulée, retour en ordre ou permuté et prochain appel synthétique. Un lot entièrement synthétique de deux appels est exécuté par le moteur existant avec deux retours associés. Une identité dupliquée dans un lot provoque un échec fournisseur avec zéro demande d’outil et zéro effet. |
| A4 · troncature | Le même appel avec `stop` produit un effet normal. Avec les trois motifs de troncature, aucun appel n’atteint le registre d’outils, avec texte seul, appel seul ou texte et appel. Une relance bornée laisse l’action antérieure et l’action fraîche chacune exécutée une fois. |
| A5 · qualification de réponse | Le zéro est un compteur présent. Les compteurs absents, null ou de type texte bloquent le règlement. Un motif non terminal et un alias de modèle discordant sont également refusés par la passerelle après tentative. L’identité de modèle directe est une observation. |
| A6 · rapport sans outil | La même proposition aboutit en phase ordinaire et est retenue en phase de rapport. Le code est `finalization_tool_call_refused`, la mission est suspendue et le seul effet est celui qui précède le tour de rapport. |

Chaque cellule est répétée trois fois avec un état neuf. Le comparateur détecte la mutation d’un identifiant et d’un compteur, et la comparaison d’une fixture avec elle-même ne donne aucun écart. La qualification porte sur la sémantique JSON. Un ordre de clés ou un formatage des nombres sans changement de type pertinent ne constitue pas un écart. [Tests A0–A6](../../tests/test_ollama_transport_qualification.py)

## Résultats locaux

La qualification A0–A6 a réussi dans les huit groupes Python, avec trois répétitions des cellules. Les suites ciblées ont donné 13 réussites pour les protocoles fournisseurs, 42 pour la normalisation, 27 pour la passerelle et 22 pour le registre financier. Le contrôle de navigation documentaire a réussi. Le test de concurrence existant de la passerelle a renvoyé un 502 au premier lancement de sa suite, puis la suite a réussi en entier. Le test contesté a également réussi huit fois sur la base de départ.

Le lanceur Nimble de la suite globale a rencontré un échec d’accès et d’écriture de son index de paquets. Les contrôles ci-dessus ont été exécutés directement avec Nim 2.4.0 et Python, sur la boucle locale. Ces résultats qualifient le montage synthétique. La section B et les modèles réels restent à qualifier.

## Reproduction

Depuis la racine du dépôt avec Nim 2.4.0 et Python 3.

```bash
mkdir -p build/tests
nim c -d:ssl --path:src -o:build/tests/ollama-transport-probe tests/campaigns/ollama_transport_probe.nim
python3 -m unittest discover -s tests -p test_ollama_transport_qualification.py -v
nim c -d:ssl --path:src -o:build/tests/test_providers_protocol -r tests/test_providers_protocol.nim
nim c -d:ssl --path:src -o:build/tests/test_normalization -r tests/test_normalization.nim
python3 -m unittest discover -s tests -p test_campaign_gateway.py
python3 -m unittest discover -s tests -p test_campaign_budget.py
```

## Décision de continuité

Le test établit une possibilité de transport sous une fixture, avec une différence entre les deux noms de champ à la passerelle. La nécessité de réinjecter un champ et l’effet sur le comportement de modèles réels restent inconnus. Le SDK conserve seulement les métadonnées. Si un contrat amont l’exige, une étude distincte pourra tester un état mémoire borné, lié à la session, au fournisseur et au tour exact, invalidé par annulation, changement de modèle, omission de l’appel lié ou fin de run. Un éventuel mécanisme de ce type doit garder les données hors de la session durable et du journal public. [Contrat livré](../contracts/ollama_native_transport.md)
