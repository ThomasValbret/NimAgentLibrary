## Smallest typed `runResult` example (`import nimagent`).
## Uses a scripted offline provider — no network, $0.

import std/asyncdispatch
import nimagent

type OfflineProvider = ref object of LLMProvider

method generate*(
  p: OfflineProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  return Message(
    role: Role.Assistant,
    content: "Rétention: 30 jours.",
    finishReason: "stop",
    usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7, isReported: true)
  )

proc main() =
  var cfg = defaultConfig()
  cfg.enableTracing = false
  let agent = newAgent("Retention", OfflineProvider(options: defaultGenerationOptions()), config = cfg)
  let reply = waitFor agent.runResult("Vérifie la durée de rétention indiquée.")
  if reply.status != rsCompleted:
    quit(reply.message, QuitFailure)
  echo reply.text

main()
