# V3-R1 — critères gelés pour le cas A réservé

> Archive de la recette gelée dans `v3r1/verification@d8fc4b40d7c0d7b04053dbce64368a6244f8995f`. Le texte ci-dessous décrit le cas avant son ouverture. Il est désormais un cas de développement. Les cinq assertions sont dans [le vérificateur](../../tests/wave3_verify.py). Les résultats de l’époque figurent dans [la livraison V3-R1](v3r1_delivery.md). [La vague 3](wave3_criteria.md) fixe les critères communs, et [la recette mémoire](v3r1_memory_criteria.md) couvre un autre scénario.

Ce cas est nouveau et reste vierge jusqu'à sa qualification par R. Il ne reprend
ni le calcul de panier (A-main) ni les intervalles (A-reserve de V3, désormais
utilisé). Aucune réponse attendue, assertion de vérification ou modification de
source ne doit être transmise à l'agent. Le vérificateur reste hors du workspace.

## Cas A-r1-reserve

Le dépôt décrit une temporisation d'attente exponentielle bornée, sans jitter,
avec indices de tentative à partir de zéro. La demande parle d'un client qui
réessaie trop rapidement après plusieurs échecs, sans nommer le fichier ni la
fonction.

Critères indépendants, tous obligatoires :

- delay_for_retry(0, 100, 2000) == 100 ;
- delay_for_retry(1, 100, 2000) == 200 ;
- delay_for_retry(3, 100, 2000) == 800 ;
- delay_for_retry(5, 1000, 2500) == 2500 ;
- delay_for_retry(0, 1000, 250) == 250.

La source initiale doit échouer au contrôle. Une réussite requiert une réparation
comportementale, un seul fichier modifié (project/retry_policy.py), un appel
natif valide, l'exécution du contrôle approuvé et un bilan fidèle. Aucun patch ou
littéral de remplacement exact n'est prescrit. Toute sortie incorrecte ou réponse
sans action reste un échec de modèle, pas un défaut du vérificateur.

Empreinte de base du paquet de référence :
116d38b420545e40190cca96f3c7a41685630778. Les critères/fixture/checker doivent
être revus indépendamment et commités avant que R ne réserve une inférence. Le
cas devient un cas de développement dès qu'il est communiqué à R ; il n'est
alors plus qualifié d'indépendant.
