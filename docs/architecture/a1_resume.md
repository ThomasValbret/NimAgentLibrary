# Reprise d'un objectif sur le main intégré

Base 06aa6d80cf33da5f49e6245dc984bfb70a4bf59d. Les PR 18 et 19 sont intégrées.
La proposition A1 et ses exemples sont conservés. runSync utilise déjà ReAct et
le dispatch commun. La politique procédurale possède déjà les budgets, les
tentatives vérifiées et la réconciliation. La session et le backend possèdent
le checkpoint. Le journal identifie les actions. Le constructeur initialise ces
services. Les fragments, le ledger de preuves, la mémoire éditable et la
délégation gardent leurs règles de portée. Le heartbeat reste explicite.

Deux objectifs de même procédure peuvent actuellement charger le dernier
checkpoint de session, même si son taskId appartient à l'autre. Associer chaque
objectif à une clé privée de checkpoint dans la session et utiliser le même
sérialiseur et validateur que runTask. Conserver la lecture historique par
identité exacte. Un checkpoint manquant après réservation suspend la reprise.
Une avance conversationnelle interrompue exige une réconciliation par l'hôte.

Un magasin par objectif ou un ordonnanceur introduiraient une deuxième gestion
des budgets et des effets. Le chemin simple garde une inférence pour une réponse
simple. Seul un échec de vérification explicite motive une révision automatique.
La CI qualifie le paquet installé et les profils réels dans un processus isolé.
