## A local demonstration. With -d:liveModel, explicitly use the configured Ollama adapter.
import nimagent
import nimagent/remote
import nimagent/remote/locations
import std/os

when defined(viaConsole):
  import nimagent/remote/relay
  let model = relayModel(getEnv("NIMAGENT_RELAY_MODEL", "atelier"),
    host = getEnv("NIMAGENT_RELAY_ADDRESS", "127.0.0.1"))
elif defined(liveModel):
  let model = ollama()
else:
  import nimagent/testing
  var replies: seq[Message]
  for turn in 1..40: replies.add(assistantMsg("Réponse simulée " & $turn & " · Atelier"))
  let model = newScriptedProvider(replies)

let root = getCurrentDir() / "build" / "workshop-data"
for folder in ["projet", "brouillon", "traces", "copies"]: createDir(root / folder)

var modules = @[
  memory(8), lifecycle(10, repeatedReads = 4), planning(actWithTools),
  recording(), remoteFolders(workspaces = @[("Projet", root / "projet"), ("Brouillon", root / "brouillon")],
    traces = @[("Diagnostics", root / "traces")], backups = @[("Archives", root / "copies")]),
  httpControl(grant = interactiveGrant(calibration = true)), socketTelemetry()
]
when defined(viaConsole): modules.add(fullConsole())
let agent = newAgent(name = "Atelier", model = model, modules = modules)
agent.serveRemote()
