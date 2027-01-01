# Recipe: repository composition for a coding agent

> **Language.** This is the English translation. The French text in [`repo_composition_recipe.fr.md`](repo_composition_recipe.fr.md) is the reference if the two diverge.


Recipe **for integrators**. It describes how to assemble a repository’s
context with SDK building blocks already present: symbol index (C1 registry),
file/passage selection, decision composer, and manifest. It creates no
binary, no agent, and no service.

Prerequisites: Nim ≥ 2.4.0, offline or standard profile, public imports
`nimagent`, `nimagent/discovery`, `nimagent/workspace/scopes`. Budget estimation
via the C2 contract (`TokenEstimator`, default `content-class-v2`).

## 1. Inputs

### 1.1 Workspace mandate (scopes)

The host sets the authorized root and the operations. Without `discover` +
`readFile`, the index and pins remain empty.

```nim
import nimagent
import nimagent/discovery
import nimagent/workspace/scopes

let auth = newWorkspaceScopes(ScopePolicy(
  mode: singleRoot,
  roots: @[FileGrant(root: repoRoot,
    operations: {discover, FileOperation.readFile})]))
let agent = newAgent(offline = true, config = AgentConfig(enableTracing: false))
auth.bindSession(agent.session)
```

The input “manifest” on the repository side is not an invented YAML file: it is
the `WorkspaceScopes` grants (roots, operations, optional `admit`) plus, after
assembly, the `ContextManifest` produced by the composer.

### 1.2 Symbol index (C1 registry)

```nim
let idx = newDiscoveryIndex(auth, repoRoot)  # defaultLanguageRegistry()
let prep = idx.prepare("compose-repo")
# prep.state ∈ {ready, partial} ; coverage.adapter == "language-registry-v3"
```

- Nim: `nim-declarations-v3` (column-one routines and top-level type sections;
  explicit declaration ranges, including object fields and enum members).
  Use `nimSymbolAdapter(false)` only to reproduce the routine-only v2 projection.
- Python / TS / JS / Go / Rust: bounded line filters (defs, imports, local calls).
- C and SQL: simple single-line declarations (C functions/prototypes and SQL CREATE VIEW/TABLE/INDEX/TRIGGER).
  TS v2 also recognizes explicit aliases, interfaces, enums and abstract/declared classes.
- The composer consumes `DiscoveredSymbol` / passages **without a language field**.

### 1.3 File and passage selection

Three modes useful for a coding agent, combinable:

| Mode | API | Usage |
|---|---|---|
| Bounded inventory | `idx.authorizedPassages(limit)` | Symbol→passage projection for preview / report |
| Targeted search | `idx.search(symbol \| path \| glob \| …, query)` | Find a definition or a path |
| Exact pin | `hit.exactPin()` + `request.pinnedFragments` | Force the signature range into the prompt |

The reread store for the composer is `idx.passageStore()`: read-through view,
zero content cache between preparations. Each pin carries `fragmentId`,
`revision` (SHA-256 of the content), and a line range.

```nim
let hits = idx.search(symbol, "sample.greet", maxResults = 16)
let pin = hits.hits[0].exactPin()
let view = idx.passageStore()
var request = contextRequest(view, "Where is greet defined?", 4096,
  allowedScopes = @[repoRoot])
request.pinnedFragments = @[pin]
```

For a mixed repository, the host may pin several hits (e.g. Nim `sample.greet`
and Python `sample.helper`): the composer treats them as ordinary fragments.
When a qualified name also appears as a `call`, select the definition hit
(`kind` = `proc` / `def` / `fn` / …) before `exactPin`.

## 2. Assembly

### 2.1 Segment order (existing composer, E1 cache-aware)

`prepareContext` / `assembleDecisionContext` build a single inference request.
Effective order:

**Invariant prefix** (stable from turn to turn if briefing and tools are unchanged):

1. **System** — `<untrusted_data>` safety bound, system / role / mandate
   instructions (`composeIndispensableBlocks`).
2. **Mission briefing** (optional) — `[MISSION BRIEFING]` block in the same
   system message, D2 text (`missionBriefing` / `renderMissionBriefing`).
3. **Tool definitions** — filtered `toolsSchema` schema (parallel to messages;
   counted in the budget, not a user text segment).

**Mutable suffix** (relegated to the end):

4. Retained **conversation history** (`request.conversation`), complete
   sequence.
5. **Decision header + evidence** — purpose, task state, contradictions /
   conclusions, `<untrusted_data …>` blocks, by-reference pointers: last user
   message.

