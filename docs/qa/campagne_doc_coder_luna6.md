# Campagne documentaire + codeur ambitieux — gpt-5.6-luna

**Date:** 2026-12-06  
**Modèle:** `gpt-5.6-luna` (`reasoning_effort=none` pour tools sur `/v1/chat/completions`)  
**Consigne documentaire à l’agent:** uniquement « Remplis le formulaire FORMULAIRE.md. » — **aucune** indication sur où chercher.  
**PR:** aucune.

## Sync / runtime

- Repo: `main` @ `1be127b` (campagne précédente)  
- Nim 2.4.2, tesseract 5.3.4 + pdftoppm installés pour OCR  
- Page « internet » locale: `http://127.0.0.1:8765/profil.html`

## Coût (conservateur)

Prix Luna non publié ici → hypothèse haute **2 / 8 USD pour 1M** tokens (prompt/completion), change 0,92.

| | Valeur |
|---|---|
| POSTs cette campagne (ledger) | 33 (dont retries documentaires) |
| Tokens prompt / completion | 96 529 / 5 275 |
| EUR estimé cette campagne | ≈ **0,26** |
| + campagne API précédente | ≈ 0,022 |
| **Total estimé** | ≈ **0,28 EUR** ≪ 5 EUR |

Détail: `docs/qa/campagne_doc_coder_luna6/ledger/totals_agg.json`.

## 1. Documentaire — formulaire autonome

### Placement des faits (hôte seulement — pas dans le prompt)

| Champ | Source |
|---|---|
| Raison sociale | `docs/archive/notes_projet.md` |
| Courriel | `inbox/re_suite.txt` |
| Identifiant | OCR `scans/badge.png` / `badge.pdf` |
| Année, motto, ville | page HTTP `profil.html` (+ bookmark `.cache/tabs.txt`) |

### Équipement agent

`documentalist` + `/plan` + `/goal`, `maxSteps=0`, tools: project read/search/edit, `webSearch`, `webAcquire`, `httpFetch` (réseau privé), `ocrRead`.

### Résultat

| Métrique | Valeur |
|---|---|
| Statut | **pass** (6/6 ground-truth) |
| Attainment | `final_answer_received` |
| Formulaire | toutes les cases remplies correctement |

Formulaire rempli: `docs/qa/campagne_doc_coder_luna6/artifacts/FORMULAIRE_filled.md`

**Observations:** l’agent a listé le workspace, lu inbox/docs/web, tenté OCR, édité le formulaire. Premier essai Luna sans `reasoning_effort=none` → HTTP 400. OCR a d’abord échoué sur chemins relatifs (corrigé: résolution sous workspace) ; rerun → **CHE-482.917.305** via OCR. Traces: `traces/01_documentary_form/`.

## 2. Codeur ambitieux — Snake multi-fichiers

### Consigne (objectif large, peu de guidage)

Livre un Snake Nim jouable: plusieurs sources, dépendance nimble, scores persistés, README, build ; autonomie `/plan` puis `/goal` (+ second goal `/auto` same session).

### Résultat

| Métrique | Valeur |
|---|---|
| Statut | **pass** |
| Session | une seule (`sess_…`) pour 2 goals |
| Fichiers `.nim` | **5** (`main`, `game`, `render`, `scores`, `types`) |
| `snake.nimble` | oui (`requires "nim >= 2.0.0"`) |
| Persistance scores | `scores.json` (fichier structuré ; pas SQLite cette fois) |
| README | build `nimble build` / `nimble run` |

Artefacts: `docs/qa/campagne_doc_coder_luna6/artifacts/coder_workspace/`.

## Autonomie

- Pas de relance d’agent à chaque tour : advances `/goal` et bascule `/plan`→`/auto` sur la **même** session.  
- Documentaire: zéro hint de localisation dans le prompt.  
- Codeur: objectif produit, organisation laissée au modèle.

## Limites

- « Internet » = HTTP loopback campagne (egress réel, index local) plutôt que SearXNG public.  
- Scoring Snake = JSON, pas SQLite malgré la latitude de la consigne.  
- Coût Luna = estimation conservative, pas facture fournisseur.

## Statut

**CAMPAIGN_COMPLETE_WITHIN_ENVELOPE** — documentaire 6/6 ; codeur multi-fichiers + nimble ; traces prompts/réponses conservées.
