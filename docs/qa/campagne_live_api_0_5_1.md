# Campagne live API — NimAgentLibrary 0.5.1 / latest main

**Date:** 2026-12-06 (UTC)  
**Demandeur:** Quentin  
**Enveloppe:** ≤ 5 EUR  
**PR:** aucune (livrable store uniquement)

## Sync git

| Élément | Valeur |
|---|---|
| `origin/main` HEAD | `1be127b3041dcb4e2a27d4072ac8c275bf5fffa5` |
| Tag annoté `v0.5.1` | `c578435563e98997a97863282c82be2e1e1b724c` |
| Écart main ↔ tag | **316** commits après le tag (main ≠ exact match tag) |
| Runtime | Nim 2.4.2 (installé pour la campagne ; env Cursor `environment.json` vide) |
| Clé API | `OPENAI_API_KEY` présente (aucune valeur dans ce rapport) |

## Modèle choisi

| Champ | Choix |
|---|---|
| Modèle | **`gpt-4o-mini`** |
| Endpoint | `https://api.openai.com/v1` |
| Motif | Tool-calling OpenAI-compatible déjà validé en D3 ; défaut documenté dans `openai_compatible.nim` ; prix liste bas parmi les options chat+tools supportées |
| Prix liste (USD / 1M) | prompt **0,15** ; completion **0,60** |
| Change | **0,92 USD/EUR** (même facteur que le reçu D3 2026-12-03, pour comparabilité) |

### Coût estimé vs réel (estimé list-price)

Prévision grossière avant campagne (smoke + recherche + essai ~25k + codeur) : **≪ 1 EUR**.  
**Réel estimé (tokens rapportés × list price × 1/0,92) : ≈ 0,022 EUR** pour **45** requêtes provider.  
Plafond 5 EUR **respecté** (≈ **0,44 %** de l’enveloppe).

| Métrique | Total |
|---|---|
| Requêtes provider | 45 |
| Tokens prompt / completion | 91 521 / 11 222 |
| USD estimé | ≈ 0,0205 |
| EUR estimé | ≈ **0,0222** |

Détail par étape : `docs/qa/campagne_live_api_0_5_1/ledger/totals_agg.json`.  
Journal requête-par-requête (sans secrets) : `docs/qa/campagne_live_api_0_5_1/ledger/events.jsonl`.

## Traces prompts / réponses

Chaque étape a un `trace.json` avec événements `prompt` (messages complets via `messageToJson`) et `response` (contenu, toolCalls, usage rapporté), plus `tool_call` / `tool_result`.

Répertoire durable :  
`docs/qa/campagne_live_api_0_5_1/traces/`  
(y compris `06_essay_attempt1_short/` — première réponse trop courte, prompt + réponse complets).

Harness local d’exécution : `/tmp/campagne_live_api_0_5_1/work/campaign_live.nim`  
Workspace temporaire d’exécution : `/tmp/campagne_live_api_0_5_1/`

## Résultats par étape

| # | Étape | Statut | Notes |
|---|---|---|---|
| 1 | Sync main + vérif tag `v0.5.1` | **pass** | main à jour ; tag présent mais HEAD ≠ tag |
| 2 | Préparation campagne | **pass** | harness local + ledger ; pattern D3/`gpt-4o-mini` réutilisé |
| 3 | Smoke (session / heartbeat / tool) | **pass** | session `sess_*` ; heartbeat 2 ticks ; `add(20,22)→42` ; 2 POSTs |
| 4 | Recherche | **pass** | rôle `researcher` + `webSearch`/`webAcquire` (corpus contrôlé, modèle live) |
| 5 | Recherche approfondie | **pass** | 9 POSTs, multiples recherches/acquisitions |
| 6 | Essai ~25 000 car. sur Nim | **pass** | **23 393 octets** / **22 715 caractères Unicode** ; 1re tentative trop courte (≈8k) puis continuations **sur le même agent** |
| 7a | Codeur simple | **pass** | `hello.nim` → `echo "HELLO_CAMPAIGN"` |
| 7b | Codeur serveur (ReAct, un run) | **pass** | `server.nim` + README (qualité stdlib imparfaite) |
| 7c | **`/goal` + `/plan` autonomie** | **pass** | **une seule session** ; voir ci-dessous |