With explicitly declared C05f catalogue contributions, an optional escaped
navigation segment precedes the first retained plain user message by default,
or is placed near the last user/decision according to host configuration.
It uses only a bounded residual budget after ordinary evidence; no synthetic
turn or system instruction is added. See [catalogue placement](guides/context-memory.md#dedicated-catalogue-placement-c05f)
and the [E1 receipt](qa/cache_aware_prompt_layout.md) for the legacy segment ↔
invariant mapping. System text containing working memory or summaries may change.

### 2.2 Candidate priority (before render)

Queue sorted by `priorityTier` then score:

| Tier | Source |
|---|---|
| 0 | Open **relevant** contradictions (ledger) |
| 1 | Explicit pins (`pinnedFragments` / required contributions) |
| 2 | Non-required host contributions |
| 3 | Search hits / observed links |
| 4 | Off-topic contradictions (always listed in the header) |

Default policy of the public helpers: `cspTargetedPassages` (exact signals
dominate lexical ones).

### 2.3 Assembly budget

- `maxContextTokens` = configured total window (includes the output reserve).
- Effective reserve: `provider.options.maxTokens` if set, otherwise the
  request’s `reservedOutputTokens` (helper default: 512), capped at 25% of the
  window.
- `usableInputBudget = maxContextTokens − reserve`.
- **Indispensables** (system + header + conversation + tools schema) are
  reserved first. If they exceed the budget: `ok = false`,
  `indispensable_context_exceeds_budget`, **no** useful message.
- Fragments are then admitted while the estimate holds; the final render may
  still remove blocks / pointers (`final_render_budget_exceeded`).
- Counters: `TokenEstimator` contract (C2). Default `content-class-v2`,
  intentionally over-conservative. See [qa/token_estimator.md](qa/token_estimator.md).

```nim
let prepared = request.prepareContext()
doAssert prepared.ok
echo prepared.manifest.usableInputBudget
echo prepared.manifest.estimatedPromptTokens
echo prepared.manifest.includedFragments.len
```

## 3. Outputs

| Artifact | Content | Model destination |
|---|---|---|
| `prepared.messages` | Inference snapshot (system + user + history) | yes |
| `prepared.toolsSchema` | Filtered JSON schema (detached copy) | yes (tools API) |
| `prepared.manifest` (`ContextManifest`) | IDs, revisions, ranges, inclusion/omission reasons, budget | **no** (audit / session) |

Useful manifest fields for a coding integrator:

- `includedFragments[]`: `sourceUri`, `revision`, `startLine`/`endLine`,
  `selectionReason`, `completeLines` / `completeSource`
- `omittedFragments[]`: `omissionReason` (scope, revision, budget, …)
- `usableInputBudget`, `indispensableTokens`, `estimatedPromptTokens`
- `budgetFailureCode` on failure

Optional persistence: `srkContextManifest` record when a `Session` with storage
is passed to `prepareContext`.

## 4. Known limits

- Discovery (disk walk + index) is **Linux** in the current qualification;
  outside Linux, compiling/running this recipe is not guaranteed.
- C1 indexing = bounded filters, no AST or cross-file resolution.
- `authorizedPassages` / symbolic search do not replace a full file read: only
  admitted / pinned passages enter the prompt.
- The composer is language-agnostic: no “Python” vs “Nim” segment; language
  appears only via the extension in the URI.
- Token estimates ≠ provider billing; budget-decision stability only.
- This recipe **does not attach** an agent, does not register business tools,
  and does not open an inference loop: `prepareContext` stops at the snapshot.
- No second journal or composition service: everything goes through the
  existing index and assembler.

## 5. Embedded example (verification)

Example provided in the repository:
[`tests/fixtures/language_registry/`](../tests/fixtures/language_registry/)
(six sample.{nim,py,ts,js,go,rs} files). Recordable execution:

1. Copy the fixtures into a temporary root (or point the index at them).
2. `newDiscoveryIndex` + `prepare` → `language-registry-v3` coverage.
3. `search(symbol, "sample.")` → multi-language hits.
4. Pin at least one Nim symbol and one Python symbol via `exactPin`.
5. `contextRequest` + `prepareContext` → `ok`, included fragments with signature
   ranges, signature text visible, out-of-range body absent when the pin is
   exact.

Execution proof: [qa/repo_composition.md](qa/repo_composition.md).

Links: [targeted_context_recipe.md](targeted_context_recipe.md) (generic
helpers), [qa/language_registry.md](qa/language_registry.md) (C1),
[context_selection.md](context_selection.md) (passage policy).

## Opt-in live refresh

Use `installDiscovery(..., liveRefresh = true)` or
`index.enableLiveRefresh(limits)` to run bounded incremental preparation before
search and passage projections. The workspace role module enables it, including
architecture contributions before inference. Changes made by tools and external
processes are discovered via live filesystem metadata and current authority;
unchanged symbols are reused. A partial scan remains partial. Live re-reading
and revision checks continue to fail closed. No background watcher, full
filesystem ingestion or unconditional completeness guarantee.

The passage retriever can explicitly opt into `refreshEmbeddingCalls = N` at
construction. Nonlexical searches may encode up to N missing current passage
vectors plus the existing query embedding, under normal provider budgets. Zero
keeps all passage encoding host-driven. Old revisions cannot rank as new ones;
complete inventories allow pruning, partial inventories do not establish deletion.
The documentary corpus retains its separate explicit `syncDocumentaryCorpus`
contract. This does not automatically revalidate every business conclusion.

### Event-driven freshness

`projectSearchModule` now enables Linux inotify directory watches. For manual
composition use `installDiscovery(..., liveRefresh = true, eventRefresh = true)`.
Events are consumed at the next search/context boundary, not by an autonomous
background thread. Only directories reached through authorized discovery are
registered. A bounded nonblocking drain treats every event as a dirty hint.
Partial coverage keeps preparing; no events for a second triggers a periodic
fallback scan. Unsupported platforms, watch failures and directory limits
fall back to preparation at every projection. Live path/revision checks are
still authoritative. Watch handles close on release; no event payload is sent
to the LLM.
