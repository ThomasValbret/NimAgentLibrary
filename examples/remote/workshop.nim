## A local demonstration. With -d:liveModel, explicitly use the configured Ollama adapter.
import nimagent
import nimagent/remote

when defined(liveModel):
  let model = ollama()
else:
  import nimagent/testing
  let model = newScriptedProvider([assistantMsg("Bonjour depuis l’atelier."),
    assistantMsg("Deuxième réponse de démonstration.")])

let agent = newAgent(name = "Atelier", model = model, modules = [
  memory(8), lifecycle(10, repeatedReads = 4), planning(actWithTools),
  httpControl(grant = interactiveGrant()), socketTelemetry()
])
agent.serveRemote()
