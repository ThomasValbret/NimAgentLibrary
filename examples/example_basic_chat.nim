## Basic script. Requires local Ollama with llama3.2 installed.
## Installed package: nim c -r example_basic_chat.nim
import nimagent

let agent = newAgent(newOllamaProvider(model = "llama3.2"), tools = [])
let reply = agent.runSync("Hello! Who are you?")
if reply.status != rsCompleted:
  quit($reply.status & ": " & reply.message, QuitFailure)
echo reply.text
