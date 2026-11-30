## Port of origine resume-after-restart without assistant_session_manager.
import std/[unittest, os, tempfiles, strutils]
import nimagent/jobs

suite "Background job resume after restart":
  setup:
    let root = createTempDir("nimagent-job-resume-", "")

  teardown:
    if dirExists(root): removeDir(root)

  test "restore does not auto-start queued job":
    let store1 = newBackgroundJobStore()
    let job = store1.enqueueJob(bjkProjectRescan, "sess-a", 100)
    let path = sessionJobsPath(root, "sess-a")
    saveBackgroundJobsForSession(store1, "sess-a", path)
    let store2 = newBackgroundJobStore()
    loadBackgroundJobsForSession(store2, "sess-a", path)
    let restored = store2.getJob(job.id)
    check restored.status == bjsQueued
    check restored.id == job.id

  test "restore running as interrupted":
    let store1 = newBackgroundJobStore()
    var job = store1.enqueueJob(bjkProjectRescan, "sess-b", 100)
    job = store1.tryMarkRunning(job.id, "sess-b")
    check job.status == bjsRunning
    let path = sessionJobsPath(root, "sess-b")
    saveBackgroundJobsForSession(store1, "sess-b", path)
    let store2 = newBackgroundJobStore()
    loadBackgroundJobsForSession(store2, "sess-b", path)
    let restored = store2.getJob(job.id)
    check restored.status == bjsInterrupted
    check restored.warnings.len > 0
    check "requires explicit restart" in restored.warnings[0]
