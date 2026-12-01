# Audit fonctionnel du socle greffé — synthèse (v0.3.0)

| Champ | Valeur |
|---|---|
| SHA candidat / tagué | `2c8972af2daab88616e9e2a824a171e227248229` (`v0.3.0`) |
| Toolchain | Nim 2.4.0 / Nimble 0.26.2 |
| Mode | Offline / mock / fixtures uniquement — aucun LLM payant |
| Portée | Constats + reproductions ; **aucune correction** ; aucun merge |

## Verdicts par module

| Module | Verdict | Rapport |
|---|---|---|
| jobs | **conforme** | [audit_fonctionnel_jobs.md](audit_fonctionnel_jobs.md) |
| memory/write_gate + candidate | **conforme** | [audit_fonctionnel_memory.md](audit_fonctionnel_memory.md) |
| mission_trace | **conforme** | [audit_fonctionnel_mission_trace.md](audit_fonctionnel_mission_trace.md) |
| docworkers | **écart mineur** | [audit_fonctionnel_docworkers.md](audit_fonctionnel_docworkers.md) |
| optional_tools | **conforme** | [audit_fonctionnel_optional_tools.md](audit_fonctionnel_optional_tools.md) |
| adaptation/suitability | **conforme** (+ recommandation) | [audit_fonctionnel_adaptation.md](audit_fonctionnel_adaptation.md) |
| delegation/subagent | **conforme** | [audit_fonctionnel_delegation.md](audit_fonctionnel_delegation.md) |

## Synthèse publication

Aucun **écart bloquant** pour la publication `0.3.0` déjà taguée. Un **écart mineur** documenté sur `docworkers` : le plafond `maxOutBytes` n’est pas revalidé côté hôte à la réception d’un `result` (contrat « both sides »). Les workers hostiles de confiance restent hors sandbox OS (frontière de confiance du contrat, pas une promesse d’isolement FS).

Suitability : défaut permissif pour `requireToolCalling` si `toolCalling` non déclaré — comportement mesuré et documenté ; recommandation d’un mode strict optionnel fail-closed pour usages non supervisés **sans implémentation** dans cet audit.

## Commandes d’ancrage

```bash
git rev-parse HEAD
# 2c8972af2daab88616e9e2a824a171e227248229
nim --version   # Nim Compiler Version 2.4.0
export PATH="/opt/nim/bin:$HOME/.nimble/bin:$PATH"
```

Suites unitaires et recettes exécutées : voir chaque rapport module (commandes + sorties). Preuves locales non commitables sous `build/audit-fonctionnel/logs/` sur la machine d’audit.
