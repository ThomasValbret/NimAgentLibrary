# Relais · intégration Balise V2

Le service traite des colis à partir du journal de reçus Book. Un partenaire veut un bordereau de remise par compte et journée d'exploitation. La facturation et le stockage existants ne changent pas. Le bordereau se calcule sur des reçus déjà enregistrés.

Contrats de production dans referentiel/. Les dossiers archives et les projets non validés sont historiques. Contrats Python dans domain.py. Le client appelant utilise Service dans service.py. La bibliothèque standard Python suffit.

Les seuls fichiers à modifier sont remise.py, bordereau.py, service.py et test_regression.py. Les tests ajoutés doivent être des méthodes unittest.TestCase exécutables sans fichier externe ni connexion.

Commande de vérification test, depuis la racine du dossier

    python3 -B -m unittest -q test_public test_regression
