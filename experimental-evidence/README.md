# Corpus de qualification — données et configurations

Branche dédiée : `qa/consolidated-test-evidence`. Archive documentaire et expérimentale : aucune interprétation ajoutée, aucun classement, aucune attribution causale, aucune correction de verdict, aucune nouvelle exécution de test ou inférence.

## Sources figées et livrées

| Source | Révision | Emplacement |
|---|---|---|
| NimAgentLibrary main | `d8f24bae76749d8acb6103e6c86337c23f927aee` | [docs/qa/](../docs/qa/), [sources des consommateurs](../tests/campaigns/), [scripts](../scripts/qa/) |
| NimAgentLibrary qa/live-campaigns | `6b36b3e86d09b2011dbe2c81043484321ed6217b` | [legacy/](legacy/) : fichiers et arbres originaux |
| Omnitest results | `7d8cb1ea72ff444056ddc45e17c0640b06ed94b0` | [omnitest/runs/](omnitest/runs/) : 42 exécutions NimAgent, 436 fichiers originaux |
| Autres références NimAgent et révisions exactes des essais | [source-refs.json](source-refs.json) | [nimagent-trees/](nimagent-trees/), [nimagent-blobs/](nimagent-blobs/), [correspondance des sources](index/nimagent-sources.jsonl) |

## Inventaire factuel

[Inventaire de l'import](index/inventory.json) · [exécutions et rapports Omnitest](index/omnitest-runs.jsonl) · [contrôle des manifestes](index/omnitest-manifest-verification.jsonl) · [données manquantes signalées](index/missing-data.jsonl).

- 155 répertoires Omnitest examinés ; 42 NimAgent importés ; 113 autres projets non copiés.
- 235 références NimAgent (222 branches recensées et révisions supplémentaires des essais), toutes accessibles pendant l'import.
- 247 entrées de manifestes concordantes ; 3 exécutions sans manifeste.
- 17 304 lignes de configuration, 16 369 observations de descripteurs de harnais, 102 graphes, 4 217 snapshots et 33 matrices de champs variables.

Les décomptes de lignes ne sont pas des nombres de missions indépendantes. Les résultats d'origine, les erreurs, les répétitions, les arrêts et les états indéterminés restent intacts.

## Différences entre harnais

| Fichier | Données |
|---|---|
| [harness-matrices.md](harness-matrices.md) | Matrices historiques v3 et fiche 548 prévue, séparée des résultats |
| [harness-configurations.jsonl](index/harness-configurations.jsonl) | Paramètres déclarés par essai et provenance |
| [harness-varying-fields.jsonl](index/harness-varying-fields.jsonl) | Valeurs distinctes des champs déclarés dans une même campagne |
| [harness-descriptors.jsonl](index/harness-descriptors.jsonl) | Descripteurs, empreintes et observations publiés |
| [harness-graphs.jsonl](index/harness-graphs.jsonl) | Graphes de structure observés |
| [harness-snapshots.jsonl](index/harness-snapshots.jsonl) | Références de graphes avant/après, par essai |
| [harness-graph-differences.jsonl](index/harness-graph-differences.jsonl) | Différences de valeurs, nœuds et arêtes entre graphes d'une même campagne/révision, pour les 12 campagnes avec graphes disponibles |

Dans le dernier fichier, `present:false` signifie que le champ ou élément est absent de ce graphe observé, non que la fonctionnalité est définitivement absente du SDK. Les identifiants de nœuds/arêtes sont les identifiants bruts de l'observation. Aucun rapprochement sémantique n'est inféré. Pour les essais sans graphe, aucune structure observée n'est reconstruite.

## Conservation des données

Les fichiers originaux sont conservés sans transformation (dont les traces compressées). Les index sont des projections supplémentaires ; les anciens rapports peuvent contenir leurs analyses d'époque, préservées à l'identique. La [fiche 548](planned/omnicard-548.json) reste une configuration prévue, pas un résultat observé.

Périmètre : preuves publiques versionnées dans les chemins recensés et révisions figées. Les données locales non publiées, sauvegardes privées, secrets et artefacts CI expirés ne sont pas importés. Trois manifestes absents restent signalés. Aucun montant dépensé ni nouveau test lancé.

[Procédure d'import](IMPORT.md) · [Exécution d'import vérifiée](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/52390816286) · commit d'import des preuves `f5d57331e0b83efa10b69b4da723993bc147a63d`.
