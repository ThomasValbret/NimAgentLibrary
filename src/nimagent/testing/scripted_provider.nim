## Deterministic provider for sequential tests. Use one instance per scenario.
## Only provider responses are simulated. Registered tools still run normally.
import std/json
import ../utils/async_compat
import ../messages
import ../providers/base

type ScriptedProvider* = ref object of LLMProvider
  responses: seq[Message]
  cursor: int
  lastToolReplies: seq[string]

proc newScriptedProvider*(responses: openArray[Message]): ScriptedProvider =
  ## Consume responses in order. Exhaustion raises IOError on every further call.
  ScriptedProvider(responses: @responses, options: defaultGenerationOptions())

proc calls*(p: ScriptedProvider): int =
  ## Count generation attempts, including attempts after exhaustion.
  p.cursor

proc toolReplies*(p: ScriptedProvider): seq[string] =
  ## Tool contents in the latest request, in order, including any tool history.
  ## Use synthetic data. Prompts are not recorded.
  p.lastToolReplies

method providerKind*(p: ScriptedProvider): string = "Scripted"
method resolvedModel*(p: ScriptedProvider): string = "scripted"
method supportsProgressiveTransmission*(p: ScriptedProvider): bool = false

method generate(p: ScriptedProvider, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  let index = p.cursor
  inc p.cursor
  p.lastToolReplies = @[]
  for msg in messages:
    if msg.role == Role.Tool: p.lastToolReplies.add(msg.content)
  if index >= p.responses.len:
    raise newException(IOError, "Scripted provider exhausted")
  return p.responses[index]

method generate(p: ScriptedProvider, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  # Return the fixture unchanged, leaving schema validation to the runtime.
  return await p.generate(messages, toolsSchema, forceJson)
