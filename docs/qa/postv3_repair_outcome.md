# Post-fusion — arrêt de réparation et départage A-main

Date : 2026-11-19. Base fusionnée `c59e0a1c11d9d7e5f597bde41c8200763fc98169`.
Branche de livraison : `postv3/repair-outcome` (PR #18).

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

## 2. A-main direct vs proxy — mécanisme d’arrêt

Preuves campagne initiale liées au paquet `c96da7ebc412a24bd2802373381fb26f00abe60d` :

| Essai | Transport | Verdict | Attesté |
|---|---|---|---|
| `R/A-main.stdout` | HTTPS direct | `rsPartial`, pas d’édition | Pas de wire |
| `R/A-main2.stdout` + `R/http.jsonl` | HTTPS via proxy localhost | edit+verify OK | 4 POST |

**Mécanisme établi** par capture HTTPS directe expurgée (paquets `93ca7f9…` /
`054659a…`, dossiers `R/amain-direct-capture-temp0-fail` et essais horodatés) :

- POST 2 : `finish_reason=length` sur un `workEdit` **incomplet** (JSON
  mal formé `"oldText="` puis remplissage jusqu’à `max_tokens`, reproduit à
  1024 et 4096). Le SDK refuse l’effet → `output_truncated` / `RepairStop
  kind=truncated` uniquement lorsque ce code est attesté.
- Augmenter le plafond ne guérit pas ce remplissage.

**Proxy facultatif** : un succès HTTPS direct sans température explicite
(`R/amain-direct-capture-unset-temp-pass/`, paquet `83dd603…`) atteint
`RepairStop kind=verified` avec vérificateur indépendant. Le proxy n’est donc
pas nécessaire au succès.

**Température** : présentée comme **hypothèse**. Les essais à `temperature=0`
et sans température portent des **révisions de paquet différentes** ; on ne
peut pas isoler causalement la température seule. `NIMAGENT_API_TEMPERATURE`
reste opt-in (aucune valeur implicite, notamment pas de défaut à 0).

## 3. Variante réservée A-r1

Chaîne SDK exécutée (`workRead` → `verify` fail → `workEdit` formule `//2` →
`verify` fail → rapport `rsCompleted`). Le modèle avait le source, l’échec du
vérificateur et la possibilité de rééditer dans le plafond POST. **Échec modèle**
conservé comme diagnostic ; pas de correctif SDK. Toute évaluation d’amélioration
utilise une **nouvelle variante indépendante**.

## 4. Verdict de réparation (ordre des effets)

`RepairStop` exige `rsCompleted`, une édition appliquée, puis le succès du
**commandId** de vérification configuré (`verify`) pour l’état après cette
édition. Une nouvelle édition invalide la vérification précédente. Autre
`workCommand` (ex. `lint`) ne certifie pas. Empreintes comparées quand les deux
côtés exposent le même objet (`revision`/`source_sha256`,
`postSourceFingerprint`).

| Séquence | `stopKind` |
|---|---|
| verify vert puis édition sans nouveau verify | `unverified_after_edit` |
| édition puis verify rouge | `verify_failed` |
| édition + autre commande verte sans verify | `unverified_after_edit` |
| édition + verify vert + `rsFailed`/`rsBlocked`/`rsSuspended` | `verify_acquired_run_incomplete` (preuve conservée, CLI ≠ 0) |
| édition puis verify vert + `rsCompleted` (empreintes OK) | `verified` (seul succès) |

`truncated` seulement si `code == output_truncated`. CLI succès = `repairSucceeded`
=`verified` uniquement.

## 5. Reproduction

```bash
# Répertoire unique (mktemp) ; refuse NIMAGENT_CAPTURE_OUT déjà existant.
# Clé : NIMAGENT_CAMPAIGN_API_KEY_FILE ou CAMPAIGN/.keys/openai_api_key uniquement
# (pas de recherche /opt/.keys). Destination forcée https://api.openai.com/v1.
# Enveloppe autorisée 3 EUR documentée ; le script n’impose pas de plafond monétaire.
# verdict.json / exit.txt / meta.json toujours écrits (crash ou RepairStop manquant).
bash scripts/qa/amain_direct_capture.sh
```

Exit non nul si binaire échoue, `RepairStop` ≠ `verified`, ou verify indépendant
refuse le worktree. Pas d’appel API requis pour les régressions déterministes.

Capture privée : JSONL en mode `0600`. Masquage (`examples/capture_scrub.nim`,
`scrubCaptureBody`) : lignes `Authorization` (casse indifférente, ligne entière)
et préfixes `sk-*` jusqu’au délimiteur ; la recherche reprend après chaque portion
traitée. Autres formes de secret non couvertes. Régression :
`tests/test_capture_scrub.nim` (données factices uniquement).

Cas historique label/URI V3-R1 : toujours **non rejoué**.
