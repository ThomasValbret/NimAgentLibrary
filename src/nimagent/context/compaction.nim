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
## - Code-oriented (E3): keep paths/signatures/citations; summarize prose; never paraphrase
##   code so that references are lost. Trigger/target costs use C2 `TokenEstimator`.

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
  CataloguePlacement* = enum
    catBeforeHistory = "before_history"
    catBeforeLatestUser = "before_latest_user"
    catBeforeDecision = "before_decision"
    catDecisionTail = "decision_tail"
    catOmit = "omit"

  ContextBudgetConfig* = object
    cataloguePlacement*: CataloguePlacement = catBeforeHistory
    maxCatalogueTokens*: int = 2048 ## Optional residual ceiling; 0 disables catalogue admission.
    preferredRecentTurns*: int = 8 ## Preference for recent complete turns (default: 8; capped by token budget)
    reservedOutputTokens*: int = 2048 ## Output token reserve fallback when provider maxTokens unset (default: 2048)
    fullOutputReservation*: bool ## Opt-in: reserve the whole configured/requested output allowance.
    compactionTriggerRatio*: float = 0.80 ## Trigger ratio of usable input budget (default: 0.80)
    compactionTargetRatio*: float = 0.60 ## Target ratio after compaction to avoid re-compacting every turn (default: 0.60)
    maxCompactionInputTokens*: int = 4096 ## Hard input token bound fed to summarizer call (default: 4096)
    imageTokenEstimate*: int = 765 ## Estimated tokens per multimodal image (default: 765)
    toolProjection*: ToolProjectionConfig = defaultToolProjectionConfig()

  CompactionOutcome* = object
    triggered*: bool
    succeeded*: bool
    fallbackUsed*: bool
    servedProvider*: string
    usage*: TokenUsage
    summary*: Option[SummaryRecord]
    error*: string

