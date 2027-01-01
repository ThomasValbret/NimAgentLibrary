## Run with no arguments for the window, or with --tui for the terminal.
## The two renderers share a layout. This example never needs an API key.
import std/os
import nimagent
import nimagent/testing
import "nimagent/interface/gui"
import "nimagent/interface/terminal"

let mission = tab("Mission", [
  text("Atelier local · Les réponses sont simulées."),
  widget("Agent", proc(a: Agent): string = a.name),
  meter("Messages", proc(a: Agent): int = a.session.entries.len, maximum = 20),
  button("Mode expert", "level", "expert"),
  button("Mode simple", "level", "simple"),
  settingEditor("level")
], icon = iconFolder)

# The scripted provider returns complete messages.
let pages = [mission, conversation(), terminal(stream = false), telemetry(),
             context(), traces(), providers(), settings()]
let surface = if "--tui" in commandLineParams(): tui(theme = dune, tabs = pages)
              else: gui(theme = dune, tabs = pages)
var replies: seq[Message]
for i in 1..40:
  replies.add(assistantMsg("Réponse locale " & $i,
    usage = TokenUsage(isReported: true, promptTokens: 42, completionTokens: 14, totalTokens: 56)))
let agent = newAgent(name = "Panneaux", model = newScriptedProvider(replies),
  modules = [memory(8), lifecycle(10), surface])
agent.start()
