# Platform qualification scope and macOS toolchain

The PR platform matrix remains Linux/Windows/macOS by default. Only a
verified diff limited to host-side campaign/catalogue Python QA, QA markdown,
or the CI planner/provisioning changes with identical native assertion block
can omit macOS. Unknown paths, renames/deletions involving native code, changed
portable tests, inaccessible base trees, and empty diffs retain the full
matrix. The qualification summary records the reason and explicitly says when
macOS was not requested; it is not a new successful native run.
Every push to main and explicit CI workflow dispatch runs all three platforms.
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
