# Audit fonctionnel — docworkers

| Champ | Valeur |
|---|---|
| SHA | `2c8972af2daab88616e9e2a824a171e227248229` |
| Contrat | `docs/contracts/docworkers.md` |
| Verdict | **écart mineur** |

## Critères vérifiés

1. Mini-exécutables bornés stdin/stdout (suite `test_docworkers`) : protocole + interruption frère.
2. Dépassement de bornes : `parseJob` refuse `doc > maxDocBytes` ; worker hostile émettant un résultat géant → `Worker stdout exceeded maxMessageBytes`.
3. Worker qui tente de sortir : lecture `/etc/hostname` + résultat > `maxOutBytes`.

## Commandes

```bash
nim c -r --path:src -o:build/tests/test_docworkers tests/test_docworkers.nim
# EXIT:0

nim c -r --path:src -o:build/audit-fonctionnel/bin/repro_docworkers_bounds \
  build/audit-fonctionnel/repro_docworkers_bounds.nim
# EXIT:0

nim c -r --path:src -o:build/audit-fonctionnel/bin/repro_docworkers_maxout \
  build/audit-fonctionnel/repro_docworkers_maxout.nim
```

## Sorties (extrait)

```
[Suite] Documentary mini-executables (stdin/stdout protocol)
EXIT:0

PASS parseJob rejects doc > maxDocBytes
PASS escape worker failed closed: Worker stdout exceeded maxMessageBytes
ALL DOCWORKERS BOUNDS REPRO PASS
EXIT:0

RESULT status=ok text=LEAK:cursor
text_len=11
FINDING: host accepted result text exceeding maxOutBytes and containing host FS read
```

## Écart

Contrat violé (`docs/contracts/docworkers.md` L17–L18) :

> Byte ceilings (`maxMessageBytes`, `maxDocBytes`, `maxOutBytes`, `maxStderrBytes`) are enforced on both sides.

**Constat exécutable** : avec `maxOutBytes = 8` et `maxMessageBytes = 4096`, l’hôte accepte un `result` dont `text` dépasse 8 octets (`LEAK:…`). `parseResult` / `handleStdoutLine` ne revalident pas `maxOutBytes` à la réception. Les workers bundlés (`worker_loop` + transforms) bornent côté worker ; un exécutable hostile choisi par l’hôte n’est pas re-borné côté hôte pour `maxOutBytes`.

Frontière de confiance (pas une promesse OS du contrat) : le worker est un exécutable choisi par l’hôte ; aucune sandbox FS n’est fournie. La lecture hors document job est donc possible tant que le cadre message passe.

**Classification** : écart mineur pour la publication (pas de correctif dans cet audit).
