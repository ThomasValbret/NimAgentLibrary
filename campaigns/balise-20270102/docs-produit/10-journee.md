# Balise V2 · Journée de remise
Applicable en production. Contrôle BL-317.

remise.collect(book, plan, day) retourne un tuple de Ligne. Le jour d'exploitation day est une chaîne ASCII de forme stricte YYYY-MM-DD désignant une date civile valide. Toute autre valeur, type incorrect compris, lève ValueError. Les jours sont interprétés dans le fuseau IANA plan.zone_name.
La journée commence à 04:00 locales incluses et finit à 04:00 locales exclues le lendemain civil. Appliquer le calendrier local, même aux changements d’heure. Seul plan.account est concerné. Le journal est déjà facturé et peut être fourni dans un ordre quelconque. Ne pas le modifier.
