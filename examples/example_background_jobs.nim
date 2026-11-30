## Enqueue, persist, restore interrupted running job (no auto-start).
import std/[os, tempfiles]
import nimagent/jobs

proc main() =
  let root = createTempDir("nimagent-jobs-example-", "")
  defer: removeDir(root)
  let store = newBackgroundJobStore()
  var job = store.enqueueJob(bjkProjectRescan, "demo-session")
  job = store.tryMarkRunning(job.id, "demo-session")
  let path = sessionJobsPath(root, "demo-session")
  saveBackgroundJobsForSession(store, "demo-session", path)
  let restored = newBackgroundJobStore()
  loadBackgroundJobsForSession(restored, "demo-session", path)
  let again = restored.getJob(job.id)
  echo "status=", again.status, " warnings=", again.warnings

main()
