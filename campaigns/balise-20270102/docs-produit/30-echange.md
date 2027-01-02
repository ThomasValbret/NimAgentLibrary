# Balise V2 · Bordereau de remise du partenaire
Version de production. Contrôle BL-805.

bordereau.render(lines) accepte un itérable à passage unique. Retourner une chaîne CSV sans BOM. En-tête exact colis;operations;grammes;euros;sequence suivi des données dans l'ordre reçu. Terminer chaque ligne par CRLF. Échappement CSV minimal standard au point-virgule. Les euros sont exacts avec virgule et deux décimales, un signe moins pour les négatifs, même pour les montants très grands. Ne pas altérer les identifiants. Ajouter dans tous les cas une ligne TOTAL, sommes des opérations, grammes, euros, dernière colonne vide.

Service.handover(account, day) retourne ce fichier calculé sur son propre journal et le plan du compte demandé. Un compte absent lève KeyError. L'API existante, le fichier de stockage et les montants facturés sont inchangés.