proc defaultContextBudgetConfig*(): ContextBudgetConfig =
  ContextBudgetConfig(
    cataloguePlacement: catBeforeHistory,
    maxCatalogueTokens: 2048,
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
  if cfg.fullOutputReservation:
    return max(desired, cfg.reservedOutputTokens)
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
  if cfg.fullOutputReservation:
    max(0, effMax - reserve)
  else:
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

# ── Code-oriented compaction anchors (E3) ───────────────────────────────────

const
  CodePathExtensions = [
    ".nim", ".nims", ".py", ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs",
    ".go", ".rs", ".c", ".h", ".cpp", ".hpp", ".cc", ".java", ".kt",
    ".md", ".json", ".toml", ".yml", ".yaml", ".cfg", ".nimble"
  ]
  SignaturePrefixes = [
    "proc ", "func ", "method ", "template ", "macro ", "iterator ",
    "converter ", "async def ", "def ", "class ", "interface ", "type ",
    "struct ", "enum ", "trait ", "impl ", "fn ", "export function ",
    "export const ", "export class ", "export type ", "export interface ",
    "function ", "const "
  ]

proc addUniqueAnchor(dest: var seq[string], seen: var HashSet[string], value: string) =
  let v = value.strip()
  if v.len < 2 or v.len > 240:
    return
  if v in seen:
    return
  seen.incl(v)
  dest.add(v)

proc stripPathPunctuation(tok: string): string =
  result = tok.strip(chars = {'\'', '"', '`', ',', ';', ':', '[', ']', '{', '}', '(', ')', '<', '>'})
  if result.startsWith("a/") or result.startsWith("b/"):
    result = result[2 .. ^1]
  # Sentence-final "path/file.nim." → drop trailing dots that are not the extension.
  while result.endsWith("."):
    let without = result[0 ..< result.len - 1]
    var stillExt = false
    for ext in CodePathExtensions:
      if without.endsWith(ext):
        stillExt = true
        break
    if stillExt:
      result = without
    else:
      break

proc looksLikeCodePath(tok: string): bool =
  let t = stripPathPunctuation(tok)
  if t.len < 3 or t.contains(' ') or t.contains('\n'):
    return false
  if t.startsWith("http://") or t.startsWith("https://"):
    return false
  for ext in CodePathExtensions:
    if t.endsWith(ext):
      return true
  false

proc isSignatureLine(line: string): bool =
  let s = line.strip()
  if s.len == 0:
    return false
  for p in SignaturePrefixes:
    if s.startsWith(p):
      return true
  false

proc signatureAnchor(line: string): string =
  ## Keep a short signature form: stop before body `{` / `=` / `:` where helpful.
  var s = line.strip()
  let brace = s.find('{')
  if brace > 0:
    s = s[0 ..< brace].strip()
  let eq = s.find(" = ")
  if eq > 8 and not s.startsWith("const ") and not s.startsWith("export const "):
    s = s[0 ..< eq].strip()
  if s.len > 160:
    s = s[0 ..< 160]
  s

proc extractCodeCompactionAnchors*(text: string): seq[string] =
  ## Deterministic anchors: paths, signatures, backtick citations, artifact refs.
  ## Used so compaction never loses code references when prose is summarized.
  var seen = initHashSet[string]()
  result = @[]
  if text.len == 0:
    return

  for rawTok in text.splitWhitespace():
    let tok = stripPathPunctuation(rawTok)
    if looksLikeCodePath(tok):
      addUniqueAnchor(result, seen, tok)
    elif tok.startsWith("artifactRef=") or tok.startsWith("artifactId="):
      addUniqueAnchor(result, seen, tok)

  for rawLine in text.splitLines():
    let line = rawLine.strip(leading = false, trailing = true, chars = {'\r'})
    if isSignatureLine(line):
      addUniqueAnchor(result, seen, signatureAnchor(line))

  var i = 0
  while i < text.len:
    if text[i] == '`':
      var j = i + 1
      while j < text.len and text[j] != '`' and text[j] notin {'\n', '\r'}:
        inc j
      if j < text.len and text[j] == '`' and j > i + 1:
        addUniqueAnchor(result, seen, text[(i + 1) ..< j])
        i = j + 1
        continue
    inc i

proc skeletonizeCodeForCompaction*(text: string): string =
  ## Replace fenced code bodies with signature-like lines so the summarizer is not
  ## invited to paraphrase full code. Prose and non-fenced lines stay intact.
  if text.len == 0:
    return ""
  var outLines: seq[string] = @[]
  var inFence = false
  var fenceLang = ""
  var keptSig = false
  for rawLine in text.splitLines():
    let line = rawLine.strip(leading = false, trailing = true, chars = {'\r'})
    let stripped = line.strip()
    if stripped.startsWith("```"):
      if not inFence:
        inFence = true
        fenceLang = stripped[3 .. ^1].strip()
        keptSig = false
        outLines.add(if fenceLang.len > 0: "```" & fenceLang else: "```")
      else:
        if not keptSig:
          outLines.add("# [code body omitted; references retained separately]")
        outLines.add("```")
        inFence = false
        fenceLang = ""
      continue
    if inFence:
      if isSignatureLine(line) and not keptSig:
        outLines.add(signatureAnchor(line))
        keptSig = true
      continue
    outLines.add(line)
  if inFence:
    if not keptSig:
      outLines.add("# [code body omitted; references retained separately]")
    outLines.add("```")
  outLines.join("\n")

proc ensurePreservedReferences*(summary: string, anchors: openArray[string]): string =
  ## Append any missing anchors so recorded summaries never drop code references.
  let base = summary.strip()
  var missing: seq[string] = @[]
  var seenMissing = initHashSet[string]()
  for a in anchors:
    let v = a.strip()
    if v.len == 0:
      continue
    if base.contains(v):
      continue
    if v in seenMissing:
      continue
    seenMissing.incl(v)
    missing.add(v)
  if missing.len == 0:
    return base
  result = base
  if result.len > 0:
    result.add("\n\n")
  result.add("[Preserved references]")
  for m in missing:
    result.add("\n- ")
    result.add(m)

const CodeOrientedSummarizerPrompt* =
  "Summarize the conversation history below concisely into structured sections: " &
  "Objective, Constraints, Decisions, Key Outcomes, Open Questions. " &
  "Summarize prose only. Keep identifiers, file paths, function/type signatures, " &
  "backtick citations, artifactIds, and explicit denials verbatim. " &
  "Never paraphrase code so that those references are lost: omit code bodies or keep " &
  "only cited signatures/paths — do not rewrite their names."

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
  # Do not buy a summary when even the fixed input cannot fit.
  if cfg.fullOutputReservation and (usableBudget <= 0 or fixedOverheadTokens >= usableBudget):
    return CompactionOutcome()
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

  # E3: extract anchors from full bounded text, skeletonize fences for the model input.
  # Thresholds above already use estimateTurnTokens → TokenEstimator (C2), not raw len/4.
  let anchors = extractCodeCompactionAnchors(bounded.text)
  let summarizerInput = skeletonizeCodeForCompaction(bounded.text)
  let summaryMessages = @[
    systemMsg(CodeOrientedSummarizerPrompt),
    userMsg(summarizerInput)
  ]

  var compactOpts = if beforeSend != nil: snapshotGenerationOptions(requestOptions)
                    else: snapshotGenerationOptions(provider.options)
  compactOpts.responseSchema = nil
  if cfg.fullOutputReservation:
    # A routine history summary does not inherit the frontier answer's large cap.
    compactOpts.maxTokens = some(min(2048, min(cfg.reservedOutputTokens,
      compactOpts.maxTokens.get(cfg.reservedOutputTokens))))
  elif compactOpts.maxTokens.isNone:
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
    let rawSummary = resp.content.strip()
    if rawSummary.len == 0:
      outcome = CompactionOutcome(
        triggered: true,
        succeeded: false,
        fallbackUsed: true,
        usage: resp.usage, servedProvider: resp.servedProvider,
        summary: none(SummaryRecord),
        error: "Summarizer returned empty content"
      )
    else:
      let summaryText = ensurePreservedReferences(rawSummary, anchors)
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
        usage: resp.usage, servedProvider: resp.servedProvider,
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
