# Relevant context for an ordinary agent

The context helpers reuse `ContextFragmentStore`, the targeted passage selector,
`assembleDecisionContext`, the evidence ledger and the ordinary `ContextManifest`.
They require neither Code Zero/Deep, a vector database, SQL nor a service.

The ordinary agent path is `import nimagent` and `agent.replaceContext(sources, 2048)`.
The main façade exposes the helpers and binding. The optional `nimagent/context`
namespace exposes preparation/storage helpers without importing the agent runtime
or provider adapters. Preparing a selection takes a few lines:

```nim
import nimagent
let sources = newAutonomousContextStore()
discard sources.putContextSource("handbook.md", "Title\nRETENTION_DAYS: 400\n")
let request = sources.contextRequest("What is RETENTION_DAYS?", 2048)
let prepared = request.prepareContext()
doAssert prepared.ok
```

For an agent with its own tools/provider, bind the same store once:

```nim
# agent is an ordinary Agent created by newAgent(...).
agent.replaceContext(sources, maxContextTokens = 2048)
# let result = agent.runSync("What is RETENTION_DAYS?")
```

`replaceContext` replaces the primary selection factory. The historical
`useContext` name does the same. To keep the primary selection and add an
independent source, attach its fragment under a unique contributor ID.

```nim
let notes = newAutonomousContextStore()
let label = notes.putContextSource("labels", "Edition N4.", scope = "desk")
agent.addContextSource("labels", notes, label.fragmentId,
  revision = label.revision, allowedScopes = @["desk"], required = true)
```

Omit the revision to follow the current edition. A required missing, stale,
denied or incomplete fragment suspends generation before the provider receives
the decision. Use `contributorIds` and `removeContributor` between runs.

To require a specific result from passage retrieval, attach its exact pin on
the discovery index that produced it:

```nim
agent.addContextSource("selected", index.passageStore(), hit.exactPin(),
  required = true, allowedScopes = @[root])
```

Admission checks the contributor, fragment, revision and every requested line
after final budget trimming. The manifest records `completeLines` for a fully
rendered interval and `completeSource` for a fully rendered document. After a
file changes, select its new revision before running the task again.

With the optional vector module, `addPrecomputed` and `addDocument` insert a new
ID or supersede its previous edition. `getDocument(id)` selects the current
passage. Supplying its content revision also permits a historical read.
`ingestText` replaces a chunked source after all embeddings are ready, including
retiring surplus chunks. Its passage URIs are `sourceId#chunkIndex` and share
the digest of the ingested edition. Old exports without that digest use each
passage's text digest.

The agent uses the primary selection's scopes for vector retrieval (default
`context` without a primary selection), and excludes forbidden data subjects
before ranking. Host-supplied vector metadata may label a passage with
`scope` and `dataSubject`. Ranked passages go through the decision assembler
under its global budget. Inspect `includedFragments` for the revision, URI,
scope and lines actually sent. `preparations["sdk:vector"].status` describes the
search before budget selection: `matched`, `empty` or `unavailable`. Optional
retrieval can be unavailable while the agent still answers. The host can use
`searchOutcome` directly. For a directory corpus, `searchCorpusSources` reports
`code == "ok"` even for zero matches; a failed enumeration or file read carries
the corresponding error code alongside any partial matches.

For `runSync`/`runResult`, the factory selects against the latest user request
before every inference. The
ordinary runtime retains conversation/tool pairs, reserves their budget, records
its manifest and continues to dispatch tools through the existing controls. No
new inference loop is introduced. A custom `contextRequestFactory` can refresh
sources through authorized application readers before returning its request.

For a **local calibrated sub-task** (micro-patch on an extract, ranking, intermediate
objection, or a simple non-rule choice), build a dedicated request with only the
needed excerpts, constraints and options:

