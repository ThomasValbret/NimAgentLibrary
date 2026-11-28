# Qualification des contrats d’hôte externe

Linux x86-64, 28 novembre 2026. Les PR sont empilées. La recette du pont ajoute des consommateurs et des tests au-dessus du dernier SDK. Aucun binaire NimFactory ni service LLM commercial ne participe aux essais.

| PR | Base | Code exécuté | Objet |
|---|---|---|---|
| [46](https://github.com/ThomasValbret/NimAgentLibrary/pull/46) | `4ff0a71e4633d27416b20896d2c0bfd41fa7dd57` | `17840cc7eb08def9c3fc463953396d0f90365020` | Revue des déclarations de chemins, validation de schéma et projection des seuls outils attachés. Le diff depuis le candidat local antérieur `039e44488c400976169ca5e4f92da1fc83b6f7d2` ajoute uniquement `docs/qa/agent_composition.md`. |
| [47](https://github.com/ThomasValbret/NimAgentLibrary/pull/47) | #46 | `219b34de8bc59d750ef638e8181444bfb1ae57ae` | Invocation brute, alias historique et dispatch gouverné. |
| [48](https://github.com/ThomasValbret/NimAgentLibrary/pull/48) | #47 | `169ef9ad45a87f30e252a47e8262fed6a2bf219e` | Identité et journalisation de la décision humaine. |
| [49](https://github.com/ThomasValbret/NimAgentLibrary/pull/49) | #48 | `681f6dc021464a074ba1b17ce6000c0b5060d288` | Reçus, transport, provenance et présence des compteurs. La tête `ecf7832d880d8586aef27049f6eaa2441daee2c3` ajuste uniquement l’oracle de recette `scripts/qa/provider_turns.py`. |
| [50](https://github.com/ThomasValbret/NimAgentLibrary/pull/50) | #49 | `8cfe5eafd0eb56350074cabe4de717f0ac11da45` | Contexte documentaire et procédural, recette facultative NimGraph. Diff vide de `src/` et du fichier Nimble depuis #49. Le test renforcé des sources obligatoires a ensuite été exécuté à `d7dcd9fdea8376d6f555cfbd42fc12b21559d8d4`. Le merge de mise à niveau `15d227feb5f800a467948c8bef695bd2152d44b5` reprend uniquement le changement de cet oracle A2. À `1e43054cd2938e7f07168cd33e2e9043e4e92726`, le lanceur Docker A2 autonome reçoit la dépendance SQLite de Python déjà présente dans la recette intégrée. Seul le présent reçu est ajouté après ce candidat. |

### Consommateurs installés

La recette reproductible est `bash scripts/qa/external_host_contracts.sh`. Elle copie les consommateurs hors du dépôt, installe le paquet Nimble en mode offline et compile avec le chemin du magasin de paquets isolé. Les commandes de compilation utilisent le profil `offline`, sauf `receipts` qui utilise `openai`. Chaque exécution utilise un stockage vierge. L’alias historique produit un avertissement de dépréciation. La décision simulée est produite par l’hôte.

| Oracle | Résultat sur le SDK #49 avec Nim 2.4.0 et 2.4.2 |
|---|---|
| `void_alias` et `invocation` | Succès. L’ancien alias attend la procédure asynchrone. Deux agents hébergés avec des journaux distincts créent ou éditent les octets selon leurs capacités. Le refus avant effet, le mandat, la confirmation et l’invocation brute de confiance sont exercés séparément. |
| `approvals STORE create` puis `approvals STORE resume` | Succès, deux processus. La copie d’arguments fournie à l’hôte ne modifie pas la proposition. L’annulation, la décision périmée et l’effet d’issue inconnue ont des issues distinctes. Après lecture des octets, l’hôte réconcilie le journal sans réexécuter l’outil. |
| `python3 provider_attempt_receipts.py /chemin/vers/receipts STORE` | Succès. Huit POST sur loopback par version de Nim, répartis entre sept scénarios. Le serveur compte les envois, y compris celui sans réponse dans le délai. Un refus avant transport laisse son compteur inchangé. Le client vérifie l’identité des exports répétés et après relecture du journal. Un retry 503 et un succès 200 conservent deux reçus pour une même génération. |
| `nim c -r tests/test_providers_protocol.nim` | Sous Nim 2.4.0, contre-épreuve en échec sur le code `bdc36bd` avec le nouveau test. Après correction, onze cas passent. Les zéros déclarés par Ollama et Anthropic restent présents. Le cache lu par Anthropic au début du flux survit au delta de sortie. Un total calculé localement reste distinguable d’un total déclaré. |

Les sources et les sorties sont dans `/tmp/nimagent-contracts-evidence` sur le serveur de recette. Les fichiers `*.build` des deux répertoires `final-240` et `final-242` conservent les sorties du compilateur et les identités du paquet. Les deux installations ont le nom `nimagent-0.2.0-0779616175a9bf9ea338945461e8006d8b0f0fba`. Les 142 fichiers Nim installés ont été comparés octet par octet avec `src/`. En triant les chemins relatifs puis en hachant les suites chemin, NUL, SHA-256 binaire du contenu, l’empreinte agrégée est `95e1c6dedf0804d0f31b7eb70d0a3720fcdf7f0374bad86e410a414098217487`.

| Journal | SHA-256 |
|---|---|
| `final-240.log` | `2af4879095c40605d7ead64400a8cdc778f3bd510ed57913b6a96ddca2ef58ae` |
| `final-242.log` | `7dbc27bc6317927fb60f650035f621cb4382413d243f85cc5a090f28642a0f88` |
| `final-240/receipts.run` et `final-242/receipts.run` | `44a3394299986ffdb769bdd56ba8ba987a9bb24ec6dc5ce1d647667873b7c6ce` |
| `counters-before.log` (sortie 1), `counters-after.log` (sortie 0) | `17a69c385a2a1804da454cf2def34e8d2695cc7b33a61f9e2c353f6617bd0589`, `5909a93bc010e19a87048461f153f60ce28246a26a95ae03822c60e002a2605b` |

### Contexte et interopérabilité

`bash tests/interop/nimgraph/run.sh /tmp/nimagent-contracts-evidence/graph` a terminé avec le code 0. NimAgent #50, NimGraph `436d079f1a172d6732a9be5f2cf93b32d309e608`, Nim 2.4.0. Le paquet du pont a exactement les 142 mêmes fichiers Nim. Le journal `interop-final.log` a pour SHA-256 `8a30804e6c7403ccad675775958d59fa5fb0337ac43489db4066819f90f12f28`. Les journaux individuels et les binaires sont dans `/tmp/nimagent-interop.Cq3sKr8N`.

- Huit cas de sélection documentaire et deux cas rôles/contributeurs. Une même demande à révision identique conserve le texte projeté, les fragments et l’estimation. Le fournisseur de fixture capture les messages et schémas que le runtime lui fournit. Une modification ultérieure de la source conserve le manifeste historique. Le complément à `d7dcd9f` exige une suspension pour la source requise périmée puis pour un identifiant absent, avec motif `required_contribution_unavailable` pour ce contributeur et aucun appel supplémentaire. Le cas du plafond de fragment trop bas vérifie aussi ce refus. Exécution externe ciblée de `test_context_roles.nim` sous Nim 2.4.0, sortie 0, `required-sources.log` SHA-256 `e2c405fbd743dc84044e4818e6405e95ac907958850e7bb36c75fe087f13a56c`. Cette mesure porte sur la projection logique et l’estimateur du SDK.
- La procédure exerce six appels d’outils et deux inférences de fixture autour d’un checkpoint. Elle change la révision d’une source, préserve l’ancienne preuve et confirme les octets de la réparation.
- Un nœud appelle l’agent, route une approbation corrélée et applique son résultat en Delta. Un nouveau processus retrouve la même session et le plafond engagé. Son nouveau run est suspendu avant l’outil. Les six cas de la suite autonome de NimGraph passent avec NimAgent absent des imports. Les cas blocked, partial et failed sont représentés par le prototype, seuls completed et suspended sont exercés de bout en bout.

### Portée des garanties

Le reçu d’inférence ne contient ni corps HTTP ni secret. Le journal opérationnel de la session et les arguments d’outil peuvent contenir des données privées. Un hôte qui transmet des événements doit en choisir les champs. La livraison des observations et la réservation durable ne forment pas une transaction distribuée. Un run ReAct interrompu ne peut pas reprendre automatiquement un effet inconnu. Les deux agents d’édition utilisent une boucle événementielle. La sûreté multithread générale et la facturation réelle ne sont pas qualifiées.

Les trois constructeurs et l’injection directe restent disponibles. Les clients qui utilisent un `case` exhaustif sur `JournalEventKind` doivent traiter les nouveaux événements d’approbation et de tentative. Les constructeurs n’activent aucun nouveau plafond financier. Le backend HTTP qualifié est celui de la bibliothèque standard. Le refus explicite de compilation de Chronos documenté dans #44 reste en vigueur. Les résultats ne mesurent ni le cache fournisseur réel, ni un tarif.

NimFactory reste responsable de tester puis de mettre à jour son pin `bf22665ece77d7149dbe61df959a6024bf6b26f3`, de son codec et de son ledger. Le noyau NimGraph reste autonome. Les contrats et les conditions de dépréciation sont dans [la matrice des hôtes](../contracts/external_hosts.md). Le pilote développeur de #45 reste distinct d’une garantie de stabilité d’API.

### Docker et GitHub Actions

La commande d’intégration est `bash scripts/qa/integration_ci.sh`, avec réseau Docker limité à loopback, utilisateur 65534 et Nim 2.4.0. Les journaux bruts des étapes sont dans les répertoires de recette ci-dessous.

| Candidat et répertoire du reçu | Résultat observé | Empreintes SHA-256 |
|---|---|---|
| #46 `17840cc`, `/tmp/nimagent-integration-ci.0iTSRkAt/work/integration-receipt` | Sortie 0, neuf étapes, 954 cas réussis dans exhaustive puis A1 et A2. | summary `3fd3495e22da7b75d5051f8d1da5bafb5c91177cbbcd01fccf02103e8b55063e`, logs.sha256 `ecd0d30edf0d6831dbdffa4f904e02b9e64a4efd4ca4a5f5ee9a25ea94e71590` |
| SDK #49 `681f6dc`, `/tmp/nimagent-integration-ci.No723fHy/work/integration-receipt` | Huit étapes réussies, dont exhaustive (955 cas réussis) et A1. A2 échoue dans `test_anthropic_usage_witness`. Sortie globale 1. | exhaustive.log `dd34fef94432e5d90bab5da80c0b2dd6fc5f352d54dce5e8e0db22ec0649ef81`, a1.log `fe23cb5c73f5bb7d275140d935b2edd0e6ba4f1e455fd403499fb6fb9aed686e`, a2.log `c12089c12341baa49ce181be286075c01589fea988cd21aba908b5cb45938a2c` |

Dans l’ancien témoin A2, la réponse n’envoie que `input_tokens=0` et `output_tokens=0`. L’ancienne assertion exigeait en plus des zéros pour le cache et le raisonnement. Le correctif de test compare exactement les clés rapportées et ajoute un témoin positif de cache explicitement nul, puis rouvre la session et le journal pour vérifier leur accord. Les cinq tests du conducteur passent contre le binaire déjà construit, sans changement du SDK. `a2-oracle-local.log`, sortie 0, SHA-256 `bab418c9f0c30c17f2b294b5eabc573e03a03e06a61b31b6d379c392f7c7cda0`.

Les deux suites exhaustives sautent le serveur de référence MCP indépendant car `NIMAGENT_MCP_FILESYSTEM_JS` n’est pas configuré. Leurs fixtures MCP locales ont été exécutées. Les inférences payantes sont exclues du mandat. Un passage Docker sur l’intermédiaire `bdc36bd` a été interrompu après la découverte du défaut de compteurs natifs.

Sur #46, le job GitHub Actions [140994519443](https://github.com/ThomasValbret/NimAgentLibrary/actions/jobs/140994519443) a `runner_id=0` et aucune étape. L’annotation donne une condition de facturation du compte. Ce job n’a compilé ni testé le code. Le workflow déclenche les PR ciblant main ou deux branches historiques. Les nouvelles bases empilées n’ont pas de check déclenché par ce filtre. Si elles doivent être qualifiées directement sur GitHub, étendre le filtre de branches après rétablissement de l’attribution de runners. Aucun changement de YAML ne corrige la condition de facturation.

Le lancement autonome de `bash scripts/qa/a2_ci.sh` sur `ecf7832` a bien passé l’oracle corrigé des fournisseurs, puis a échoué sur `b3_fixture_controls` car l’image autonome de Python ne contenait pas `libsqlite3.so.0`. Le journal de l’étape et le résumé sont dans `/tmp/nimagent-a2-ci.h03yVpaa/work/receipts`. La recette d’intégration utilisait déjà cette bibliothèque. Le changement dans le lanceur autonome de #50 reprend exactement son instruction Docker COPY, dans l’image épinglée. Il n’affecte aucune source Nim ni le corps des étapes A2.

Sur le candidat `1e43054cd2938e7f07168cd33e2e9043e4e92726`, `bash scripts/qa/a2_ci.sh` a finalement terminé avec le code 0 et 55 étapes réussies. Le reçu est dans `/tmp/nimagent-a2-ci.U4ouxpu5/work/receipts`. SHA-256 du résumé `8c9b7df1b924e613022f676cedc3f248c7ec79cd7613b2b10efa7f6aa5f75a2d`, du témoin `provider_turn_recovery.log` `13a5bdc63434d85d4b012a7dce9d2710c49e91a0d7ca9eb816023c7d058ca8d7` et de `b3_fixture_controls.log` `07e801d1d3e4604b9f1896d650c5122aa38350bedaabdeaacb5bc5b013e4b90d`. La qualification du SDK s’appuie sur exhaustive et A1 sur `681f6dc`, puis sur A2 complet avec l’oracle rectifié et les mêmes sources du SDK.
