## Standalone graphical agent with a deterministic local provider. No fleet.
import nimagent
import "nimagent/interface/gui"
import nimagent/testing

proc atelier(directory = "", id = ""): Agent =
  var replies: seq[Message]
  for i in 1..40:
    replies.add(assistantMsg("Réponse locale simulée " & $i & " · Aucun appel réseau.",
      usage = TokenUsage(isReported: true, promptTokens: 42, completionTokens: 14, totalTokens: 56)))
  let history = if directory.len == 0: memory(8) else: persistentMemory(directory,id)
  newAgent(name = "Atelier local", model = newScriptedProvider(replies),
    modules = [history, lifecycle(10), planning(actWithTools),
      gui(fullTraces = true, skillFolders = NimAgentWithSkills, load = atelier)])

let agent = atelier()
agent.start()
