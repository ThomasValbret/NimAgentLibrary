## examples/deep/types - Deep v0 Console Document Investigation & Synthesis Types
## ==============================================================================
## Example-specific document investigation policy built on NimAgent's
## shared task runtime, `ContextFragmentStore`, `EvidenceLedger`, and `assembleDecisionContext`.

import std/[json, strutils]
import nimagent/core/procedure
import nimagent/context/evidence
import nimagent/context/passages

type
  DeepStorageProfileKind* = enum
    dspkAutonomousNoSql = "autonomous_nosql"
    dspkSqlite = "sqlite_sql"

  DeepWorkItemKind* = enum
    dwikAuditCorpus = "audit_corpus"
    dwikInspectDocument = "inspect_document"
    dwikEvaluateQuestion = "evaluate_question"
    dwikComposeSynthesis = "compose_synthesis"

  DeepWorkItemStatus* = enum
    dwisPending = "pending"
    dwisVerified = "verified"
    dwisReopened = "reopened"

  DeepQuestionSpec* = object
    questionId*: string
    topic*: string
    question*: string
    relevantDocUris*: seq[string]

  DeepWorkItem* = object
    itemId*: string
    stepName*: string
    kind*: DeepWorkItemKind
    description*: string
    dependsOn*: seq[string]
    targetDocUri*: string
    targetQuestionId*: string
    status*: DeepWorkItemStatus

  DeepCitationRef* = object
    fragmentId*: string
    sourceUri*: string
    revision*: string
    supportingExcerpt*: string

  DeepSynthesisFinding* = object
    questionId*: string
    topic*: string
    conclusionId*: string
    status*: ConclusionStatus
    statement*: string
    citations*: seq[DeepCitationRef]
    openContradictionId*: string
    insufficientReason*: string

  DeepSynthesisReport* = object
    taskId*: string
    sessionId*: string
    goal*: string
    corpusDir*: string
    storageProfile*: DeepStorageProfileKind
    generatedAtMs*: int64
    changedSourcesOnResume*: seq[string]
    reopenedConclusionIds*: seq[string]
    preservedConclusionIds*: seq[string]
    workPlan*: seq[DeepWorkItem]
    findings*: seq[DeepSynthesisFinding]
    markdownBody*: string

  DeepTaskConfig* = object
    sessionId*: string
    goal*: string
    corpusDir*: string
    runDir*: string
    allowedScopes*: seq[string]
    forbiddenDataSubjects*: seq[string]
    questions*: seq[DeepQuestionSpec]
    workPlan*: seq[DeepWorkItem]
    storageProfile*: DeepStorageProfileKind
    sqliteDbPath*: string
    budget*: TaskBudget
    maxContextTokens*: int
    selectionPolicy*: ContextSelectionPolicy ## default `cspHeadWindow` (current behaviour); `cspTargetedPassages` centres the 60-line window on the evidence

proc parseSelectionPolicy*(raw: string): ContextSelectionPolicy =
  for k in ContextSelectionPolicy:
    if $k == raw.strip():
      return k
  return cspHeadWindow

proc parseStorageProfileKind*(raw: string): DeepStorageProfileKind =
  for k in DeepStorageProfileKind:
    if $k == raw.strip():
      return k
  return dspkAutonomousNoSql

proc parseWorkItemKind*(raw: string): DeepWorkItemKind =
  for k in DeepWorkItemKind:
    if $k == raw.strip():
      return k
  return dwikInspectDocument

proc parseWorkItemStatus*(raw: string): DeepWorkItemStatus =
  for st in DeepWorkItemStatus:
    if $st == raw.strip():
      return st
  return dwisPending

proc toJson*(q: DeepQuestionSpec): JsonNode =
  %*{
    "questionId": q.questionId,
    "topic": q.topic,
    "question": q.question,
    "relevantDocUris": q.relevantDocUris
  }

proc questionSpecFromJson*(node: JsonNode): DeepQuestionSpec =
  if node == nil or node.kind != JObject:
    return DeepQuestionSpec()
  var uris: seq[string] = @[]
  if node.hasKey("relevantDocUris") and node["relevantDocUris"].kind == JArray:
    for u in node["relevantDocUris"]:
      uris.add(u.getStr(""))
  DeepQuestionSpec(
    questionId: node{"questionId"}.getStr(""),
    topic: node{"topic"}.getStr(""),
    question: node{"question"}.getStr(""),
    relevantDocUris: uris
  )

proc toJson*(item: DeepWorkItem): JsonNode =
  %*{
    "itemId": item.itemId,
    "stepName": item.stepName,
    "kind": $item.kind,
    "description": item.description,
    "dependsOn": item.dependsOn,
    "targetDocUri": item.targetDocUri,
    "targetQuestionId": item.targetQuestionId,
    "status": $item.status
  }

