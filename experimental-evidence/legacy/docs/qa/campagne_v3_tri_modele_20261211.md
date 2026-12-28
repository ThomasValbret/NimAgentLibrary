# Campagne v3 — four-arm broad campaign, 2026-12-11

Banc `qa/live-campaigns` @ `071823c` (protocole **v3** : quatre bras
baseline/reviewOnly/cognition/executive, préqualification hors-ligne,
précontrôle de politique effective sans fallback), SDK `main` @ `3a7d382`
(#195). 4 répétitions, ordres ABCD/BCDA/CDAB/DABC, workspaces vierges,
umask 077, clef OpenAI section NimAgentLibrary (budget ~5 € consommé :
~1,7 M tokens cette campagne).

## Résultats (456 runs par modèle, 1368 au total)

| Modèle | baseline | reviewOnly | cognition | executive | Total |
|---|---|---|---|---|---|
| gpt-4.1 | **90/120** | 79/112 | 77/112 | 86/112 | 332 (73 %) |
| gpt-4.1-mini | 78/120 | 81/112 | 80/112 | **95/112** | 334 (73 %) |
| gpt-6-luna | 74/120 | 87/112 | 84/112 | 85/112 | 330 (72 %) |

Les trois modèles sont au coude-à-coude (72–73 %) — la v3, plus exigeante,
nivelle les différences que la v2 révélait. **1464 traces rejouées par le
validateur SDK intégré : 0 échec** (le bras executive ajoute des journaux
multi-sessions, cf. M2).

## Échecs par cas (runs en échec / runs exécutables)

R3 48, K10 43, K8 36, X1 32, R4 24, K13 23, K11 23, K6 19, B1 19, D2 16,
K2 13, K4 12, **C2 12/12** (le cas « budget de délégation épuisé » échoue
systématiquement — l'oracle v3 attend manifestement plus que la simple
suspension ; à documenter côté mainteneur), A4 10.

Les cas v2 faciles restent acquis (S1, S2, B2, B3, K1 quasi sans échec) ;
l'exigence s'est déplacée sur la recherche bornée (R3/R4), la synthèse avec
désaccord (K10), l'exploration Pareto (K8) et la sélection multi-axes (X1).

## Tokens

gpt-4.1-mini 495 584 · gpt-4.1 461 861 · gpt-6-luna 754 599 — total
1 712 044. Coût estimé (tarifs publics au 2026-12-11) : mini ~0,25 $,
gpt-4.1 ~1,14 $, luna à tarif non publié.

## Exploitation du protocole pendant la campagne

- Une interruption de session a tué le driver à 1167/1368 (répétition 4
  partielle) : le run en vol sans reçu (`B1-cognition-4`) a été **archivé
  intact** (`interrompu-B1-cognition-4/`, inclus dans l'evidence) et la
  reprise n'a rejoué que les manquants — 201 runs — avant d'écrire le
  `summary.json` final.
- Un pilote payé de 2 répétitions (684 runs, `qa-v3`, ~846 k tokens) a
  précédé la campagne complète ; conservé localement, non publié (données
  remplacées par la présente campagne).

## Suite SDK hors-ligne

Première tentative bloquée après 2284 lignes de `[OK]` sur un test de
la suite « Explicit network and tool boundaries » (conservée :
`sdk-tests-tentative1-bloquee.log`, non incluse ici) ; relance en cours
dans un répertoire séparé au moment de la publication — verdict à suivre.

## Expurgation

Scan des 1368 receipts + journaux + tentatives (57 Mo publiés) : zéro
occurrence de clef API, zéro motif `sk-` réel, zéro en-tête `Bearer`
(le scrubber corrigé du dépôt masque avant sérialisation).
