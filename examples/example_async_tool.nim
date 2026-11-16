import nimagent

llmTool("Adds two integers asynchronously", async = true):
  proc addLater(a, b: int): int =
    await sleepAsync(1)
    return a + b

let agent = newAgent(tools = [addLaterTool()])
let reply = agent.runSync("Use addLater to calculate 20 + 22.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)
