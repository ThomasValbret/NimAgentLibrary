# Corpus de qualification — données et configurations

Archive dédiée, sans interprétation, classement, attribution causale ni correction des verdicts. Les preuves historiques sont conservées à l'identique. Aucun essai n'est relancé.

## Sources figées

| Source | Révision | Emplacement |
|---|---|---|
| NimAgentLibrary main | `d8f24bae76749d8acb6103e6c86337c23f927aee` | `docs/qa/`, `docs/archive/`, `tests/campaigns/`, `scripts/qa/` dans cette branche |
| NimAgentLibrary qa/live-campaigns | `6b36b3e86d09b2011dbe2c81043484321ed6217b` | [legacy/](legacy/) : arbres Git originaux, sans modification des fichiers |
| Omnitest results | `7d8cb1ea72ff444056ddc45e17c0640b06ed94b0` | [source figée](https://github.com/ThomasValbret/Omnitest/tree/7d8cb1ea72ff444056ddc45e17c0640b06ed94b0/runs) ; import inter-dépôts à compléter |

Le dépôt de destination étant public, seuls les éléments déjà publiés dans Git sont éligibles. Les sauvegardes privées, secrets et données locales non publiées sont exclus. Les nombres de fichiers ne sont pas des nombres d'essais. Les répétitions, échecs, arrêts, cas indéterminés et preuves absentes restent distincts.

## Harnais

[Protocole historique v3](legacy/docs/qa/campaigns/README.md) et [sources historiques des consommateurs](legacy/tests/campaigns/) ; [sources courantes](../tests/campaigns/) et [contrat des graphes de structure](../docs/qa/harness_structure.md). Les configurations prévues et observées sont distinguées. Les éléments manquants ne sont pas déduits d'un nom de profil.

## État de cette livraison

Les archives NimAgent de la branche historique sont intégrées par réutilisation des arbres Git originaux. Les résultats Omnitest sont encore référencés, pas intégralement recopiés : leur arbre appartient à un autre dépôt. Voir les étapes d'import ultérieures dans cette branche. Les fichiers sources historiques peuvent contenir des analyses écrites à l'époque : elles restent dans leurs originaux immuables, sans ajout d'interprétation dans le présent lot.
