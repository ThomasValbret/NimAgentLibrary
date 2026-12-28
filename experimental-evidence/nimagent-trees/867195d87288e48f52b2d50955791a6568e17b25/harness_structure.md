# C06u — observed harness structure and matched phase/architecture panel

## SDK contract

The optional diagnostic `inspectHarnessGraph(agent)` (import
`nimagent/diagnostics`, or compile the ordinary facade with `-d:withDiagnostics`)
reads the assembled Agent. No prompts, source paths, model IDs, provider
credentials or arbitrary user-controlled identifiers are exposed. It calls
neither model nor custom contributor or role callbacks.

- Nodes describe real attached SDK subsystems, registered tool groups,
  successful construction module installations, cognitive policy,
  role/context sources, hooks, storage and control bindings.
- Edges describe observed bindings, declared tool registration, and the
  actual net change in registry/contributor counts during module installation.
  Net changes are not exclusive ownership. A tool group is a declared contract,
  not a claim that a callback is equivalent to another implementation.
- SDK-installed subagent tools describe declared child endpoints and inherited
  vs explicit provider selection. They do not describe an uninstantiated
  child's internal topology or claim that delegation was exercised.
- User-supplied operator modules, arbitrary closures and tools remain opaque.
  This is a structural observation, not an AST reconstruction or a proof of
  behavior. The diagnostic is not in the agent's inference/context hot path.
  An ordinary module attachment records only bounded structural facts, without
  snapshotting a graph or running diagnostics by default.

The existing experiment observer calls this SDK diagnostic before and after
each actual agent execution, without adding code to consumer harness sources.
The proof publisher strictly validates the closed graph vocabulary and verifies
the originating result hash. Depth 2 exports `harness-structures.json` (unique
graphs plus before/after hashes for each trial, unknown when unavailable);
depth 3 includes those observed snapshots alongside each complete trajectory.
The existing descriptor includes the initial `structure_sha256` when observed;
legacy fingerprints remain unchanged. The offline learning reader verifies the
graph and snapshot hashes before consuming a new trace. No older graphs are
invented and no neural weights are trained or installed by this lot.

## 534 — catalogue and cognition at fixed position

The 533 panel found large model-specific differences for handoff and recovery.
Budget hints were substantially better than standard overall in that run,
while forced reports sometimes suppressed otherwise viable continuation.
The next matched design isolates just the budget hint intervention and
the action-silent stage intervention; it does not promote either by default.

- Four cloud models: DeepSeek V4.1 Flash, GPT-OSS 120B, Gemma 4 31B, MiMo V2.6 Pro.
- Two architectures: ReAct, Review.
- Two actual editor harnesses: Hashline and declared strategy.
- Four arms: omitted, handoff, recovery-only, action-silent. Non-omitted
  catalogues stay before history; the content/presence changes by cycle stage.
- Two effort modes: standard and budget hints alone.
- Four existing repair cases (3 Python, 1 TypeScript), two corpus repetitions.
  All cells preserve the same task and oracle within a matched block.
- 32 independent SDK-only harness sources; 1024 trials, 16384 maximum
  physical POSTs, 20 USD maximum, 10 concurrent tests and independent
  10-model-call capacity through Omnitest's existing pool.

The panel retains the exact 533 case families and common configurations;
the improvement is architectural comparison, not greater task difficulty.
Long autonomous workflows and actual shell/subagent missions need a separate
factorial design with corresponding independent endpoint/child traces.
Do not infer their behavior from this benchmark. Preparation compiles the
worker once and adds real scripted Review + action-silent + budget-hints
controls for both editors, with zero cloud requests.
