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

`RepairStop` lie la réussite du verify approuvé à l’état qui suit la **dernière
édition appliquée**. Une nouvelle édition invalide la vérification précédente.
Révisions `workEdit.revision` / `source_sha256` du verify utilisées quand
présentes.

| Séquence | `stopKind` |
|---|---|
| verify vert puis édition sans nouveau verify | `unverified_after_edit` |
| édition puis verify rouge | `verify_failed` |
| édition puis verify vert (révision concordante) | `verified` (seul cas succès) |

`truncated` n’est affiché que si `code == output_truncated`. Un `rsPartial` sans
ce code reste `partial_unattested`. Le binaire de réparation quitte non nul si
le final n’est pas `verified` (`rsCompleted` seul ne suffit pas).

## 5. Reproduction

```bash
# Chaque lancement → R/amain-direct-capture-<UTC>/ ; les essais antérieurs sont conservés.
# Clé : CAMPAIGN/.keys/openai_api_key (mode 600). Capture privée 0600, hors dépôt.
# Scrub : lignes Authorization et préfixes sk-* seulement — d’autres secrets peuvent rester.
bash scripts/qa/amain_direct_capture.sh
```

Exit non nul si le binaire échoue, si `RepairStop` ≠ `verified`, ou si le
vérificateur indépendant refuse le worktree après coup.

Cas historique label/URI V3-R1 : toujours **non rejoué**.
