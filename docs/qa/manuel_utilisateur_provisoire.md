# Manuel d’utilisation provisoire — NimAgents (développeurs)

**Public :** développeurs qui intègrent ou opèrent NimAgents  
**Complément :** [Rapport d’audit QA client](./rapport_audit_client.md)  
**Base :** `76be4e0537c95eb26968581e51f637b38bccc8c2` · Nim **2.4.0**  
**Statut :** provisoire — à enrichir après retours pilotes

---

## 1. Vue d’ensemble

Vous disposez de quatre briques :

| Vous voulez… | Utilisez | Import / binaire |
|--------------|----------|------------------|
| Construire votre propre agent | **SDK** | `import nimagent` |
| Corriger un bug sous mandat Git | **Réparateur local** | `import nimagent/codezero` · `code_zero_cli` |
| Synthétiser un corpus Markdown | **Enquête documentaire** | `import nimagent/deep` · `deep_cli` |
| Contrôler 3 exports de configuration | **Contrôle config** | `import nimagent/nimred_audit` · `nimred_audit_cli` |

Règle d’or : **n’importez que ce dont vous avez besoin**. Le SDK de base ne lie pas les agents spécialisés.

---

## 2. Prérequis

- **Nim 2.4.0** (exigence package / CI ; ignorez toute mention obsolète de 1.6 dans d’anciennes pages)
- **OpenSSL** si appels HTTPS (`-d:ssl` ; souvent activé via `config.nims` dans le dépôt)
- **Git** pour le Réparateur local
- Clé API *ou* serveur local (Ollama / LM Studio / llama.cpp) selon le parcours
- Linux recommandé pour les agents spécialisés (sandbox POSIX)

Vérification rapide :

```bash
nim --version   # 2.4.0
git --version
```

---

## 3. Installation

```bash
# Depuis nimble
nimble install nimagent

# Ou clone de travail
git clone https://github.com/ThomasValbret/NimAgentLibrary.git
cd NimAgentLibrary
git checkout 76be4e0537c95eb26968581e51f637b38bccc8c2   # SHA figé recommandé
```

Dépendance dans un `.nimble` :

```nim
requires "nimagent >= 0.2.0"
```

Variables d’environnement courantes :

```bash
export OPENAI_API_KEY="…"          # fournisseurs cloud OpenAI-compatibles
# ou Ollama local sans clé
```

Ne placez **jamais** de clés dans la config de mission, les journaux ou les arguments CLI destinés à être archivés.

---

## 4. SDK — premiers pas

### 4.1 Agent minimal et résultat typé (`RunResult`)

```nim
import std/asyncdispatch
import nimagent

proc main() {.async.} =
  let agent = newAgent(newOpenAIProvider())  # lit OPENAI_API_KEY
  let res = await agent.runResult("Bonjour") # ou agent.run("Bonjour")
  if res.status == rsCompleted:
    echo res.text

waitFor main()
```

- **Résultats typés sans parser le texte modèle** : `agent.runResult(...)`, `runDirectResult(...)`, `runReActLoopResult(...)` et `runPlanAndExecuteResult(...)` renvoient un `RunResult` (`status` dans `rsCompleted | rsPartial | rsBlocked | rsSuspended | rsFailed`, `code` stable, `runId`, `manifestId`, `checkpointId` et `usage` avec `usage.isReported`).
- **Confidentialité des exports de diagnostic** : les puits de diagnostic du journal (`JSONL`, `SQLite`, `HTTP`, console) utilisent `DiagnosticExportMode.demMetadata` par défaut (identifiants de corrélation, codes, durées et compteurs sûrs uniquement, sans prompts ni arguments d’outils en texte libre ; `demFull` est réservé à un *opt-in* explicite). Une base SQLite écrite en `demMetadata` est refusée proprement en cas de reprise opérationnelle (`sql_projected_incomplete`).
- Ollama local (exemple) : `newAgent()` sans arguments selon README, ou fournisseur Ollama explicite — voir `docs/provider_setup.md`.

### 4.2 Compilation

