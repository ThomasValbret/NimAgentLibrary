## One named profile selects an adapter set; historical flags still work.
const NimAgentProfile* {.strdefine.} = "standard"
when NimAgentProfile notin ["standard", "offline", "openai", "ollama", "anthropic", "gemini", "lmstudio", "llamacpp", "cli"]:
  {.error: "nimagentProfile expects standard, offline, openai, ollama, anthropic, gemini, lmstudio, llamacpp or cli".}
const
  NimAgentNoNetwork* = NimAgentProfile == "offline" or defined(nimagentNoNetwork)
  NimAgentWithCli* = NimAgentProfile == "cli" or defined(withCli) or defined(nimagentCli)
  NimAgentWithRag* = not defined(noRag) and not defined(nimagentMinimal) and
    (NimAgentProfile in ["standard", "cli"] or defined(withRag))
  NimAgentWithSkills* = not defined(noSkills) and not defined(nimagentMinimal) and
    (NimAgentProfile in ["standard", "cli"] or defined(withSkills))
  NimAgentWithSecurity* = not defined(noSecurity)
  NimAgentWithWorkspace* = not defined(noWorkspace)
  NimAgentWithBuiltinTools* = not defined(noBuiltinTools) and not defined(nimagentMinimal) and
    (NimAgentProfile in ["standard", "cli"] or defined(withBuiltinTools))
  NimAgentWithUsageCosts* = not defined(noUsageCosts) and
    (NimAgentProfile in ["standard", "cli"] or defined(withUsageCosts))
  NimAgentWithUsageCostsHttp* = NimAgentWithUsageCosts and
    not NimAgentNoNetwork and not defined(nimagentMinimal)
  NimAgentWithOpenAI* = not NimAgentNoNetwork and NimAgentProfile in ["standard", "cli", "openai"]
  NimAgentWithOllama* = not NimAgentNoNetwork and NimAgentProfile in ["standard", "cli", "ollama"]
  NimAgentWithAnthropic* = not NimAgentNoNetwork and NimAgentProfile in ["standard", "cli", "anthropic"]
  NimAgentWithGemini* = not NimAgentNoNetwork and NimAgentProfile in ["standard", "cli", "gemini"]
  NimAgentWithLMStudio* = not NimAgentNoNetwork and NimAgentProfile in ["standard", "cli", "lmstudio"]
  NimAgentWithLlamaCpp* = not NimAgentNoNetwork and NimAgentProfile in ["standard", "cli", "llamacpp"]
