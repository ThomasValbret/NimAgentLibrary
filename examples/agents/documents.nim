## Run from a directory containing documents/. The index stays outside the corpus.
import nimagent

let agent = newAgent(role = documentalist, model = ollama(), modules = [
  documents("./documents"), memory(), lifecycle(), tui(), cli()
])
quit(agent.start())