```nim
import nimagent/context
let request = localCalibratedContextRequest(
  [LocalCalibratedExcerpt(id: "excerpt:fn", text: "proc add(a, b: int): int = a - b\n")],
  "Propose one micro-patch that fixes the return expression.",
  1024,
  constraints = ["Keep the signature"],
  options = ["a + b", "a - b"],
  outputFormat = "single Nim statement")
let prepared = request.prepareContext()
```

That helper never selects a provider and never falls back from an unavailable API.
Final synthesis of a full journey stays with the journey's intended provider/model.

A procedural policy can use the same ordinary `contextRequest` with
`decideRequestDecisionContext`; explicit specialized decision contexts retain
their own mandate and continuity. Binding is not a second procedural runtime.

`prepared.messages` and `prepared.toolsSchema` are one inference snapshot.
`prepared.manifest.includedFragments` gives source URI, content revision, selected
line ranges, artifact reference and selection reason. `omittedFragments` gives
omission reasons such as a superseded revision, forbidden scope or lack of budget.
The manifest is persisted as the existing `srkContextManifest` record when a
`Session` with storage is supplied to `prepareContext`.

`putContextSource` derives the revision from the full SHA-256 of the supplied
content. The URI is an identifier, not an instruction to fetch a URL or read a
file. After an application or a registered workspace tool reads changed bytes,
call `putContextSource` again. Each preparation searches the store's latest
versions; there is no cached selected passage. Prior versions remain addressable
and prior prepared messages/manifests are not rewritten. A supplied evidence
ledger invalidates conclusions dependent on a changed revision using the existing
store contract. A supplied session participates in summary invalidation too.

`maxContextTokens` is the total configured window. The shared assembler subtracts
an output reserve and budgets system/user messages, tool schemas, provenance and
untrusted-data envelopes. The requested `reservedOutputTokens` defaults to 512.
The effective reserve follows the existing SDK rule: explicit provider
`options.maxTokens`, otherwise the request reserve, capped at one quarter of the
window. Read `manifest.reservedOutputTokens` and `usableInputBudget` for the
actual allocation. A preparation that cannot retain its indispensable context
returns `ok = false`, an explicit failure code and no messages.

The budget is **estimated input tokens**, not provider billing tokens. Counts go
through the injectable `TokenEstimator` contract (default `content-class-v2`:
identifiers, literals, prose words, punctuation/operators — deliberately
over-conservative). Without a provider, or when `provider.tokenEstimator` is
unset, that default is used. A host may inject an estimator on the provider
(including `newExternalTokenEstimator` or the explicit named
`newLegacyCharDiv4TokenEstimator`); nothing external is active by default and
no network call is made. Four fixed tokens per message plus tool-call/image
overheads remain. These estimates aim at decision stability, not exact model
tokenizer parity. The manifest records the final estimate of the prepared
messages and selected schema. See [qa/token_estimator.md](qa/token_estimator.md).

Pass `allowedScopes`, `forbiddenDataSubjects`, `ledger`, `session` and `toolsSchema`
when needed. For advanced pins or observed relations, modify the returned ordinary
`DecisionContextRequest` and use `prepareContext`; no separate request type or
selection runtime is introduced. `request.conversation` can carry the existing
`BuiltContext` when a host prepares history explicitly; the agent binding supplies
that history and its manifest through the common runtime. A prepared JSON tool schema is detached from the
caller's mutable JSON nodes.

The fixture tests exercise a decisive line after line 130, unchanged snapshots
while a simulated provider is pending, a source update and ledger invalidation,
explicit omission reasons and budgets including schema/envelopes. The provider
only captures bytes; this is not evidence of improved model reasoning or a user
pilot. Installed consumer composition is qualified separately by mission Q.

The generic binding gives selected evidence priority over optional completed
dialogue when both cannot fit. It retries the same history builder with fewer
whole completed turns, preserving the active turn and tool-call pairs. Only the
final preparation is persisted; omitted turn IDs remain inspectable. If the true
indispensables cannot fit, the run suspends with the explicit budget code.

