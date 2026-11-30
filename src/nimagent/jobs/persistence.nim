## Persist / restore background jobs. Running → Interrupted on save.
## Empty session save is a no-op (no file). Partial / corrupt files restore what parses.
import std/[json, os, strutils]
import ./kinds
import ./store

type
  PersistedBackgroundJob* = object
    id*: string
    kind*: string
    sessionId*: string
    createdAt*: string
    startedAt*: string
    finishedAt*: string
    status*: string
    permissions*: seq[string]
    warnings*: seq[string]
    resultSummary*: string
    ignoredPayloadFields*: seq[string]
    readOnly*: bool
    projectBoundaryChecked*: bool
    promotionAttempted*: bool
    approvalCreated*: bool
    runCommandAttempted*: bool

proc redactString(s: string): string =
  result = s
  if result.contains("API_KEY") or result.contains("sk-"):
    result = "[REDACTED]"
  if "/tmp/nimagent_sandbox_" in result:
    result = "[REDACTED]"

proc sanitizeJobForPersistence*(job: BackgroundJob): PersistedBackgroundJob =
  result = PersistedBackgroundJob(
    id: job.id,
    kind: $job.kind,
    sessionId: job.sessionId,
    createdAt: job.createdAt,
    startedAt: job.startedAt,
    finishedAt: job.finishedAt,
    readOnly: job.readOnly,
    projectBoundaryChecked: job.projectBoundaryChecked,
    promotionAttempted: job.promotionAttempted,
    approvalCreated: job.approvalCreated,
    runCommandAttempted: job.runCommandAttempted,
    ignoredPayloadFields: job.ignoredPayloadFields,
    warnings: @[],
    resultSummary: "",
    permissions: @[],
    status: ""
  )
  if job.status == bjsRunning:
    result.status = $bjsInterrupted
    result.warnings.add("Job was running during shutdown/restart and requires explicit restart.")
  else:
    result.status = $job.status
  for w in job.warnings:
    result.warnings.add(redactString(w))
  result.resultSummary = redactString(job.resultSummary)
  for p in job.permissions:
    result.permissions.add($p)

proc restorePersistedJob*(persisted: PersistedBackgroundJob): BackgroundJob =
  result = BackgroundJob(
    id: persisted.id,
    sessionId: persisted.sessionId,
    createdAt: persisted.createdAt,
    startedAt: persisted.startedAt,
    finishedAt: persisted.finishedAt,
    readOnly: persisted.readOnly,
    projectBoundaryChecked: persisted.projectBoundaryChecked,
    promotionAttempted: persisted.promotionAttempted,
    approvalCreated: persisted.approvalCreated,
    runCommandAttempted: persisted.runCommandAttempted,
    ignoredPayloadFields: persisted.ignoredPayloadFields,
    warnings: persisted.warnings,
    resultSummary: persisted.resultSummary,
    maxSteps: 100,
    policyDecision: ""
  )
  try:
    result.kind = parseEnum[BackgroundJobKind](persisted.kind)
  except ValueError:
    result.kind = bjkProjectRescan
    result.status = bjsBlockedByPolicy
    result.warnings.add("Restored job had invalid or malicious kind: " & persisted.kind)
    return
  try:
    result.status = parseEnum[BackgroundJobStatus](persisted.status)
  except ValueError:
    result.status = bjsFailed
  for pStr in persisted.permissions:
    try: result.permissions.incl(parseEnum[BackgroundJobPermission](pStr))
    except ValueError: discard
  if result.promotionAttempted or result.approvalCreated or result.runCommandAttempted:
    result.status = bjsBlockedByPolicy
    result.warnings.add("Restored job contained malicious attempt flags")
    result.promotionAttempted = false
    result.approvalCreated = false
    result.runCommandAttempted = false

proc saveBackgroundJobsForSession*(store: BackgroundJobStore, sessionId, path: string) =
  ## Empty save: no jobs → do not create/overwrite a file.
  let sessionJobs = store.listJobs(sessionId)
  if sessionJobs.len == 0: return
  var persistedJobs: seq[PersistedBackgroundJob] = @[]
  for job in sessionJobs:
    persistedJobs.add(sanitizeJobForPersistence(job))
  let dir = splitFile(path).dir
  if dir.len > 0 and not dirExists(dir): createDir(dir)
  writeFile(path, $(%*persistedJobs))

proc parsePersistedNode(jNode: JsonNode): PersistedBackgroundJob =
  ## Tolerant decode for partial restore.
  result = PersistedBackgroundJob(
    id: jNode{"id"}.getStr(),
    kind: jNode{"kind"}.getStr($bjkProjectRescan),
    sessionId: jNode{"sessionId"}.getStr(),
    createdAt: jNode{"createdAt"}.getStr(),
    startedAt: jNode{"startedAt"}.getStr(),
    finishedAt: jNode{"finishedAt"}.getStr(),
    status: jNode{"status"}.getStr($bjsFailed),
    readOnly: jNode{"readOnly"}.getBool(true),
    projectBoundaryChecked: jNode{"projectBoundaryChecked"}.getBool(true),
    promotionAttempted: jNode{"promotionAttempted"}.getBool(false),
    approvalCreated: jNode{"approvalCreated"}.getBool(false),
    runCommandAttempted: jNode{"runCommandAttempted"}.getBool(false)
  )
  if jNode.hasKey("warnings") and jNode["warnings"].kind == JArray:
    for w in jNode["warnings"]: result.warnings.add(w.getStr())
  if jNode.hasKey("permissions") and jNode["permissions"].kind == JArray:
    for p in jNode["permissions"]: result.permissions.add(p.getStr())
  if jNode.hasKey("ignoredPayloadFields") and jNode["ignoredPayloadFields"].kind == JArray:
    for f in jNode["ignoredPayloadFields"]: result.ignoredPayloadFields.add(f.getStr())
  result.resultSummary = jNode{"resultSummary"}.getStr()

proc loadBackgroundJobsForSession*(store: BackgroundJobStore, sessionId, path: string) =
  if not fileExists(path): return
  let content = readFile(path)
  if content.strip().len == 0: return
  var jsonNode: JsonNode
  try:
    jsonNode = parseJson(content)
  except JsonParsingError:
    # Partial/corrupt: try to salvage array prefix if truncated mid-object later fails entirely.
    return
  if jsonNode.kind != JArray: return
  for jNode in jsonNode:
    if jNode.kind != JObject: continue
    let pJob = parsePersistedNode(jNode)
    if pJob.id.len == 0: continue
    var job = restorePersistedJob(pJob)
    if job.sessionId.len == 0:
      job.sessionId = sessionId
    var found = false
    for i in 0 ..< store.jobs.len:
      if store.jobs[i].id == job.id:
        store.jobs[i] = job
        found = true
        break
    if not found:
      store.jobs.add(job)

proc sessionJobsPath*(root, sessionId: string): string =
  root / ("jobs_" & sessionId & ".json")
