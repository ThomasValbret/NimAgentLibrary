## Consumer-owned provider fixture: no server, network, or model.
import nimagent

type AnswerFixture = ref object of LLMProvider

method getMaxContextTokens(p: AnswerFixture): Future[int] {.async.} = return 8192

method generate(p: AnswerFixture, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  for message in messages:
    if message.role == Role.Tool:
      doAssert message.content == "42"
      return assistantMsg("42", usage = TokenUsage(promptTokens: 10,
        completionTokens: 2, totalTokens: 12, isReported: true))
  return assistantMsg("", @[ToolCall(id: "add-fixture", name: "add",
    arguments: "{\"a\":20,\"b\":22}")], TokenUsage(promptTokens: 10,
    completionTokens: 2, totalTokens: 12, isReported: true))

proc answerFixture*(): LLMProvider = AnswerFixture(options: defaultGenerationOptions())
