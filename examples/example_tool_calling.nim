## A pure tool and a synchronous script; local Ollama, no hosted fallback.
## Installed package: nim c -r example_tool_calling.nim
import nimagent

llmTool("Adds two integers", defaultSafePermissions()):
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
let reply = agent.runSync("Use add to calculate 20 + 22.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)
