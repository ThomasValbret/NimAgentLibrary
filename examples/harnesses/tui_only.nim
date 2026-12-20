## Compile with -d:withCli. No CLI/argument channel or predefined task.
import nimagent

let agent = newAgent(config = buildConfig(interactive = true, argumentsEnabled = false))
waitFor agent.runTui()
