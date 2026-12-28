# Self-service campaign contract

A campaign is operated by a human with one command, not by a coding agent.
This document is the acceptance specification for the complete lifecycle.
The first executable stage is the [offline prequalification launcher](self_service_campaign.md):
bounded SDK tests, verified resumption and project-scoped credential checks.
Live orchestration, historical harness replay and result publication remain
separate work; this specification does not claim their implementation.

## Operator interface
- One canonical entry point: `nimble campaign` runs the active frozen manifest.
- `nimble campaign --version v3` retrieves the immutable historical harness
  and SDK revisions in isolated Git worktrees automatically; no manual checkout.
- `--plan` and `--offline` perform zero paid calls. `--resume` is implicit for
  an unfinished matching campaign. A completed campaign is not replayed unless
  `--new` is explicit. `--publish-only` never calls a model.
- The active manifest specifies cases, actual architecture configurations,
  model/provider mappings, repetitions, order, ceilings, timeouts and publication
  destination. No guessed prices or silent fallback. A missing cost bound requires
  a preapproved explicit ceiling policy before any paid request.
- A single interactive confirmation of the frozen plan is permitted; a saved,
  explicit matching authorization permits noninteractive use. No coding agent.

## Credentials
Read only OPENAI_API_KEY and OLLAMA_API_KEY, scoped to this project. Quentin's
2026-12-11 clarification supersedes generic environment-first resolution:
`.yek` separates projects to attribute costs to their respective budgets.
Accept explicit NIMAGENT_ or NIMAGENTLIBRARY_ environment prefixes, then the
exact `nimagent` or `nimagentlibrary` section of /home/work/.sec/.yek. Ignore
generic provider environment keys; never fall back to another project or to an
assignment outside the selected section. Reject ambiguous aliases/duplicates.
A future private persistent store must preserve this same project identity.
Parse assignments as data, never source or eval a file. Reject ambiguous duplicate
assignments; support literal quoted values without shell interpolation. Prompt
without echo only for missing required keys. Persist only with user permission
in a private directory/file (0700/0600), outside the repository. No keys in argv,
logs, traces, Git, model context or reports. Do not copy the source file to the
checkout. Preflight checks availability without paid inference; actual credential
rejection halts the affected lane explicitly. Only pass required keys to live
provider processes; offline and Git processes receive no model credentials.

## Lifecycle
Acquire an exclusive campaign lock. Verify clean tracked SDK/harness revisions
and dependencies. Resolve and pin all historical sources. Compile, run every
offline SDK test with per-process deadline and complete aggregate reporting,
test oracles with positive and negative controls, validate effective policy and
catalog, then freeze plan. No paid calls if any required gate fails.
Run in fresh isolated workspaces, checkpoint atomically after each attempt,
reserve durable request and cost ceilings before every provider POST, including
retry. Preserve in-flight unknown reservations after crash; do not silently replay
uncertain attempts or reset budgets. Record progress, failure class, provider
usage and elapsed time. Resume missing work automatically where safe; unknown
effects remain explicit and require reconciliation or a recorded terminal
indeterminate verdict. Validate receipt identities and all expected traces.
Separate business correctness, format, completion, security, budget, transport
and invalid-harness outcomes. No post-hoc changes to historical scores.

## Publication and cleanup
Export allowlisted, sanitized receipts, aggregate report and provenance to a
dedicated results branch (qa/live-campaigns or configured equivalent), never
main. Verify secrets against actual loaded key values plus generic credential
patterns before staging. No raw HTTP payloads or unreviewed private workspace
contents. Use explicit paths, no git add -A, no force push. Verify remote commit
and receipt hashes before deleting campaign-owned temporary files. Failed push
retains data and resumes publication without inference. Never delete unrelated
files, credential sources, historical evidence or unknown attempts.
Keep a small durable local completion record. Git history retains old scenario
versions; only active or explicitly scheduled comparison manifests belong on main.
Permanent unit/integration/regression tests remain on main.

## Required fixes before live execution
- Identify the original VPS libcurl failure from the new numeric phase/code
  diagnostics; it was not reproduced on the development host. Do not disable
  SSRF checks or redirect policy.
- `test_builtin_tools` now bounds server acceptance and tests missing connections.
  The offline launcher bounds every listed SDK test process; inspect other
  transport fixtures if a further timeout establishes a defect.
- Correct R3, K10, X1 format vs content scoring, C2 parent rsPartial contract;
  analyze all K8 failures and fix R4 invalid_research_next finalization.
- Re-score historical receipts separately with versioned oracles; retain originals.
- New active experiment: eight actual SDK ablation configurations, matched
  budgets and tasks; cover real coding with hidden tests, research, memory
  across processes, procedural acquisition/reuse and interruption/resume.
- Verify the launcher itself with fake transport, fake credentials, interruption,
  exhausted budget, rejected credential, failed pretest, failed push, secret
  leak, duplicate execution and cleanup boundary tests, at zero API cost.

## Definition of done
A human on the target Linux host can run the single command with existing
credentials and no coding agent, including historical replay. Show a real
zero-paid end-to-end rehearsal through publication to a controlled test branch,
resume and cleanup, then a separately authorized bounded live campaign.
Do not declare completion from this specification or a compile-only CI.
