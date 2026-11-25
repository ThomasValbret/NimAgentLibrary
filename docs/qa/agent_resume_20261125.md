# Clôture du lot usage Gemini — 25 novembre 2026

## Lot intégré

| Élément | Valeur |
| --- | --- |
| PR | [#36](https://github.com/ThomasValbret/NimAgentLibrary/pull/36) — fusionnée |
| Commit de fusion | `b88528e5acdd0e8482f03666902017c69b7939f0` |
| Source fonctionnelle qualifiée | `f9d1a2726e28c2604976abc4d580d5fc4ae88050` |
| Reçu de qualification | `52708221f542de5e9d0749c5ba26532387f5aa45` → `docs/qa/gemini-usage-ci.json` |
| Passation puis clôture documentaire | `4a7eb6f` puis mise à jour sur `main` après fusion |
| Tête examinée avant fusion | `4a7eb6f2de48ac0012d040762de583ba7273c803` |
| Delta depuis le candidat qualifié | uniquement `docs/qa/gemini-usage-ci.json` et `docs/qa/agent_resume_20261125.md` |

Le correctif usage (`hasCounter` / `counterPresence`, parseur Gemini, export) est ancêtre de `main@b88528e`. L’arbre `src/`, `tests/` et `scripts/qa/provider_turns.py` de `main` est identique à `f9d1a27`.

## Contrôles GitHub

### Avant fusion (tête `4a7eb6f`)

- Run : https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/45645721105
- Job : https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/45645721105/job/139316083446 (`test (2.4.0)`)
- Conclusion affichée : `failure`
- `runner_id=0`, `runner_name` vide, `steps=[]`
- Durée ≈ 2 s ; journaux absents (`BlobNotFound`)
- Annotations inaccessibles (PAT sans `checks:read`)

Diagnostic : échec **avant démarrage du runner** GitHub-hosted (`ubuntu-latest`). Aucune compilation ni aucun test n’a été exécuté. Le même schéma apparaît sur `f9d1a27` et `5270822`.

### Après fusion (`b88528e`)

- Run : https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/45647425410
- Job : `test (2.4.0)`, `runner_id=0`, `steps=[]`, durée ≈ 2 s, conclusion `failure`

Même cause d’infrastructure. Ce n’est **pas** un contrôle réussi, et ce n’est **pas** un défaut de compilation ou de test du lot.

## Qualifications locales retenues

| Contrôle | Portée | Résultat |
| --- | --- | --- |
| `docs/qa/gemini-usage-ci.json` | CI Docker hors réseau Nim 2.4.0 sur `f9d1a27` | 887 réussis, 0 échec (MCP optionnel ignoré) |
| Reprise VPS 25 nov. | `test_usage_costs` + `provider_turns.py` sur `5270822` | 128/0 et 5/0, dont `test_gemini_usage` |

Les essais HTTP locaux portent sur des réponses déterministes d’un serveur de fixture. Ils ne constituent pas un essai auprès du service Gemini réel. Aucun appel fournisseur payant.

## État opérationnel VPS

| Élément | Valeur |
| --- | --- |
| Chemin à ouvrir | `/opt/NimAgentLibrary` |
| Branche | `main` |
| SHA | `b88528e5acdd0e8482f03666902017c69b7939f0` (= `origin/main`) |
| Modifications locales conservées | `AGENTS.md` (modifié), `AGENTS.md.bak` (non suivi) |
| Worktree du lot | `/tmp/nimagent-usage-fidelity` (conservé, non nettoyé) |
| Sauvegarde privée | `/opt/NimAgentLibrary-archives/private-resume-20261125T152722Z` |

Mise à jour : avance rapide `c59e0a1` → `b88528e` sans reset ni clean. Les instructions locales n’ont pas été poussées.

## Non vérifié

- Exécution réelle des jobs GitHub Actions (aucun runner attribué).
- Appel au service Gemini réel.
- Rejeu de la suite Docker complète de 887 contrôles après les seuls ajouts documentaires.

## Lot

Ce lot usage Gemini est clos. Aucun nouveau chantier d’unification n’est ouvert ici.
