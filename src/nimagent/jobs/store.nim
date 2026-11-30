## In-memory background job store with session quotas.
import std/[times, json, strutils, random]
import ./kinds

const maxQueuedJobsPerSession = 50

type
  BackgroundJobStore* = ref object
    jobs*: seq[BackgroundJob]

proc newBackgroundJobStore*(): BackgroundJobStore =
  BackgroundJobStore(jobs: @[])

proc generateJobId(): string =
  var res = ""
  for i in 0..7: res &= $rand(10..99)
  "job-" & res

proc validateBackgroundJobRequest*(req: JsonNode, sessionId: string): BackgroundJobValidationResult =
  discard sessionId
  result = BackgroundJobValidationResult(valid: false, error: "", ignoredFields: @[])
  if not req.hasKey("kind") or req["kind"].kind != JString:
    result.error = "Missing 'kind'"
    return
  let kindStr = req["kind"].getStr()
  try:
    result.kind = parseEnum[BackgroundJobKind](kindStr)
  except ValueError:
    result.error = "Invalid or forbidden job kind: " & kindStr
    return
  if not isSafeJob(result.kind):
    result.error = "Job kind is not safe or not allowed"
    return
  for k, v in req.pairs:
    discard v
    if k notin ["kind", "sessionId"]:
      result.ignoredFields.add(k)
  result.valid = true

proc enqueueJob*(store: BackgroundJobStore, kind: BackgroundJobKind, sessionId: string,
    maxSteps = 100, ignoredFields: seq[string] = @[]): BackgroundJob =
  var activeCount = 0
  for j in store.jobs:
    if j.sessionId == sessionId and j.status in {bjsQueued, bjsRunning}:
      activeCount.inc
  if activeCount >= maxQueuedJobsPerSession:
    raise newException(ValueError, "Max queued jobs limit reached for session")
  result = BackgroundJob(
    id: generateJobId(),
    kind: kind,
    sessionId: sessionId,
    createdAt: $now().utc,
    startedAt: "",
    finishedAt: "",
    status: bjsQueued,
    maxSteps: maxSteps,
    permissions: getPermissionsForKind(kind),
    warnings: @[],
    resultSummary: "",
    ignoredPayloadFields: ignoredFields,
    policyDecision: "Enforced default policy",
    projectBoundaryChecked: true,
    readOnly: true,
    promotionAttempted: false,
    approvalCreated: false,
    runCommandAttempted: false
  )
  store.jobs.add(result)

proc listJobs*(store: BackgroundJobStore, sessionId: string = ""): seq[BackgroundJob] =
  if sessionId.len == 0: return store.jobs
  for j in store.jobs:
    if j.sessionId == sessionId: result.add(j)

proc getJob*(store: BackgroundJobStore, id: string): BackgroundJob =
  for j in store.jobs:
    if j.id == id: return j
  raise newException(ValueError, "Job not found")

proc getJobForSession*(store: BackgroundJobStore, id, sessionId: string): BackgroundJob =
  ## Session isolation: foreign session cannot read another session's job.
  let job = store.getJob(id)
  if job.sessionId != sessionId:
    raise newException(ValueError, "Job access denied for session")
  job

proc updateJob*(store: BackgroundJobStore, updated: BackgroundJob) =
  for i in 0 ..< store.jobs.len:
    if store.jobs[i].id == updated.id:
      store.jobs[i] = updated
      return

proc cancelJob*(store: BackgroundJobStore, id: string, sessionId: string = "") =
  for i in 0 ..< store.jobs.len:
    if store.jobs[i].id == id:
      if sessionId.len > 0 and store.jobs[i].sessionId != sessionId:
        raise newException(ValueError, "Job access denied for session")
      if store.jobs[i].status in {bjsQueued, bjsRunning}:
        store.jobs[i].status = bjsCancelled
        store.jobs[i].finishedAt = $now().utc
      return
  raise newException(ValueError, "Job not found")

proc tryMarkRunning*(store: BackgroundJobStore, id, sessionId: string): BackgroundJob =
  ## First launch wins; a second launch of a non-queued job fails.
  var job = store.getJobForSession(id, sessionId)
  if job.status != bjsQueued and job.status != bjsInterrupted:
    raise newException(ValueError, "Job cannot start from status " & $job.status)
  job.status = bjsRunning
  job.startedAt = $now().utc
  store.updateJob(job)
  job
