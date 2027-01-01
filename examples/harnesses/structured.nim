## Structured output contract; the task is supplied after compilation.
import nimagent

type Answer = object
  answer: string

let agent = newAgent(config = applicationConfig(interactive = true))
agent.config.responseSchema = schemaForType[Answer]()
quit(waitFor agent.runCliMain(tui = TuiOptions(enabled: true)))
