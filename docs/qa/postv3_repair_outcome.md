# Post-fusion — arrêt de réparation et départage A-main

Date : 2026-11-19. Base fusionnée `c59e0a1c11d9d7e5f597bde41c8200763fc98169`.
Branche de livraison : `postv3/repair-outcome`.

## 1. Validation locale du commit de fusion (distincte de GitHub)

Checkout isolé `/tmp/nimagent-postv3-20261119/V` @ `c59e0a1…`, Nim **2.4.0**
(`/root/.choosenim/toolchains/nim-2.4.0`). Host Nim system = 1.6.14 (écart
d’environnement). Preuves :
`/opt/NimAgentLibrary-qualification/20261119-postv3-api/R/local_ci_c59e0a1/`.

Commandes du workflow CI exécutables hors Actions :

| Étape CI | Local | Note |
|---|---|---|
| apt libssl-dev | déjà présent | |
| setup-nim-action | PATH Nim 2.4.0 | GH_ONLY |
| setup-node + npm ci MCP | Node v24 ; préfixe `/tmp/nimagent-mcp-independent-c59` | |
| `nimble test` | journal `nimble_test.log` | |
| `nimble sdk_*` / wave1 / wave2 / wave3 / examples | enchaînés après `nimble test` | |
| checkout action | n/a | GH_ONLY |

CI distante run [44496251308](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44496251308) :
`runner_id: 0`, 0 steps, 0 ms — **blocage distant inchangé**. Résultat local ≠ statut GitHub.

## 2. A-main direct vs proxy — première divergence

Preuves liées au paquet `c96da7ebc412a24bd2802373381fb26f00abe60d` :

| Essai | Transport | Verdict | Attesté |
|---|---|---|---|
| `R/A-main.stdout` | HTTPS direct `api.openai.com` | `rsPartial`, 1× `workRead`, pas d’édition | Pas de wire |
| `R/A-main2.stdout` + `R/http.jsonl` | même API via proxy localhost | `rsCompleted`, edit+verify | 4 POST, `finish_reason` tool_calls puis stop |

`rsPartial` dans le SDK = `finish_reason=length` (`RunCodeOutputTruncated`). Après
un tour outil réussi, le tour suivant a donc été classé **troncature** ; les
effets d’outil de ce tour ne sont pas appliqués (garde dans `execution.nim`).

**Proxy** : reverse HTTP qui renvoie le corps tel quel vers `api.openai.com`
(Authorization si absent). Il ne réécrit pas messages, outils ni `max_tokens`.
Un succès via proxy **ne prouve pas** que le proxy cause la différence.

**Cause établie (HTTPS direct + capture expurgée)** sous `R/amain-direct-capture/`
(paquets `93ca7f9…` puis `054659a…`) :

- POST 1 : `finish_reason=tool_calls`, `workRead` (26 completion tokens).
- POST 2 : `finish_reason=length`, `tool_calls=[workEdit]`, completion_tokens
  **égal à `max_tokens`** (reproduit à 1024 et à 4096). Arguments : JSON
  mal formé (`"oldText="` au lieu de `"oldText":"..."`) puis remplissage
  d’espaces/newlines jusqu’au plafond. Le SDK refuse l’effet → `rsPartial` /
  `output_truncated` / `RepairStop kind=truncated`.
- Constat avec `temperature=0.0` explicite. Le succès proxy antérieur (96 tokens
  sur `workEdit`, paquet `c96da7e…`) avait la température **non figée** : autre
  trajectoire modèle, pas un effet du proxy sur les messages.

Correctifs parcours : `RepairStop` + capture `NIMAGENT_CAPTURE_EXCHANGES` ;
`NIMAGENT_API_MAX_TOKENS` défaut 4096 (ne guérit pas le runaway à temp 0) ;
`NIMAGENT_API_TEMPERATURE` opt-in seulement (pas de 0 implicite).

**HTTPS direct, température absente** (paquet `83dd603…`, même script) :
`RepairStop kind=verified`, edit+verify indépendant OK, 4 POST, ≈ 0,001 EUR.
Preuve : `R/amain-direct-capture-unset-temp-pass/`. Le proxy n’est donc pas
nécessaire au succès ; la divergence initiale est expliquée par la trajectoire
modèle (temp 0 → JSON `workEdit` invalide / length).

## 3. Variante réservée A-r1

Chaîne SDK exécutée (`workRead` → `verify` fail → `workEdit` formule `//2` →
`verify` fail → rapport `rsCompleted`). Le modèle avait le source, l’échec du
vérificateur et la possibilité de rééditer dans le plafond POST. **Échec modèle**
conservé comme diagnostic ; pas de correctif SDK. Toute évaluation d’amélioration
utilise une **nouvelle variante indépendante**.

## 4. Améliorations livrées (sans changer l’API publique simple)

- `examples/repair_stop_report.nim` + impression sur `example_usage_repair` :
  `stopKind`, `code`, message, dernier outil, edit/verify observés.
- Capture opt-in `NIMAGENT_CAPTURE_EXCHANGES=<jsonl>` via
  `setProviderExchangeCapture` existant, corps scrubbés (`Authorization`, `sk-*`).
- `NIMAGENT_API_TEMPERATURE` (défaut **0**) sur `requireApiJourneyProvider`.
- Tests déterministes `tests/test_repair_stop_report.nim`.

## 5. Essai de départage (HTTPS direct + capture)

Commande (enveloppe Quentin encore valide ; pas OpenRouter) :

```bash
# Voir scripts/qa/amain_direct_capture.sh — paquet installé identifié, temperature=0,
# NIMAGENT_CAPTURE_EXCHANGES vers R/amain-direct-capture.jsonl
```

Cas historique label/URI V3-R1 : toujours **non rejoué**.
