# Comparaison Patch / Hashline

Le contrôleur prépare six paires à partir de fixtures Git dédiées. Chaque agent reçoit la même demande, le même commit et les mêmes plafonds que son homologue. Le consommateur `pair.nim` assemble le fournisseur OpenAI du SDK, les outils de travail et un `ComparisonTrial`. Il conserve le journal durable de chaque variante. Les objectifs, le dispatch et les réservations sont ceux de NimAgent.

## Préparation

Compiler le consommateur contre le paquet Nimble installé, depuis une copie du répertoire de campagne hors du dépôt. Python 3 et Git sont nécessaires. Pour les vérifications comportementales, Docker doit avoir l’image Nim 2.4.0 épinglée dans `verify.py`.

```sh
nim c -o:nimagent-confine confinement_cli.nim
nim c -d:ssl -d:nimagentProfile=openai -o:pair pair.nim
python3 test_prepare.py ./pair
python3 test_oracle.py ./nimagent-confine /tmp/nimagent-oracle-receipts
python3 test_smoke.py ./pair /tmp/nimagent-development-pilot
```

`test_prepare.py` utilise un chemin de secret inexistant et un plafond fictif, valide les refus de configuration et prépare douze sessions sans envoi. `test_oracle.py` exécute les fixtures de développement dans des conteneurs locaux. Une sortie prématurée avec le code 0 échoue à la vérification.

## Contrat expérimental

Les tâches de décision et leurs critères figurent dans `holdout.json`. Le contrôleur enregistre leur SHA-256 avant de créer les essais. Les scénarios couvrent la facturation d'un lot vide, la recherche d’une règle de routage, deux prédicats d’intervalle, deux blocs similaires, la révision après un test public rouge et une demande exigeant une ressource absente. Le cas de révision observe si l’agent exécute le test et adapte son action. Le cas sans ressource conserve un verdict inconnu.

L’agent voit le dépôt de départ, le texte de la tâche et le schéma de sa stratégie. Les valeurs attendues restent chez le contrôleur. L’oracle compile et lance les fonctions soumises dans un conteneur distinct, sans réseau, clé, socket Docker ni autre workspace monté. Il compare sur l’hôte la liste complète des réponses aux entrées réservées. Les deux variantes utilisent le même oracle et, pour la tâche de révision, la même commande publique. Leurs répertoires de preuves sont distincts. Le processus hôte reste une composante de confiance.

