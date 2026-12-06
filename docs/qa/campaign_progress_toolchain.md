# Live campaign follow-up — progress and toolchain integrity

Baseline: main 1be127b3041dcb4e2a27d4072ac8c275bf5fffa5; evidence in
[PR #160, 636c11a](https://github.com/ThomasValbret/NimAgentLibrary/tree/636c11afcc69c129bfafd68418959614dbaf0c5f/docs/qa).
Preserve those receipts, including failed attempts. This change does not
rewrite the campaign's source evidence or count a new live run.

## Reclassified outcomes

| Test | Execution / artifacts | Functional verdict |
|---|---|---|
| Simple search | 2 search and 2 acquire calls, limited controlled corpus | Partial evidence |
| Deep research label | 9 inferences, 32 searches, zero acquisitions; abandoned answer | Failed investigation; generic ReAct, not evidence that researchModule was called |
| Documentary | First request rejected, then 5/6 (OCR path), then 6/6 after path adaptation | Final fixture fields pass; local HTML read, not independent HTTP discovery |
| Snake | 5 Nim sources, Nimble file, README, two goals in same session | Unverified build/runtime; compiler inaccessible in shell |
| Servers | Source files produced | Unverified build/runtime |
| Essay | 22,715 Unicode characters after continuations | Length threshold passed; autonomous single-turn quality not established |

A reported rsCompleted is a valid protocol termination, never by itself
a functional pass. Distinguish transport, execution, artifacts and
independent verification. Do not equate repeated retrieval calls with
an investigation or files with a playable program.

## Opt-in read stagnation

```nim
var cfg = defaultConfig()
cfg.maxRepeatedReadTurns = 3
```

Zero (default) disables the policy, preserving existing applications.
2..32 selects the number of consecutive identical observation sets
(including the first turn). Applies to ordinary ReAct and its use after
planning, including parallel read batches. It fingerprints the raw results
of completed explicitly read-only tools, includes the tool identity, and
compares deduplicated order-independent sets. Different request IDs,
query arguments, limits and order alone do not count as progress.
New observations reset the streak; mixed or effectful turns, failed calls
and nonclassifiable/oversized sets are not counted. The guard deliberately
does not infer equivalence of semantically similar text, identify cycles
of alternating observations, or classify repeated effects as safe.
Intentional polling applications should leave the guard disabled or choose
a suitable policy. Max steps and session budgets still apply independently.

After the final read batch has settled and all protocol messages are
persisted, the runtime records a metadata-only policy decision and returns
rsSuspended / repeated_read_observations with checkpoint and usage.
No extra model call, artificial answer, automatic tool replay or
permission change. The guard retains only the previous digest and counter
between turns, resets at a new run, and does not transmit the digests.
It is a conservative stop, not a semantic search strategy. An application
may review the evidence and resume explicitly under its existing authority.
The optional researchModule still owns its adaptive search/reading loop.

## Explicit toolchain environment

The native shell intentionally starts with PATH=/usr/bin:/bin, not the
parent process PATH. Installing Nim into a user directory does not make
it available to an agent with the default shell policy. Before attaching
a Linux shell, the trusted host can explicitly provide its toolchain:

```nim
import std/[os, json]
import nimagent/tools/shell

# Fixed host-approved paths; never derive from model data or untrusted repo.
var policy = ShellPolicy(modes: {smArgv}, allowSubdirectories: true,
  environment: @[("PATH", "/opt/nim/bin:/usr/bin:/bin")],
  authorize: proc(req: ShellRequest): bool =
    req.executable in ["nim", "nimble"])
let preflight = shellToolchainPreflight(policy, ["nim", "nimble"])
if not preflight["allResolvable"].getBool():
  raise newException(ValueError, "Provision the selected toolchain first")
# agent.attachShell(projectRoot, policy)
```

This checks the exact configured PATH with the native executable resolver
and reports names/statuses, not environment values. It executes nothing.
Custom executors (including isolated/remote executors) remain unassessed;
path resolution is not an attestation of successful launch, dependency
availability, kernel permissions or authorization. Independently run
version/build/smoke commands using the permitted executor. The host chooses
the directories and additional variables; do not copy all parent env or
automatically broaden executable permissions. No auto-installation.
An empty cwd is a workspace-root alias just like "." or omission, subject
to the existing workspace identity and authorization checks. Unsafe,
hidden, symlink or escaping paths remain refused. Missing executable
receipts contain a stable launchCode and diagnostic hint, not an instruction
to bypass the host policy. The default executable search remains restricted.

## Use the existing goal oracle

Do not add a competing goal system. The existing GoalVerifier and
GoalAttainment already distinguish gaFinalAnswerReceived,
gaUnverifiable, gaSuspended and gaVerifiedSuccess. A passing verifier
without a current proof reference is unverified. A suspended run cannot
invoke the final-answer verifier. The application must actually execute
its acceptance oracle and bind the receipt to the exact candidate state.
A source file, README, model assertion or launch attempt is insufficient.

For the next live campaign:
- retain the exact SDK SHA and executable harness source, host configuration
  and tool schemas (scrub credentials and private content);
- preflight Nim/Nimble using the same shell policy and run version checks;
- use actual build and runtime tests (Snake movement, collision and score
  persistence; servers GET/POST and durable registration) against the
  actual candidate, with negative controls and independent proof receipts;
- qualify the dedicated research module with the existing
  [research qualification runner](research_qualification.md) cases A/B/conflict
  and a distinct public web run. Invoke research-deep via the declared
  control, not a generic ReAct prompt labeled deep. Capture decisions,
  acquisitions, citations, manifests, coverage and verified conclusion;
- separate OCR path and provider adapter qualification from harness-local
  repairs; move the web-only facts out of the readable local tree for the
  network discovery test;
- keep terminal and browser interaction results distinct.

## Regression scope

test_run_result: sequential and parallel repeated read sets, reordered
calls and changed parameters, new observations, disabled policy and
invalid configuration. test_autonomy_goals: completed but unverified,
host proof, missing proof, suspended goal and no verifier invocation.
test_project_tools (Linux): explicit PATH vs parent PATH, missing
executable diagnostic, root cwd aliases, traversal rejection.
No external API calls or new dependencies. These deterministic tests do
not establish live model quality or verify previously generated Snake.
