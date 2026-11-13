## Phase 3 End-to-End Feature Tests
## Covers: VectorMemory (RAG + persistence), SkillManager injection, `runStream`,
## `runStructured[T]`, `parallelToolCalls`, `TokenUsage` accounting, and `compactContext`.

import std/[unittest, asyncdispatch, json, os, strutils, times]
import ../src/nimagent
import ../src/nimagent/skills/skill_manager

type
  Phase3MockProvider = ref object of LLMProvider
    lastContext*: seq[Message]
    replies*: seq[Message]
    idx*: int

  ExtractedTicket = object
    title*: string
    severity*: int
    tags*: seq[string]

method generate*(
  p: Phase3MockProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  p.lastContext = messages
  if p.idx < p.replies.len:
    result = p.replies[p.idx]
    inc p.idx
  else:
    result = Message(
      role: Role.Assistant,
      content: "Fallback",
      usage: TokenUsage(promptTokens: 5, completionTokens: 5, totalTokens: 10)
    )

method generate*(
  p: Phase3MockProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  ## Per-request overload: mock consumes the snapshot without touching shared options.
  discard requestOptions
  return await p.generate(messages, toolsSchema, forceJson)

method generateStream*(
  p: Phase3MockProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  p.lastContext = messages
  let msg = await p.generate(messages, toolsSchema, forceJson)
  if msg.content.len > 0 and onChunk != nil:
    # Emit content in 2 chunks to simulate live token streaming
    let mid = max(1, msg.content.len div 2)
    await onChunk(msg.content[0 ..< mid])
    if mid < msg.content.len:
      await onChunk(msg.content[mid .. ^1])
  return msg

method generateStream*(
  p: Phase3MockProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  discard requestOptions
  return await p.generateStream(messages, onChunk, toolsSchema, forceJson)

method getEmbedding*(p: Phase3MockProvider, text: string): Future[seq[float]] {.async.} =
  let lowTxt = text.toLowerAscii()
  if "nim" in lowTxt or "compile" in lowTxt:
    return @[1.0, 0.0, 0.0]
  elif "billing" in lowTxt or "invoice" in lowTxt:
    return @[0.0, 1.0, 0.0]
  else:
    return @[0.0, 0.0, 1.0]

method getMaxContextTokens*(p: Phase3MockProvider): Future[int] {.async.} =
  return 4096

suite "Phase 3 Features: VectorMemory RAG, Skills, Streaming, Structured Output, Parallel Tools":

  test "VectorMemory chunking, cosine search, disk persistence, and automatic RAG injection in Agent":
    check abs(cosineSimilarity(@[1.0, 0.0], @[1.0, 0.0]) - 1.0) < 1e-9
    check abs(cosineSimilarity(@[1.0, 0.0], @[0.0, 1.0])) < 1e-9

    let longDoc = "Nim compiles to native C binaries with zero runtime VM overhead. ".repeat(6)
    let chunks = chunkText(longDoc, chunkSize = 120, chunkOverlap = 25)
    check chunks.len >= 3

    let prov = Phase3MockProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "Nim compiles to fast native binaries.",
        usage: TokenUsage(promptTokens: 30, completionTokens: 10, totalTokens: 40)
      )
    ])

    let vm = newVectorMemory(chunkSize = 200, chunkOverlap = 30)
    discard waitFor vm.ingestText(prov, "Nim compiles to native standalone binaries.", sourceId = "arch_doc")
    discard waitFor vm.ingestText(prov, "Invoices and billing are processed monthly.", sourceId = "finance_doc")

    let tmpVecFile = getTempDir() / "nimagent_vec_" & $getCurrentProcessId() & ".json"
    defer:
      if fileExists(tmpVecFile):
        removeFile(tmpVecFile)

    vm.saveToDisk(tmpVecFile)
    let reloadedVm = loadVectorMemoryFromDisk(tmpVecFile)
    check reloadedVm.documents.len == 2

    # Also test SkillManager loading from temp skill directory
    let tmpSkillDir = getTempDir() / "nimagent_skills_" & $getCurrentProcessId()
    createDir(tmpSkillDir)
    defer:
      if dirExists(tmpSkillDir):
        removeDir(tmpSkillDir)
    writeFile(tmpSkillDir / "coding_style.md", "Always prefer pure enums.")

    let sm = newSkillManager(tmpSkillDir)
    var cfg = defaultConfig()
    cfg.enableTracing = false

    let ag = newAgent("RagAgent", prov, vectorMemory = reloadedVm, skills = sm, config = cfg)
    let answer = waitFor ag.run("How does Nim compile?")
    check "native" in answer
    check ag.totalUsage.totalTokens == 40

    # Verify both RAG context and Skill context were injected into the system message without duplicating base System
    check prov.lastContext.len >= 2
    check prov.lastContext[0].role == Role.System
    check "arch_doc" in prov.lastContext[0].content
    check "Always prefer pure enums." in prov.lastContext[0].content
    check "finance_doc" notin prov.lastContext[0].content

  test "runStream streams live chunks across multi-step tool loop":
    let reg = newToolRegistry()
    reg.register(echoTool())

    let prov = Phase3MockProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[ToolCall(id: "st_1", name: "echo", arguments: """{"message":"pong"}""")]
      ),
      Message(
        role: Role.Assistant,
        content: "Streamed final answer!",
        usage: TokenUsage(promptTokens: 15, completionTokens: 7, totalTokens: 22)
      )
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    let ag = newAgent("StreamAgent", prov, tools = reg, config = cfg)

    var receivedChunks: seq[string] = @[]
    let finalText = waitFor ag.runStream(
      "Ping with stream",
      onChunk = proc(delta: string): Future[void] {.async.} =
        receivedChunks.add(delta)
    )

    check finalText == "Streamed final answer!"
    check receivedChunks.len == 2
    check receivedChunks.join("") == "Streamed final answer!"
    check ag.totalUsage.totalTokens == 22

  test "runStructured enforces compile-time JSON Schema and deserializes Nim object (both UFCS and bracket syntax)":
    let prov = Phase3MockProvider(replies: @[
      assistantMsg("""```json
{"title": "Fix SSL handshake", "severity": 1, "tags": ["network", "tls"]}
```"""),
      assistantMsg("""{"title": "Add SSE stream", "severity": 2, "tags": ["http"]}""")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    let ag = newAgent("StructAgent", prov, config = cfg)

    let ticket = waitFor ag.runStructured(ExtractedTicket, "Extract bug report")
    check ticket.title == "Fix SSL handshake"
    check ticket.severity == 1
    check ticket.tags == @["network", "tls"]

    let ticket2 = waitFor runStructured[ExtractedTicket](ag, "Extract second report")
    check ticket2.title == "Add SSE stream"
    check ticket2.severity == 2

    # Verify provider options were cleanly restored after runStructured
    check ag.forceJson == false
    check prov.options.responseSchema == nil

  test "parallelToolCalls executes multiple tools concurrently while preserving deterministic result order":
    let slowToolA = Tool(
      name: "slowA",
      description: "Sleeps 80ms and returns A",
      schema: %*{"type": "object", "properties": {}, "required": []},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        await sleepAsync(80)
        return "ResultA"
    )
    let slowToolB = Tool(
      name: "slowB",
      description: "Sleeps 80ms and returns B",
      schema: %*{"type": "object", "properties": {}, "required": []},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        await sleepAsync(80)
        return "ResultB"
    )

    let reg = newToolRegistry()
    reg.register(slowToolA)
    reg.register(slowToolB)

    let prov = Phase3MockProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[
          ToolCall(id: "p1", name: "slowA", arguments: "{}"),
          ToolCall(id: "p2", name: "slowB", arguments: "{}")
        ]
      ),
      assistantMsg("Both finished")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.parallelToolCalls = true
    let ag = newAgent("ParallelAgent", prov, tools = reg, config = cfg)

    let t0 = epochTime()
    let ans = waitFor ag.run("Run A and B")
    let elapsedMs = (epochTime() - t0) * 1000.0

    check ans == "Both finished"
    # Concurrent 80ms + 80ms should complete well below sequential 160ms+ overhead
    check elapsedMs < 155.0
    check ag.memory.messages[2].toolCallId == "p1" and ag.memory.messages[2].content == "ResultA"
    check ag.memory.messages[3].toolCallId == "p2" and ag.memory.messages[3].content == "ResultB"

  test "compactContext summarizes older messages when token threshold is exceeded":
    let prov = Phase3MockProvider(replies: @[
      assistantMsg("Condensed summary of turns 1..4.")
    ])

    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.maxContextTokens = 60 # 80% threshold = 48 tokens
    let ag = newAgent("CompactAgent", prov, config = cfg)

    for i in 1 .. 16:
      ag.memory.addMessage(userMsg("User historical message number " & $i & " with extra words"))
      ag.memory.addMessage(assistantMsg("Assistant historical reply number " & $i & " with details"))

    let countBefore = ag.memory.messages.len
    waitFor ag.compactContext()
    check ag.memory.messages.len < countBefore
    check ag.memory.messages[0].role == Role.System
    check ag.memory.messages[0].content.startsWith("[SUMMARY]")
