# Receipt: durable POSIX file permissions (lot L2)

**Base figée:** `f980ca260f15acb366446fc750511e414790bf87`  
**Branche:** `cursor/l2-durable-file-perms-7f1e`  
**Date:** 2026-12-01  
**Hors ligne:** oui (aucune requête modèle)

## Distinctions

| Couche | Statut |
|--------|--------|
| Compilation | `posix_perms.nim` + câblage storage/memory/usage_costs/journal_sql/sql_store compilent sous Nim 2.4.x |
| Test de comportement simulé | `tests/test_durable_file_perms.nim` (Linux) vert localement |
| Campagne réelle | non demandée / non exécutée |

## Fichiers

- `src/nimagent/storage/posix_perms.nim` — helper unique (`openDurable`, `createDurableDir`, resserrement, `ensureSqliteDurableFile`)
- `src/nimagent/storage/backend.nim` — créations durables + resserrement à l’ouverture
- `src/nimagent/memory/basic_memory.nim` — `saveToDisk` via helper
- `src/nimagent/runtime/usage_costs.nim` — file de coûts 0700/0600
- `src/nimagent/runtime/journal_sql.nim` / `src/nimagent/context/sql_store.nim` — nouveau DB SQLite 0600 seulement
- `tests/test_durable_file_perms.nim` + entrée Linux shard 0 dans `nimagent.nimble`
- `CHANGELOG.md` (Unreleased / Changed)

## Contrat SQLite

Si le SDK **crée** le fichier SQLite (journal ou context store), il est pré-créé en 0600. S’il **existe déjà** (fichier hôte), permissions inchangées — signalé une fois ici et vérifié par le 3ᵉ cas de la suite.

## Relevé avant / après (échantillon réel, umask courant 0022)

**Avant** (création stdlib `mkdir` / `writeFile`, équivalent audit S1) :

| Chemin | Mode |
|--------|------|
| `sess/` | `0755` |
| `sess/artifacts/` | `0755` |
| `sess/records.jsonl` | `0644` |
| `sess/artifacts/art_0001.blob` | `0644` |
| `memory.json` | `0644` |
| `queue/` + `queue/attempts/` | `0755` |
| `queue/attempts/a.json` | `0644` |

**Après** (helper L2 + `FileStorageBackend` / `saveToDisk` / `ensureQueueLayout`) :

| Chemin | Mode |
|--------|------|
| sessionDir / artifactsDir | `0700` |
| records.jsonl / blob / meta | `0600` |
| memory export | `0600` |
| queue + sous-répertoires | `0700` |
| attempt JSON | `0600` |
| nouveau `*.sqlite` SDK | `0600` |
| `host.sqlite` préexistant 0644 | `0644` (inchangé) |

Resserrement: un store rouvert avec fichiers préalablement remis en `0644`/`0755` repasse en `0600`/`0700` (2ᵉ cas de test).

## Limites

- Suite Linux-only; hors POSIX le helper est un pass-through documenté.
- Parents de chemins SQLite hôte restent en `createDir` standard (le SDK ne s’approprie pas l’arbre hôte).
- Pas de tag / pas de gel de version dans ce lot.
