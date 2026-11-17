## Optional namespace: prepare evidence without constructing an Agent.
import nimagent/context
let store = newAutonomousContextStore()
discard store.putContextSource("manual", "Title\nLIVE_VALUE: 42\n")
let outcome = store.contextRequest("LIVE_VALUE", maxContextTokens = 2048).prepareContext()
doAssert outcome.ok and outcome.manifest.includedFragments.len == 1
doAssert outcome.manifest.estimatedPromptTokens <= outcome.manifest.usableInputBudget
echo "PASS context-only: shared store, bounded selection"
