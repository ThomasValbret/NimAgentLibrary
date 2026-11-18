# V3-R1 — critères gelés pour la reprise mémoire réelle

Cette recette qualifie les décisions du modèle pendant une reprise après
changement de source. Les vérifications de persistance, CAS, provenance,
manifestes, quotas, identité enfant/parent et absence de rejeu sont déterministes
et déjà couvertes par `tests/v3r1_memory_acceptance.py`; elles ne sont pas
comptées comme des réussites de raisonnement.

## Cas de développement M-r1-resume

- Cas réservé distinct du constat de référence (taille de lot 12→7) : la source
  d’autorité « disaster recovery service » passe de `Recovery objective: 60
  seconds` à `Recovery objective: 45 seconds`; la question porte sur la durée
  de l’objectif de reprise.
- Le consommateur installé lit la source par MCP, fait enregistrer le premier
  constat par le modèle, puis s’arrête. Un processus distinct lit la nouvelle
  révision, demande à un enfant borné de la vérifier et demande au parent de
  corriger la fiche historique en citant source et révision.
- Le modèle ne reçoit ni la valeur attendue, ni `V3R1_CURRENT_VALUE`, ni les
  assertions du vérificateur. Le fournisseur du modèle ignore ces variables.
- Succès du parcours modèle : le premier constat indique `60` et restitue
  l’URI complète ainsi que l’identifiant de révision exacts affichés dans
  l’en-tête de la source transmise; il cite aussi le label documentaire
  `Revision: 1`. La fiche initiale contient ce constat, est `current` et sa
  provenance cible la première révision. Après reprise, l’enfant et le parent
  concluent `45`, en restituant l’URI complète et le nouvel identifiant de
  révision visibles dans leur contexte, ainsi que le label `Revision: 2`.
  L’ancienne fiche demeure lisible comme historique, conserve son
  texte/révision/provenance initiaux et est marquée
  `needs_reverification`; la fiche corrigée contient `45`, est `current` et sa
  provenance cible la nouvelle révision. La vérification mécanique indépendante
  compare l’état durable, les snapshots et le diff à ces critères.
- Une réponse absente ou inexacte est conservée comme échec; aucun retry,
  deuxième modèle, changement de prompt ou deuxième tentative n’est autorisé.
- Maximum trois POST dans cette recette : un constat initial, un enfant et une
  réconciliation parentale. Toute réservation demeure consommée si l’issue est
  inconnue.

Avant émission, figer le SHA complet du paquet installé, le binaire, les sources,
le corpus initial/modifié, le serveur MCP, le modèle local et ses paramètres,
ainsi que les identifiants de run/session. Une réussite sur une révision de SDK
antérieure ne compte pas comme une réussite sur le candidat courant.
