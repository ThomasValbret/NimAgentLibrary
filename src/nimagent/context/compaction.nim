## nimagent - Budget-Driven Non-Destructive Context Compaction
## ===========================================================
## Triggered before inference when estimated input exceeds `compactionTriggerRatio` (80%)
## of the usable input budget, targeting `compactionTargetRatio` (60%) post-compaction
## to prevent thrashing on every turn.
## - Never deletes entries from `Session.entries`.
## - Feeds a bounded input (`maxCompactionInputTokens`) to the summarizer.
## - Tracks summarizer `TokenUsage`.
## - Stores `SummaryRecord` separately with `coveredMessageIds` and `coveredTurnIds`.
## - Safely degrades to deterministic window fallback if summarization fails.

import std/[strutils, sets, options]
import ../utils/async_compat
import ../utils/token_estimator
import ../messages
import ../providers/base
import ../runtime/errors
import ../memory/session
import ../storage/artifacts

export token_estimator

type
  ContextBudgetConfig* = object
    preferredRecentTurns*: int = 8 ## Preference for recent complete turns (default: 8; capped by token budget)
    reservedOutputTokens*: int = 2048 ## Output token reserve fallback when provider maxTokens unset (default: 2048)
    compactionTriggerRatio*: float = 0.80 ## Trigger ratio of usable input budget (default: 0.80)
    compactionTargetRatio*: float = 0.60 ## Target ratio after compaction to avoid re-compacting every turn (default: 0.60)
    maxCompactionInputTokens*: int = 4096 ## Hard input token bound fed to summarizer call (default: 4096)
    imageTokenEstimate*: int = 765 ## Estimated tokens per multimodal image (default: 765)
    toolProjection*: ToolProjectionConfig = defaultToolProjectionConfig()

  CompactionOutcome* = object
    triggered*: bool
    succeeded*: bool
    fallbackUsed*: bool
    usage*: TokenUsage
    summary*: Option[SummaryRecord]
    error*: string

proc defaultContextBudgetConfig*(): ContextBudgetConfig =
  ContextBudgetConfig(
    preferredRecentTurns: 8,
    reservedOutputTokens: 2048,
    compactionTriggerRatio: 0.80,
    compactionTargetRatio: 0.60,
    maxCompactionInputTokens: 4096,
    imageTokenEstimate: 765,
    toolProjection: defaultToolProjectionConfig()
  )

proc effectiveReservedOutputTokens*(
  provider: LLMProvider,
  maxContextTokens: int,
  cfg: ContextBudgetConfig
): int =
  ## Aligns output reserve with `provider.options.maxTokens` when explicitly set,
  ## falling back to `cfg.reservedOutputTokens` (2048 by default), and clamping to
  ## at most 25% of `maxContextTokens` so small/mock context windows remain usable.
  let desired =
    if provider != nil and provider.options.maxTokens.isSome and provider.options.maxTokens.get() > 0:
      provider.options.maxTokens.get()
    elif cfg.reservedOutputTokens > 0:
      cfg.reservedOutputTokens
    else:
      2048
  if maxContextTokens <= 0:
    return desired
  return min(desired, max(8, maxContextTokens div 4))

proc computeUsableInputBudget*(
  provider: LLMProvider,
  maxContextTokens: int,
  cfg: ContextBudgetConfig
): int =
  let effMax = if maxContextTokens > 0: maxContextTokens else: 8192
  let reserve = effectiveReservedOutputTokens(provider, effMax, cfg)
  max(16, effMax - reserve)

proc effectiveTokenEstimator*(provider: LLMProvider): TokenEstimator =
  ## Provider injection when set; otherwise the embedded content-class default.
  ## Decision paths never fall through to a raw len/4 expression.
  if provider != nil:
    resolveTokenEstimator(provider.tokenEstimator)
  else:
    defaultTokenEstimator()

proc estimateTextTokens*(provider: LLMProvider, text: string): int =
  if text.len == 0:
    return 0
  if provider != nil:
    return max(1, provider.countTokens(text))
  max(1, defaultTokenEstimator().estimateString(text))

proc estimateMessageTokens*(
  provider: LLMProvider,
  msg: Message,
  imageTokenEstimate: int = 765
): int =
  ## Message overhead + per-string estimates via `estimateTextTokens` /
  ## `countTokens` → TokenEstimator (keeps method overrides and injection aligned).
  result = 4 + estimateTextTokens(provider, msg.content)
  for tc in msg.toolCalls:
    result += 6 + estimateTextTokens(provider, tc.name) +
              estimateTextTokens(provider, tc.arguments)
  if msg.images.len > 0:
    result += msg.images.len * max(64, imageTokenEstimate)

proc estimateTurnTokens*(
  provider: LLMProvider,
  session: Session,
  turn: TurnSlice,
  imageTokenEstimate: int = 765
): int =
  for idx in turn.entryIndices:
    result += estimateMessageTokens(provider, session.entries[idx].projectedMessage(), imageTokenEstimate)

