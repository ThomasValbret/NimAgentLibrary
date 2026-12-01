# Receipt — Lot L1: Apache License 2.0

Date: 2026-12-01  
Base figée: `f980ca260f15acb366446fc750511e414790bf87`  
Décision: passage officiel du SDK sous Apache License 2.0 (levée de la notice
propriétaire intermédiaire; les révisions antérieures Apache-2.0 restent
rétrocompatibles). Aucun gel de version et aucun tag dans ce lot.

## Fichiers touchés

| Fichier | Action |
|---|---|
| `LICENSE` | Texte intégral Apache-2.0, précédé de `Copyright 2026 Quentin Valbret` |
| `NOTICE` | Créé (projet, copyright, absence de deps Nimble tierces; libcurl/OpenSSL système) |
| `nimagent.nimble` | `license = "Apache-2.0"` |
| `README.md` | Section Licence courte; discipline d'install par SHA conservée |
| `docs/legal/private_sdk_licensing_review.md` | En-tête « Statut: clos… »; document conservé |
| `PUBLISH_CHECKLIST.md` | Items licence/publication alignés Apache-2.0 |
| `CHANGELOG.md` | Section **Legal** sous Unreleased (sans bump de version) |
| `scripts/qa/check_apache_license.py` | Gate CI hors ligne |
| `scripts/qa/push_checks.py` | Exécute la gate à chaque push-check |
| `scripts/qa/integration_ci.sh` | Remplace le gel Proprietary / diff LICENSE figé |
| `docs/qa/consigne_lots_0_3_1_ordonnanceur.md` | Consigne consignante (commit préalable) |
| `docs/qa/licensing_apache.md` | Ce reçu |

Façade `import nimagent`: inchangée. Aucune dépendance Nimble ajoutée. Aucune
requête modèle payante.

## Critères d'acceptation

- [x] `LICENSE` (après ligne Copyright optionnelle) commence par `Apache License`
      et contient `Version 2.0, January 2004`
- [x] `nimagent.nimble` déclare `license = "Apache-2.0"`
- [x] `NOTICE` présent
- [x] Chaînes `NOT AN OPEN-SOURCE RELEASE`, `PRIVATE / PROPRIETARY`,
      `no general public license` absentes de LICENSE, README, nimble, docs/legal
- [x] Gate `python3 scripts/qa/check_apache_license.py` intégrée à push_checks
      et integration_ci

## Qualification (hors ligne)

| Niveau | Résultat |
|---|---|
| Compilation SDK | Non requise pour ce lot métadonnées/docs; façade non modifiée |
| Test de comportement simulé | Gate Python `check_apache_license.py` (PASS local) |
| Campagne réelle | Non applicable (pas d'inférence, pas d'enveloppe) |

## Limites

- SHA de fusion L1 sur `main`: `59fab3d6391491667c57acc6ac42d7260a4dae78`
  (renseigné dans `docs/legal/private_sdk_licensing_review.md`).
- Aucun tag de release dans ce lot.
- L'historique Git conserve la notice propriétaire intermédiaire; ce n'est plus
  le texte courant de `LICENSE`.
