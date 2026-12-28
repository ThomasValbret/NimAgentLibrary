# Platform qualification scope and macOS toolchain

The PR platform matrix remains Linux/Windows/macOS by default. Only a
verified diff limited to host-side campaign/catalogue Python QA, QA markdown,
or the CI planner/provisioning changes with identical native assertion block,
or the exact pure-ranking scope listed below, can omit macOS. Unknown paths,
OS-sensitive changes, changed portable tests, inaccessible base trees, and
empty diffs retain the full matrix. The qualification summary records the
reason and depth, including omitted native assertions.
Every target-branch push and explicit CI dispatch runs all three platforms in full.
The exact host-side entry point `scripts/qa/campaign.py` is included even
though it lacks the underscore suffix used by other campaign modules. This
does not opt unrelated Python scripts or native sources out of qualification.

## Evidence for the change (2026-12-22)

- [PR #244, CI run 51153510104](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/51153510104):
  macOS jobs 157979954973 and 158008828619 were cancelled after 37m43s and
  15m01s respectively, with no assigned runner and no executed steps. Other
  platform/acceptance jobs succeeded. Repeated retries cannot reduce a
  provider-side queue.
- [Main, CI run 51148084410](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/51148084410):
  macOS job 157960967797 succeeded on the PR base b3207f0. Queue 13m54s,
  execution 14m22s; Nim setup itself took 8m30s building the compiler from
  source. Portable tests took 5m32s. A comparable earlier successful macOS run
  50851155438 also took 8m30s for Nim setup.

The macOS compiler cache is exact-keyed by Nim version, installer revision,
runner architecture, OS major and Clang identity; it holds only the installed
compiler tree, never the project build or test results. A main push may populate
it after checking the compiler version, executable architecture, Nimble and
stdlib. PR jobs restore or build on miss and do not write the cache. The existing
façade check and every portable assertion remain unchanged. The cache and
native provisioning must still be exercised on a Mac runner; no cache-hit
speedup is claimed until measured. Resource queue times remain outside
repository control. A manual CI dispatch requests full qualification if a
reviewer wants native evidence on a QA-only PR before merging.


## macOS queue routing (2026-12-23)

[PR #246, CI run 51193905161](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/51193905161)
had two macOS cancellations (jobs 158126836666 and 158143935918) after
26m55s and 15m01s. Both raw Actions job records have an empty runner name,
runner ID zero and zero executed steps; all executed jobs passed. There
was no macOS test failure to repair and no new native result.

For PRs requiring macOS, use the standard pinned `macos-15-intel` runner
instead of the contended default ARM64 `macos-latest` pool. The logical
check name and timeout remain unchanged, and the platform summary records
the physical pool. No test is skipped because of the change. Main and
manual qualification still use the ARM64 default. The existing cache
keys include the actual architecture, so an Intel compiler cannot be
restored onto ARM64. Intel PRs may incur a cold compiler build because
PRs cannot populate the main cache. This is an attempt at alternative
capacity, not a claim that the Intel queue will be faster or proof of
ARM64 compatibility on a PR. Standard public repository runner labels:
https://docs.github.com/en/actions/reference/runners/github-hosted-runners

## Intel macOS execution timeout (2026-12-23)

[PR #246, CI run 51206207565, macOS job 158161336638](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/51206207565/job/158161336638)
did acquire an Intel runner. Homebrew found OpenSSL 3.6.3 already installed
but rebuilt the formula from source (9m19s); Nim's cold cache build then took
14m17s. The façade and completed portable assertions passed; the job was
cancelled during compilation after the 30-minute limit. This was not a
reported Nim assertion failure.

Reuse the runner's installed OpenSSL 3 when its executable, header and two
versioned libraries exist. Only attempt installation when these are missing,
without formula auto-update or an incidental upgrade; validate the result
and fail on an incompatible version. The native assertions, matrix and
timeout are unchanged. A simulated Homebrew test covers reuse, installation,
incompatible version and failure; the real time saving must be measured on
the next native runner.

## Fast PR qualification and removal of duplicate runs (2026-12-24)

The workflow used to qualify the same integrated revision twice: on
`pull_request.closed` and on `push` to main. The former duplicated six full
test/example shards, seven acceptance groups and their aggregate gate.
For example, the C06g merge produced runs
[51255077399](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/51255077399)
and [51255076627](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/51255076627)
(25 and 22 minutes respectively). Now only target-branch pushes trigger
automatic full post-merge qualification. The two existing staging target
branches retain full push qualification as well. A manual dispatch remains full.

On [PR #249, run 51260019220](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/51260019220),
the native macOS and Windows portable subsets took 459 and 608 seconds
respectively (Nim setup: 6 and 12 seconds); all three platforms passed.
A previous PR run 51193905161 took 54 minutes, including 39 minutes before
the workflow started. Neither an execution timeout nor a compiler optimization
can guarantee shorter hosted-runner queues.

The guarded fast route retains the complete Linux portable suite, changed-domain
tests, campaign controls and all seven installed Linux acceptance groups. On
Windows it runs the offline facade check plus five existing native smoke
consumers (messages, configuration, documentary workspace, construction
contract, and offline credential crypto). macOS is not requested for this route.
Eligible diffs are the existing host QA scope and the exact pure ranker
`src/nimagent/context/catalogue_forecast.nim` plus named test/QA/docs files in
`RANKING_FILES`. Path-dependent catalogue binding, ingestion, journal,
execution dispatch, tool receipts, native platform adapters, SDK API and
unclassified paths keep all native assertions before merge. Changes to the
portable assertion block also force full qualification. No reduced native
qualification is reported as a successful full-platform test. In all cases,
the full tests run on the next target push/manual dispatch (subject to normal
cancellation of superseded runs).

Native execution is capped at 30 minutes per job on every OS, instead of six
hours on Linux/Windows. This bounds a hung execution, not waiting for a runner.
The prebuilt, digest-validated macOS compiler introduced in C06g replaced
the historical cache/bootstrap approach above. No new cache or external
provider inference is introduced. Actual post-change timings must be measured
on Actions.
