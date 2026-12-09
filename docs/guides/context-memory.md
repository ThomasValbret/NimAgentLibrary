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

## Optional generic cognition (G01/G02)

Import `nimagent/cognition` and compose `cognitionModule()` in
`buildConfig(modules = [...])` or `roleConfig(..., modules = [...])`.
Pass that config to `newAgent` or `buildAgent` (via AgentOptions).
The module installs even in a headless agent; duplicate instances are rejected.
For an existing idle agent, `agent.attachCognition()` remains available. The same execution loop selects an advisory method at each decision:
direct, decomposition, deduction, abduction, induction, analogy, exploration,
research, critique, synthesis, or verification. The host can restrict the
catalogue and inject a trusted local `CognitiveClassifier`; direct is the
mandatory fallback. The default classifier is a bounded bilingual lexical
baseline, not a semantic intent model. Only one primary recipe and an optional
complementary verification after an observed tool response are admitted.
The method card exposes trigger, inputs, steps, result, fallback and stop;
none schedules a supplementary inference or grants tools.

The decision assembler counts the advisory instructions against the ordinary
context budget. The manifest and journal record method identifiers and reason,
not hidden reasoning or raw task text. Roles, retrieval, adaptation behavior
and procedural decisions remain independent. Explicit host attachment is
required on reopening; this is not a new durable workflow or a multi-model
debate engine. An observed tool reply is not necessarily independent evidence
of success. Actual goal/candidate verifiers and security checks retain their
existing authority. Use `agent.detachCognition()` only at an idle, reconciled
boundary. Deterministic fixtures qualify selection and integration, not
language-model performance improvements.


### Intent selection: deterministic baseline and optional local semantic vectors

The default selector uses bounded whole-token bilingual phrases and combinations
of premises, speech acts, comparison and requested actions. It is not a learned
semantic model. A host that needs actual semantic similarity can supply an
explicit local embedding function:

```nim
# localEmbed: host-owned proc(text: string): seq[float] {.closure.}
let classifier = semanticCognitiveClassifier(localEmbed)
let cfg = buildConfig(modules = [cognitionModule(classifier = classifier)])
```

The semantic selector embeds eleven fixed bilingual method prototypes during
composition, compares one bounded task vector by cosine similarity, and abstains
on a weak/ambiguous/invalid match (falls back to the compositional rules).
No embedding provider or model is selected implicitly. The callback must be
trusted, local, bounded and side-effect-free; any host cost is outside SDK
inference accounting. Do not wrap paid/unaccounted provider calls in it.
Policy restrictions and structured blockers/contradictions still take precedence.
The manifest records selector, primary method, optional similarity/margin and
verification flag; similarity is not a calibrated probability. The vector
contract tests use synthetic vectors, not proof of quality of a real embedder.
