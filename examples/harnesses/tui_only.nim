## Compile with -d:withCli. No CLI/argument channel or predefined task.
import nimagent

let agent = newAgent(config = applicationConfig(interactive = true, argumentsEnabled = false))
waitFor agent.runTui()
