# Campagne v2 rejouée avec capture — 2026-12-09 (banc b1632b1)

Rejeu complet du protocole v2 (279 runs : 3 modèles × 3 répétitions × bras
baseline/reviewOnly/cognition, ordres ABC/BCA/CAB) à la révision de harnais
`b1632b1` qui active la **capture officielle** : `recordProviderAttempts`,
export par run de `journal.jsonl` (journal d'événements complet) et
`provider-attempts.json` (tentatives fournisseur sans corps — par design du
SDK, les payloads HTTP ne sont jamais journalisés). SDK testé `main` @
`ae914bb`.

## Verdicts et stabilité vs première exécution v2

| Modèle | Capture (b1632b1) | v2 initial (90367a1) | Écart |
|---|---|---|---|
| gpt-4.1 | **84 PASS / 9 FAIL (90 %)** | 83 / 7 / 3 NQ (89 %) | stable ; les 3 abstentions A2 non reproduites (A2 9/9) |
| gpt-4.1-mini | 67 PASS / 26 FAIL (72 %) | 71 / 22 (76 %) | stable ; K1 cognitif 0/6, S1 cognition 0/3 identiques |
| gpt-6-luna | 69 PASS / 24 FAIL (74 %) | 67 / 26 (72 %) | stable ; S1/S2 bras cognitifs 0/6 identiques, K1 cognition 2/3 |

Aucune inversion de classement (4.1 > mini/luna), mêmes profils d'échec par
case. B1 gpt-4.1 : 0/9 cette fois (balises `<task_decision>` sur les trois
bras, contre 2/3 en cognition au run initial) — variation de format du modèle.

## Capture produite

- 279 `journal.jsonl` — séquence d'événements complète par run (runs, actions
  d'outils avec arguments, builds de contexte, décisions cognitives
  jekContextBuilt, tentatives fournisseur)
- 279 `provider-attempts.json` — par tentative : réservation, retry, code
  HTTP, usage, aboutissement (sans corps)

## Rejeu des traces (coût nul, validateur SDK `mission_trace`)

`tests/campaigns/validate_traces.nim` (ajouté au banc) rejoue chaque journal
hors-ligne via `validateJournalEvents` — zéro appel API :

- **277/279 `trdValid`**
- 1 `trdUnsafe` — **faux positif** : `validateJournalEventNode` flagge
  `"sk-" in blob`, qui matche le marqueur `sk-<redacted>` du scrubber lui-même
- 1 fichier **imparsable** — corruption JSON par le scrubber (voir constats)

## Constats scrubber (à corriger dans une PR séparée — code d'exemple)

La campagne a capturé deux défauts réels du scrubber de production
(`examples/capture_scrub.nim`) sur du contenu réel :

1. **Masquage `sk-*` sans frontière de mot.** Le vocabulaire du modèle luna
   contient « task-decision », « task-specific », « task-specification » : le
   sous-chaîne `sk-` est masqué au milieu du mot → `task-<redacted>` dans les
   journaux (4 événements du run luna S2-cognition-1).
2. **Masquage avalant l'échappement d'un guillemet.** Sur du JSON sérialisé,
   le span `sk-…` consomme le `\` qui précède `\"` et s'arrête au `"` :
   `task-specification\",\"expected\"` devient `task-<redacted>",\"expected\"`
   — guillemet nu dans une chaîne → **l'événement 23 du journal luna
   S2-reviewOnly-1 est imparsable**. Le scrubber a été conçu pour des corps
   de capture bruts, pas pour du JSON déjà échappé.
3. **Auto-flag du validateur.** `validateJournalEventNode` teste
   `"sk-" in blob` sans exempter le marqueur `sk-<redacted>` qu'il est censé
   valider.

Correctifs suggérés : (1) ne masquer `sk-` qu'en début de mot (précédé d'un
non-alphanumérique) ; (2) arrêter le span sur `\` ; (3) exempter
`sk-<redacted>` dans le validateur. Les deux fichiers affectés sont conservés
tels quels dans l'evidence : ils constituent la reproduction du bug.

## Expurgation

Scan des 279 receipts + 279 journaux + 279 tentatives (13 Mo) : zéro
occurrence des clefs API, zéro motif `sk-` réel (les seules occurrences sont
les marqueurs du scrubber), zéro en-tête `Bearer`.