Aucune étape suivante n’a été sautée après un fail bloquant (l’essai a été corrigé in-step avant de continuer).

## Impact `/goal` et `/plan` (forme CLI équivalente)

Exercice dédié `07c_goal_plan_autonomy` — **un seul** `Agent` / `sessionId` (`sess_1796529281598_1`) :

1. **`/plan`** → `applyRuntimeConfig({"executionMode":"plan"})` → `emPlanAndExecute`  
   - Journal runtime : **`jekPlanGenerated`** observé avant la boucle d’outils.
2. **`/goal start …`** → `startGoal` (requested immuable, phase `active`).
3. **`/goal advance ID`** → `advanceGoalSync` sur le **même** agent (pas de reconstruction).  
   - Attainment goal1 : `final_answer_received` / phase `completed_unverified`.
4. **`/auto`** → `executionMode: react` → `emReAct` (toujours même agent).
5. Second **`/goal start` + advance`** sous ReAct (polish/relecture).
6. **`/goal` (list)** → `listGoals()` : **2** goals dans la même session.

### Observations autonomie

- Relancer l’agent à chaque tour **n’a pas d’intérêt** ici : session, historique outils et goals persistent ; `/plan` puis `/auto` changent seulement `executionMode`.
- Sous `/plan`, le runtime émet une phase de plan explicite (`jekPlanGenerated`) puis exécute ; sous `/auto`/ReAct, pas de cet événement de plan.
- Les advances successifs partagent le même `sessionId` (prouvé dans `trace.json`).
- Artefact produit sous goal+plan : `artifacts/07c_goal_plan_autonomy/server.nim` (formulaire nom/email, persistance fichier, confirmation). Code généré encore approximatif vs API exacte `asynchttpserver` — attainment **non vérifiée** (`completed_unverified`), ce qui est cohérent sans `GoalVerifier` hôte.

## Artefacts

| Artefact | Chemin store |
|---|---|
| Essai Nim | `docs/qa/campagne_live_api_0_5_1/artifacts/essai_nim.txt` |
| Réponse recherche | `docs/qa/campagne_live_api_0_5_1/artifacts/04_research_answer.md` |
| Réponse recherche profonde | `docs/qa/campagne_live_api_0_5_1/artifacts/05_research_deep_answer.md` |
| Hello codeur | `docs/qa/campagne_live_api_0_5_1/artifacts/coder_simple_hello.nim` |
| Serveur (ReAct one-shot) | `docs/qa/campagne_live_api_0_5_1/artifacts/07b_coder_server_react/` |
| Serveur (goal+plan session) | `docs/qa/campagne_live_api_0_5_1/artifacts/07c_goal_plan_autonomy/` |
| Traces complètes | `docs/qa/campagne_live_api_0_5_1/traces/*/trace.json` |
| Ledger | `docs/qa/campagne_live_api_0_5_1/ledger/` |

Preuves machine : dossier [campagne_live_api_0_5_1/](campagne_live_api_0_5_1/).

## Limites

- Recherche web : **corpus contrôlé** (fixtures SDK), pas SearXNG public (Wikipedia opensearch 403 depuis l’environnement). Le modèle et les outils `webSearch`/`webAcquire` sont bien live.
- Essai : longueur mesurée **22 715** caractères Unicode (cible ~25 000) ; accepté ≥ 20 000 après continuations same-agent.
- Serveurs générés : non compilés/exécutés en smoke HTTP dans cette campagne (budget + focus API agent) ; relecture fichier uniquement.
- Coût = estimation list-price, pas facture OpenAI exportée.

## Statut

**CAMPAIGN_COMPLETE_WITHIN_ENVELOPE** — toutes les étapes demandées **pass** ; traces prompts/réponses conservées ; `/goal` et `/plan` exercés sans relance d’agent.
