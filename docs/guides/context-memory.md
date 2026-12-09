# Context, memory and documentary evidence

Separate four concepts: conversation/session state; retrieved fragments; evidence of sources; durable memory entries. Do not equate any of these with the entire model context.

| Need | Compose |
|---|---|
| Bounded prompt and history | Core context builder, compaction, task assembler, context manifest |
| Scope project files and symbols | `nimagent/workspace/scopes`, `nimagent/discovery` |
| Retrieve passages | `nimagent/retrieval` lexical/hybrid; optional vector memory or embedding preparation |
| Admit selected content | `nimagent/context/selection`, host priorities and fragment budget |
| Keep editable memory | `nimagent/memory/editable` with scope, IDs and revision checks |
| Admit memory proposals | `nimagent/memory` candidate/write-gate/commit adapter; explicit host decision |
| Documentary evidence | `nimagent/context/corpus`, citable snapshots, ingestion and citation verification |

The current source is read again when required by revision checks; a citation is not merely generated text. Missing or withdrawn sources, budget clipping and unadmitted passages must be represented honestly. An embedding provider may incur costs; lexical retrieval can run offline. Persisted session state and separately scoped durable memory have different lifetimes; sharing is explicit.

Read [context selection](../context_selection.md), [targeted-context recipe](../targeted_context_recipe.md), [editable memory](../editable_memory.md), [memory candidate contract](../contracts/memory_candidates.md), [citable snapshots](../contracts/citable_snapshot.md), [document ingestion](../contracts/documentary_ingestion.md) and the [retrieval consumer](../../tests/consumers/retrieval/README.md).

## Independent recall axes (C03)

Use `store.contextRequest(question, maxContextTokens, facets = @["first need", "second need"])`
when a trusted host knows the independent recall needs of a composite task.
The original question remains the goal. The optional `agent.useContext` binding
recognizes multiple explicit question marks by default; set
`decomposeQuestions = false` for literal single-query behavior. The deterministic
split is not semantic planning and makes no additional inference.

Each axis queries the existing store under the same allowed scopes, subject
exclusions and revision policy. At most six axes, eight hits per query, and
32 queued search candidates overall (or the lower explicit original query
limit). Round-robin candidate order gives distinct needs a chance before
more results from a dominant axis. Explicit primary exact signals are searched
first; otherwise the original full query is a supplementary last axis.
Different axes may retrieve distinct windows of the same source revision.
Existing pins, links, authority checks, range deduplication, and final budget
admission still apply; a search hit is not proof of coverage.

`ContextManifest.facetSearch` records per-axis returned, queued and finally
admitted counts, including zero-hit axes. It does not duplicate question text
or assert semantic coverage. Deduplicated shared ranges may satisfy more than
one axis but are counted only under the axis that supplied the admitted range.
No automatic embedding request, new index or new agent constructor is introduced.
