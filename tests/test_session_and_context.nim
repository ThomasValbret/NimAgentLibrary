## Lot 1 Tests: Single-Source-of-Truth `Session`, `MemoryHistory` Facade, `WorkingMemory` & `ContextBuilder`

import std/[unittest, asyncdispatch, json, os, strutils, options]
import ../src/nimagent

type
  BudgetMockProvider = ref object of LLMProvider
    maxCtx*: int

method getMaxContextTokens*(p: BudgetMockProvider): Future[int] {.async.} =
  return (if p.maxCtx > 0: p.maxCtx else: 8192)

method generate*(
  p: BudgetMockProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  return assistantMsg("Budgeted response")

suite "Session Single Source of Truth, MemoryHistory Facade & Turn-Coherent ContextBuilder":

  test "Session retains full history while MemoryHistory facade exposes bounded view and forbids direct mutation":
    let sess = newSession("You are a strict systems engineer.")
    let mem = newMemoryHistory("You are a strict systems engineer.", maxMessages = 6, backingSession = sess)

    # Compile-time guarantee: direct `.messages.add(...)` cannot bypass the Session facade!
    check(not compiles(mem.messages.add(userMsg("illegal direct mutation"))))

    for i in 1 .. 10:
      mem.addMessage(userMsg("Question " & $i))
      mem.addMessage(assistantMsg("Answer " & $i))

    # Session retains all 20 conversation entries, while facade projects <= 6
    check sess.entries.len == 20
    check mem.messages.len <= 6
    check mem.messages[^1].content == "Answer 10"

    # Explicit migration helpers delegate cleanly to Session
    mem.replaceMessages(@[userMsg("Fresh turn"), assistantMsg("Fresh reply")])
    check sess.entries.len == 2
    check mem.messages.len == 2

  test "WorkingMemory structured facts and durable FileStorageBackend recovery":
    let tmpBase = getTempDir() / ("nimagent_sess_rec_" & $getCurrentProcessId())
    if dirExists(tmpBase): removeDir(tmpBase)
    defer:
      if dirExists(tmpBase): removeDir(tmpBase)

    var savedArtId = ""
    block:
      let store = newFileStorageBackend(tmpBase, "sess_durable_1", syncPolicy = sspFsync)
      let sess = newSession("Persist me.", sessionId = "sess_durable_1", storage = store)
      sess.setGoal("Migrate payment gateway to v3")
      sess.addConstraint("Never drop idempotency keys")
      sess.addDecision("Use SHA-256 request fingerprints")
      sess.addOpenQuestion("Should webhook retries cap at 5 or 8?")
      sess.setFact("denied_tool", "dropProductionTable")
      sess.setFact("target_path", "/srv/payments/v3/gateway.nim")

      let meta = store.putArtifact("sess_durable_1", "r1", "a1", "audit", "Full audit output".repeat(400), "ok")
      savedArtId = meta.artifactId
      sess.registerArtifact(savedArtId)

      discard sess.appendMessage(userMsg("Inspect gateway"))
      discard sess.appendMessage(
        toolMsg("Full audit output".repeat(400), "tc_1", "audit"),
        projectedContent = "[Compact audit excerpt]",
        artifactId = savedArtId
      )
      discard sess.appendMessage(assistantMsg("Audit reviewed."))
      store.close()

    block:
      let reopened = newFileStorageBackend(tmpBase, "sess_durable_1", syncPolicy = sspFsync)
      defer: reopened.close()

      let ag = newAgent("RecoveredAgent", BudgetMockProvider(maxCtx: 8192), storage = reopened)
      check ag.session.workingMemory.goal == "Migrate payment gateway to v3"
      check "Never drop idempotency keys" in ag.session.workingMemory.constraints
      check "Use SHA-256 request fingerprints" in ag.session.workingMemory.decisions
      check ag.session.getFact("denied_tool") == "dropProductionTable"
      check ag.session.getFact("target_path") == "/srv/payments/v3/gateway.nim"
      check savedArtId in ag.session.artifactIds
      check ag.session.entries.len == 3 # User (0) + Tool (1) + Assistant (2)
      check ag.session.getFullEntryContent(1).startsWith("Full audit output")
      check ag.session.entries[1].projectedMessage().content == "[Compact audit excerpt]"

  test "effectiveReservedOutputTokens aligns with provider maxTokens and falls back to 2048":
    let cfg = defaultContextBudgetConfig()
    let provDefault = BudgetMockProvider(maxCtx: 16_000)
    check effectiveReservedOutputTokens(provDefault, 16_000, cfg) == 2048

    let provShort = BudgetMockProvider(maxCtx: 16_000)
    provShort.options.maxTokens = some(1024)
    check effectiveReservedOutputTokens(provShort, 16_000, cfg) == 1024

  test "buildContextView selects whole turns only (never splitting Assistant toolCalls <-> Tool) and records ContextManifest":
    let prov = BudgetMockProvider(maxCtx: 1200)
    prov.options.maxTokens = some(200) # usableInputBudget = 1000 tokens

    let store = newMemoryStorageBackend()
    let sess = newSession("System base prompt.", storage = store)
    sess.setGoal("Keep tool pairs coherent")
    sess.setFact("strict_id", "REQ-99412")

    # Add 5 completed multi-message turns (each has User -> Assistant(toolCall) -> Tool -> Assistant(final))
    for t in 1 .. 5:
      let pad = "detail_payload_token_filler ".repeat(14)
      discard sess.appendMessage(userMsg("Turn " & $t & " request " & pad))
      discard sess.appendMessage(Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[ToolCall(id: "call_" & $t, name: "lookup", arguments: """{"id":""" & $t & "}")]
      ))
      discard sess.appendMessage(toolMsg("Tool output for turn " & $t & " " & pad, "call_" & $t, "lookup"))
      discard sess.appendMessage(assistantMsg("Final answer for turn " & $t & " " & pad))

    # Add an active IN-PROGRESS 6th turn with an ongoing tool cycle + multimodal image
    discard sess.appendMessage(userMsg("Turn 6 active question", images = @["data:image/png;base64,AAAA"]))
    discard sess.appendMessage(Message(
      role: Role.Assistant,
      content: "",
      toolCalls: @[ToolCall(id: "call_6", name: "lookup", arguments: """{"id":6}""")]
    ))
    discard sess.appendMessage(toolMsg("Result 6 ready for synthesis", "call_6", "lookup"))

    var cfg = defaultContextBudgetConfig()
    cfg.preferredRecentTurns = 8
    cfg.imageTokenEstimate = 120

    let toolsSchema = %*[{"type": "function", "function": {"name": "lookup", "parameters": {"type": "object"}}}]
    let built = buildContextView(
      session = sess,
      provider = prov,
      maxContextTokens = 1200,
      cfg = cfg,
      toolsSchema = toolsSchema,
      ragContext = "[1] (kb_doc_1) Relevant architecture note",
      ragSourceIds = @["kb_doc_1"],
      skillsContext = "### nim_style\nUse pure enums.",
      skillNames = @["nim_style"],
      runId = "run_manifest_test",
      step = 2,
      modelName = "mock-1200"
    )

    # 1. Budget & metadata recorded accurately in ContextManifest
    check built.manifest.usableInputBudget == 1000
    check built.manifest.reservedOutputTokens == 200
    check built.manifest.toolsSchemaTokens > 0
    check built.manifest.ragSourceIds == @["kb_doc_1"]
    check built.manifest.skillNames == @["nim_style"]
    check built.manifest.omittedTurnIds.len > 0 # Budget forced dropping oldest turns even though preferredRecentTurns = 8!
    check 6 in built.manifest.selectedTurnIds   # Active in-progress turn 6 MUST be kept!

    # 2. WorkingMemory & exact structured facts injected into leading System block
    check built.messages[0].role == Role.System
    check "REQ-99412" in built.messages[0].content
    check "Keep tool pairs coherent" in built.messages[0].content

    # 3. Verify ZERO orphan Tool or Assistant(toolCalls) messages in `built.messages`!
    for i, m in built.messages:
      if m.role == Role.Assistant and m.toolCalls.len > 0:
        for tc in m.toolCalls:
          var matched = false
          for j in (i + 1) ..< built.messages.len:
            if built.messages[j].role == Role.Tool and built.messages[j].toolCallId == tc.id:
              matched = true
              break
          check matched == true
      elif m.role == Role.Tool:
        var hasParentCall = false
        for j in 0 ..< i:
          if built.messages[j].role == Role.Assistant:
            for tc in built.messages[j].toolCalls:
              if tc.id == m.toolCallId:
                hasParentCall = true
        check hasParentCall == true
