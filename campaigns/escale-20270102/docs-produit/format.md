# Embarquement V3 · ES-903 · Fichier de quai
Applicable en production. Rendre un str CSV séparé par le point-virgule, avec guillemet double et échappement par doublement. Convention csv.QUOTE_MINIMAL de Python, fin de ligne LF après chaque ligne y compris la dernière, sans BOM. En-tête exact, même sans décisions

rang;dossier;nom;origine;destination;personnes;velos;fauteuils;motif

Exporter toutes les décisions sans retri. Rang à partir de 1 en incluant les refus. Les champs textuels dossier et nom seulement sont protégés pour le tableur. Si le premier caractère après retrait virtuel des espaces ASCII et tabulations à gauche est un des quatre signes = + - @, ajouter une apostrophe ASCII tout au début du champ original. Ne rien retirer, ne pas modifier la demande. Les autres champs sont reproduits tels quels. La commande embarquer produit strictement le résultat de cet export, sans résumé ni ligne supplémentaire. Le service ne conserve aucun état entre deux appels.
