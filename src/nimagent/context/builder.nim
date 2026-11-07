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

type
  ContextManifest* = object
    manifestId*: string
    sessionId*: string
    runId*: string
    step*: int
    model*: string
    maxContextTokens*: int
    usableInputBudget*: int
    reservedOutputTokens*: int
    fixedOverheadTokens*: int
    toolsSchemaTokens*: int
    estimatedPromptTokens*: int
    selectedMessageIds*: seq[string]
    selectedTurnIds*: seq[int]
    omittedTurnIds*: seq[int]
    summaryVersion*: int
    summaryId*: string
    artifactRefs*: seq[string]
    ragSourceIds*: seq[string]
    skillNames*: seq[string]
    compactionTriggered*: bool
    compactionFallbackUsed*: bool
    timestampMs*: int64

  BuiltContext* = object
    messages*: seq[Message]
    manifest*: ContextManifest

var globalManifestCounter {.threadvar.}: int

proc nextManifestId(): string =
  inc globalManifestCounter
  "man_" & align($globalManifestCounter, 4, '0')

proc manifestToJson*(m: ContextManifest): JsonNode =
  %*{
    "manifestId": m.manifestId,
    "sessionId": m.sessionId,
    "runId": m.runId,
    "step": m.step,
    "model": m.model,
    "maxContextTokens": m.maxContextTokens,
    "usableInputBudget": m.usableInputBudget,
    "reservedOutputTokens": m.reservedOutputTokens,
    "fixedOverheadTokens": m.fixedOverheadTokens,
    "toolsSchemaTokens": m.toolsSchemaTokens,
    "estimatedPromptTokens": m.estimatedPromptTokens,
    "selectedMessageIds": m.selectedMessageIds,
    "selectedTurnIds": m.selectedTurnIds,
    "omittedTurnIds": m.omittedTurnIds,
    "summaryVersion": m.summaryVersion,
    "summaryId": m.summaryId,
    "artifactRefs": m.artifactRefs,
    "ragSourceIds": m.ragSourceIds,
    "skillNames": m.skillNames,
    "compactionTriggered": m.compactionTriggered,
    "compactionFallbackUsed": m.compactionFallbackUsed,
    "timestampMs": m.timestampMs
  }

proc composeSystemInstructionBlock*(
  session: Session,
  ragContext: string = "",
  skillsContext: string = "",
  omittedTurnIds: seq[int] = @[]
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

    let sumOpt = session.latestSummary()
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

  return parts.join("\n\n")

proc estimateFixedContextOverhead*(
  session: Session,
  provider: LLMProvider,
  toolsSchema: JsonNode = nil,
  ragContext: string = "",
  skillsContext: string = ""
): tuple[totalFixedTokens: int, toolsTokens: int] =
  let sysText = composeSystemInstructionBlock(session, ragContext, skillsContext)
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
  compactionFallbackUsed: bool = false
): BuiltContext =
  ## Constructs the exact `seq[Message]` sent to the model under budget along with its `ContextManifest`.
  ## Guarantees:
  ## - Active in-progress turn is always kept intact with all `Assistant(toolCalls) <-> Tool` pairs.
  ## - Completed recent turns are selected as whole turns (never split mid-turn!) up to
  ##   `cfg.preferredRecentTurns` and `usableInputBudget`.
  ## - `Session.entries` is never mutated or truncated.
  let effMax = if maxContextTokens > 0: maxContextTokens else: 8192
  let reservedOut = effectiveReservedOutputTokens(provider, effMax, cfg)
  let usableBudget = computeUsableInputBudget(provider, effMax, cfg)

  let (baseFixedTokens, toolsTokens) = estimateFixedContextOverhead(
    session, provider, toolsSchema, ragContext, skillsContext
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

  # Walk backward over completed uncovered turns, keeping whole turns within budget & preference
  var chosenReversed: seq[TurnSlice] = @[]
  var omittedReversed: seq[int] = @[]
  var runningTokens = baseFixedTokens + activeTokens
  let maxTurnsPref = max(1, cfg.preferredRecentTurns)

  for i in countdown(completedUncovered.high, 0):
    let candidateTurn = completedUncovered[i]
    let cost = estimateTurnTokens(provider, session, candidateTurn, cfg.imageTokenEstimate)
    if chosenReversed.len < maxTurnsPref and (runningTokens + cost <= usableBudget or (chosenReversed.len == 0 and activeTurnOpt.isNone)):
      chosenReversed.add(candidateTurn)
      runningTokens += cost
    else:
      omittedReversed.add(candidateTurn.turnId)

  chosenReversed.reverse()
  omittedReversed.reverse()

  var selectedTurns = chosenReversed
  if activeTurnOpt.isSome:
    selectedTurns.add(activeTurnOpt.get())

  let finalSysBlock = composeSystemInstructionBlock(
    session,
    ragContext = ragContext,
    skillsContext = skillsContext,
    omittedTurnIds = omittedReversed
  )

  var outMsgs: seq[Message] = @[]
  if finalSysBlock.len > 0:
    outMsgs.add(systemMsg(finalSysBlock))

  var selectedMsgIds: seq[string] = @[]
  var selectedTurnIds: seq[int] = @[]
  var artifactRefs: seq[string] = @[]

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

  let sumOpt = if session != nil: session.latestSummary() else: none(SummaryRecord)
  let manId = nextManifestId()
  let ts = nowUnixMs()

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
    toolsSchemaTokens: toolsTokens,
    estimatedPromptTokens: finalEstimatedTokens,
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

  if session != nil and session.storage != nil:
    discard session.storage.appendRecord(srkContextManifest, manId, manifestToJson(manifest), ts)

  BuiltContext(messages: outMsgs, manifest: manifest)
