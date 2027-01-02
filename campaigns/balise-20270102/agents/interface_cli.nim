import nimagent

let provider = newOllamaProvider("http://127.0.0.1:11434", "local")
let agent = newAgent(modules = [cli()], model = provider)
quit(agent.start())
