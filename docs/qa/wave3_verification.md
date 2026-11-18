# Vague 3 — vérification indépendante

Q a gelé les [critères et fixtures](wave3_criteria.md) avant les inférences :
`b9e1f07c207ecb95990f2c7675e5f186e0db250e`, puis auto-contrôles renforcés
`fb0ab21e36db33f467c758bd783af49bb609dc9d`. U a relu ces critères, exécuté le
self-test et des sondes positives/négatives dans des copies privées. Les attentes
ne sont pas modifiées à partir des réponses du modèle. Q n'a envoyé aucune
inférence et ne possède aucune enveloppe distincte de R.

## Contrats réexécutés depuis le paquet installé

Sur le SHA SDK exact `74c8336fe51fdcd8b5443b1694d9ed21c19283d7`, **8/8 programmes
installés réussis**, dont **34 assertions de suites `[OK]`** et deux programmes de
contrats runtime. Ces résultats ont été nouvellement obtenus en vague 3, et ne
sont pas les reçus historiques de vague 2. La [preuve expurgée](wave3_verification_evidence.json)
conserve les imports, empreintes de consommateurs, sorties, temps et profils.

```sh
# Nim 2.4.0 explicitement dans PATH ; TMPDIR et caches privés à Q.
for suite in runtime memory-author mcp-author delegation-author; do
  python3 tests/wave2_acceptance.py \
    --revision 74c8336fe51fdcd8b5443b1694d9ed21c19283d7 \
    --only "$suite" --report "/tmp/wave3-$suite.json"
done
python3 tests/wave3_verify.py self-test
```

Chaque invocation installe le snapshot figé avec un Nimble isolé, déplace la
source d'installation, compile depuis un projet extérieur sans `--path:src` et
exécute les profils offline/standard. Les décisions sont simulées ; les fichiers,
processus, effets, verrous et interruptions sont réels. Aucun service modèle ou
API payante n'est utilisé.

| Limite | Preuve rejouée | Limite de l'interprétation |
|---|---|---|
| Mémoire | deux écrivains CAS ; autre processus ; retrait ; dépendants directs/transitifs invalidés ; indépendant préservé ; ancien snapshot fidèle | l'hôte réobserve les sources ; pas de surveillance automatique |
| MCP | réponses hors ordre corrélées ; notifications ; permissions ; réponses malformées/volumineuses ; effet avant perte de réponse indéterminé sans retry ; groupe fermé avant effet tardif | fixture Python locale, Linux/stdio ; interop indépendante déjà qualifiée en vague 2, **non réexécutée par Q ici** (deux lignes `[SKIPPED]` conservées) |
| Budgets | réservations parent/enfants finies et concurrence ; consommation inconnue conservée ; reprise durable | plafonds d'opérations et POST ; aucune garantie monétaire/tokenizer global |
| Succès | enfant échoué/partiel distinct ; effet indéterminé conservé ; reprise sans relance | un transport terminé ne prouve pas le but utilisateur |
| Contextes/autorité | enfants privés, projections disjointes ; absence d'historique parent ; refus d'écriture/outils absents/troisième enfant | du code hôte mal étiqueté reste hors garantie ; aucune sandbox OS |
| Annulation | demande enregistrée pendant le Future fournisseur ; lecture encore active après demande ; `dcStoppedConfirmed` seulement après drainage du Future | annulation coopérative, aucun arrêt forcé d'un callback hôte arbitraire |

## Revue du garde de campagne

Q a approuvé le garde R `a0bd253414c503d964644de0535d3ff0a4dae221` avant les
POST réels, après lecture et exécution indépendante du self-test. La SQLite FULL
réserve avant émission ; huit threads concurrents ne peuvent ouvrir qu'une
réservation inconnue ; l'inconnue est retenue et met la campagne en quarantaine ;
40 réservations de 90 secondes bornent l'allocation à 3600 secondes. Le watchdog
85 secondes ferme le serveur Ollama privé ; le self-test arrête un vrai groupe
factice et son descendant en moins de cinq secondes. Cette terminaison du banc
ne modifie pas la garantie coopérative du SDK.

