# Balise V2 · Consolidation des remises
Contrôle BL-649. Applicable en production.

Un reçu void enregistré avant la fin du créneau annule le reçu dont event_id vaut sa reference, dans le même compte. La date de début ne limite pas la recherche des annulations. Plusieurs void pour la même référence ont le même effet qu'un seul. Un void isolé, postérieur ou sans cible est sans effet. Aucune annulation ne figure comme mouvement dans le bordereau.

Parmi les reçus du créneau non annulés, retenir les deliver et return. Grouper par identifiant parcel, sans changer le texte. count est le nombre de mouvements. grams est la somme des poids des livraisons diminuée de ceux des retours. cents additionne les charge signées des reçus tels quels. last_sequence est le maximum des numéros de séquence retenus dans le groupe. Conserver même les soldes nuls. Trier par last_sequence décroissant puis parcel croissant, ordre des chaînes Python sans normalisation. Un jour vide retourne le tuple vide.
