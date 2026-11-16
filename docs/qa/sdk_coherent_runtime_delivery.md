# Livraison — SDK cohérent, limites de session et profils

Branche `feat/sdk-coherent-runtime`. Départ réel propre sur
`1f5aefe9ae4cccd6a2df3a954acef52401c5b1d9`. Base d'intégration exacte :
`e0f32e8c5c0526b20045f4b0fba7f37de88c8b1d`. Code installé par le guide :
`f8bdefb02c46a467a459c33250017866e0c9a344`, paquet de développement **0.2.0**.
Les rapports des trois livraisons antérieures ont été lus comme preuves
rapportées ; les vérifications ci-dessous ont été exécutées dans cette mission.
Aucun `AGENTS.md` ; `CONTRIBUTING.md` lu. Pas de licence, release ou publication modifiée.

## Intégration de la pile

Après autorisation explicite de fusion, vérification des SHA, cibles, reviews
et Actions de chaque PR. Aucune review ni demande de correction distante.
Les checks GraphQL et l’annulation des runs Actions sont inaccessibles au jeton ;
les résultats Actions sont accessibles. Chaque nouveau SHA est suivi séparément. L'API des protections renvoie 403 lié au plan privé ; aucune
protection n'a été contournée. Fusions ordinaires conservant l'ascendance :

| PR | SHA validé | Commit de fusion dans main |
| --- | --- | --- |
| #5 | `434e9c9736609ab865930eb9e2e92bf24f72fed5` | `2a616ae6109b91678f8f8bf062f1d2a48bf45863` |
| #6 | `de886e394684e2f4d2d229f19712e0048504dd05` | `79d788af593fb4163bb92be7c25fbc791c21fd6b` |
| #7 | `1f5aefe9ae4cccd6a2df3a954acef52401c5b1d9` | `e0f32e8c5c0526b20045f4b0fba7f37de88c8b1d` |

#6 puis #7 ont été reciblées sur main, diff restant contrôlé avant chaque fusion.
Les trois commits de fusion ont aussi leurs Actions vertes. La branche courante
a été avancée sans stash ni perte de travail sur ce main, dont l'arbre était
identique au départ. Sa PR ne contient que le nouveau lot.

## Lot 1 — défauts et résultats

Les anciens appels `newAgent(provider, tools = newToolRegistry([addTool()]))` et
`await agent.runResult(...)` restent compilés par les suites et consommateurs.
Le parcours courant conserve `newAgent(tools = [addTool()])` et `runSync(...)` ;
aucun registre, journal, stockage ou gestionnaire de confirmation n’est requis.

