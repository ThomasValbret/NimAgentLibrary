# Recette — homogénéité runtime / composition / observation (PR #37)

| Champ | Valeur |
| --- | --- |
| Base | `8c3de09532c7e42eee54efa9d7da710cb9319d09` |
| Code fonctionnel qualifié | `20b50d2df8bd340880652fbb6fd9e57a84980534` |
| Recette | `bash scripts/qa/integration_ci.sh` → PASS isolation…a2 ; live SKIPPED |
| Suite | `test_runtime_composition` (A–I + E multi-protocole + H1/H2/H3 + délais) |
| Consommateurs installés | `generalist`, `file_worker` exit 0 sans `--path:src` |
| Nim | 2.4.0 |

Machine : [runtime_composition_ci.json](runtime_composition_ci.json).
Matrice : [runtime_composition_matrix.md](runtime_composition_matrix.md).
Note API : [../runtime_composition.md](../runtime_composition.md).

## Corrections de cette passe (reproduites puis corrigées)

| ID | Défaut constaté sur `fb81e3c` | Correction | Preuve exécutée | Limite |
| --- | --- | --- | --- | --- |
| A | Directive de plan en `systemMsg` turnId=0 remplace le prompt hôte ; JSON structuré dans le plan | Directive de phase hors session ; JSON seulement à l’exécution | B, B-structured | — |
| B | Complétude OpenAI-only ; Direct accepte un SSE incomplet ; Anthropic/Gemini livrent des tools | Marqueurs adaptateur + barrière runtime commune | E, E-anthropic, E-gemini, E-direct, E-positive | Témoin « effet une fois » HTTP principal = OpenAI |
| C | `Option[enum]` sans `null` dans `enum` ; validateur contourné | `null` dans l’enum généré ; enum strict | I | — |
| D | Terminal typé sans usage/manifeste ; raw sans succès terminal | Helper interne + métadonnées du vrai `RunResult` | D-typed | — |
| E | `close()` dans un listener → `AssertionDefect` (Nim 2.4) | Instantané des listeners | observe self-close | Ajout pendant notif : pas livré pour l’événement courant |
| F | H mettait `maxProviderPosts=0` ; reprises passives | H1/H2/H3 + consommateurs avec plafond / checkpoint | H1–H3, generalist, file_worker | Procedure checkpoint sans ledger posts |
| G | C OpenAI-only ; délais peu documentés | Anthropic/Gemini + tests timeout + note Chronos | C, C-retry, timeoutMs* | Chronos : `timeoutMs` non consommé |

Diff après qualification : uniquement reçus/docs si des commits de scellage suivent le SHA fonctionnel.
