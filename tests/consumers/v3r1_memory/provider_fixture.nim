## Deterministic provider for SDK mechanics only; never evidence of model reasoning.
import std/[options, os, strutils]
import nimagent

type MemoryFixture = ref object of LLMProvider
  mode: string
  step: int

method getMaxContextTokens(p: MemoryFixture): Future[int] {.async.} = return 8192

method generate(p: MemoryFixture, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson: bool = false, requestOptions: GenerationOptions): Future[Message] {.async.} =
  requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("v3r1-memory-fixture"))
  inc p.step
  var captured = ""
  for message in messages:
    captured.add(message.content & "\n")
  let current = getEnv("V3R1_CURRENT_VALUE")
  doAssert current.len > 0
  doAssert current in captured, "the current source must reach the provider snapshot"
  doAssert toolsSchema == nil or toolsSchema.len == 0,
    "the completed MCP server must not leave tools offered"
  let answer = if p.mode == "observe":
    "Current authority value: " & current
  elif p.mode == "child":
    "Child verification confirms current authority value: " & current
  else:
    doAssert "Child verification confirms current authority value: " & current in captured,
      "parent reconciliation must receive the completed child result"
    doAssert "memoryRevision" in captured and "requiredRevision" in captured and
      "sourceUri" in captured,
      "parent reconciliation must receive saved finding revision and provenance"
    "Corrected current authority value: " & current
  return assistantMsg(answer, usage = TokenUsage(promptTokens: 10,
    completionTokens: 4, totalTokens: 14, isReported: true))

proc fixtureProvider*(mode: string): LLMProvider =
  var options = defaultGenerationOptions()
  options.maxTokens = some(256)
  MemoryFixture(mode: mode, options: options)
