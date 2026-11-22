# Comparaison Patch / Hashline

Le contrôleur prépare six paires à partir de fixtures Git dédiées. Chaque agent reçoit la même demande, le même commit et les mêmes plafonds que son homologue. Le consommateur `pair.nim` assemble le fournisseur OpenAI du SDK, les outils de travail et un `ComparisonTrial`. Il conserve le journal durable de chaque variante. Les objectifs, le dispatch et les réservations sont ceux de NimAgent.

## Préparation

Compiler le consommateur contre le paquet Nimble installé, depuis une copie du répertoire de campagne hors du dépôt. Python 3 et Git sont nécessaires. Pour les vérifications comportementales, Docker doit avoir l’image Nim 2.4.0 épinglée dans `verify.py`.

```sh
nim c -d:ssl -d:nimagentProfile=openai -o:pair pair.nim
python3 test_prepare.py ./pair
python3 test_oracle.py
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
