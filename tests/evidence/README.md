# Preuve du correctif (2026-12-11)

Suite Nimble complète sur cette branche : 147 s (contre gel éternel sur main),
134 tests [OK], 1 [FAILED] — le test de transport échoue explicitement
(~15 s, seen == @[] : le fetch n'a jamais contacté le serveur local) au lieu
de bloquer la suite. La cause racine transport_error pré-connexion reste la
question ouverte du diagnostic (docs/qa/suite_sdk_deadlock_20261211.md sur
qa/live-campagnes) : instrumentation web_transfer.nim à prévoir.

Journal complet : suite_sdk_avec_correctif_20261211.log.
