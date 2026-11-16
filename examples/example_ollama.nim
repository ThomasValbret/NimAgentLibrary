## Explicit local provider selection. Requires: ollama pull llama3.2
## Installed package: nim c -r example_ollama.nim
import nimagent

let provider = newOllamaProvider(baseUrl = "http://localhost:11434")
let agent = newAgent(provider)
let reply = agent.runSync("Explain the advantages of compiled LLM agents")
if reply.status != rsCompleted:
  quit($reply.status & ": " & reply.message, QuitFailure)
echo reply.text