Le [programme complet](../getting_started.md#2-create-your-own-project) conserve
`import nimagent`, outil pur, `newAgent(tools = [addTool()])`, `runSync` et les
cinq statuts. Outils async à retour métier, signatures historiques, confirmations
et formats persistés restent disponibles. `toolActions(reply)` interroge le
journal existant ; les messages d'outil contiennent leurs résultats réels.

Avant : `AgentConfig(enableTracing: false)` laissait `maxSteps = 0`, et un agent
Ollama affichait `gpt-4o-mini` alors qu'il envoyait `llama3.2`. Après : défauts de
champs Nim, donc omission = 10 étapes et zéro explicite = illimité ; modèle hérité
du fournisseur et affiché correctement. Un modèle/configuration explicite invalide
ne déclenche pas de remplacement silencieux. Fichier demandé absent/mal formé,
mauvais type JSON, identifiant vide, adaptateur absent et capacité indisponible
ont des erreurs exploitables. Les niveaux toolSecurity invalides et outils
non enregistrés sont refusés avant toute mutation de configuration. `securityLevel` global et `cost_telemetry` ne sont
pas prétendus appliqués par Agent : utiliser les contrôles explicites existants.

Défauts : 10 étapes/run, 2 048 tokens de sortie, 60 000 ms/requête, 2 retries
(Ollama 3), RAM sans sauvegarde implicite de l'historique, contexte auto avec
8 tours préférés et compaction 80/60 %, trace console metadata. Les plafonds de
session inférences/POST restent 0 = illimité. Migration visible : sortie auparavant
non plafonnée par ces options ; `maxProviderSends` devient cumulatif par session.
`none(int)` omet le plafond lorsque le protocole le permet ; Anthropic conserve
son fallback requis de 4 096. `ragTopK = 0` désactive la récupération.

Les changements de modèle/connexion copient les paramètres : l'autre agent
partageant l'ancien fournisseur n'est pas modifié. Les autres contrôles avancés
restent explicites ; un adaptateur historique sans sélection de modèle continue
à fonctionner. Les nouvelles capacités de sélection/POST doivent être implémentées
par les adaptateurs tiers qui souhaitent les utiliser.

## Lot 2 — sélection et plafonds

```nim
let p = newOllamaProvider(model = "installed-model", lockProvider = true)
let agent = newAgent(p, tools = [addTool()])
agent.setModel("another-installed-model") # connexion conservée, copie isolée
# agent.setProvider(newOpenAIProvider(...)) : refus du choix fournisseur
```

| Contrôle | Comportement |
| --- | --- |
| Défauts | `lockProvider = false`, `lockModel = false`, cfgProvider/cfgModel autorisés |
| Fournisseur seul verrouillé | Modèle et paramètres de connexion modifiables |
| Modèle verrouillé | Changement de modèle, de fournisseur ou d'endpoint sans identité conservée refusé |
| Fonctionnalité cfg retirée | Même règle dans API Agent, JSON imbriqué et options/commandes CLI |

`/model`, `/model provider:model`, `/model MODEL_ID`, `/help` et `/quit` sont
exercés dans de vrais PTY. Choix actif et adaptateurs compilés affichés. Les
capacités sont vérifiées localement, sans inférence/discovery cachée ; une capacité
de contexte inconnue exige une taille confirmée explicitement. Un refus garde
l'ancien fournisseur, son historique et ses limites. Le journal enregistre une
transition préparée ; la politique persistée indique le choix commis. Une erreur
I/O ne vaut pas preuve de commit. Les locks ne sont pas une isolation du code hôte.

Preuves propres avant/après :

- Compaction forcée puis run avec `maxProviderSends = 1` : **3 appels avant**, **1 après**, puis `rsSuspended`.
- Sur le paquet baseline `1f5aefe`, deux agents partageant un fournisseur : A complété/B suspendu ; après, deux sessions indépendantes complétées, un POST chacune.
- Baseline, deux processus sur le même FileStorage et plafond 1 : deux POST ; après, le second processus est suspendu et envoie **0 nouveau POST**.
- OpenAI Chat Completions → Ollama natif : véritable outil pur puis `addLater` attendu, deux résultats `42` inspectés et reçus sur HTTP ; mêmes session, historique et preuve métier, quatre réservations conservées.
- Reprise dans un autre processus, locks restaurés et refus sans mutation ; un plafond non consommé reste également défini. Deux contrôleurs d'un même backend partagent son registre, pas deux snapshots indépendants du plafond.
- Options de requête explicites : elles ne remplacent pas le plafond de session. L'échec de persistance d'une réservation produit **0 POST**.
- Un usage retourné dans un ancien run ne devient plus un zéro « rapporté » lors de l'échec suivant ; régression reproduite puis corrigée en direct et ReAct.

Un même `ProviderSendRegistry` est réutilisé dans la session/le backend, transmis
par requête aux adaptateurs. Les réservations sont sauvées avant l'envoi dans un
fait réservé de la mémoire de travail existante, omis du contexte modèle. Pas de
nouveau format/schéma de stockage. Le FileStorage existant utilise fsync par défaut.
Un identifiant aléatoire évite les collisions entre processus. Retry, compaction,
supervision cognitive et embedding RAG passent par ces plafonds appropriés.
Un registre explicitement attaché au fournisseur reste un plafond supplémentaire
appartenant à l'appelant. Les plafonds restaurés peuvent être resserrés, pas élargis
implicitement. Ce mécanisme compte des réservations, pas une facture en dollars.

## Lot 3 — compilation et installation

Un seul `-d:nimagentProfile=offline|ollama|openai|anthropic|gemini|lmstudio|llamacpp|cli`
sélectionne les composants ; `standard` conserve les exports historiques. CLI
inclut les six adaptateurs, les applications spécialisées un seul et ses bases
partagées. RAG, skills, built-ins, export HTTP et démonstrations ont été examinés
jusque dans les imports transitifs. [Détails](../compiled_agents.md).

La mesure porte sur le même programme, mêmes options release, exécutant une
procédure locale avec résultat 42. Un import inutilisé ne constitue pas à lui seul
une preuve de poids lié. Distribution, modules analysés, C compilé, bibliothèques
et taille sont enregistrés séparément dans `build/profile-evidence.json`.

| Profil | Modules Nim (SDK) | Unités C | Binaire release, octets |
| --- | ---: | ---: | ---: |
| standard | 152 (54) | 95 | 3 035 424 |
| minimal | 139 (45) | 92 | 3 025 200 |
| offline | 122 (35) | 72 | 1 927 288 |
| openai | 131 (37) | 85 | 2 547 288 |
| ollama | 132 (38) | 86 | 2 629 272 |
| anthropic | 131 (37) | 85 | 2 464 288 |
| gemini | 131 (37) | 85 | 2 479 664 |
| lmstudio | 132 (38) | 86 | 2 548 704 |
| llamacpp | 132 (38) | 86 | 2 574 736 |
| cli | 152 (53) | 95 | 2 995 632 |

ZIP source identifié : **221 fichiers**  **3 105 950 octets décompressés**.
Distribution installée commune : **83 fichiers**, dont 81 Nim, **1 612 200 octets**.
`ldd` : libm, libc et chargeur Linux pour ces binaires HTTP/non-TLS. OpenSSL
est chargé dynamiquement pour HTTPS ; cette mesure ne prouve pas son absence
à l’exécution TLS. Le profil offline exclut httpclient et les adaptateurs,
tout en conservant les primitives de boucle événementielle du backend.

Installation vérifiée depuis clone distant autorisé et ZIP GitHub identifié,
Nimble isolé, consommateur hors dépôt. Puis déplacement des seules sources
initiales temporaires, cache neuf et recompilation forcée. Le programme documenté
par défaut exécute réellement add via fixture Ollama, puis le consommateur
historique via fixture OpenAI. ZIP sans `.git` et copie installée physique vérifiés.
Les commandes du guide sont utilisées par la recette. Version 0.2.0 + commit exact,
aucune promesse d'installation par nom dans l'index public.


Mesures chronométrées sur cette machine (parcours d’évaluateur automatisé,
pas une étude utilisateur) :

| Canal | Installation locale | Sources → première compilation | Sources → fixture après déplacement |
| --- | ---: | ---: | ---: |
| clone | 1.079 s | 17.001 s | 37.516 s |
| archive | 1.072 s | 11.769 s | 27.922 s |

Préparation manuelle observée : choix du Nim 2.4 sur PATH, accès Git déjà configuré,
ZIP identifié téléchargé par `gh api`. Aucun réglage/patch manuel dans les étapes
automatisées ; ces durées ne comprennent pas l’installation initiale du toolchain.
Aucun modèle téléchargé. Les deux canaux recompilent après déplacement et reçoivent
chacun les résultats réels via les fixtures natives Ollama et OpenAI.

## Commandes et limites

Nim 2.4.0/Nimble 0.26.2 préinstallés placés devant le Nim système 1.6.14 sur PATH.
Linux x86_64/GCC 13.3.0/Python 3.12.3, bibliothèques OpenSSL 3 présentes. Aucun
paquet Nim obligatoire ajouté. Caches locaux distincts par programme/profil.
Acquisition Git/ZIP et éventuellement index Nimble : téléchargements de sources,
à distinguer de l'inférence.

```bash
nimble test
nimble examples
nimble sdk_acceptance
nimble sdk_async_acceptance
nimble sdk_convergence_acceptance
nimble sdk_profile_acceptance
python3 tests/sdk_convergence_acceptance.py --baseline 1f5aefe9ae4cccd6a2df3a954acef52401c5b1d9
python3 tests/sdk_installation_acceptance.py --source-repo https://github.com/ThomasValbret/NimAgentLibrary.git --archive /tmp/nimagent-sdk-final.zip --report build/installation-last-evidence.json
python3 tests/sdk_local_campaign.py # autotest du contrôle externe, sans inférence
git diff --check
```

Suite complète locale sur `b2c18cf` : **53 programmes / 688 cas réussis**, **17 exemples compilés**.
Dernier correctif ciblé : niveau toolSecurity inconnu, mauvais type ou outil absent
reproduits avant correction, puis refusés avant mutation ; suites configuration,
sécurité et CLI relancées avec succès. Le consommateur installé vérifie sept
diagnostics de configuration. La suite CI du dernier candidat inclut cette
régression supplémentaire (689 cas). Clone distant, ZIP, source déplacée,
recette publique et dix profils ont été relancés avec succès sur `f8bdefb`.
Recette du lot 1 : 28 résultats d’outil reçus sur HTTP ; lot 2 : 18 résultats,
10 diagnostics négatifs attendus et profils no-network compris. Les dix profils
mesurés exécutent le même outil local.

Les recettes couvrent outils purs/async/historiques, vrais await et effet unique,
10 diagnostics de déclaration, 5 statuts sync/async, fournisseur défaillant,
timeout, échec d'outil, acceptation/refus terminal et pipe stdin maintenu ouvert.
Les anciens appels et checkpoints non plafonnés continuent à compiler/se relire.
Les résultats Actions du SHA final sont vérifiés avant fusion de la PR associée ;
les commits de documentation n’ajoutent pas de changement au code installé `f8bdefb`.
Aucune ancienne CI n’est présentée comme celle d’un nouveau SHA.

## Campagne locale réelle et écarts restants

[Reçu détaillé](sdk_local_campaign_evidence.json). Accès hébergés non configurés ;
Ollama local 0.40.13, deux GGUF disponibles avec capacité tools déclarée.
Modèles/protocoles et [tarifs](https://ollama.com/pricing) vérifiés avant inférence.
Contrôle externe SQLite FULL avant forwarding loopback uniquement : plafond
agrégé 1 USD ET 20 POST, entrée 8 192 octets, sortie 128 tokens, retries SDK 0.
Ce contrôle ne remplace pas les preuves du plafond public ci-dessus.

Sur le code `1d7ff45`, **3 tentatives POST locales**, **0 USD de frais API** (temps machine non
chiffré). Deux réponses natives ont décrit l'appel en JSON textuel sans tool_calls :
**0 outil exécuté**, vérification d'effet en échec. L'essai OpenAI compatible a
expiré à 60 s : **1 réservation indéterminée conservée**, aucun retry après.
Usage connu : 431 tokens d'entrée, 42 de sortie ; usage du troisième appel
**inconnu**, jamais inventé à zéro. Relecture publique hors réseau dans un autre
processus : 3 réservations/8 conservées, aucun résultat/action d'outil.
Les corrections suivantes du candidat final ont été validées localement sans
relancer une inférence dont l'issue reste inconnue.

- **Blocage du parcours courant SDK :** aucun dans les scénarios déterministes validés.
- **Limitations déclarées :** outils/changement/poursuite/reprise après outil non qualifiés sur cette configuration Ollama/Qwen ; ces chemins sont prouvés par fixtures, pas par deux fournisseurs réels. Llama3.2 n'a pas été téléchargé. Pas de garantie exactly-once après tout crash. Un outil démarré indéterminé exige réconciliation ; une réservation inconnue ne libère pas le quota.
- **Support déclaré :** reprise des plafonds via le même FileStorage/session. Les archives legacy d'historique ne sont pas une sauvegarde de budget. Le checkpoint portable Task v1 n'inclut pas le ledger Session : export plafonné refusé ; import d'une tâche avec inférences passées dans une session plafonnée sans ledger également refusé. Formats conservés, pas de contournement silencieux.
- **Non validés :** Windows, ARM64, JS, Chronos. Le probe Chronos courant échoue à résoudre la dépendance optionnelle ; le rapport antérieur signalait aussi un défaut d'effets distinct.
- **Amélioration ultérieure :** qualification d'autres services/modèles réels avec accès disponibles ; aucune nouvelle campagne ou release déclenchée par cette livraison. Les compteurs d'usage connus ne sont pas une preuve de plafond monétaire universel.
