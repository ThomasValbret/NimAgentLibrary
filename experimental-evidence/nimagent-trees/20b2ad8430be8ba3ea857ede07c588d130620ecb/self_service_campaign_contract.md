# Self-service campaign contract

A campaign is operated by a human with one command, not by a coding agent.
This document is the acceptance specification for the complete lifecycle.
The [operator guide](self_service_campaign.md) describes the executable offline
and live paths, frozen historical adapter, durable accounting and verified
publication. This contract remains the acceptance specification: implementing a
path does not establish a successful real-provider campaign. Preparation tests
use explicit simulated providers; the target host repeats every required gate
before it can make a real model request.

## Operator interface
- One canonical entry point: `nimble campaign --live` runs the active frozen manifest;
  no arguments retain the offline-only default for compatibility.
- `nimble campaign --live --campaign-version:v3` retrieves the immutable historical harness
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
- `--campaign-version context` selects the opt-in [context comparison](context_comparison.md):
  two substantial corpora, full/composer admission, fixed react, three successive
  questions and two matched rounds. Quality verdicts are independent of cost.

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
assignments; support literal quoted values and blank separators without shell
interpolation. Missing keys currently stop explicitly, without falling back to
another project. Any future interactive entry must disable echo. Persist only with user permission
in a private directory/file (0700/0600), outside the repository. No keys in argv,
logs, traces, Git, model context or reports. Do not copy the source file to the
checkout. Preflight checks availability without paid inference; actual credential
rejection halts the affected provider explicitly. Only the host gateway holds
required real keys; SDK workers receive a synthetic loopback token. Offline and
Git processes receive no model credentials.
The OS decides key-file access; no UID/mode gate, chmod or copying is imposed.
The legacy `--allow-shared-key-file` option is accepted without changing policy;
regular-file selection, OS readability and exact project scoping remain.

Ollama Cloud availability uses an exact, unique name match in its direct API
catalogue. Preserve the reported 12-hex catalogue identifier as a short marker,
or a full SHA-256 as such, and distinguish an absent identifier. Never fabricate
a full hash from a short marker or silently substitute a local `-cloud` alias.
Malformed metadata remains a refusal. A metadata-only compatibility correction
may resume an already qualified SDK with separate operator provenance while
preserving its original plan, qualification receipts, inference path and budget.

## Lifecycle
Acquire an exclusive campaign lock. Verify clean tracked SDK/harness revisions
and dependencies. Resolve and pin all historical sources. Compile, run every
offline SDK test with per-process deadline and complete aggregate reporting,
freeze the source/catalogue/model/budget plan, then test oracles with positive
and negative controls and validate the effective SDK policy. No paid calls if
any required gate fails.
For the context comparison only, `--reuse-offline-from` may verify an unchanged
SDK qualification instead of repeating its 147 native commands. All historical
receipts, hashes, source identity and allowed changes are checked; current
campaign Python and context worker controls still execute. Derived reuse evidence
is separate from old execution receipts and does not qualify the code oracle.
Run in fresh isolated workspaces, checkpoint atomically after each attempt,
reserve durable request and cost ceilings before every provider POST, including
retry. Preserve in-flight unknown reservations after crash; do not silently replay
uncertain attempts or reset budgets. Record progress, failure class, provider
usage and elapsed time. Resume missing work automatically where safe; unknown
effects remain explicit and require reconciliation or a recorded terminal
indeterminate verdict. Validate receipt identities and all expected traces.
Separate business correctness, format, completion, security, budget, transport
and invalid-harness outcomes. No post-hoc changes to historical scores.
Context live execution continues a completed predecessor using
`--carry-budget-from`, including unresolved reservations. Only one successor may
claim a predecessor's remainder. Invalid provider configurations stop their lane
after one rejected physical POST; they are not model quality failures.
An explicit named `--budget-allowance` may set a newly authorized available
amount for its provider. Its cumulative cap is inherited accounting plus that
amount; existing usages and unresolved holds remain intact. Record the preset,
currency conversion and applied identifier in the frozen lineage. The same
identifier cannot be applied again to any descendant. Resuming the same child
does not recreate available funds. Other providers retain their authorized caps,
and the single-successor rule still applies. Without this opt-in, no new
allowance is granted. The EUR 5 OpenAI authorization and operator commands are
documented in [the context guide](context_comparison.md#explicit-available-allowance-authorized-on-13-december-2026).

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

## Required controls before live execution

- The VPS libcurl failure is reproduced and fixed in #197: recognize only the
  known socket creation flags before comparing SOCK_STREAM. The VPS reports
  148/148 offline commands on the resulting tree. No SSRF or redirect weakening.
- `test_builtin_tools` now bounds server acceptance and tests missing connections.
  The offline launcher bounds every listed SDK test process; inspect other
  transport fixtures if a further timeout establishes a defect.
- Version the targeted R3, K10, X1 format/content reading and C2 parent rsPartial
  contract. Keep K8 content failures. R4 reviewOnly is ineligible for research
  finalization in the frozen v3 configuration; do not mutate that old SDK or
  silently mark the invalid configuration successful.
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
