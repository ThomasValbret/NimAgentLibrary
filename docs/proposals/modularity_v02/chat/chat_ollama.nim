## Un appel du programme = un tour de chat, sans historique inter-tours.
import std/[options, os, strutils]
import nimagent
import nimagent/cli/agentcli

let port = parseInt(getEnv("CHAT_OLLAMA_PORT", "11434"))
if port notin 1..65535: quit("Port Ollama invalide", 64)
let ollama = newOllamaProvider(baseUrl = "http://127.0.0.1:" & $port,
  model = getEnv("CHAT_OLLAMA_MODEL", "llama3.2"), lockProvider = true, lockModel = true)
let agent = buildAgent("chat", AgentOptions(provider: ollama, executionMode: emDirect,
  config: AgentConfig(systemPrompt: "Réponds brièvement en français.", enableTracing: false,
    control: some(ControlPolicy(modes: {cmArguments})))))
quit(waitFor agent.runCliMain())
