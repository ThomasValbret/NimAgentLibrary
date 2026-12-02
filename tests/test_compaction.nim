## Lot 1 Tests: Budget-Driven Compaction (80% Trigger -> 60% Target), Non-Destructive Summary & Fallbacks

import std/[unittest, asyncdispatch, json, os, strutils, options]
import ../src/nimagent

type
  CompactionMockProvider = ref object of LLMProvider
    maxCtx*: int
    failSummarizer*: bool
    summarizerCalls*: int
    lastSummarizerInputChars*: int
    inferenceCalls*: int

method getMaxContextTokens*(p: CompactionMockProvider): Future[int] {.async.} =
  return (if p.maxCtx > 0: p.maxCtx else: 1000)

method generate*(
  p: CompactionMockProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  let isSummarizer =
    messages.len == 2 and
    messages[0].role == Role.System and
    "Summarize the conversation history" in messages[0].content

  if isSummarizer:
    inc p.summarizerCalls
    p.lastSummarizerInputChars = messages[1].content.len
    if p.failSummarizer:
      raise newException(ValueError, "Simulated 503 summarizer outage")
    return Message(
      role: Role.Assistant,
      content: "Objective: Optimize DB. Decisions: Keep index idx_orders_created_at.",
      usage: TokenUsage(promptTokens: 60, completionTokens: 20, totalTokens: 80)
    )

  inc p.inferenceCalls
  return Message(
    role: Role.Assistant,
    content: "Inference reply #" & $p.inferenceCalls,
    usage: TokenUsage(promptTokens: 50, completionTokens: 15, totalTokens: 65)
  )

suite "Budget-Driven Non-Destructive Compaction & Fallback Guarantees":

  test "Pre-inference compaction triggers at 80% usable budget, targets 60% (no thrashing), bounds input, counts usage, and preserves Session.entries":
    let prov = CompactionMockProvider(maxCtx: 800)
    prov.options.maxTokens = some(100) # usableInputBudget = 700 tokens; 80% trigger = 560, 60% target = 420

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.maxContextTokens = 800
    # Cap high enough for several full turns to fit (honest coverage), still bounded.
    # Raised vs historical 420: content-class-v1 over-counts vs len/4, so the same
    # fixture needs a higher input cap to fully cover multiple turns in one pass.
    cfg.contextBudget.maxCompactionInputTokens = 720

    let ag = newAgent("BudgetCompactAgent", prov, config = cfg, security = false)
    ag.session.setFact("critical_index", "idx_orders_created_at")

    # Populate 8 completed turns (~97 content-class tokens each → ~776 > 560 trigger).
    # Filler length recalibrated for content-class-v1 (was len/4 ~85 with repeat(4)).
    for i in 1 .. 8:
      let chunk = "database_query_latency_sample_metric ".repeat(2)
      discard ag.session.appendMessage(userMsg("Historical question " & $i & ": " & chunk))
      discard ag.session.appendMessage(assistantMsg("Historical answer " & $i & ": " & chunk))

    let entriesBefore = ag.session.entries.len
    check entriesBefore == 16

    # Turn 9 exceeds 80% -> MUST trigger compaction once!
    let r9 = waitFor ag.run("Short follow-up turn 9?")
    check r9 == "Inference reply #1"
    check prov.summarizerCalls == 1

    # 1. Bounded summarizer input enforced (clip floor is estimator charsPerTokenFloor)!
    check prov.lastSummarizerInputChars <= 720 * 5

    # 2. Summarizer TokenUsage (80) + Inference TokenUsage (65) = 145 accounted in agent.totalUsage!
    check ag.totalUsage.totalTokens == 145

    # 3. Non-destructive: ALL historical entries remain in `ag.session.entries` (+2 for turn 9 = 18+2)!
    check ag.session.entries.len == entriesBefore + 2
    check ag.session.summaries.len == 1
    check ag.session.summaries[0].version == 1
    # Coverage equals fully-received turns only (never clipped/omitted turns).
    check ag.session.summaries[0].coveredTurnIds.len >= 4
    check ag.session.summaries[0].coveredMessageIds.len >= 8
    check ag.session.summaries[0].coveredMessageIds.len ==
      ag.session.summaries[0].coveredTurnIds.len * 2

    # 4. Exact structured fact in WorkingMemory remains intact!
    check ag.session.getFact("critical_index") == "idx_orders_created_at"
    check ag.lastContextManifest.isSome
    check ag.lastContextManifest.get().compactionTriggered == true
    check ag.lastContextManifest.get().summaryVersion == 1

    # 5. Hysteresis (60% target): Turn 10 is short, so post-compaction context stays between 60% and 80% -> NO immediate re-compaction!
    let r10 = waitFor ag.run("Quick check turn 10?")
    check r10 == "Inference reply #2"
    check prov.summarizerCalls == 1 # Still 1 — did NOT thrash!
    check ag.lastContextManifest.get().compactionTriggered == false

  test "Summarizer failure falls back deterministically without losing history, while StorageError propagates":
    let prov = CompactionMockProvider(maxCtx: 700, failSummarizer: true)
    prov.options.maxTokens = some(100) # usableInputBudget = 600

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.maxContextTokens = 700

    let ag = newAgent("FallbackAgent", prov, config = cfg, security = false)
    for i in 1 .. 8:
      let chunk = "telemetry_event_payload_block ".repeat(5)
      discard ag.session.appendMessage(userMsg("Q" & $i & " " & chunk))
      discard ag.session.appendMessage(assistantMsg("A" & $i & " " & chunk))

    let ans = waitFor ag.run("Can you still answer when summarizer fails?")
    check ans == "Inference reply #1"
    check prov.summarizerCalls == 1
    check ag.session.summaries.len == 0 # No corrupt summary written
    check ag.session.entries.len == 18  # Zero messages lost (16 historical + 2 in turn 9)
    check ag.lastContextManifest.isSome
    check ag.lastContextManifest.get().compactionTriggered == true
    check ag.lastContextManifest.get().compactionFallbackUsed == true
    check ag.lastContextManifest.get().estimatedPromptTokens <= ag.lastContextManifest.get().usableInputBudget

    # Now verify durable StorageError is NEVER swallowed by compaction fallback!
    let tmpBase = getTempDir() / ("nimagent_comp_err_" & $getCurrentProcessId())
    if dirExists(tmpBase): removeDir(tmpBase)
    defer:
      if dirExists(tmpBase): removeDir(tmpBase)

    let okProv = CompactionMockProvider(maxCtx: 700, failSummarizer: false)
    okProv.options.maxTokens = some(100)
    let fileStore = newFileStorageBackend(tmpBase, "sess_comp_err", syncPolicy = sspFlush)
    let sess = newSession("Durable session", sessionId = "sess_comp_err", storage = fileStore)
    for i in 1 .. 8:
      let chunk = "durable_history_filler_word ".repeat(5)
      discard sess.appendMessage(userMsg("Q" & $i & " " & chunk))
      discard sess.appendMessage(assistantMsg("A" & $i & " " & chunk))

    # Close storage underneath before compaction tries to persist `srkSummary` -> MUST raise StorageError!
    fileStore.close()
    expect(StorageError):
      discard waitFor maybeCompactSession(sess, okProv, maxContextTokens = 700, fixedOverheadTokens = 30)