La preuve locale vérifie un manifeste de modèle déjà présent, les octets GGUF et
leur SHA/taille, et l'empreinte du serveur. Le transport utilise une socket
127.0.0.1 directe, sans proxy, redirect HTTP ni credentials ; aucun poids n'est
téléchargé. Les contrôles sans inférence sont séparés des requêtes réservées.

`audit-campaign --ledger FILE --wire FILE` ouvre le ledger en lecture seule et
vérifie les limites, identifiants, statuts, temps, usages et empreintes des octets
bruts de requête/réponse. Son auto-contrôle accepte un reçu factice cohérent et
refuse une réponse brute altérée ; il n'envoie aucune inférence. La cohérence d'un
ledger ne prouve à elle seule ni l'exclusivité de l'endpoint ni la fin d'un
processus : ces points demandent les preuves locales et la revue du runner.

Les résultats réels A/B, toutes leurs tentatives et les vérifications finales du
ledger sont livrés avec le rapport R et le rapport de qualification de vague 3.
Une réussite fonctionnelle de fixture ne devient pas une preuve de raisonnement
réel. Un parcours non exécuté ou partiel reste explicitement nommé.

## Défaut de corrélation découvert et correctif qualifié

La comparaison réelle sur `74c8336` a révélé un défaut SDK : un enfant à stockage
mémoire annonçait un identifiant `delegation_...`, alors que son manifeste portait
un autre identifiant de session `sess_...`. Les réponses restaient rattachées au
parent et les entrées modèle des deux bras étaient identiques ; l'identité de la
preuve enfant était incohérente. Le cas B à backend fichier n'a pas montré cette
incohérence. Le défaut ne devient pas une réussite générale de la délégation.

Q a reproduit l'écart avec un fournisseur simulé depuis le paquet installé74c,
sans modèle. Le correctif coordonné `59807e0dfd0155d5ba6adcff9a818204f200d926`
passe la session enfant explicite au constructeur `newAgent` existant. Trois
assertions complètent la suite existante (deux enfants mémoire et une reprise
fichier), sans nouveau runtime ni stockage. Q a relu le correctif puis réexécuté
**4 programmes installés supplémentaires** sur ce SHA : le même probe d'identité
et les six contrats de délégation, dans chacun des profils offline/standard.
Les quatre réussissent, avec zéro inférence réelle. La [preuve avant/après](wave3_verification_identity.json)
conserve l'échec initial et les sorties du candidat corrigé. Les parcours affectés
B et comparaison doivent ensuite être requalifiés réellement sous ce nouveau SHA ;
les résultats74c restent attachés à74c.

## Préflight du banc, distinct du modèle réel

Le probe `tests/fixtures/wave3/probe_consumer.py` exerce le **binaire consommateur
R installé**, avec trois réponses HTTP constantes explicitement marquées fixture,
et des effets MCP/mémoire/session réels. Il vérifie provenance, portées, invalidation
ciblée, CAS, histoire, corrélation enfant et reprise sans nouvel appel. Il contrôle
également que la lecture MCP parent consomme un quota d'outil déjà installé avant
son démarrage, et que ce quota reste1 après reprise. Le probe échoue sur l'ancien
binaire à provenance vide, puis réussit sur le banc corrigé29b et sur son
installation du SDK598. La constante du fournisseur ne constitue aucune décision
du modèle et aucune réponse attendue des scénarios réels.

```sh
python3 tests/fixtures/wave3/probe_consumer.py \
  --consumer /chemin/consommateur-installe \
  --report /chemin/recu-preflight.json
```

Ce préflight a aussi révélé une erreur du vérificateur Q initial : la sérialisation
publique d'un enum est `needs_reverification`, pas son nom Nim. L'assertion a été
corrigée avant l'aval de qualification, sans modifier le critère d'invalidation.
Les reçus des probes échoués restent conservés avec les preuves privées.
