## No application arguments or built-in task.
import nimagent

type Answer = object
  answer: string

let agent = newAgent(config = buildConfig(interactive = true,
  argumentsEnabled = false, modules = [finalObjectModule(schemaForType[Answer]())]))
waitFor agent.runTui()
