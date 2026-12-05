import std/options
import nimagent
import nimagent/secrets/enrollment
import nimagent/cli/tui

var stored = 0
let module = secretModule(@["API_KEY"], proc(a: Agent, name, value: string): bool =
  inc stored
  name == "API_KEY" and value == "canary-hidden-42")
let agent = newAgent("secret-fixture", offline = true, config = AgentConfig(
  enableTracing: false, control: some(ControlPolicy(modes: {cmInteractive}, modules: @[module]))))
waitFor agent.runTui(color=false, stream=false)
doAssert stored == 1
doAssert agent.session.entries.len == 0
echo "PASS secure enrollment fixture"
