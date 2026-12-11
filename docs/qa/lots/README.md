# Lots d'evidence — ordre temporel croissant

Chaque lot est un commit distinct poussé séparément. Les sorties complètes
(prompts, inférences, traces) de chaque campagne vivent dans les répertoires
ci-dessous ; les ensembles déjà publiés avant l'introduction des lots sont
rappelés pour la continuité temporelle.

| Lot | Date | Contenu | Emplacement |
|---|---|---|---|
| — | 2026-12-09 | Pilote live initial (10/10) — rapport seul ; sorties brutes supprimées hors de cette session (fichiers locaux perdus) | [rapport](../live_model_agents_pilot.fr.md) (branche docs) |
| — | 2026-12-09 | Campagnes v1 (171 runs) et v2 (279 runs) — sorties complètes | [campagne_tri_modele_20261209/](../campagne_tri_modele_20261209/) · [campagne_v2_tri_modele_20261209/](../campagne_v2_tri_modele_20261209/) |
| — | 2026-12-09 | Rejeu v2 avec capture — journaux complets + revalidation hors-ligne (277/279) | [campagne_v2_capture_20261209/](../campagne_v2_capture_20261209/) |
| 1 | 2026-12-11 | Suite SDK hors-ligne, tentative 1 — bloquée après 2284 lignes de `[OK]` (journal complet conservé) | [lot1_suite_sdk_tentative1_bloquee.log](lot1_suite_sdk_tentative1_bloquee.log) |
| 2 | 2026-12-11 | Campagne v3 préliminaire (2 répétitions) — gpt-4.1-mini, 228 runs, prompts/inférences/traces | [lot2_v3_preliminaire/](lot2_v3_preliminaire/) |
| 3 | 2026-12-11 | Campagne v3 préliminaire — gpt-4.1, 228 runs | [lot3_v3_preliminaire/](lot3_v3_preliminaire/) |
| 4 | 2026-12-11 | Campagne v3 préliminaire — gpt-6-luna, 228 runs + plan.json/précontrôle/summary.json (fin de campagne) | [lot4_v3_preliminaire/](lot4_v3_preliminaire/) |
| — | 2026-12-11 | Campagne v3 complète (4 répétitions, 1368 runs, 1464 traces revalidées) — inclut l'archive du run interrompu | [campagne_v3_tri_modele_20261211/](../campagne_v3_tri_modele_20261211/) |
| 5 | 2026-12-11 | Suite SDK hors-ligne, tentative 2 — journal en cours (snapshot au moment du lot ; mise à jour à la clôture) | [lot5_suite_sdk_tentative2_en_cours.log](lot5_suite_sdk_tentative2_en_cours.log) |
| 6 | 2026-12-11 | Correctif du deadlock — premier jet, erreur de compilation (`fail` async masquant la forme unittest, ligne 2189) ; sortie complète conservée | [lot6_correctif_premier_jet_erreur_compilation.log](lot6_correctif_premier_jet_erreur_compilation.log) |
| — | 2026-12-11 | Suite SDK corrigée : 147 s, 134 [OK], 1 [FAILED] attendu (gel éliminé) | [tests/evidence/…](../../tests/evidence/) sur la branche `fix/test-transport-deadlock` |
