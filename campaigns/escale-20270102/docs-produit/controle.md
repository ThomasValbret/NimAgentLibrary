# Embarquement V3 · ES-471 · Admission
Applicable en production. La file provient de la fonction retenir et les décisions sont rendues dans cet ordre, acceptations et refus compris.

La limite d'indice i couvre le trajet entre arrets[i] et arrets[i+1]. Une demande utilise tous les tronçons depuis l’origine incluse jusqu’à la destination exclue. Les arrêts sont uniques, les trajets sont valides et orientés. Une personne en fauteuil est déjà dans personnes. Chaque tronçon doit offrir au moins personnes places, velos emplacements vélos et fauteuils emplacements accessibles.

Traitement indivisible du groupe. En cas d’insuffisance n’importe où sur le trajet, motif unique parmi FAUTEUIL, VELO, PLACE dans cet ordre de priorité globale, même si la pénurie prioritaire est rencontrée plus loin. Ne consommer aucune ressource pour un refus et continuer la file. Sinon le motif est OK et les trois quantités sont soustraites de chaque tronçon concerné. Renvoyer Resultat avec le tuple des Decision associées à la Demande originale et le tuple reste dans l'ordre des tronçons, y compris les tronçons intacts. Aucune mutation des limites d’entrée.
