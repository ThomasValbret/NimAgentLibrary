## nimagent - Turn-Coherent Context View Builder & Manifest
## ========================================================
## Projects a coherent LLM prompt view from `Session` before each inference call:
##   Instructions + Working Memory + Referenced Summary + Recent Complete Turns
##   + Active In-Progress Turn + Skills + RAG (accounting for `toolsSchema`,
##   multimodal images, and `reservedOutputTokens`).
## Produces a lightweight `ContextManifest` recording exact selected IDs, summary
## version, artifact references, and token budget breakdown without duplicating payloads.

import std/[strutils, sets, options, json, algorithm]
import ../messages
import ../providers/base
import ../storage/backend
import ../memory/session
import ../memory/basic_memory
import ./compaction

const
  ## Shared with decision assembler / runResult suspension codes.
  IndispensableContextExceedsBudgetCode* = "indispensable_context_exceeds_budget"

type
  ManifestFragmentRef* = object
    contributorId*: string
    fragmentId*: string
    sourceUri*: string
    revision*: string
    scope*: string
    startLine*: int
    endLine*: int
    totalLines*: int
    artifactId*: string
    selectionReason*: string
    estimatedTokens*: int
    completeSource*: bool ## All source lines and bytes survived projection.
    completeLines*: bool ## All lines in the displayed interval survived the byte ceiling.
    isContradiction*: bool

  ManifestOmissionRef* = object
    contributorId*: string
    fragmentId*: string
    sourceUri*: string
    revision*: string
    scope*: string
    omissionReason*: string
    estimatedTokens*: int

  ContextManifest* = object
    stablePrefixBytes*:int
    stablePrefixSha256*, toolSchemaSha256*:string
    preparations*:JsonNode
    catalogueRows*: JsonNode ## Admitted navigation rows; metadata only.
    catalogueLayout*:JsonNode ## Metadata-only placement/admission receipt, nil for ordinary context.
    cognition*:JsonNode ## Metadata only: selected method, reason and complementary review.
    facetSearch*:JsonNode ## Bounded recall counts; no raw axis text.
    roleId*, roleRevision*: string
    manifestId*: string
    sessionId*: string
    runId*: string
    step*: int
    model*: string
    decisionId*: string
    decisionPurpose*: string
    decisionMode*: string
    inferenceActionId*: string
    policyId*: string
    maxContextTokens*: int
    usableInputBudget*: int
    reservedOutputTokens*: int
    fixedOverheadTokens*: int
    indispensableTokens*: int
    toolsSchemaTokens*: int
    estimatedPromptTokens*: int
    budgetFailureCode*: string
    selectedMessageIds*: seq[string]
    selectedTurnIds*: seq[int]
    omittedTurnIds*: seq[int]
    includedFragments*: seq[ManifestFragmentRef]
    omittedFragments*: seq[ManifestOmissionRef]
    selectedToolNames*: seq[string]
    omittedToolNames*: seq[string]
    openContradictionIds*: seq[string]
    staleConclusionIds*: seq[string]
    summaryVersion*: int
    summaryId*: string
    artifactRefs*: seq[string]
    ragSourceIds*: seq[string]
    skillNames*: seq[string]
    compactionTriggered*: bool
    compactionFallbackUsed*: bool
    reportedUsage*: TokenUsage
    timestampMs*: int64

  BuiltContext* = object
    messages*: seq[Message]
    manifest*: ContextManifest

var globalManifestCounter {.threadvar.}: int

proc nextManifestId*(): string =
  inc globalManifestCounter
  "man_" & align($globalManifestCounter, 4, '0')

