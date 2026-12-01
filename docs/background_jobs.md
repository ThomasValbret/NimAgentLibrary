# Background jobs

Enqueue safe project/trace jobs, persist per session, resume after restart without auto-start.

```nim
import nimagent/jobs

let store = newBackgroundJobStore()
let job = store.enqueueJob(bjkProjectRescan, "session-1")
saveBackgroundJobsForSession(store, "session-1", path)
# after process restart:
let store2 = newBackgroundJobStore()
loadBackgroundJobsForSession(store2, "session-1", path)
# queued stays queued; was-running becomes interrupted
```

See the [contract](contracts/background_jobs.md) and `examples/example_background_jobs.nim`.
Import: `nimagent/jobs`. Reprise explicite ; annulation demandée ≠ arrêt.
