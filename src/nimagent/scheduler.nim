## Opt-in durable goal scheduler (0.4.0).
## Import `nimagent/scheduler` explicitly; never pulled by `import nimagent`.
## Wakes persistent goals via `advanceGoal` under POSIX O_EXCL leases.
## Distinct from `nimagent/jobs` (work items vs goal wake).

import ./scheduler/types
import ./scheduler/leases
import ./scheduler/api
import ./scheduler/projection
import ./scheduler/autonomy

export types, leases, api, projection, autonomy