proc manifestToJson*(m: ContextManifest): JsonNode =
  var incArr = newJArray()
  for f in m.includedFragments:
    incArr.add(%*{
      "contributorId": f.contributorId,
      "fragmentId": f.fragmentId,
      "sourceUri": f.sourceUri,
      "revision": f.revision,
      "scope": f.scope,
      "startLine": f.startLine,
      "endLine": f.endLine,
      "totalLines": f.totalLines,
      "artifactId": f.artifactId,
      "selectionReason": f.selectionReason,
      "estimatedTokens": f.estimatedTokens,
      "completeSource": f.completeSource,
      "completeLines": f.completeLines,
      "isContradiction": f.isContradiction
    })
  var omArr = newJArray()
  for o in m.omittedFragments:
    omArr.add(%*{
      "contributorId": o.contributorId,
      "fragmentId": o.fragmentId,
      "sourceUri": o.sourceUri,
      "revision": o.revision,
      "scope": o.scope,
      "omissionReason": o.omissionReason,
      "estimatedTokens": o.estimatedTokens
    })
  %*{
    "manifestId": m.manifestId,
    "sessionId": m.sessionId,
    "runId": m.runId,
    "step": m.step,
    "model": m.model,
    "stablePrefixBytes":m.stablePrefixBytes,"stablePrefixSha256":m.stablePrefixSha256,
    "toolSchemaSha256":m.toolSchemaSha256,"preparations":(if m.preparations == nil: newJNull() else: m.preparations),
    "catalogueRows": (if m.catalogueRows == nil: newJNull() else: m.catalogueRows),
    "catalogueLayout": (if m.catalogueLayout == nil: newJNull() else: m.catalogueLayout),
    "cognition": (if m.cognition == nil: newJNull() else: m.cognition),
    "facetSearch": (if m.facetSearch == nil: newJNull() else: m.facetSearch),
    "roleId": m.roleId, "roleRevision": m.roleRevision,
    "decisionId": m.decisionId,
    "decisionPurpose": m.decisionPurpose,
    "decisionMode": m.decisionMode,
    "inferenceActionId": m.inferenceActionId,
    "policyId": m.policyId,
    "maxContextTokens": m.maxContextTokens,
    "usableInputBudget": m.usableInputBudget,
    "reservedOutputTokens": m.reservedOutputTokens,
    "fixedOverheadTokens": m.fixedOverheadTokens,
    "indispensableTokens": m.indispensableTokens,
    "toolsSchemaTokens": m.toolsSchemaTokens,
    "estimatedPromptTokens": m.estimatedPromptTokens,
    "budgetFailureCode": m.budgetFailureCode,
    "selectedMessageIds": m.selectedMessageIds,
    "selectedTurnIds": m.selectedTurnIds,
    "omittedTurnIds": m.omittedTurnIds,
    "includedFragments": incArr,
    "omittedFragments": omArr,
    "selectedToolNames": m.selectedToolNames,
    "omittedToolNames": m.omittedToolNames,
    "openContradictionIds": m.openContradictionIds,
    "staleConclusionIds": m.staleConclusionIds,
    "summaryVersion": m.summaryVersion,
    "summaryId": m.summaryId,
    "artifactRefs": m.artifactRefs,
    "ragSourceIds": m.ragSourceIds,
    "skillNames": m.skillNames,
    "compactionTriggered": m.compactionTriggered,
    "compactionFallbackUsed": m.compactionFallbackUsed,
    "reportedUsage": {
      "promptTokens": m.reportedUsage.promptTokens,
      "completionTokens": m.reportedUsage.completionTokens,
      "totalTokens": m.reportedUsage.totalTokens
    },
    "timestampMs": m.timestampMs
  }