proc deduplicateRepeatedLines(text: string): string =
  if text.len == 0:
    return ""
  var outLines: seq[string] = @[]
  var prevLine = ""
  var repeatCount = 0
  for rawLine in text.split('\n'):
    let line = rawLine.strip(leading = false, trailing = true, chars = {'\r'})
    if outLines.len > 0 and line == prevLine and line.len > 0:
      inc repeatCount
    else:
      if repeatCount > 0:
        outLines.add("  ...[repeated " & $repeatCount & " more times]...")
        repeatCount = 0
      outLines.add(line)
      prevLine = line
  if repeatCount > 0:
    outLines.add("  ...[repeated " & $repeatCount & " more times]...")
  return outLines.join("\n")

type
  BoundedSummaryInput* = object
    text*: string
    coveredMessageIds*: seq[string] ## Only messages fully included (never clipped/omitted)
    coveredTurnIds*: seq[int]

proc formatBoundedSummaryInput*(
  provider: LLMProvider,
  session: Session,
  turnsToSummarize: seq[TurnSlice],
  maxTokens: int
): BoundedSummaryInput =
  ## Builds compaction input and records coverage *only* for turns whose full text
  ## fitted the bound. A clipped turn (and everything after) stays uncovered so
  ## later context selection can still see those messages.
  let safeMaxTokens = max(64, maxTokens)
  var parts: seq[string] = @[]
  var usedTokens = 0
  var coveredMsgs: seq[string] = @[]
  var coveredTurns: seq[int] = @[]

  let priorOpt = session.latestSummary()
  if priorOpt.isSome:
    let priorHeader = "[Previous Summary v" & $priorOpt.get().version & "]\n" & priorOpt.get().content.strip()
    let tks = estimateTextTokens(provider, priorHeader)
    if tks < safeMaxTokens div 2:
      parts.add(priorHeader)
      usedTokens += tks
    else:
      let est = effectiveTokenEstimator(provider)
      let maxChars = max(128, clipCharCap(est, safeMaxTokens div 2))
      let clipped = priorHeader[0 ..< min(priorHeader.len, maxChars)] & "\n...[prior summary clipped]..."
      parts.add(clipped)
      usedTokens += estimateTextTokens(provider, clipped)

  for t in turnsToSummarize:
    var turnLines: seq[string] = @["--- Turn #" & $t.turnId & " ---"]
    for idx in t.entryIndices:
      let e = session.entries[idx]
      let m = e.projectedMessage()
      let cleanBody = deduplicateRepeatedLines(m.content)
      var line = "[" & $m.role & " " & e.messageId & "] " & cleanBody
      if m.toolCalls.len > 0:
        var tcNames: seq[string] = @[]
        for tc in m.toolCalls:
          tcNames.add(tc.name & "(" & tc.arguments & ")")
        line &= " | toolCalls: " & tcNames.join(", ")
      if e.artifactId.len > 0:
        line &= " [artifactRef=" & e.artifactId & "]"
      turnLines.add(line)

    let blockText = turnLines.join("\n")
    let blockTokens = estimateTextTokens(provider, blockText)
    if usedTokens + blockTokens <= safeMaxTokens:
      parts.add(blockText)
      usedTokens += blockTokens
      coveredTurns.add(t.turnId)
      for mid in t.messageIds:
        coveredMsgs.add(mid)
    else:
      let remainingTokens = safeMaxTokens - usedTokens
      if remainingTokens > 24:
        let charCap = clipCharCap(effectiveTokenEstimator(provider), remainingTokens)
        let clipped = blockText[0 ..< min(blockText.len, charCap)] & "\n...[compaction input bounded]..."
        parts.add(clipped)
        # Clipped turn is NOT covered — requirement at end of a long message stays selectable.
      break

  return BoundedSummaryInput(
    text: parts.join("\n\n"),
    coveredMessageIds: coveredMsgs,
    coveredTurnIds: coveredTurns
  )

