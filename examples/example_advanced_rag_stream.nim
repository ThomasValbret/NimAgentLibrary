## Example 6: Vector Memory (RAG), SSE Streaming, HITL Security & Structured Output
## Compile with: nim c -d:release -d:ssl --path:src examples/example_advanced_rag_stream.nim

import std/asyncdispatch
import nimagent/cli/agentcli # Explicit opt-in to the existing terminal handler
import nimagent

type
  ArchitectureBrief = object
    project*: string
    strengths*: seq[string]
    readyForProd*: bool

proc main() {.async.} =
  echo "=== NimAgent v0.2.0: RAG + Streaming + HITL + Structured Output ==="

  let provider = newOllamaProvider()

  # 1. Populate local VectorMemory (precomputed or via `await vm.ingestText(provider, ...)`)
  let vm = newVectorMemory()
  vm.addPrecomputed(
    id = "spec#0",
    text = "NimAgent v0.2 compiles AI agents to standalone native binaries with SSE streaming and JSON Schema validation.",
    embedding = @[0.85, 0.15, 0.0]
  )

  # 2. Register sandboxed workspace + calculator tools
  let tools = newToolRegistry()
  tools.register(calculatorTool())
  for wsTool in newWorkspaceTools():
    tools.register(wsTool)

  let agent = newAgent(
    name = "ArchitectAgent",
    provider = provider,
    tools = tools,
    vectorMemory = vm,
    confirmationHandler = defaultCliConfirmation
  )

  # 4. Stream tokens in real time
  stdout.write("Assistant: ")
  discard await agent.runStream(
    "Summarize NimAgent v0.2 capabilities in two sentences.",
    onChunk = proc(chunk: string): Future[void] {.async.} =
      stdout.write(chunk)
      stdout.flushFile()
  )
  echo "\n"

  # 5. Request compile-time schema-validated structured output
  let brief = await agent.runStructured(
    ArchitectureBrief,
    "Produce a structured readiness brief for NimAgent."
  )
  echo "Structured project: ", brief.project, " | readyForProd=", brief.readyForProd

when isMainModule:
  waitFor main()
