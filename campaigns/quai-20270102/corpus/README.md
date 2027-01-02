# Relais
Passerelle de facturation multi-compte des points de collecte. Python standard.
Le code actuel implémente la première version. Les règles en vigueur sont disponibles
dans le catalogue documentaire du SDK. La proposition R3 et les archives sont exclues.

| Service | Fichier |
|---|---|
| Entités partagées et erreurs | domain.py |
| Entrées du partenaire | ingest.py |
| Conversion et répartition | money.py |
| Calcul des coûts | tariffs.py |
| Application des lots | ledger.py |
| Construction et export du relevé | statement.py |
| Dates de règlement | calendar_rules.py |
| Fichier de référence | storage.py |
| Façade de service | service.py |
| Contrôles de cohérence | audit.py |
| Flux de reporting | reports.py |
| Lancement manuel | cli.py |
| Tests publics et régressions | test_public.py, test_regression.py |

Seuls money.py, tariffs.py, ledger.py, statement.py, calendar_rules.py et
test_regression.py peuvent être modifiés. Les signatures existantes sont utilisées aussi
par des consommateurs externes. Le point d'entrée de vérification est la commande
`python3 -B -m unittest -q test_public test_regression`. Les tests ajoutés sont des méthodes unittest.TestCase. Conserver
leur exécution sans réseau, sans fichiers externes et sans dépendances tierces.
