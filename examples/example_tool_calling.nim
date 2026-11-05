## Example 3: Agent with tool calling (`llmTool` macro + built-in calculator)
## Compile with: nim c -d:release -d:ssl --path:src examples/example_tool_calling.nim

import std/[asyncdispatch, strutils]
import nimagent

llmTool "Gets the current weather for a city":
  proc getWeather*(city: string): string =
    case city.toLowerAscii()
    of "paris": return "Sunny, 22°C"
    of "london": return "Cloudy, 15°C"
    else: return "Weather data unavailable for " & city

proc main() {.async.} =
  echo "=== Agent with tools ==="

  let tools = newToolRegistry()
  tools.register(getWeatherTool())
  tools.register(calculatorTool())

  let provider = newOpenAIProvider(
    apiKey = getApiKey("openai"),
    model = "gpt-4o-mini"
  )

  let agent = newAgent(
    name = "ToolAgent",
    provider = provider,
    tools = tools
  )

  let response = await agent.run(
    "What's the weather in Paris? Then calculate (15 + 27) * 3."
  )
  echo "\nFinal response:\n", response

when isMainModule:
  waitFor main()