```bash
# Standard (sans CLI embarquée)
nim c -d:release -d:ssl --path:src examples/example_compiled_binary.nim

# Avec CLI
nim c -d:release -d:ssl -d:withCli --path:src examples/example_compiled_binary.nim

# Minimal (sans RAG / skills / builtins)
nim c -d:release -d:ssl -d:nimagentMinimal --path:src examples/example_compiled_binary.nim
```

### 4.3 Outils et sécurité (rappel)

- Les outils déclarent un niveau (`secNone`, `secStandard`, `secCognitif`, `secAlways`).
- L’agent a `security = true` par défaut.
- Workspace et `httpFetch` intègrent des garde-fous (sandbox / SSRF) — détails : `docs/tools.md`.
- Positionnement honnête : assistif / early-stage (`SECURITY.md`), pas un label « hardened enterprise ».

### 4.4 Docs SDK utiles

- `docs/getting_started.md`
- `docs/provider_setup.md`
- `docs/compiled_agents.md`
- `docs/tools.md`
- `docs/runtime_hooks.md`

---

## 5. Réparateur local (Code Zero)

### 5.1 Quand l’utiliser

Défaut **reproductible par test**, correctif **dans des fichiers listés**, validation par **commandes pré-approuvées**, besoin d’**artefacts** (diff, empreintes, checkpoint).

### 5.2 Compilation CLI

```bash
mkdir -p build/examples
nim c -d:release -d:ssl --path:src \
  -o:build/examples/code_zero_cli examples/code_zero_cli.nim
```

### 5.3 Démo simulée, fournisseur `openai_compatible` et télémétrie de coûts

```bash
./build/examples/code_zero_cli init-fixture --root=/tmp/cz_demo
./build/examples/code_zero_cli run \
  --config=/tmp/cz_demo/task_config.json \
  --provider=simulated --trace
./build/examples/code_zero_cli resume \
  --config=/tmp/cz_demo/task_config.json \
  --provider=none
```

Fournisseurs CLI disponibles sur `main` : `simulated`, `ollama`, `openai_compatible` (alias `openai-compatible`), `none`. Pour d’autres fournisseurs, intégrez `newCodeZeroAgent` dans votre binaire.

- **Options fournisseur `openai_compatible`** : `--model=<nom>`, `--base-url=<url>`, `--reasoning-effort=<none|low|medium|…>`, `--max-completion-tokens=<n>` (appliquées avec isolation par requête `requestOptions`, sans jamais accepter de clé API sur la ligne de commande : `OPENAI_API_KEY` est lue uniquement depuis l’environnement ou un fichier local `.envkey` ignoré par Git).
- **Télémétrie générique de consommation (`usage_costs`, schéma v2)** :
  - Flags CLI : `--costs-endpoint=<url>`, `--costs-queue-dir=<chemin>`, `--costs-project=<id>`, `--no-costs`, et purge explicite de la file locale durable via `code_zero_cli --drain-costs` (ou sous-commande `drain-costs`).
  - Variables d’environnement : `NIMAGENT_COSTS_INGEST_URL` (ou `NIMAGENT_COSTS_ENDPOINT`), `NIMAGENT_COSTS_WRITE_TOKEN`, `NIMAGENT_COSTS_QUEUE_DIR`, `NIMAGENT_COSTS_PROJECT`, `NIMAGENT_COSTS_RUNNER_ID`, `NIMAGENT_COSTS_SERVER_ID`.
  - **Règle de sécurité stricte** : le jeton d’écriture passe **uniquement** par `NIMAGENT_COSTS_WRITE_TOKEN` (jamais en argument CLI — tout flag `--costs-token=*` ou `--api-key=*` est refusé avec code `2`). Par défaut, la projection `qpExcludeSources` élimine les blocs sources et citations identifiables et filtre les secrets reconnus avant stockage et envoi.

Le réglage SDK est propre à l’émetteur et fixé à sa construction. Pour un lot autorisé à conserver les sources et les citations :

```nim
import nimagent/runtime/usage_costs
let emitter = newUsageCostEmitter("audit-42", "private-queue",
                                  qaProjection = qpKeepSources)
```