proc workItemFromJson*(node: JsonNode): DeepWorkItem =
  if node == nil or node.kind != JObject:
    return DeepWorkItem()
  var deps: seq[string] = @[]
  if node.hasKey("dependsOn") and node["dependsOn"].kind == JArray:
    for d in node["dependsOn"]:
      deps.add(d.getStr(""))
  DeepWorkItem(
    itemId: node{"itemId"}.getStr(""),
    stepName: node{"stepName"}.getStr(""),
    kind: parseWorkItemKind(node{"kind"}.getStr("")),
    description: node{"description"}.getStr(""),
    dependsOn: deps,
    targetDocUri: node{"targetDocUri"}.getStr(""),
    targetQuestionId: node{"targetQuestionId"}.getStr(""),
    status: parseWorkItemStatus(node{"status"}.getStr(""))
  )

proc toJson*(cit: DeepCitationRef): JsonNode =
  %*{
    "fragmentId": cit.fragmentId,
    "sourceUri": cit.sourceUri,
    "revision": cit.revision,
    "supportingExcerpt": cit.supportingExcerpt
  }

proc citationRefFromJson*(node: JsonNode): DeepCitationRef =
  if node == nil or node.kind != JObject:
    return DeepCitationRef()
  DeepCitationRef(
    fragmentId: node{"fragmentId"}.getStr(""),
    sourceUri: node{"sourceUri"}.getStr(""),
    revision: node{"revision"}.getStr(""),
    supportingExcerpt: node{"supportingExcerpt"}.getStr("")
  )

proc toJson*(f: DeepSynthesisFinding): JsonNode =
  var cits = newJArray()
  for c in f.citations:
    cits.add(c.toJson())
  %*{
    "questionId": f.questionId,
    "topic": f.topic,
    "conclusionId": f.conclusionId,
    "status": $f.status,
    "statement": f.statement,
    "citations": cits,
    "openContradictionId": f.openContradictionId,
    "insufficientReason": f.insufficientReason
  }

proc findingFromJson*(node: JsonNode): DeepSynthesisFinding =
  if node == nil or node.kind != JObject:
    return DeepSynthesisFinding()
  var cits: seq[DeepCitationRef] = @[]
  if node.hasKey("citations") and node["citations"].kind == JArray:
    for c in node["citations"]:
      cits.add(citationRefFromJson(c))
  DeepSynthesisFinding(
    questionId: node{"questionId"}.getStr(""),
    topic: node{"topic"}.getStr(""),
    conclusionId: node{"conclusionId"}.getStr(""),
    status: parseConclusionStatus(node{"status"}.getStr("")),
    statement: node{"statement"}.getStr(""),
    citations: cits,
    openContradictionId: node{"openContradictionId"}.getStr(""),
    insufficientReason: node{"insufficientReason"}.getStr("")
  )

proc toJson*(rep: DeepSynthesisReport): JsonNode =
  var planArr = newJArray()
  for w in rep.workPlan:
    planArr.add(w.toJson())
  var findArr = newJArray()
  for f in rep.findings:
    findArr.add(f.toJson())
  %*{
    "taskId": rep.taskId,
    "sessionId": rep.sessionId,
    "goal": rep.goal,
    "corpusDir": rep.corpusDir,
    "storageProfile": $rep.storageProfile,
    "generatedAtMs": rep.generatedAtMs,
    "changedSourcesOnResume": rep.changedSourcesOnResume,
    "reopenedConclusionIds": rep.reopenedConclusionIds,
    "preservedConclusionIds": rep.preservedConclusionIds,
    "workPlan": planArr,
    "findings": findArr,
    "markdownBody": rep.markdownBody
  }

