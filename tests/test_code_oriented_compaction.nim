## Lot E3: one compaction test — code fixture, references preserved.

import std/[unittest, asyncdispatch, json, strutils, options]
import ../src/nimagent

type
  CodeCompactMockProvider = ref object of LLMProvider
    maxCtx*: int
    summarizerCalls*: int
    lastSystemPrompt*: string
    lastUserInput*: string

method getMaxContextTokens*(p: CodeCompactMockProvider): Future[int] {.async.} =
  return (if p.maxCtx > 0: p.maxCtx else: 1000)

method generate*(
  p: CodeCompactMockProvider,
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
    p.lastSystemPrompt = messages[0].content
    p.lastUserInput = messages[1].content
    # Deliberately omit fixture paths/signatures/citations — product must re-inject.
    return Message(
      role: Role.Assistant,
      content: "Objective: Fix latency. Decisions: Keep the index. Key Outcomes: Done.",
      usage: TokenUsage(promptTokens: 40, completionTokens: 12, totalTokens: 52)
    )
  return Message(
    role: Role.Assistant,
    content: "ok",
    usage: TokenUsage(promptTokens: 10, completionTokens: 2, totalTokens: 12)
  )

suite "Code-oriented compaction (E3)":
  test "compaction on code fixture preserves paths, signatures, and citations":
    let prov = CodeCompactMockProvider(maxCtx: 800)
    prov.options.maxTokens = some(100)
    # Decision path must resolve C2 estimator (not a raw len/4 decision metric).
    check effectiveTokenEstimator(prov).id == ContentClassEstimatorId

    let sess = newSession("E3 code compaction fixture")
    # Code fixture lives in the *oldest* turns (those selected for summarization;
    # recent completed turns stay raw). Include path, signature, fence, citations.
    let codeBody = """
Please review `computeUsableInputBudget` in src/nimagent/context/compaction.nim.

```nim
proc computeUsableInputBudget*(
  provider: LLMProvider,
  maxContextTokens: int,
  cfg: ContextBudgetConfig
): int =
  let filler = "this body must not be paraphrased away xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
  result = max(16, maxContextTokens - 100)
```

Also keep index `idx_orders_created_at` and path tests/fixtures/orders_query.py
"""
    discard sess.appendMessage(userMsg(codeBody))
    discard sess.appendMessage(assistantMsg(
      "Noted src/nimagent/context/compaction.nim and `idx_orders_created_at`."
    ))
    # Extra completed turns so compaction has something recent to keep raw.
    for i in 1 .. 6:
      let chunk = "database_query_latency_sample_metric ".repeat(2)
      discard sess.appendMessage(userMsg("History " & $i & ": " & chunk))
      discard sess.appendMessage(assistantMsg("Reply " & $i & ": " & chunk))

    var cfg = defaultContextBudgetConfig()
    # Cap high enough for the code turn to be fully covered (honest anchors).
    cfg.maxCompactionInputTokens = 2048

    let outcome = waitFor maybeCompactSession(
      sess,
      prov,
      maxContextTokens = 800,
      fixedOverheadTokens = 30,
      cfg = cfg,
      force = true
    )
    check outcome.triggered
    check outcome.succeeded
    check prov.summarizerCalls == 1
    check "Summarize prose only" in prov.lastSystemPrompt
    check "Never paraphrase code" in prov.lastSystemPrompt
    # Fenced body skeletonized: full filler must not be fed for paraphrase.
    check "this body must not be paraphrased away" notin prov.lastUserInput
    check "proc computeUsableInputBudget" in prov.lastUserInput

    check outcome.summary.isSome
    let summary = outcome.summary.get().content
    check "src/nimagent/context/compaction.nim" in summary
    check "proc computeUsableInputBudget" in summary
    check "idx_orders_created_at" in summary
    check "tests/fixtures/orders_query.py" in summary
    # Mock prose omitted anchors → trailer must supply them.
    check "[Preserved references]" in summary