Le pont `attachCodeZeroUsageCostsEmitter` accepte le même argument. Les deux modes traitent les valeurs `prompt` et `response` fournies à l’émetteur. Ils masquent les valeurs des champs JSON `api_key`, `apikey`, `authorization`, `openai_api_key` et `write_token` (casse ignorée), ainsi que les motifs textuels `Authorization: Bearer …` et `sk-…`. Les objets et tableaux sont parcourus récursivement. Les arguments d’outils JSON sous forme de chaîne sont analysés, et un contenu d’arguments illisible est omis. Un secret arbitraire dans du texte libre peut subsister. Les notes Markdown du rapport suivent la projection choisie.

`attemptToJson` projette un événement construit à la main avec le défaut ou l’argument explicite `projection`. Pour une tentative enregistrée, il restitue la paire projetée figée lors de l’enregistrement. `batchToJson` produit le protocole collecteur v2. `batchFromJson(wire, qaProjection = …)` donne le choix pour une réexportation manuelle d’un corps sans métadonnée locale. Le fichier privé du lot identifie la projection. Le drain restitue les champs enregistrés, même dans un nouveau processus. Les anciennes queues sans marqueur utilisent le défaut historique. Un marqueur inconnu laisse le lot en attente avec diagnostic. Seul un ACK durable concordant permet de retirer le lot. Pour changer de projection, créer un émetteur pour un **nouveau lot avec sa propre identité**.

L’historique de session conserve les messages et, pour la normalisation B3, les arguments originaux et effectifs. La capture privée de corps HTTP requiert son propre branchement (`setProviderExchangeCapture`, `ExchangeCaptureStore`, `attachExchangeCapture`) pour les échanges pris en charge. Sa portée exclut la capture générale des en-têtes et de tous les flux SSE. Le mode `demFull` concerne les événements du journal. La projection du collecteur est indépendante de ces deux destinations.

### 5.4 Mandat (essentiel)

Le fichier de mission décrit notamment :

- dépôt / `baseCommit` / worktree dédié
- `modifiableFiles` / fichiers lisibles
- `approvedCommands` (argv exacts, pas de shell libre)
- budgets et expiration éventuelle

**Interdit par conception :** créer/supprimer/renommer des fichiers hors liste, lancer des commandes non approuvées, désactiver la sécurité via l’agent.

### 5.5 Artefacts typiques

Sous le `runDir` : checkpoints, rapport de livraison, journaux d’invocation, diff livré. Conservez-les pour audit.

### 5.6 Tests ciblés

```bash
nim c -d:ssl --path:src -r tests/test_code_zero.nim
nim c -d:ssl --path:src -r tests/test_code_zero_v1.nim
nim c -d:ssl --path:src -r tests/test_code_zero_openai_compatible.nim
nim c -d:ssl --path:src -r tests/test_usage_costs.nim
```

Campagne modèles (Ollama) : `examples/code_zero_v1_campaign.nim`.

---

## 6. Enquête documentaire (Deep)

### 6.1 Quand l’utiliser

Questions fermées sur un **corpus Markdown local**, besoin de **citations** et de **statuts de conclusion**, reprise après modification de documents.

### 6.2 Compilation CLI

```bash
mkdir -p build/examples
nim c -d:release -d:ssl --path:src \
  -o:build/examples/deep_cli examples/deep_cli.nim
```

### 6.3 Parcours minimal

```bash
./build/examples/deep_cli --init-demo=./tmp/deep_demo --run
# (optionnel) modifier le corpus entre deux processus
./build/examples/deep_cli --config=./tmp/deep_demo/deep_task_config.json \
  --resume=./tmp/deep_demo/run/<checkpoint>.json
```

Sans `--model` : chemin déterministe (fixture). Avec `--model` / Ollama : évaluation assistée.

### 6.4 Config utile

- `corpusDir`, `runDir`, `questions`, budgets
- `selectionPolicy` : pour les longs documents, évitez de vous fier uniquement à une fenêtre de tête (voir `docs/context_selection.md`)

### 6.5 Vérification

La CLI expose un bloc `independentVerification` après exécution (relecture disque). Traitez `passed: false` comme un échec d’acceptation.

### 6.6 Tests

```bash
nim c -d:ssl --path:src -r tests/test_deep_v0.nim
nim c -d:ssl --path:src -r tests/test_deep_resume_corpus_changes.nim
```

---

## 7. Contrôle de configuration (NimRed Audit)

### 7.1 Quand l’utiliser