proc manifestFromJson*(node: JsonNode): ContextManifest =
  if node == nil or node.kind != JObject:
    return ContextManifest()
  var incList: seq[ManifestFragmentRef] = @[]
  if node.hasKey("includedFragments") and node["includedFragments"].kind == JArray:
    for f in node["includedFragments"]:
      if f.kind == JObject:
        incList.add(ManifestFragmentRef(
          contributorId: f{"contributorId"}.getStr(),
          fragmentId: f{"fragmentId"}.getStr(""),
          sourceUri: f{"sourceUri"}.getStr(""),
          revision: f{"revision"}.getStr(""),
          scope: f{"scope"}.getStr(""),
          startLine: f{"startLine"}.getInt(0),
          endLine: f{"endLine"}.getInt(0),
          totalLines: f{"totalLines"}.getInt(0),
          artifactId: f{"artifactId"}.getStr(""),
          selectionReason: f{"selectionReason"}.getStr(""),
          estimatedTokens: f{"estimatedTokens"}.getInt(0),
          completeSource: f{"completeSource"}.getBool(false),
          completeLines: f{"completeLines"}.getBool(f{"completeSource"}.getBool(false)),
          isContradiction: f{"isContradiction"}.getBool(false)
        ))
  var omList: seq[ManifestOmissionRef] = @[]
  if node.hasKey("omittedFragments") and node["omittedFragments"].kind == JArray:
    for o in node["omittedFragments"]:
      if o.kind == JObject:
        omList.add(ManifestOmissionRef(
          contributorId: o{"contributorId"}.getStr(),
          fragmentId: o{"fragmentId"}.getStr(""),
          sourceUri: o{"sourceUri"}.getStr(""),
          revision: o{"revision"}.getStr(""),
          scope: o{"scope"}.getStr(""),
          omissionReason: o{"omissionReason"}.getStr(""),
          estimatedTokens: o{"estimatedTokens"}.getInt(0)
        ))
  proc readStrSeq(n: JsonNode, key: string): seq[string] =
    result = @[]
    if n.hasKey(key) and n[key].kind == JArray:
      for x in n[key]: result.add(x.getStr())
  proc readIntSeq(n: JsonNode, key: string): seq[int] =
    result = @[]
    if n.hasKey(key) and n[key].kind == JArray:
      for x in n[key]: result.add(x.getInt())

  var repUsage = TokenUsage()
  if node.hasKey("reportedUsage") and node["reportedUsage"].kind == JObject:
    let u = node["reportedUsage"]
    repUsage = TokenUsage(
      promptTokens: u{"promptTokens"}.getInt(0),
      completionTokens: u{"completionTokens"}.getInt(0),
      totalTokens: u{"totalTokens"}.getInt(0)
    )

  ContextManifest(
    manifestId: node{"manifestId"}.getStr(""),
    sessionId: node{"sessionId"}.getStr(""),
    runId: node{"runId"}.getStr(""),
    step: node{"step"}.getInt(0),
    model: node{"model"}.getStr(""),
    stablePrefixBytes:node{"stablePrefixBytes"}.getInt,stablePrefixSha256:node{"stablePrefixSha256"}.getStr,
    toolSchemaSha256:node{"toolSchemaSha256"}.getStr,preparations:node{"preparations"},
    catalogueRows: (if node{"catalogueRows"} != nil and node["catalogueRows"].kind == JArray: node["catalogueRows"] else: nil),
    catalogueLayout: (if node{"catalogueLayout"} != nil and node["catalogueLayout"].kind == JObject: node["catalogueLayout"] else: nil),
    cognition:node{"cognition"},
    facetSearch:node{"facetSearch"},
    roleId: node{"roleId"}.getStr(), roleRevision: node{"roleRevision"}.getStr(),
    decisionId: node{"decisionId"}.getStr(""),
    decisionPurpose: node{"decisionPurpose"}.getStr(""),
    decisionMode: node{"decisionMode"}.getStr(""),
    inferenceActionId: node{"inferenceActionId"}.getStr(""),
    policyId: node{"policyId"}.getStr(""),
    maxContextTokens: node{"maxContextTokens"}.getInt(0),
    usableInputBudget: node{"usableInputBudget"}.getInt(0),
    reservedOutputTokens: node{"reservedOutputTokens"}.getInt(0),
    fixedOverheadTokens: node{"fixedOverheadTokens"}.getInt(0),
    indispensableTokens: node{"indispensableTokens"}.getInt(0),
    toolsSchemaTokens: node{"toolsSchemaTokens"}.getInt(0),
    estimatedPromptTokens: node{"estimatedPromptTokens"}.getInt(0),
    budgetFailureCode: node{"budgetFailureCode"}.getStr(""),
    selectedMessageIds: readStrSeq(node, "selectedMessageIds"),
    selectedTurnIds: readIntSeq(node, "selectedTurnIds"),
    omittedTurnIds: readIntSeq(node, "omittedTurnIds"),
    includedFragments: incList,
    omittedFragments: omList,
    selectedToolNames: readStrSeq(node, "selectedToolNames"),
    omittedToolNames: readStrSeq(node, "omittedToolNames"),
    openContradictionIds: readStrSeq(node, "openContradictionIds"),
    staleConclusionIds: readStrSeq(node, "staleConclusionIds"),
    summaryVersion: node{"summaryVersion"}.getInt(0),
    summaryId: node{"summaryId"}.getStr(""),
    artifactRefs: readStrSeq(node, "artifactRefs"),
    ragSourceIds: readStrSeq(node, "ragSourceIds"),
    skillNames: readStrSeq(node, "skillNames"),
    compactionTriggered: node{"compactionTriggered"}.getBool(false),
    compactionFallbackUsed: node{"compactionFallbackUsed"}.getBool(false),
    reportedUsage: repUsage,
    timestampMs: (if node.hasKey("timestampMs"): node["timestampMs"].getBiggestInt() else: 0'i64)
  )

proc composeSystemInstructionBlock*(
  session: Session,
  ragContext: string = "",
  skillsContext: string = "",
  omittedTurnIds: seq[int] = @[],
  phaseInstruction = ""
): string =
  var baseSys =
    if session != nil and session.entries.len > 0 and
       session.entries[0].turnId == 0 and session.entries[0].message.role == Role.System:
      session.entries[0].message.content
    elif session != nil:
      session.systemPrompt
    else:
      "You are a helpful AI assistant."

  var parts: seq[string] = @[]
  if baseSys.strip().len > 0:
    parts.add(baseSys.strip())

  if session != nil:
    let wmBlock = formatWorkingMemoryBlock(session.workingMemory)
    if wmBlock.len > 0:
      parts.add(wmBlock)

    let sumOpt = session.latestValidSummary()
    if sumOpt.isSome:
      let s = sumOpt.get()
      parts.add(
        "--- PRIOR CONVERSATION SUMMARY (v" & $s.version &
        ", id=" & s.summaryId & ") ---\n" &
        s.content.strip() &
        "\n-------------------------------------------------"
      )

  if omittedTurnIds.len > 0:
    var tidStrs: seq[string] = @[]
    for tid in omittedTurnIds:
      tidStrs.add("#" & $tid)
    parts.add(
      "[Context Budget Notice: older completed turns (" & tidStrs.join(", ") &
      ") were omitted from this prompt window to stay within token budget; full history remains retained in session.]"
    )

  let extra = formatExtraSystemBlocks(ragContext, skillsContext)
  if extra.strip().len > 0:
    parts.add(extra.strip())

  if phaseInstruction.len > 0:
    parts.add(phaseInstruction)
  return parts.join("\n\n")

proc estimateFixedContextOverhead*(
  session: Session,
  provider: LLMProvider,
  toolsSchema: JsonNode = nil,
  ragContext: string = "",
  skillsContext: string = "",
  phaseInstruction = ""
): tuple[totalFixedTokens: int, toolsTokens: int] =
  let sysText = composeSystemInstructionBlock(session, ragContext, skillsContext, phaseInstruction = phaseInstruction)
  let sysTokens = if sysText.len > 0: 4 + estimateTextTokens(provider, sysText) else: 0
  let tTokens = if toolsSchema != nil: estimateTextTokens(provider, $toolsSchema) else: 0
  return (sysTokens + tTokens, tTokens)

proc buildContextView*(
  session: Session,
  provider: LLMProvider,
  maxContextTokens: int,
  cfg: ContextBudgetConfig = defaultContextBudgetConfig(),
  toolsSchema: JsonNode = nil,
  ragContext: string = "",
  ragSourceIds: seq[string] = @[],
  skillsContext: string = "",
  skillNames: seq[string] = @[],
  runId: string = "",
  step: int = 1,
  modelName: string = "",
  compactionTriggered: bool = false,
  compactionFallbackUsed: bool = false,
  persistManifest: bool = true,
  completedTurnLimit: int = -1,
  phaseInstruction = ""
): BuiltContext =
  ## Constructs the exact `seq[Message]` sent to the model under budget along with its `ContextManifest`.
  ## Guarantees:
  ## - Active in-progress turn is always kept intact with all `Assistant(toolCalls) <-> Tool` pairs.
  ## - Completed recent turns are selected as whole turns (never split mid-turn!) up to
  ##   `cfg.preferredRecentTurns` and `usableInputBudget`.
  ## - `completedTurnLimit` optionally reduces completed turns, including to zero;
  ##   it never removes the active turn. The default preserves the legacy preference.
  ## - `Session.entries` is never mutated or truncated.
  let effMax = if maxContextTokens > 0: maxContextTokens else: 8192
  let reservedOut = effectiveReservedOutputTokens(provider, effMax, cfg)
  let usableBudget = computeUsableInputBudget(provider, effMax, cfg)

  let (baseFixedTokens, toolsTokens) = estimateFixedContextOverhead(
    session, provider, toolsSchema, ragContext, skillsContext, phaseInstruction
  )

  let coveredSet = if session != nil: session.coveredMessageIdSet() else: initHashSet[string]()
  let allTurns = if session != nil: session.computeTurns() else: @[]

  var activeTurnOpt = none(TurnSlice)
  var completedUncovered: seq[TurnSlice] = @[]

  for t in allTurns:
    var hasUncovered = false
    for mid in t.messageIds:
      if mid notin coveredSet:
        hasUncovered = true
        break
    if not hasUncovered:
      continue
    if t.inProgress:
      activeTurnOpt = some(t)
    else:
      completedUncovered.add(t)

  let activeTokens =
    if activeTurnOpt.isSome:
      estimateTurnTokens(provider, session, activeTurnOpt.get(), cfg.imageTokenEstimate)
    else:
      0

  let indispensableTokens = baseFixedTokens + activeTokens
  let budgetFailure =
    if usableBudget <= 0 or indispensableTokens > usableBudget:
      IndispensableContextExceedsBudgetCode
    else:
      ""

  # Walk backward over completed uncovered turns, keeping whole turns within budget & preference
  var chosenReversed: seq[TurnSlice] = @[]
  var omittedReversed: seq[int] = @[]
  var runningTokens = indispensableTokens
  let maxTurnsPref =
    if completedTurnLimit >= 0: completedTurnLimit
    else: max(1, cfg.preferredRecentTurns)

  if budgetFailure.len == 0:
    for i in countdown(completedUncovered.high, 0):
      let candidateTurn = completedUncovered[i]
      let cost = estimateTurnTokens(provider, session, candidateTurn, cfg.imageTokenEstimate)
      if chosenReversed.len < maxTurnsPref and (runningTokens + cost <= usableBudget or (chosenReversed.len == 0 and activeTurnOpt.isNone)):
        chosenReversed.add(candidateTurn)
        runningTokens += cost
      else:
        omittedReversed.add(candidateTurn.turnId)
  else:
    for t in completedUncovered:
      omittedReversed.add(t.turnId)

  chosenReversed.reverse()
  omittedReversed.reverse()

  var selectedTurns = chosenReversed
  if budgetFailure.len == 0 and activeTurnOpt.isSome:
    selectedTurns.add(activeTurnOpt.get())

  let finalSysBlock = composeSystemInstructionBlock(
    session,
    ragContext = ragContext,
    skillsContext = skillsContext,
    omittedTurnIds = omittedReversed,
    phaseInstruction = phaseInstruction
  )

  var outMsgs: seq[Message] = @[]
  if budgetFailure.len == 0 and finalSysBlock.len > 0:
    # The optional omission notice can itself exceed the remaining window.
    let withNotice = systemMsg(finalSysBlock)
    if omittedReversed.len > 0 and runningTokens - baseFixedTokens + toolsTokens +
        estimateMessageTokens(provider, withNotice, cfg.imageTokenEstimate) > usableBudget:
      let required = composeSystemInstructionBlock(session, ragContext, skillsContext,
        phaseInstruction = phaseInstruction)
      if required.len > 0:
        outMsgs.add(systemMsg(required))
    else:
      outMsgs.add(withNotice)

  var selectedMsgIds: seq[string] = @[]
  var selectedTurnIds: seq[int] = @[]
  var artifactRefs: seq[string] = @[]

  if budgetFailure.len == 0:
    for t in selectedTurns:
      selectedTurnIds.add(t.turnId)
      for idx in t.entryIndices:
        let e = session.entries[idx]
        if e.messageId in coveredSet:
          continue
        outMsgs.add(e.projectedMessage())
        selectedMsgIds.add(e.messageId)
        if e.artifactId.len > 0 and e.artifactId notin artifactRefs:
          artifactRefs.add(e.artifactId)

  var finalEstimatedTokens = toolsTokens
  for m in outMsgs:
    finalEstimatedTokens += estimateMessageTokens(provider, m, cfg.imageTokenEstimate)
  if budgetFailure.len > 0:
    finalEstimatedTokens = indispensableTokens

  let sumOpt = if session != nil: session.latestValidSummary() else: none(SummaryRecord)
  let manId = nextManifestId()
  let ts = nowUnixMs()

  var toolNames: seq[string]
  if budgetFailure.len == 0 and toolsSchema != nil and toolsSchema.kind == JArray:
    for spec in toolsSchema:
      let name = spec{"function","name"}.getStr(spec{"name"}.getStr)
      if name.len > 0 and name notin toolNames: toolNames.add(name)

  let manifest = ContextManifest(
    manifestId: manId,
    sessionId: (if session != nil: session.sessionId else: ""),
    runId: runId,
    step: step,
    model: modelName,
    maxContextTokens: effMax,
    usableInputBudget: usableBudget,
    reservedOutputTokens: reservedOut,
    fixedOverheadTokens: baseFixedTokens,
    indispensableTokens: indispensableTokens,
    toolsSchemaTokens: toolsTokens,
    selectedToolNames: toolNames,
    estimatedPromptTokens: finalEstimatedTokens,
    budgetFailureCode: budgetFailure,
    selectedMessageIds: selectedMsgIds,
    selectedTurnIds: selectedTurnIds,
    omittedTurnIds: omittedReversed,
    summaryVersion: (if sumOpt.isSome: sumOpt.get().version else: 0),
    summaryId: (if sumOpt.isSome: sumOpt.get().summaryId else: ""),
    artifactRefs: artifactRefs,
    ragSourceIds: ragSourceIds,
    skillNames: skillNames,
    compactionTriggered: compactionTriggered,
    compactionFallbackUsed: compactionFallbackUsed,
    timestampMs: ts
  )

  if persistManifest and session != nil and session.storage != nil:
    discard session.storage.appendRecord(srkContextManifest, manId, manifestToJson(manifest), ts)

  BuiltContext(messages: outMsgs, manifest: manifest)