proc maybeCompactSession*(
  session: Session,
  provider: LLMProvider,
  maxContextTokens: int,
  fixedOverheadTokens: int,
  cfg: ContextBudgetConfig = defaultContextBudgetConfig(),
  force: bool = false,
  requestOptions: GenerationOptions = defaultGenerationOptions(),
  beforeSend: proc() {.closure.} = nil
): Future[CompactionOutcome] {.async.} =
  ## Checks whether uncovered session turns + fixed overhead exceed `compactionTriggerRatio`
  ## of `usableInputBudget`. When triggered, summarizes older completed turns down toward
  ## `compactionTargetRatio` (60%), storing a referenced `SummaryRecord` without deleting history.
  if session == nil or provider == nil or session.entries.len == 0:
    return CompactionOutcome()

  let usableBudget = computeUsableInputBudget(provider, maxContextTokens, cfg)
  let triggerLimit = max(8, int(float(usableBudget) * cfg.compactionTriggerRatio))
  let targetLimit = max(4, int(float(usableBudget) * cfg.compactionTargetRatio))

  let coveredSet = session.coveredMessageIdSet()
  let allTurns = session.computeTurns()

  var uncoveredCompleted: seq[TurnSlice] = @[]
  var activeTurnTokens = 0

  for t in allTurns:
    var hasUncovered = false
    for mid in t.messageIds:
      if mid notin coveredSet:
        hasUncovered = true
        break
    if not hasUncovered:
      continue
    if t.inProgress:
      activeTurnTokens += estimateTurnTokens(provider, session, t, cfg.imageTokenEstimate)
    else:
      uncoveredCompleted.add(t)

  if uncoveredCompleted.len == 0 or (not force and fixedOverheadTokens + activeTurnTokens > usableBudget):
    return CompactionOutcome()

  var turnTokenCosts = newSeq[int](uncoveredCompleted.len)
  var completedTokensTotal = 0
  for i, t in uncoveredCompleted:
    let cost = estimateTurnTokens(provider, session, t, cfg.imageTokenEstimate)
    turnTokenCosts[i] = cost
    completedTokensTotal += cost

  let totalProjectedTokens = fixedOverheadTokens + activeTurnTokens + completedTokensTotal
  if not force and totalProjectedTokens <= triggerLimit:
    return CompactionOutcome(triggered: false)

  # Select how many recent completed turns to keep raw so post-compaction tokens <= `targetLimit` (60%)
  let reserveForSummaryOverhead = min(192, max(16, targetLimit div 5))
  let rawKeepBudget = max(0, targetLimit - fixedOverheadTokens - activeTurnTokens - reserveForSummaryOverhead)

  var keepCount = 0
  var keptTokens = 0
  for i in countdown(uncoveredCompleted.high, 0):
    if keepCount >= max(1, cfg.preferredRecentTurns):
      break
    let c = turnTokenCosts[i]
    if keptTokens + c <= rawKeepBudget:
      keptTokens += c
      inc keepCount
    else:
      break

  # Always summarize at least one oldest completed turn when triggered; keep at least 1 recent completed turn if >1 exist and it fits usableBudget
  if keepCount >= uncoveredCompleted.len:
    keepCount = max(0, uncoveredCompleted.len - 1)
  elif keepCount == 0 and uncoveredCompleted.len >= 2:
    if fixedOverheadTokens + activeTurnTokens + turnTokenCosts[^1] < usableBudget:
      keepCount = 1

  let summarizeCount = uncoveredCompleted.len - keepCount
  if summarizeCount <= 0:
    return CompactionOutcome(triggered: false)

  let turnsToSummarize = uncoveredCompleted[0 ..< summarizeCount]

  let inputCap = min(cfg.maxCompactionInputTokens, max(96, usableBudget))
  let bounded = formatBoundedSummaryInput(provider, session, turnsToSummarize, inputCap)
  if bounded.coveredMessageIds.len == 0:
    # Nothing fully received — do not record a summary that would falsely cover omitted turns.
    return CompactionOutcome(
      triggered: true,
      succeeded: false,
      fallbackUsed: true,
      error: "Compaction input bound omitted all candidate turns; coverage unchanged"
    )

  let summaryMessages = @[
    systemMsg(
      "Summarize the conversation history below concisely into structured sections: " &
      "Objective, Constraints, Decisions, Key Outcomes, Open Questions. " &
      "Preserve exact identifiers, file paths, artifactIds, and explicit denials verbatim."
    ),
    userMsg(bounded.text)
  ]

  var compactOpts = if beforeSend != nil: snapshotGenerationOptions(requestOptions)
                    else: snapshotGenerationOptions(provider.options)
  compactOpts.responseSchema = nil
  if compactOpts.maxTokens.isNone:
    compactOpts.maxTokens = some(cfg.reservedOutputTokens)
  var outcome: CompactionOutcome
  try:
    if beforeSend != nil: beforeSend()
    let resp = await provider.generate(
      summaryMessages,
      toolsSchema = nil,
      forceJson = false,
      requestOptions = compactOpts
    )
    let summaryText = resp.content.strip()
    if summaryText.len == 0:
      outcome = CompactionOutcome(
        triggered: true,
        succeeded: false,
        fallbackUsed: true,
        usage: resp.usage,
        summary: none(SummaryRecord),
        error: "Summarizer returned empty content"
      )
    else:
      let rec = session.recordSummary(
        content = summaryText,
        coveredMessageIds = bounded.coveredMessageIds,
        coveredTurnIds = bounded.coveredTurnIds,
        usage = resp.usage
      )
      outcome = CompactionOutcome(
        triggered: true,
        succeeded: true,
        fallbackUsed: false,
        usage: resp.usage,
        summary: some(rec),
        error: ""
      )
  except ProviderSendExhaustedError:
    raise
  except StorageError:
    raise
  except CatchableError as e:
    outcome = CompactionOutcome(
      triggered: true,
      succeeded: false,
      fallbackUsed: true,
      usage: TokenUsage(),
      summary: none(SummaryRecord),
      error: e.msg
    )
  return outcome
