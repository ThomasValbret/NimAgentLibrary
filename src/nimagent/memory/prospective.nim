## Prospective memory — future intentions with time/event triggers.
## Adapted from origine prospective.nim; PolicyType replaced by string actionType
## (no cognitive_harness dependency). Cancel ≠ complete.
import std/[tables, times, json, algorithm, strutils, os]

type
  ProspectiveTrigger* = enum
    ptTimeBased
    ptEventBased
    ptConditionBased
    ptLocationBased
    ptIntervalBased

  ProspectiveStatus* = enum
    psPending
    psTriggered
    psCompleted
    psExpired
    psCancelled

  ProspectiveIntention* = object
    id*: string
    description*: string
    createdAt*: float
    targetTime*: float
    deadline*: float
    triggerType*: ProspectiveTrigger
    triggerCondition*: string
    triggerPayload*: JsonNode
    actionType*: string
    actionParams*: JsonNode
    priority*: float
    status*: ProspectiveStatus
    triggeredAt*: float
    completedAt*: float
    retryCount*: int
    maxRetries*: int
    sourceContext*: string
    originalBinding*: string

  ProspectiveMemory* = ref object
    intentions*: Table[string, ProspectiveIntention]
    byStatus*: Table[ProspectiveStatus, seq[string]]
    byTrigger*: Table[ProspectiveTrigger, seq[string]]
    checkIntervalMs*: float
    lastCheck*: float
    reminderStages*: seq[float]
    urgencyThreshold*: float

  TriggeredIntention* = object
    intention*: ProspectiveIntention
    urgency*: float
    timeToDeadline*: float

proc newProspectiveMemory*(checkIntervalMs: float = 100.0): ProspectiveMemory =
  ProspectiveMemory(
    intentions: initTable[string, ProspectiveIntention](),
    byStatus: initTable[ProspectiveStatus, seq[string]](),
    byTrigger: initTable[ProspectiveTrigger, seq[string]](),
    checkIntervalMs: checkIntervalMs,
    lastCheck: 0.0,
    reminderStages: @[3600.0, 900.0, 300.0, 60.0],
    urgencyThreshold: 0.7
  )

proc indexIntention(pm: ProspectiveMemory, id: string) =
  if not pm.intentions.hasKey(id): return
  let intention = pm.intentions[id]
  if not pm.byStatus.hasKey(intention.status):
    pm.byStatus[intention.status] = @[]
  pm.byStatus[intention.status].add(id)
  if not pm.byTrigger.hasKey(intention.triggerType):
    pm.byTrigger[intention.triggerType] = @[]
  pm.byTrigger[intention.triggerType].add(id)

proc reindex(pm: ProspectiveMemory) =
  pm.byStatus = initTable[ProspectiveStatus, seq[string]]()
  pm.byTrigger = initTable[ProspectiveTrigger, seq[string]]()
  for id in pm.intentions.keys:
    indexIntention(pm, id)

proc addIntention*(pm: ProspectiveMemory, id, description: string,
    triggerType: ProspectiveTrigger, targetTime, deadline: float,
    actionType: string, priority: float = 0.5): ProspectiveIntention =
  let now = epochTime()
  result = ProspectiveIntention(
    id: id,
    description: description,
    createdAt: now,
    targetTime: targetTime,
    deadline: deadline,
    triggerType: triggerType,
    triggerCondition: "",
    triggerPayload: newJObject(),
    actionType: actionType,
    actionParams: newJObject(),
    priority: priority,
    status: psPending,
    triggeredAt: 0.0,
    completedAt: 0.0,
    retryCount: 0,
    maxRetries: 3,
    sourceContext: "",
    originalBinding: ""
  )
  pm.intentions[id] = result
  indexIntention(pm, id)

proc addTimeBasedIntention*(pm: ProspectiveMemory, id, description: string,
    targetTime: float, actionType: string,
    priority: float = 0.5): ProspectiveIntention =
  addIntention(pm, id, description, ptTimeBased, targetTime, targetTime + 300.0,
    actionType, priority)

proc shouldCheckNow*(pm: ProspectiveMemory): bool =
  (epochTime() - pm.lastCheck) * 1000.0 >= pm.checkIntervalMs

proc evaluateCondition*(condition: string, contextData: JsonNode): bool =
  if contextData.hasKey("condition"):
    return contextData["condition"].getStr() == condition
  false