proc synthesisReportFromJson*(node: JsonNode): DeepSynthesisReport =
  if node == nil or node.kind != JObject:
    return DeepSynthesisReport()
  var changed: seq[string] = @[]
  if node.hasKey("changedSourcesOnResume") and node["changedSourcesOnResume"].kind == JArray:
    for x in node["changedSourcesOnResume"]:
      changed.add(x.getStr(""))
  var reopened: seq[string] = @[]
  if node.hasKey("reopenedConclusionIds") and node["reopenedConclusionIds"].kind == JArray:
    for x in node["reopenedConclusionIds"]:
      reopened.add(x.getStr(""))
  var preserved: seq[string] = @[]
  if node.hasKey("preservedConclusionIds") and node["preservedConclusionIds"].kind == JArray:
    for x in node["preservedConclusionIds"]:
      preserved.add(x.getStr(""))
  var plan: seq[DeepWorkItem] = @[]
  if node.hasKey("workPlan") and node["workPlan"].kind == JArray:
    for x in node["workPlan"]:
      plan.add(workItemFromJson(x))
  var finds: seq[DeepSynthesisFinding] = @[]
  if node.hasKey("findings") and node["findings"].kind == JArray:
    for x in node["findings"]:
      finds.add(findingFromJson(x))
  DeepSynthesisReport(
    taskId: node{"taskId"}.getStr(""),
    sessionId: node{"sessionId"}.getStr(""),
    goal: node{"goal"}.getStr(""),
    corpusDir: node{"corpusDir"}.getStr(""),
    storageProfile: parseStorageProfileKind(node{"storageProfile"}.getStr("")),
    generatedAtMs: (if node.hasKey("generatedAtMs"): node["generatedAtMs"].getBiggestInt() else: 0'i64),
    changedSourcesOnResume: changed,
    reopenedConclusionIds: reopened,
    preservedConclusionIds: preserved,
    workPlan: plan,
    findings: finds,
    markdownBody: node{"markdownBody"}.getStr("")
  )

proc toJson*(cfg: DeepTaskConfig): JsonNode =
  var qsArr = newJArray()
  for q in cfg.questions:
    qsArr.add(q.toJson())
  var wpArr = newJArray()
  for w in cfg.workPlan:
    wpArr.add(w.toJson())
  %*{
    "sessionId": cfg.sessionId,
    "goal": cfg.goal,
    "corpusDir": cfg.corpusDir,
    "runDir": cfg.runDir,
    "allowedScopes": cfg.allowedScopes,
    "forbiddenDataSubjects": cfg.forbiddenDataSubjects,
    "questions": qsArr,
    "workPlan": wpArr,
    "storageProfile": $cfg.storageProfile,
    "sqliteDbPath": cfg.sqliteDbPath,
    "budget": {
      "maxSteps": cfg.budget.maxSteps,
      "maxToolCalls": cfg.budget.maxToolCalls,
      "maxInferences": cfg.budget.maxInferences,
      "maxTotalTokens": cfg.budget.maxTotalTokens
    },
    "maxContextTokens": cfg.maxContextTokens,
    "selectionPolicy": $cfg.selectionPolicy
  }

proc deepConfigFromJson*(node: JsonNode): DeepTaskConfig =
  if node == nil or node.kind != JObject:
    return DeepTaskConfig()
  var scopes: seq[string] = @[]
  if node.hasKey("allowedScopes") and node["allowedScopes"].kind == JArray:
    for s in node["allowedScopes"]:
      scopes.add(s.getStr(""))
  var forbidden: seq[string] = @[]
  if node.hasKey("forbiddenDataSubjects") and node["forbiddenDataSubjects"].kind == JArray:
    for f in node["forbiddenDataSubjects"]:
      forbidden.add(f.getStr(""))
  var qs: seq[DeepQuestionSpec] = @[]
  if node.hasKey("questions") and node["questions"].kind == JArray:
    for q in node["questions"]:
      qs.add(questionSpecFromJson(q))
  var wp: seq[DeepWorkItem] = @[]
  if node.hasKey("workPlan") and node["workPlan"].kind == JArray:
    for w in node["workPlan"]:
      wp.add(workItemFromJson(w))
  let bNode = node{"budget"}
  let bud = initTaskBudget(
    maxSteps = (if bNode != nil: bNode{"maxSteps"}.getInt(50) else: 50),
    maxToolCalls = (if bNode != nil: bNode{"maxToolCalls"}.getInt(30) else: 30),
    maxInferences = (if bNode != nil: bNode{"maxInferences"}.getInt(16) else: 16),
    maxTotalTokens = (if bNode != nil: bNode{"maxTotalTokens"}.getInt(96_000) else: 96_000)
  )
  DeepTaskConfig(
    sessionId: node{"sessionId"}.getStr("deep_v0_session"),
    goal: node{"goal"}.getStr(""),
    corpusDir: node{"corpusDir"}.getStr(""),
    runDir: node{"runDir"}.getStr(""),
    allowedScopes: (if scopes.len > 0: scopes else: @["corpus"]),
    forbiddenDataSubjects: forbidden,
    questions: qs,
    workPlan: wp,
    storageProfile: parseStorageProfileKind(node{"storageProfile"}.getStr("autonomous_nosql")),
    sqliteDbPath: node{"sqliteDbPath"}.getStr(""),
    budget: bud,
    maxContextTokens: node{"maxContextTokens"}.getInt(8192),
    selectionPolicy: parseSelectionPolicy(node{"selectionPolicy"}.getStr(""))
  )
