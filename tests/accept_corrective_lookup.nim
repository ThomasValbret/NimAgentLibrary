import std/[asyncdispatch, json, strutils]
import nimagent
import corrective_lookup

type CatalogueFixture = ref object of LLMProvider
  calls: int

method generate(p: CatalogueFixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, opts: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  doAssert toolsSchema.len == 1 and toolsSchema[0]{"function","name"}.getStr == "station"
  if p.calls == 3: return assistantMsg("CN-42")
  if p.calls == 2: doAssert "clarification" in messages[^1].content
  let name = if p.calls == 1: "Central" else: "Central North"
  return assistantMsg("", @[ToolCall(id: $p.calls,name:"station",arguments: $(%*{"name":name}))])

let provider = CatalogueFixture(options: defaultGenerationOptions())
let verified = findStation(provider)
doAssert provider.calls == 3 and verified.attainment == gaVerifiedSuccess
echo "PASS ambiguous catalogue lookup, scoped clarification and independent value check"
