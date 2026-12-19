# Self-service campaign operator

The operator freezes a comparison, qualifies the SDK and independent oracles,
then runs bounded real-provider trials, resumes recorded work and publishes
sanitized results. No arguments retain the offline-only command. The executable
contract is described below; real-provider success still requires running it on
the target host. [Acceptance specification](self_service_campaign_contract.md).

For the opt-in paired composer experiment on 16k/64k source corpora, use the
[context comparison guide](context_comparison.md). It fixes `react`, compares
full admission with native selection limited to 32 candidate documents, separates
quality from token savings, and continues an existing financial allowance.

For durable Omnitest/tmux supervision of that native context campaign, see the
[Omnitest bridge contract](omnitest_native.md). It retains native accounting and
publication authority, supports read-only inspection and verified adoption,
and keeps local credential bindings outside the remote manifest.

## Prepared live comparison

From a clean checkout, with Nim, Nimble, Python, Git and Docker available:

```bash
python3 scripts/qa/campaign.py --live
```

This command prepares everything before asking once to authorize the displayed
plan. It uses `/home/work/.sec/.yek` by default, selects only the exact NimAgent
project and publishes to `qa/live-campaigns`. The Git remote must allow the
operator to create/update that results branch. A failed push preserves the
completed campaign and can be retried without another model request.

Provision the independent verifier image once, before the launch:

```bash
docker pull nimlang/nim@sha256:e35e49da9bb8a5d4562f9c4f8afc1945c9cdeb525b2a9b3e76431d0556ac0c8f
```

The image contains the fixed Nim 2.4.0 verification toolchain. Candidate code
runs with the SDK's confinement contract, no network, read-only source mounts,
bounded time, memory, processes and output. Neither the launcher nor offline
qualification installs Docker or downloads the image. A missing engine/image or
failed positive/negative verifier control stops before loading provider keys or
making an inference. The same controls run again before each coding trial.

The worker and Docker oracle controls run before the long offline SDK inventory,
so an unavailable verifier stops promptly. Both gates must pass before any key
is loaded. The oracle's synthetic source is readable by its unprivileged container
user even under the launcher's private `umask 077`; campaign evidence stays private.

Useful variants, all from the same checkout:

```bash
python3 scripts/qa/campaign.py --live --plan
python3 scripts/qa/campaign.py --prepare
python3 scripts/qa/campaign.py --live --key-file /home/work/.sec/.yek
python3 scripts/qa/campaign.py --publish-only --output /absolute/campaign/directory
python3 scripts/qa/campaign.py --live --no-publish --output /absolute/campaign/directory
```

`--plan` compiles the worker and prints the frozen inputs; it makes no provider
request and does not read keys. `--prepare` additionally runs the full offline
SDK inventory, historical rescoring, worker and oracle controls, still without
keys or provider requests. The live path then checks model availability with GET,
requires authorization of the exact plan hash and opens its single durable
budget ledger. No model is substituted when availability fails.

### Models, rounds and money

The prepared panel is dated 12 December 2026. Its prices, context bounds and
primary source URLs are versioned in `scripts/qa/campaign_plan.py` and copied
into `plan.json` before authorization.

| Provider | Exact model | Profile |
|---|---|---|
| OpenAI | `gpt-4.1-mini-2025-04-14` | Nonreasoning instruction/tool model |
| OpenAI | `gpt-5.4-mini-2026-03-17` | Low effort without tools; explicit `none` for Chat requests with tools |
| Ollama Cloud, native API | `gpt-oss:120b` | Open-weight reasoning family |
| Ollama Cloud, native API | `deepseek-v4.1-flash:1017` | Different reasoning family and context scale |

