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
