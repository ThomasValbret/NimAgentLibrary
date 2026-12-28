# Configurations documentées — sans interprétation

## V3 historique

Source : [protocole v3](legacy/docs/qa/campaigns/README.md), révision `6b36b3e86d09b2011dbe2c81043484321ed6217b`.

| Bras | Méthode | Vérification | Métacognition | Calcul | Finalisation | Postures |
|---|---|---|---|---|---|---|
| baseline | aucune | non | non | non | non | non |
| reviewOnly | direct neutre | oui | non | non | non | non |
| cognition | sélection normale | oui | non | non | non | non |
| executive | sélection normale | oui | oui | admission adaptative | bornée | bornées |

## Fiche 548 — configurations prévues uniquement

Source : [fiche originale](planned/omnicard-548.json), commit de fiche `6fd5d74a767afdc5d096787c9c74ea712e03f4f7`, SDK `c4fa8ed52bfce46c4c2e2309b32cbafce1b6367a`.

| Champ | exact | exact_reserve | compact_inline | compact_inline_reserve |
|---|---|---|---|---|
| Exécution | ReAct | ReAct | ReAct | ReAct |
| Édition | Exact | Exact | Hashline compact | Hashline compact |
| Ancres intégrées | non | non | oui | oui |
| ecBudgetHints | oui | oui | oui | oui |
| ecReadHints | oui | oui | oui | oui |
| ecReserveReport | non | oui | non | oui |
| Catalogue | omit | omit | omit | omit |

Les sources exactes sont sous `tests/campaigns/click/`. Aucun résultat de la 548 n'est affirmé ici. Les graphes de harnais observés et les configurations déclarées des autres campagnes doivent être extraits des preuves publiées, sans interpolation.