The OpenAI snapshot identifiers are fixed. Ollama's exact model names are fixed;
when its metadata reports a digest, the operator records it and rejects a changed
value on resume. The [direct cloud catalogue](https://ollama.com/api/tags) reports
12-hex identifiers for this panel: these are retained as `catalogue_id_12`, not
represented as full content hashes. A full 64-hex digest is recorded as `sha256`;
an absent digest remains absent. Catalogue presence does not establish that the
account has inference credit or that a model will complete a trial.

The prepared endpoint is `https://ollama.com/api`. Its catalogue names are
`gpt-oss:120b` and `deepseek-v4.1-flash:1017`. The local Ollama client uses
`gpt-oss:120b-cloud` and `deepseek-v4.1-flash:1017-cloud` to route requests to the
cloud; these local aliases do not change the frozen direct-API names. See
[cloud models](https://docs.ollama.com/cloud/models) and
[direct API access](https://docs.ollama.com/cloud/api).

GPT-4.1 mini has an announced shutdown of 14 January 2027; a later unavailable
model stops this preset rather than silently changing the comparison.

Quentin authorized at most EUR 5 for OpenAI and EUR 10 for Ollama. This preset
uses conservative **USD 4 / USD 8 API ceilings**, leaving a conversion/tax
margin. These are token-accounting ceilings at the frozen published rates,
not an invoice exchange-rate or subscription guarantee. Both rounds and every
model from a provider share that provider's ceiling. There is no automatic
increase, and no new budget on resume. `--provider-budget-usd openai:2` may reduce
a ceiling or retain a larger cap already recorded by the predecessor.
For the explicit authorization of EUR 5 available after the previous run,
`--budget-allowance openai-eur5-2026-12-13` grants USD 5.41 available once in the
context lineage, preserving all old accounting and the Ollama cap. See the
[named allowance and exact commands](context_comparison.md#explicit-available-allowance-authorized-on-13-december-2026).

Two matched rounds contain the same four models, six cases, eight actual SDK
configurations and per-case limits: **384 planned trials**, at most 6,272 physical
POSTs, with the shared monetary ceiling normally binding earlier. Configuration
and provider order rotate between rounds. Counts describe the plan, not completed
observations: unavailable models, prerequisites, budget exhaustion and uncertain
requests remain explicit and can leave only a partial comparison.

### What the six cases measure

| Case | Evidence required | POST cap per trial |
|---|---|---:|
| `code-routing` | Native work tools, candidate Git tree, hidden independent tests | 12 |
| `code-intervals` | Second coding task with hidden independent tests | 12 |
| `research-sources` | Actual search and acquisition of two controlled sources, correct values | 8 |
| `memory-processes` | New processes, source revision invalidation, current value and scope isolation | 12 |
| `procedural-reuse` | Two training episodes, actual SDK induction, paired held-out checks, measured gain, durable recall/reuse | 42 |
| `interrupted-resume` | Confirmed native write, controlled stop, new process with original storage/checkpoint/quotas, one effect | 12 |

The architectures are `react`, `review`, `methods`, `metacognition`, `compute`,
`finalization`, `postures` and `executive`, assembled using the public SDK model
policy. Each result records inspections before and after the run. They are
configuration comparisons; they do not prove that every module was useful or
that the models have general autonomous capability.

Research uses a controlled documentary corpus, not an unrestricted web-research
benchmark. Resume uses a controlled stop after a confirmed effect, with separate
negative tests for launcher/process loss. A procedural case without measured gain
fails; the harness does not invent a successful learned procedure. Content,
format, completion and authority verdicts remain separate. Provider metrics
that were not reported remain null; Ollama's derived total is labelled separately.

The host gateway is the only process holding the real provider key. Workers use
a synthetic loopback token. Every physical POST is reserved in SQLite before
emission, including a full-context input upper bound and the output cap. A valid
reported usage settles that reservation; a timeout, lost response or invalid
usage retains the entire bound. Requests use the fixed HTTPS endpoint directly,
with no retries, redirects, proxy or streaming. A 401/403 blocks that provider's
other models. A 400/404/422 blocks the rejected lane after one physical attempt;
its unknown hold remains accounted and other lanes can continue. No local model
or another project's key is used as fallback.

### Resume, evidence and publication

The default live directory is
`~/.local/state/nimagent/campaigns/live-<source>-<settings>` (or under
`XDG_STATE_HOME`). Repeat the exact command to resume safely. `--new` deliberately
creates a different campaign and budget and requires a new plan authorization.
It is not the way to retry a push or an uncertain model request.
The `context` experiment additionally requires `--carry-budget-from` for live
execution and cannot renew that predecessor's remaining allowance with `--new`.

#### Resume an already qualified campaign with a shared project key file

Changing how the operator reads its keys does not invalidate the completed Nim
qualification. `campaign_resume.py` is a separate operator helper for an existing
current-version campaign whose offline qualification and oracle controls have
already succeeded. It checks the original checkout, frozen settings, receipts
and log hashes before launching the original controller in the same evidence
directory. It does not create another campaign or budget, modify receipts, or
transfer qualification to another SDK revision.

Keep the original checkout at its qualified commit. When obtaining this helper
from a later commit, extract it outside that checkout; updating the SDK would
select a different source revision. For example, with the helper already saved
as `/tmp/campaign_resume.py`:

```bash
python3 /tmp/campaign_resume.py \
  --repo /path/to/original-clean-checkout \
  --output /path/to/existing-qualified-campaign \
  --key-file /home/work/.sec/.yek \
  --allow-shared-key-file
```

The explicit `--allow-shared-key-file` option permits a shared source file whose
POSIX owner or mode differs from the direct loader's private-file requirement.
Operating-system read access, a regular non-symlink file, bounded input, exact
project-section selection, and key validation still apply. The helper leaves
the source file's contents, owner and mode unchanged. It transfers only the
selected project/provider keys through the scoped environment variables already
supported by the controller; it prints no values and creates no copy containing
other projects' keys. Without this option, the normal private-file requirement
remains in force.

The helper also locates the original Python interpreter by matching the saved
HTTP-control command hash. A different executable path can change that hash even
when it points to the same Python installation. It never rewrites the hash or
fabricates an interpreter identity. An unavailable matching interpreter or a
missing, changed or unsuccessful qualification receipt stops recovery.

The original controller rechecks existing proofs and runs only work still
missing. Older controller versions print the same `passed` lines when reusing
their 148 saved receipts; this display does not mean they compiled or ran those
tests again. The exact-plan authorization and durable provider ceilings remain
those of the existing campaign. `--check-only` validates the helper's local
inputs without handing control to the live campaign.

#### Recover the original Ollama Cloud metadata check

The original controller rejected the valid 12-hex catalogue identifiers because
its metadata validator required a full 64-hex SHA-256. The resulting receipt was
`http_status: 200`, `reason: availability_unverified`, with zero inference
requests. This failure occurs after model-name matching and does not mean that
the frozen model names need a `-cloud` suffix.

For an already qualified campaign, extract the updated `campaign_resume.py` and
`campaign_gateway.py` from the same corrected commit into the same directory
outside the original checkout. Add `--ollama-cloud-digests` to the helper command:

```bash
python3 /tmp/campaign-recovery/campaign_resume.py \
  --repo /path/to/original-clean-checkout \
  --output /path/to/existing-qualified-campaign \
  --key-file /home/work/.sec/.yek \
  --allow-shared-key-file \
  --ollama-cloud-digests
```

This explicit compatibility option changes only the Ollama Cloud metadata
preflight in the original controller process. It preserves the exact interpreter,
SDK, models, plan, test receipts, inference gateway and durable budget. The helper
checks the original and corrected gateway sources and records separate adapter
provenance in the private campaign evidence. It does not relabel old qualification
receipts or imply that the original operator revision already contained the fix.
`--check-only` remains read-only. Availability and adapter provenance remain
private evidence; they are not added to the existing public bundle allowlist.

A failed oracle control has a durable receipt and is not rerun by repeating the
command. Read `stage-logs/oracle-controls.log` in the printed evidence directory.
Keep the failed receipt and its logs. A versioned source correction creates a new
campaign and runs the required qualification on that revision; successful receipts
from an older revision are retained as evidence, not relabelled for the new source.

Completed receipts, raw private results, logs, the plan, ledger, authorization and
publication record remain local. Per-job private ZIP archives preserve the
captures and session state needed for audit before scratch cleanup. Their hashes
are checked on resume and published, but their contents are not. Historical raw
receipts stay under `results/historical/` and are never overwritten by rescoring.

Public files are allowlisted (`plan.json`, `receipts.json`, `budget.json`,
`report.json`, `preflight.json`, `manifest.json`). They are scanned against the
actual loaded keys and credential patterns. Git receives only these explicit
paths on the results branch, with no force push and no change to the operator's
index or checkout. Only after remote commit/blob verification can cleanup remove
the campaign-owned `scratch`, `compiler-cache` and `worker-bin` directories.
Indeterminate attempts keep their evidence and prevent cleanup.

If the process stops after completion but before packaging, the same command
rebuilds the package with a fresh secret scan and no inference. Once a scan and
bundle are durable, `--publish-only` needs no provider keys and verifies the same
immutable package. A changed receipt, archive, binary or plan is refused.

`summary.json.complete` means all planned jobs have receipts.
`qualified` additionally requires clean sources and a content-test outcome
(`passed` or `failed`) for every job. Thus model failures can be valid measured
results; budget/auth/prerequisite blocks and unknown outcomes cannot be presented
as a complete qualified comparison. A complete but unqualified live run exits 1.

### Frozen historical v3

```bash
python3 scripts/qa/campaign.py --live --version v3 --plan
python3 scripts/qa/campaign.py --live --version v3
```

Through Nimble, use `nimble campaign --live --campaign-version:v3`. Nimble owns
the global `--version` flag and rejects a value on it; the campaign-specific
alias and colon syntax avoid that conflict. The direct Python form remains
`--version v3`.

The historical harness is `071823c5a174fcb5916745d8f252a9ec3ed1e7bd`, its SDK is
`3a7d3822f786acd438c09612f8b9ea52da053cc5`. Both are retrieved automatically into
separate clean worktrees. A versioned copy of five harness sources adds only the
loopback endpoint and a final policy witness; original/adapted hashes are recorded.
The historical prompts and original oracles remain intact. The old harness
supports OpenAI only and four historical arms. It is not the current eight-arm,
native-Ollama experiment. Its plan explicitly marks unsupported configurations.

Historical replay requires both the current full prequalification and the old
SDK's full offline qualification. The old SDK can still fail on libcurl 8.23
because it predates #197. That failure stops historical inference; the operator
does not patch the supposedly frozen SDK or reuse a current-SDK success instead.
This version creates its own authorized campaign ledger; it is not automatically
launched or charged as part of the current two-round preset.

`historical-rescore-v2.json` independently reads the original published receipts
at `16d95a544de21f009e629f12f7380e6bda955e8b`, without inference. It targets R3,
K10, X1, C2, K8 and R4 and preserves original hashes/verdicts. The corrected
`content_pass` keeps the remaining original acquisition/capture/contract checks;
this is not a new fully independent semantic scoring of all historical cases.
R3/K10/X1 distinguish narrowly accepted value/label forms from exact format;
C2 respects the partial parent and exhausted suspended child; K8's content errors
remain; R4 reviewOnly is ineligible for research finalization. No SDK fix or
historical score replacement is implied.

## Run from a clean Git checkout

Requirements: Linux/POSIX, Git, Python 3.10+, Nim 2.4.0+ and Nimble on `PATH`, plus
the native prerequisites of the ordinary SDK tests. Commit or isolate source
changes before starting; the launcher never labels a modified checkout as its
parent commit. It creates its own detached worktree automatically and preserves
the operator's checkout. Each listed Nim compilation uses a separate private
cache under the campaign's `compiler-cache/<command-id>/`, beside `sdk/`.
The cache is outside the SDK so generated C/object files cannot consume the
budgets of tests that discover repository files. Separate campaigns also keep
separate compiler outputs.

```bash
nimble campaign --plan
nimble campaign --offline
nimble campaign --campaign-help
```

`nimble campaign` also runs offline. Nimble consumes global flags such as
`--offline` and `--help`; `--campaign-help` addresses the launcher. For arguments
with values, use Nimble's `--name:value` syntax and paths without spaces:

```bash
nimble campaign --offline --timeout:180 --output:/home/work/nimagent-qa/run-1
nimble campaign --offline --new
```

The equivalent direct entry point supports ordinary Python argument syntax.
Use it for paths containing spaces, with the path quoted as one shell argument;
Nimble may split such values even when the complete flag is quoted:

```bash
python3 scripts/qa/campaign.py --plan
python3 scripts/qa/campaign.py --offline --timeout 180 --output /home/work/nimagent-qa/run-1
python3 scripts/qa/campaign.py --plan --output "/home/work/campaign evidence/run-1"
```

The output defaults to `$XDG_STATE_HOME/nimagent/campaigns/offline-<revision>`
(normally `~/.local/state/nimagent/campaigns/`). It must be private and outside
the source checkout. `--new` creates a distinct directory and retains the old
one. An existing complete campaign is revalidated without replaying its tests;
a changed plan, compiler version, platform or timeout requires a new directory.

The initial invocation of Nimble itself may need a provisioned package index.
Use the direct Python entry point on an unprovisioned host. The launcher's
internal Nimble inventory uses its own local empty index, `--offline`,
`--useSystemNim` and `--reject`; it does not download packages. NimAgent's default
test build uses the installed compiler and standard library.

## What is frozen and checked

The source revision, compiler/Nimble versions, platform, deadline and actual
`NIMAGENT_QA_LIST=1 nimble test` commands form `plan.json`. Shard settings are
explicitly reset to cover the full list. The launcher preserves command order
and records generated-binary dependencies; a failed producer cannot validate a
stale executable left by an earlier attempt.

Each command receives a minimal environment without provider keys, Git tokens,
proxy credentials or injected loader/Python options. `--plan` and `--offline`
never load `.yek`. Tests may use loopback fixtures, local files and subprocesses;
this is not an operating-system network or filesystem sandbox.

An exclusive lock prevents concurrent execution in the same campaign directory.
Every started command has an atomic checkpoint before execution. Timeout or
keyboard interruption stops the process group created for that command, including
ordinary descendants. This does not claim containment of a malicious process
that escapes its process group.

Failures do not stop subsequent independent pretests. Exit status zero means
every listed command returned zero and all expected receipts/log hashes passed
verification. Native tests can report skips inside their logs; this is not a
qualification of every platform feature. Live campaigns remain unqualified even
when this offline stage succeeds.

The following exit codes belong to the direct Python entry point. Nimble can
normalize a failed task to exit code 1; automation that needs to distinguish
invalid prerequisites from failed tests should call Python directly.

| Exit code | Meaning |
|---|---|
| 0 | All offline commands passed, or planning/local credential selection succeeded |
| 1 | At least one offline command failed, timed out, remained indeterminate, was blocked or did not produce its declared output |
| 2 | Invalid prerequisite, source, plan, credential selection or evidence |
| 130 | Operator interrupted the command; evidence retained |

## Inspect and resume

The directory contains `plan.json`, `summary.json`, one receipt and one log per
listed command, a campaign-owned SDK worktree, compiler caches and a private Nimble index. Receipts
identify the plan and command and hash their logs; generated binaries are hashed
when another command depends on them. These hashes detect changes, not malicious
forgery by a person who can rewrite all the files.

Run the same command again to verify existing receipts and execute only missing
work. This includes failed receipts: seeing the same failure on resume does not
mean that the test was executed again. An interrupted attempt is not silently
repeated. If a crashed launcher's
test process still exists, resumption refuses concurrent work. After that process
has stopped, its uncompleted receipt is recorded as `indeterminate`; independent
missing tests may proceed. Use `--new` for a deliberate fresh campaign.

The offline-only path does not delete temporary evidence or worktrees. Its
prequalification does not publish results or authorize live requests. The live
path's separately verified publication/cleanup is described above.

## Keys follow the project budget

Quentin's correction of 11 December 2026 is explicit: the section immediately
above the keys in `.yek` identifies their project and budget. The loader accepts
one exact `nimagent` or `nimagentlibrary` section, case-insensitively. It supports
the following **documented formats**, without claiming to have inspected the VPS
file:

```text
[nimagentlibrary]
OPENAI_API_KEY='project-specific-value'
OLLAMA_API_KEY='project-specific-value'
```

A bare `nimagentlibrary` line or `# nimagentlibrary` header is also supported.
The explicit Omnitest Markdown spelling `## NimAgentLibrary :` and empty
`NimAgentLibrary=` heading are accepted, as are the exact provider labels
`openai_key` and `ollama_key` with equals, colon or whitespace separators.
Case and spelling aliases are normalized before duplicate checks; an empty
unknown assignment (e.g. `OtherProject=`) terminates the previous section
rather than allowing a following provider value to cross its boundary.
Blank lines between the header, assignments and next project are accepted.
The next project header ends the selection. Ambiguous comments end its scope;
multiple target sections or duplicate assignments are refused. Values are parsed
as literal data, with optional quotes and `export`, never executed as shell code.
The direct loader requires a regular file owned by the operator and private
(0600 or 0400); a symlink, FIFO or public file is rejected. An explicitly
authorized shared file can instead be selected by the separate qualified-resume
helper described above. Unsupported project-section syntax still fails explicitly.

Explicit variables such as `NIMAGENT_OPENAI_API_KEY` or
`NIMAGENTLIBRARY_OLLAMA_API_KEY` can override the corresponding project-file key.
Conflicting project aliases are refused. Generic `OPENAI_API_KEY` and
`OLLAMA_API_KEY` environment values are ignored, so another project's budget
cannot silently override the selection. Only requested provider keys are exposed.

```bash
nimble campaign --check-credentials
python3 scripts/qa/campaign.py --check-credentials --providers openai ollama
```

This check prints provider key **names and provenance only**. It does not
authenticate to a provider, test an account balance or make an inference.
Credentials are not written to the repository, evidence, command line or report.

## HTTP fixture and diagnostics

`test_builtin_tools` now bounds its wait for an incoming connection. A client
refused before connecting produces a test failure instead of hanging. The real
loopback success and redirect-without-following checks remain in place.

Linux libcurl failures retain the existing public error code and may include
`error.transport.phase`, `code` and `option` as numeric/constant diagnostics.
They never copy libcurl's raw URL-bearing error buffer. Address, redirect, proxy
and TLS policy are unchanged.

The Linux socket guard compares the stream type after removing only the known
creation flags `SOCK_CLOEXEC` and `SOCK_NONBLOCK`. It preserves the requested
flags when creating the socket and always enforces `SOCK_CLOEXEC`; other socket
types and unknown bits remain rejected. This handles libcurl versions that pass
`SOCK_STREAM | SOCK_CLOEXEC` to the callback (524289 on the observed Linux VPS).
The upstream change is listed in the [libcurl 8.19.0 release notes](https://curl.se/ch/8.19.0.html).
Purpose, address family/length, destination port and address checks still apply.

The independent isolated TLS/IPv6 recipe still requires a host permitting
`unshare`. An environment rejecting namespaces is not evidence that that recipe
passed.

For a local HTTP failure whose client error is masked by a fixture timeout,
`scripts/qa/http_callback_probe.py` runs a single loopback diagnostic. Point it
at the failed campaign's frozen `sdk/` and an installed Nim compiler:

```bash
python3 scripts/qa/http_callback_probe.py --sdk-root /path/to/campaign/sdk --nim /path/to/nim
```

It copies `src/` into a private temporary directory outside the SDK and adds
numeric traces to the existing socket callback, preserving its decisions. The
original sources and receipts are unchanged. Compiler and probe processes use
the campaign's filtered environment and bounded process-group runner. Output
reports the loaded libcurl version, socket family/type/length, policy decision,
socket error number and the client result; it never loads credentials. This
is a diagnostic of one HTTP fixture, not a campaign qualification. It recognizes
the exact legacy and flag-aware socket guards; other source layouts are refused
explicitly.
