# Plan: accessible agents and frontier model execution

Base: `5610a9aff9d28498c5337e220490323e5164396a`. One additive implementation lot, no tag or version changes.

## Design

The SDK should own mechanical work (permissions, discovery, assembly, tracing,
checkpoint recovery and verification). A language model should spend its inference
on decisions and difficult reasoning, not reconstructing its runtime. Convenience
must not secretly grant tools, select a paid provider, execute an installation,
expand a filesystem root or create a separate scheduler.

Three levels:
1. One explicit provider and a bounded assistant, including a pure offline route.
2. Opt-in recipes for a scoped read-only project assistant and a code assistant
   bound to explicitly modifiable files and approved commands. Reuse the existing
   tool registry, discovery, retrieval and WorkEditor. No parallel runtime.
3. `AgentOptions` / specialized imports remain the escape hatch for experts.

Frontier capacity must be model- and endpoint-specific, not guessed from a
marketing name. First lot: explicit declared joint input/output window and output
limit, full output reserve (no 25% clamp in the opt-in path), independent provider
copy, refusal of larger/uncapped per-request output, existing native effort field
only when explicitly supported by the adapter. Existing defaults stay compatible.
The host supplies an actual capacity declaration, its evidence, and an output cap
that the selected model accepts. The estimator remains an estimate.

## Follow-on work, not claimed by this lot

- ModelProfile-backed qualified capabilities and native metadata discovery with
  model/endpoint identity, separate input/output limits, tokenizer and modality
  capabilities; unknown facts stay unknown. No unverified remote catalog fallback.
- Protocol-specific native reasoning: OpenAI Responses vs Chat Completions,
  Anthropic adaptive thinking/effort and preserving opaque thinking blocks,
  Gemini thinking levels and opaque thought signatures in tool-call continuation.
  Never reduce these to a single generic prompt string or synthesize private thoughts.
- Separate reasoning effort, output budget, wall time and request/cost ceilings.
  Reflection only on meaningful triggers: failed independent oracle, contradictory
  evidence, repeated tool refusal, or explicit difficult task; bound retries.
  Do not add a mandatory judge inference to every answer.
- Qualify real multi-turn tool calls, streaming, signatures, context compaction,
  truncation, refusal, retry accounting and cache use on each provider. Compare
  task success, total input/output/reasoning tokens, latency and external effects
  with fixed fixtures and an explicitly authorized real-model budget.
- Durable project recipes, portable filesystem policy and full code missions with
  independent publication oracle; no implicit persistent/shared memory or write
  permission in a convenience constructor.

## Validation

Compile public consumers and run bounded constructors / strict output reservation
tests with Nim 2.4.0, no paid requests. Verify default behavior remains unchanged,
duplicate/implicit permissions are refused, filesystem write authority is absent
in the project recipe, code recipe requires exact modifiable files, large output
reserve is honored and an oversized request is refused before provider send.
Preserve existing README installation acceptance blocks and link the full DevOps
inventory rather than reproduce it in the first screen. Independent review before
merge; record actual CI status separately from design.

## Correction de direction (2026-12-04)

Le propriétaire rejette les constructeurs spécialisés par métier. Les primitives
sont conservées mais deviennent des modules de configuration assemblés par
`roleConfig` et les constructeurs génériques. La décision ci-dessus remplace
les recettes sous forme de constructeurs, sans modifier la preuve historique.