After reopening a session, the host reattaches `useContext` and the authorized
source store; the callback is application configuration, not serialized state.
The pure namespace does not import the runtime, SQL or a concrete provider. In
standard builds legacy async compatibility still parses stdlib HTTP; the offline
profile is the qualification without HTTP/OpenSSL.

For workspace recipes, a verified `searchDiscovery` symbol or content hit can
include `readRef`. Pass it directly as `fragmentId` to
`read_context_fragment`, with the hit's absolute source line and a sufficient
line count. This works even when catalogue insertion is disabled; the same
host-owned map binds the reference to a particular edition and scoped reader.
A relative path alone is not a read reference, and a declaration range may
not cover its implementation.

### Reactive catalogue ranking (explicit experiment)

Within a code file, this mode also places mission-relevant symbol names
ahead of unrelated declarations, so a late declaration can be visible despite
the symbol limit. It does not broaden permissions or add a read.

The default catalogue ranking is unchanged. For opt-in, use the same
declarative workspace or documentary module with
`catalogueRanking = CatalogueRanking(mode: crmReactive)`. The first
decision is still lexical when no feedback is available. During a ReAct
run the ranker keeps the original mission wording (not a synthetic
metacognitive reminder), up to eight hits of the last settled ranked
search and the last confirmed paginated read. Exact current fragment ID,
revision and source URI must match an already-authorized candidate.
No source from a prior run, unresolved or refused action, externalized
result or missing/overridden session receipt contributes a feedback score.
A read is a weak tie-break, not proof of usefulness. No extra inference,
search, file access, pins or authority are introduced. A fresh catalogue
may change the prefix; a search hit is not a cache hit.

For example, the only non-default ranker in the consumer's declaration is:

```nim
import nimagent

let agent = newAgent(config = applicationConfig(workspaceTools = false,
  modules = [projectSearchModule("./workspace",
    catalogueRanking = CatalogueRanking(mode: crmReactive))]))
```

The [standalone executable example](../examples/harnesses/code_reactive.nim)
accepts tasks via CLI or TUI without embedding a test mission.
The documentary module accepts the same ranking option. A document has
a revision-bound read signal, even without a ranked search tool. The
ordinary lexical and learned policies keep their original scoring
features. All modes can expose new bounded numeric observations to the
host diagnostic collector; learned-policy training remains versioned and
does not implicitly consume them.

For a single multi-step mission, opt in to the experimental progressive
ranking with the same constructor and
`catalogueRanking = CatalogueRanking(mode: crmProgressive)`.
It retains verified exact-edition pager coverage within the current run and
favours relevant unread sources or declarations over already fully covered
ones, without removing their references. See
[code_progressive.nim](../examples/harnesses/code_progressive.nim) for a
standalone CLI/TUI harness. This is not a new default or a learned policy.

A coding harness can combine catalogue discovery with revision-checked work
tools using ordinary modules, with no role-specific constructor:

```nim
import nimagent

let agent = newAgent(config = applicationConfig(workspaceTools = false,
  modules = [projectSearchModule("./workspace",
    catalogueRanking = CatalogueRanking(mode: crmProgressive)),
    projectEditModule("./workspace", @["src/main.nim"])]))
```

The existing [work tools](work_tools.md) grant edits only to explicitly
declared paths and optionally approved commands. The
[code_work harness](../examples/harnesses/code_work.nim) keeps agent
composition separate from tasks and observers. Progressive coverage binds
complete work-tool reads to the current source edition and workspace; after
a verified edit the new edition is no longer treated as already read. The
latest committed `workSearch` also supplies bounded exact-edition ranking
feedback (first eight distinct matching files). This is local prefix feedback,
not semantic vector search or a neural runtime policy. The optional
[offline delayed outcome observer](qa/catalogue_comparison.md#c05u--delayed-outcome-supervision-offline-optional)
is explicitly invoked outside the agent; NimML is not a default dependency.