proc checkAndTrigger*(pm: ProspectiveMemory, currentTime: float,
    contextData: JsonNode = newJObject()): seq[TriggeredIntention] =
  result = @[]
  pm.lastCheck = currentTime
  if not pm.byStatus.hasKey(psPending): return
  for id in pm.byStatus[psPending]:
    if not pm.intentions.hasKey(id): continue
    var intention = pm.intentions[id]
    var shouldTrigger = false
    var urgency = 0.0
    case intention.triggerType
    of ptTimeBased:
      if currentTime >= intention.targetTime:
        shouldTrigger = true
        urgency = 1.0
      else:
        let timeLeft = intention.deadline - currentTime
        if timeLeft < pm.reminderStages[^1]:
          urgency = 1.0 - (timeLeft / pm.reminderStages[^1])
    of ptEventBased:
      if contextData.hasKey("event_type"):
        let eventType = contextData["event_type"].getStr()
        if eventType in intention.triggerCondition:
          shouldTrigger = true
          urgency = 0.8
    of ptConditionBased:
      shouldTrigger = evaluateCondition(intention.triggerCondition, contextData)
      if shouldTrigger: urgency = 0.9
    of ptLocationBased:
      if contextData.hasKey("location") and
         contextData["location"].getStr() == intention.triggerCondition:
        shouldTrigger = true
        urgency = 0.7
    of ptIntervalBased:
      if currentTime - intention.createdAt >= intention.targetTime:
        shouldTrigger = true
        urgency = 0.6

    if currentTime > intention.deadline:
      intention.status = psExpired
      pm.intentions[id] = intention
      continue

    if shouldTrigger and urgency >= pm.urgencyThreshold:
      intention.status = psTriggered
      intention.triggeredAt = currentTime
      pm.intentions[id] = intention
      result.add(TriggeredIntention(
        intention: intention,
        urgency: urgency,
        timeToDeadline: intention.deadline - currentTime
      ))
  pm.reindex()
  result.sort(proc(a, b: TriggeredIntention): int = cmp(b.urgency, a.urgency))

proc markCompleted*(pm: ProspectiveMemory, id: string) =
  if not pm.intentions.hasKey(id): return
  pm.intentions[id].status = psCompleted
  pm.intentions[id].completedAt = epochTime()
  pm.reindex()

proc cancelIntention*(pm: ProspectiveMemory, id: string) =
  ## Requested cancellation; distinct from completed/expired.
  if not pm.intentions.hasKey(id): return
  pm.intentions[id].status = psCancelled
  pm.reindex()

proc getPendingCount*(pm: ProspectiveMemory): int =
  if pm.byStatus.hasKey(psPending): pm.byStatus[psPending].len else: 0

proc getIntention*(pm: ProspectiveMemory, id: string): ProspectiveIntention =
  if not pm.intentions.hasKey(id):
    raise newException(KeyError, "Unknown intention: " & id)
  pm.intentions[id]

proc saveToDisk*(pm: ProspectiveMemory, filepath: string) =
  var intentionsJson = newJArray()
  for id, intent in pm.intentions:
    intentionsJson.add(%*{
      "id": intent.id,
      "description": intent.description,
      "created_at": intent.createdAt,
      "target_time": intent.targetTime,
      "deadline": intent.deadline,
      "trigger_type": $intent.triggerType,
      "trigger_condition": intent.triggerCondition,
      "action_type": intent.actionType,
      "priority": intent.priority,
      "status": $intent.status,
      "retry_count": intent.retryCount
    })
  let dir = splitFile(filepath).dir
  if dir.len > 0 and not dirExists(dir): createDir(dir)
  writeFile(filepath, $(%*{"intentions": intentionsJson}))

proc loadFromDisk*(pm: ProspectiveMemory, filepath: string) =
  if not fileExists(filepath): return
  let data = parseFile(filepath)
  if not data.hasKey("intentions"): return
  for j in data["intentions"]:
    var triggerType = ptTimeBased
    for t in ProspectiveTrigger:
      if $t == j["trigger_type"].getStr(): triggerType = t
    var intention = addIntention(pm, j["id"].getStr(), j["description"].getStr(),
      triggerType, j["target_time"].getFloat(), j["deadline"].getFloat(),
      j{"action_type"}.getStr("remind"), j{"priority"}.getFloat(0.5))
    intention.triggerCondition = j{"trigger_condition"}.getStr()
    intention.retryCount = j{"retry_count"}.getInt()
    for s in ProspectiveStatus:
      if $s == j{"status"}.getStr(): intention.status = s
    pm.intentions[intention.id] = intention
  pm.reindex()
