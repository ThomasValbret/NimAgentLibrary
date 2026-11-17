## Prepare relevant context for any agent, without a vector database or external service.
## Compile/run: nim c -d:nimagentProfile=offline -u:ssl --path:src -r examples/example_targeted_context.nim
import nimagent/context

let sources = newAutonomousContextStore()
discard sources.putContextSource("handbook.md", "Title\nRETENTION_DAYS: 400\n")
let request = sources.contextRequest("What is RETENTION_DAYS?", maxContextTokens = 2048)
let selected = request.prepareContext()
doAssert selected.ok
# These messages are the prepared inference snapshot; the manifest describes it.
echo selected.messages[^1].content
for fragment in selected.manifest.includedFragments:
  echo fragment.sourceUri, "@", fragment.revision, ":", fragment.startLine, "..", fragment.endLine
