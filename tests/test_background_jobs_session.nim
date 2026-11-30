## First-worker lecture: empty save, session isolation, double launch, partial restore.
import std/[unittest, os, tempfiles, strutils, json]
import nimagent/jobs

suite "Background jobs session lecture":
  setup:
    let root = createTempDir("nimagent-job-sess-", "")

  teardown:
    if dirExists(root): removeDir(root)

  test "empty save does not create a file":
    let store = newBackgroundJobStore()
    let path = sessionJobsPath(root, "empty")
    saveBackgroundJobsForSession(store, "empty", path)
    check not fileExists(path)
    loadBackgroundJobsForSession(store, "empty", path)
    check store.listJobs("empty").len == 0

  test "session isolation blocks cross-session access":
    let store = newBackgroundJobStore()
    let jobA = store.enqueueJob(bjkProjectRescan, "sess-A")
    discard store.enqueueJob(bjkInvalidateStaleViews, "sess-B")
    check store.listJobs("sess-A").len == 1
    check store.listJobs("sess-B").len == 1
    expect ValueError:
      discard store.getJobForSession(jobA.id, "sess-B")
    expect ValueError:
      store.cancelJob(jobA.id, "sess-B")
    let ok = store.getJobForSession(jobA.id, "sess-A")
    check ok.id == jobA.id

  test "double launch: second start refused while running":
    let store = newBackgroundJobStore()
    let job = store.enqueueJob(bjkExportMissionTrace, "sess-d")
    discard store.tryMarkRunning(job.id, "sess-d")
    expect ValueError:
      discard store.tryMarkRunning(job.id, "sess-d")

  test "partial restore keeps valid entries and skips broken ones":
    let path = sessionJobsPath(root, "partial")
    # One complete object + one missing id object inside array.
    let payload = """[
      {"id":"job-ok1","kind":"bjkProjectRescan","sessionId":"partial",
       "createdAt":"t0","startedAt":"","finishedAt":"","status":"bjsQueued",
       "permissions":["bjpReadProject"],"warnings":[],"resultSummary":"",
       "ignoredPayloadFields":[],"readOnly":true,"projectBoundaryChecked":true,
       "promotionAttempted":false,"approvalCreated":false,"runCommandAttempted":false},
      {"kind":"bjkProjectRescan","sessionId":"partial","status":"bjsQueued"},
      {"id":"job-ok2","kind":"bjkNotARealKind","sessionId":"partial",
       "status":"bjsQueued","permissions":[],"warnings":[],
       "resultSummary":"","ignoredPayloadFields":[],"readOnly":true,
       "projectBoundaryChecked":true,"promotionAttempted":false,
       "approvalCreated":false,"runCommandAttempted":false}
    ]"""
    writeFile(path, payload)
    let store = newBackgroundJobStore()
    loadBackgroundJobsForSession(store, "partial", path)
    let jobs = store.listJobs("partial")
    check jobs.len == 2
    check jobs[0].id == "job-ok1"
    check jobs[0].status == bjsQueued
    check jobs[1].id == "job-ok2"
    check jobs[1].status == bjsBlockedByPolicy

  test "approval token is one-shot":
    var req = createApprovalRequest("s1", "step-1", akMemoryCommitSensitive, "confirm")
    var tok = approveRequest(req)
    check consumeToken(tok)
    check not consumeToken(tok)
