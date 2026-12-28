# Campaign operator: offline prequalification

This stage runs the complete SDK test task on a frozen revision with a deadline
for each command and an aggregate result. It also checks project-scoped key
selection locally. **There is no live-model execution or automatic publication
in this stage.** The full target remains the [campaign contract](self_service_campaign_contract.md).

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

No temporary evidence or worktree is deleted automatically. Publication,
verified remote retention and cleanup will be added together, as specified by
the full contract. Historical v3 evidence/oracles are unchanged by this stage.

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
The next project header ends the selection. Ambiguous comments end its scope;
multiple target sections or duplicate assignments are refused. Values are parsed
as literal data, with optional quotes and `export`, never executed as shell code.
The file must be regular, owned by the operator and private (0600 or 0400); a
symlink, FIFO or public file is rejected. Unsupported syntax fails explicitly.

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