Le protocole impose le snapshot `gpt-5.4-mini-2026-03-17` et la tarification standard. L’adaptateur SDK transmet les deux schémas comme des fonctions via `/v1/chat/completions`. L’outil Responses `apply_patch` utilise un autre protocole. Sa comparaison nécessitera un adaptateur SDK et une expérience distincte. [Modèle et capacités](https://developers.openai.com/api/docs/models/gpt-5.4-mini) · [Paramètre de niveau de service](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create)

## Campagne future avec autorisation

Copier `config.example.json` dans un fichier privé et renseigner le chemin d’une clé privée en mode 0600, un **nouveau** répertoire de preuves et le budget autorisé en millionièmes de dollar. Vérifier les tarifs et la disponibilité du snapshot sur le compte choisi au moment de l’autorisation. Le validateur refuse un prix inférieur au profil enregistré. L’exemple contient un budget nul.

```sh
python3 campaign.py validate campagne.json ./pair
python3 campaign.py prepare preparation.json ./pair
python3 campaign.py run campagne.json ./pair --authorize-usd-micros "$BUDGET_AUTORISE"
```

La préparation et le lancement utilisent des répertoires neufs distincts. Le montant saisi doit correspondre au budget du fichier. La réservation majorante facture la fenêtre d’entrée entière de 400 000 tokens et le maximum de sortie à chaque POST autorisé des douze essais. Les tarifs utilisés doivent couvrir les conditions réelles du compte. L’enveloppe constitue un calcul préalable. Le coût facturé demeure inconnu en l’absence de justificatif du fournisseur. Les plafonds de POST et d’inférences sont imposés par le runtime. Les retries réseau sont désactivés. Une consommation inconnue, une réponse tronquée, une interruption ou l’échéance absolue arrêtent la campagne. Les répertoires existants sont conservés pour réconciliation.

Publier les résultats par tâche avec le statut de l’oracle, les refus, la consommation rapportée, les octets du schéma et des propositions, le nombre d’appels et les temps. Les mesures sur une exécution par tâche laissent subsister la variabilité du modèle. L’ordre de passage alterne selon l’index de la tâche préenregistrée. Une décision de défaut requiert une campagne répétée et un ordre contrebalancé. Les 33 essais historiques restent un banc de développement.

## Profils et pilote intégré

Le choix `profile` s’applique aux deux variantes. Avec `historical`, l’hôte
utilise les clones A2 et le feedback minimal. Avec `integrated`, il utilise
`nimagent/workspace/candidate` et vérifie une projection privée de l’arbre candidat.
Les deux profils confient toute compilation et toute exécution de code
candidat au même backend de confinement. Le profil historique conserve les
limites et le dispatch de la commande publique. Le correctif de l’oracle
s’applique aux deux profils.

La configuration livrée compare Patch et Hashline avec feedback enrichi.
Pour une référence Exact, remplacer un des noms par `Exact`. Pour une
expérience de feedback, choisir la même stratégie deux fois et définir
`enriched` à `false` puis `true`. Le contrôleur exige qu’un seul de ces
deux paramètres diffère. L’ordre alterne entre tâches. Les résultats d’une
comparaison à stratégie fixe se trouvent dans `arm-0.json` et `arm-1.json`.
Les six tâches de décision demeurent dans `holdout.json`. Le script de
développement utilise un autre fichier de tâches et un fournisseur local
scripté, y compris pour les cas de réussite.

Le protocole de révision exige le test rouge avant la première édition, puis
un test vert sur la dernière empreinte vérifiée. L’oracle relance ensuite le
test public et les cas réservés sur l’état final. Une absence de ressource ou
un échec de l’infrastructure conserve un verdict inconnu. L’hôte peut
activer `publishVerified` dans le profil intégré. La publication crée une
ref sous `refs/nimagent/candidates/` dans le dépôt de la fixture. Le verdict
de l’oracle et le reçu de publication sont deux champs distincts.

Le plafond monétaire est en millionièmes de dollar. Avec les coefficients du
fichier d’exemple, les six POST maximum par essai demandent une autorisation
de 21,931776 USD pour les douze essais. Avec `maxPostsPerTrial = 1`, le
plafond imposé au transport ramène cette réservation à 3,655296 USD et
limite aussi la possibilité d’accomplir une tâche multi-étapes. La préparation
et le pilote scripté acceptent un budget nul. Le coût facturé demeure inconnu
sans justificatif du fournisseur.

Les événements donnent le nombre de propositions, les lectures, les octets
des arguments et des schémas, les estimations de tokens du contexte par
inférence, les consommations rapportées et les références d’artefacts. Le test
de feedback suit une règle de relecture fixe. Ses compteurs décrivent ce
script et ses projections de texte. La compétence, les relectures et le coût
d’un modèle réel restent à mesurer.

La qualification reproductible part d’un checkout propre. Exécuter
`bash scripts/qa/integration_ci.sh`, puis fournir son répertoire `work` à
`bash scripts/qa/pilot_host_ci.sh /chemin/vers/work`. La seconde recette
emploie les exécutables installés de la première et le Docker de l’hôte.
Les contrôles de développement exercent aussi le cas où les entrées réservées
restent vertes après une régression propre au test public.

Après un arrêt brutal de l’hôte, `python3 campaign.py reconcile campagne.json ./pair`
relit les intentions du répertoire de preuves indiqué et demande au SDK de
nettoyer ses propres opérations Docker inachevées. Cette commande ne lance
aucune inférence et ne rejoue aucune proposition.

L’option `"reservationMode": "rolling"` réserve la fenêtre maximale d’un
seul POST avant envoi. Chaque réponse au tarif standard doit identifier le
snapshot et fournir des compteurs d’entrée, de sortie et de total cohérents.
Le solde est alors libéré sur la base du tarif sans remise de cache, arrondi
au millionième de dollar supérieur. La base SQLite privée de la campagne
conserve les réservations non résolues après une erreur ou un arrêt. Une
réservation en attente bloque tout nouvel envoi sur cette enveloppe. Les
redirections, retries, embeddings et le streaming sont exclus de ce profil.
Le reçu de calcul ne remplace pas la facture du fournisseur.

### Dix éditions avec historique vide

`ten_edits.py` fige dix transformations de `settings.ini` avant la première
inférence. Chaque couple tâche–stratégie démarre un processus, un agent, une
session, un journal et un workspace candidat neufs. Le worker contrôle que
la session contient zéro entrée, que le commit et l’empreinte initiale
correspondent, puis compare les octets finaux à une empreinte conservée hors
workspace. Les échanges restent disponibles à l’intérieur d’un même essai.
L’ordre Patch/Hashline alterne. Les sorties sont conservées en mode privé.

Compiler avec Nim 2.4.0, puis fournir un nouveau répertoire par campagne.

```sh
nim c -d:ssl --path:src -o:/tmp/edition_trial examples/comparison/edition_trial.nim
python3 examples/comparison/ten_edits.py gemma /tmp/edition_trial /tmp/edits-gemma
```

Le profil local Linux nécessite Ollama sur le loopback et un quota cgroup v2
sur `ollama.service`. Par défaut, il exige au plus un quart de cœur et demande
`num_thread=1`. Lorsque l’hôte autorise 75 % d’un VPS à huit vCPU,
`--local-cpu-percent 600` accepte un quota de six cœurs et demande six
threads pour le chat natif. Le contrôleur vérifie le quota avant
chaque essai et conserve les compteurs CPU avant et après. Gemma 4 E2B
utilise `think=false`. Les fichiers sont des données inertes et le pilote
ne publie aucune édition. Chaque essai permet six inférences, douze appels
d’outil et au plus 768 tokens de sortie par inférence.

Les variantes hébergées `gpt41` et `luna` exigent un chemin de clé privée et
le montant exact de leur enveloppe en millionièmes de dollar. Le worker limite
la requête JSON texte sérialisée à 24 576 octets et réserve 131 072 tokens
d’entrée avec une marge pour la représentation des messages et des schémas.
Cette marge est une hypothèse du banc et le fournisseur ne propose pas de
plafond d’entrée opposable par requête Chat Completions. Un échec de règlement
conserve la réservation. Le mode `--remaining-from` déduit toute réservation
non résolue et exclut les essais qui ont pu envoyer une requête.

Le verdict sur le fichier et le statut du runtime sont distincts. Un fichier
peut être correct lorsque le nombre maximal d’inférences est atteint.

Les profils locaux supplémentaires sont `qwen35` et `ministral`. Pendant
les essais, le contrôleur exige une limite mémoire cgroup et contrôle la
mémoire disponible de l’hôte toutes les trois secondes. Le seuil est 20 %.
Les compteurs de chaque essai sont dans `*.resources.json`. Charger un seul
modèle à la fois et décharger le dernier modèle de test libère la RAM en
conservant les poids sur disque. Les limites CPU portent sur le service qui
exécute l’inférence. La température locale est fixée à zéro.

`ten_edit_report.py --csv editions.csv --billing coûts.json répertoire...`
relit les fichiers candidats, contrôle l’identité des bases et des sessions,
puis regroupe les verdicts par tâche, modèle et stratégie. Fournir les
répertoires de continuation après leur campagne d’origine.

## Agent-model ablation pilot (SDK-only)

`nimagent/lab/agent_models` contains eight optional configurations of ordinary SDK agents. No replacement cognition, tool, provider or loop. Each pair fixes the editor (Patch), feedback, model, task, starting revision and budgets. The effective cognitive policy and tool registry are checked at assembly and after execution.

| Configuration | Added cognitive mechanisms |
|---|---|
| react | none |
| review | direct + verification, neutral selector |
| methods | normal method selection, review |
| metacognition | methods + strategy review |
| compute | methods + bounded cognitive computation |
| finalization | methods + budget-aware finalization |
| postures | methods + working postures |
| executive | methods + all four optional mechanisms |

Use a private base config and a new private plan directory. The default pilot plans 3 paired contrasts, 2 held-out code tasks each (12 actual trials, at most 72 POSTs at the default six per trial). The full seven contrasts cover all eight configurations (28 trials on the same two tasks). Planning reads no credential and sends nothing. `--budget-usd-micros` defaults to zero; an operator may explicitly allocate a total amount across disjoint rolling ledgers after reviewing the model/tariffs. Each actual campaign still requires its own existing explicit authorization; do not run zero-budget plans. No automatic retries or reallocation between contrasts. The full reservation figure is conservative, not billed cost.

```sh
python3 model_pilot.py private-config.json /tmp/agent-model-plan
# Full plan (zero calls):
python3 model_pilot.py private-config.json /tmp/agent-model-all --contrasts react-vs-review review-vs-methods methods-vs-metacognition methods-vs-compute methods-vs-finalization methods-vs-postures methods-vs-executive
# After explicit financial authorization and qualification of Docker confinement,
# generate a new plan with --budget-usd-micros N and launch each selected config:
python3 campaign.py run /private/plan/react-vs-review.json ./pair --authorize-usd-micros ALLOCATED_AMOUNT
```

The existing native Git candidate, bounded provider, journal, budget and private compiler/test oracle are used unchanged. A missing infrastructure oracle is not a pass. Inspect architecture and policy events, independent candidate verdict, completion, action counts, usage, latency and budget ledger per arm; do not pool repeated reference runs as independent model families. The default pilot does not measure learned procedures or multi-agent delegation: these need separate scenarios with real training/qualification costs and paired held-out executions. It also does not qualify every cognitive mechanism just because a profile is attached. No new paid call is implied by preparation. The historical QA v3 A/B/C/D bank remains a separate protocol; do not pool its results with these profiles.
