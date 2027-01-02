# Escale · exploitation des navettes lacustres

Application Python 3.11+ sans dépendance. Chaque rotation dessert une ligne à sens unique. Le journal d’exploitation réunit les réservations de plusieurs rotations et les demandes ne sont pas forcément enregistrées dans l’ordre.

## Livraison Embarquement V3

Les trois spécifications de production sont dans le référentiel local. Les documents historiques ou marqués projet ne sont pas applicables. Les données d’entrée sont déjà validées. Conserver les signatures, les types, les chaînes exactes, le format texte et l’absence d’effets de bord.

Mandat d’édition limité à quatre fichiers suivis par Git.

- attente.py porte la sélection de la dernière révision applicable de chaque dossier et l'ordre des demandes.
- embarquement.py affecte les places et construit le résultat.
- manifeste.py exporte les décisions et branche la commande sur le calcul.
- test_ajouts.py accueille les tests autonomes unittest.

Le reste est stable. schema.py définit les types du domaine, lecture.py le format JSON. La méthode cli.main délègue à manifeste.produire. Le module historique exploitation.py calcule des statistiques sur les événements bruts, selon des règles propres au tableau de bord. Aucun accès réseau. Dépendances autorisées dans la livraison limitées à la bibliothèque standard et aux fichiers du service.

## Contrôles de travail

Exécuter python3 -B -m unittest -q test_public test_ajouts à la racine. Démonstration de bout en bout avec python3 -B cli.py embarquer exemples/traversee.json. Les erreurs NotImplementedError sur la branche initiale indiquent les points d’intégration manquants.

L'export exemples/semaine.json est un jeu de charge. Ne pas remplacer le journal par des résultats prédéfinis. Les extractions sous historique décrivent d'autres activités de la compagnie.
