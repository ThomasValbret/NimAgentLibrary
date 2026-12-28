# Audit fonctionnel — optional_tools

| Champ | Valeur |
|---|---|
| SHA | `2c8972af2daab88616e9e2a824a171e227248229` |
| Contrat | `docs/contracts/optional_tools.md` |
| Verdict | **conforme** |

## Critères vérifiés

1. Échec propre sans dépendance : gmail sans bridge → `missing_engine` ; PDF sans pandoc → `denied` (détail pandoc) ; voice/OCR sans whisper/tesseract → `missing_engine` (runners injectés).
2. Aucun outil optionnel importé par `import nimagent` — **preuve par compilation** (`--processing:filenames` / `--listFullPaths:on`) : zéro ligne `optional_tools` dans le graphe.

## Commandes

```bash
nim c -r --path:src -o:build/tests/test_optional_doc_reader tests/test_optional_doc_reader.nim
nim c -r --path:src -o:build/tests/test_optional_ocr_voice tests/test_optional_ocr_voice.nim
nim c -r --path:src -o:build/tests/test_optional_gmail_obsidian tests/test_optional_gmail_obsidian.nim
# tous EXIT:0

nim c --path:src -d:release --processing:filenames --listFullPaths:on \
  --nimcache:build/audit-fonctionnel/nimcache-facade \
  -o:build/audit-fonctionnel/bin/repro_optional_facade \
  build/audit-fonctionnel/repro_optional_facade.nim
./build/audit-fonctionnel/bin/repro_optional_facade
```

## Sorties (extrait)

```
[Suite] Optional doc reader (DEM-6) … EXIT:0
[Suite] Optional OCR / voice (DEM-6) … EXIT:0
[OK] gmail without bridge reports missing_engine and keeps ops separate
EXIT:0

COMPILE_EXIT:0
OK facade
RUN_EXIT:0
optional_tools_hits: 0
PASS facade compile graph excludes optional_tools
```

Contrôle complémentaire : aucune occurrence `optional_tools` dans `src/nimagent.nim` ni `src/nimagent/tools/builtin.nim`.
