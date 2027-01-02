# Embarquement V3 · ES-218 · Journal
Applicable en production. Ce texte remplace toutes les consignes V1 et V2 du guichet.

Avant de réduire le journal, filtrer la rotation par code et écarter les événements strictement postérieurs à la clôture. Les instants sont des datetime avec fuseau. L’instant de clôture est inclus. Comparer les instants absolus même avec décalages différents. Pour chaque dossier, retenir le maximum du triplet (revision, instant, numero) dans cet ordre. Les doublons exacts sont sans effet. Des événements distincts d'un même dossier ne peuvent avoir le même triplet. Toute annulation gagnante fait disparaître le dossier. Une nouvelle demande peut le rouvrir.

Renvoyer le tuple des demandes retenues, triées par priorité secours, puis abonne, puis visiteur. À priorité égale, ordre croissant d'instant de la demande gagnante, puis de dossier selon les chaînes Python exactes, sans normalisation. Le numéro ne départage pas deux dossiers. Ne modifier aucun objet source.