Trois contrôles seulement : MFA admin, rétention des logs, date de **vérification** de sauvegarde — sur exports JSON + référentiel explicite.

### 7.2 Compilation (profil hors-réseau)

```bash
mkdir -p build/examples
nim c -d:release -d:nimagentNoNetwork -u:ssl --path:src \
  -o:build/examples/nimred_audit_cli examples/nimred_audit_cli.nim
```

### 7.3 Fixture de développement

```bash
./build/examples/nimred_audit_cli --init-fixture=./tmp/audit_demo --variant=nominal --run
./build/examples/nimred_audit_cli --config=./tmp/audit_demo/audit_task_config.json --verify
```

### 7.4 Parcours opérateur (exports réels)

Suivre **`examples/nimred_audit_fixture/RECETTE.md`** :

1. Préparer `inputDir/` (`manifest.json`, `reference.json`, `exports/…`)
2. `runDir` **distinct**
3. Mapper les champs étrangers (une donnée absente reste absente)
4. Noter les verdicts attendus **avant** exécution
5. `--run` puis `--verify` (processus séparés)
6. Drill : copie + altération d’une preuve → verify doit échouer (exit 1)

```bash
BIN=./build/examples/nimred_audit_cli
AUDIT_CONFIG=/chemin/absolu/audit_task_config.json
"$BIN" --config="$AUDIT_CONFIG" --run
"$BIN" --config="$AUDIT_CONFIG" --verify
```

Codes de sortie : `0` succès + verify OK · `1` échec / verify KO · `2` usage.

### 7.5 Tests

```bash
nim c -d:nimagentNoNetwork -u:ssl --path:src -r tests/test_nimred_audit_pilot.nim
```

---

## 8. Validation globale du dépôt

```bash
export PATH="<chemin-nim-2.4.0>/bin:$PATH"
nimble test -Y
nimble examples -Y
```

CI de référence : `.github/workflows/ci.yml` (Nim 2.4.0, y compris profil minimal).

---

## 9. Bonnes pratiques développeur

1. **Figer le SHA** pour toute recette d’acceptation.
2. **Séparer** secrets (environnement / `.envkey` local non versionné) et configs de mission.
3. **Lire les artefacts** (findings, delivery report, synthesis) plutôt que de se fier au seul stdout.
4. Toujours exécuter le **verify / independentVerification** quand le produit le propose.
5. Ne pas élargir le mandat « pour que ça passe » : élargir = revue de sécurité explicite.
6. Pour Deep, tester les **longs documents** avec une politique de sélection adaptée.
7. Pour NimRed, ne jamais substituer une date d’exécution à une date de vérification.

---

## 10. Dépannage rapide

| Symptôme | Piste |
|----------|--------|
| Compile avec Nim 1.6 / 2.0 « au hasard » | Installer / PATH vers **2.4.0** |
| Code Zero refuse de démarrer | `security` + `mandateCheck` obligatoires |
| Patch rejeté | Hors `modifiableFiles` ou forme de diff non supportée |
| Tests Code Zero échouent hors Linux | Sandbox POSIX / droits process |
| Deep « preuves insuffisantes » sur un doc long | Politique de sélection / fenêtre |
| NimRed `indetermine` backup | Champ `lastVerifiedDate` absent — comportement attendu |
| Verify NimRed échoue après copie | Empreinte source : entrée ou rapport altéré |
| Import augmente beaucoup la taille binaire | Vérifier qu’un agent spécialisé n’a pas été importé par erreur |

---

## 11. Où contribuer / signaler

- Issues / PR : dépôt GitHub du projet
- Guide contributeur : `CONTRIBUTING.md`
- Roadmap : `ROADMAP.md`
- Sécurité : `SECURITY.md`

---

## 12. Historique de ce manuel

| Version | Date | SHA | Note |
|---------|------|-----|------|
| provisoire 0.1 | 2026-11-13 | `76be4e0` | Première consolidation QA + runbooks |
| provisoire 0.2 | 2026-11-15 | `main` | Intégration `RunResult`, `demMetadata` par défaut, `openai_compatible` Code Zero et télémétrie générique `usage_costs` |

*Manuel provisoire — les parcours CLI peuvent évoluer ; en cas de doute, la suite de tests du module concerné fait foi.*
