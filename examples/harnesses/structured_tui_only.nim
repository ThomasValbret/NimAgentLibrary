## No application arguments or built-in task.
import nimagent

type Answer = object
  answer: string

let agent = newAgent(config = applicationConfig(interactive = true,
  argumentsEnabled = false))
agent.config.responseSchema = schemaForType[Answer]()
waitFor agent.runTui()
