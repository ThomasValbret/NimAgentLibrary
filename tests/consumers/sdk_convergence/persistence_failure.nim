## The existing registry's persistence callback must succeed before any POST.
import std/os
import nimagent
let registry = newProviderSendRegistry(1)
registry.persist = proc(snapshot: JsonNode) =
  raiseStorageError("fixture: durable reservation write failed")
let p = newOpenAIProvider(apiKey = "fixture", model = "fixture", baseUrl = getEnv("NIMAGENT_FIXTURE_URL"))
p.options.maxRetries = 0
p.sendRegistry = registry
let agent = newAgent(p, config = AgentConfig(enableTracing: false))
var refused = false
try:
  discard agent.runSync("plain")
except StorageError:
  refused = true
doAssert refused and registry.reservedCount == 1
echo "PERSIST refused before wire"
