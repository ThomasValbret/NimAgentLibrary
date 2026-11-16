import std/strutils
import nimagent
try:
  discard newAgent(config = AgentConfig(maxSteps: -1))
  doAssert false
except ValueError as e:
  doAssert "maxSteps" in e.msg and ">= 0" in e.msg
  echo "DIAGNOSTIC ", e.msg
try:
  discard newOpenAIProvider(apiKey = "fixture", model = " ")
  doAssert false
except ValueError as e:
  doAssert "model" in e.msg and "non-empty" in e.msg
  echo "DIAGNOSTIC ", e.msg
try:
  discard loadRuntimeConfig("/definitely/missing/sdk.json", useEnv = false)
  doAssert false
except ValueError as e:
  doAssert "not found" in e.msg and "omit configPath" in e.msg
  echo "DIAGNOSTIC ", e.msg
let agent = newAgent(newOpenAIProvider(apiKey = "fixture"))
try:
  agent.applyRuntimeConfig(%*{"model": 7})
  doAssert false
except ValueError as e:
  doAssert "configuration.model" in e.msg and "JString" in e.msg
  echo "DIAGNOSTIC ", e.msg

llmTool "Configuration validation probe":
  proc configProbe(): int = 1
let configured = newAgent(offline = true, tools = [configProbeTool()],
  config = AgentConfig(enableTracing: false))
configured.allowedRuntimeConfigs.incl(cfgSecurity)
configured.setToolSecurity("configProbe", secAlways)
for invalid in [%*{"configProbe": "always"}, %*{"configProbe": 7},
                %*{"missingTool": "secAlways"}]:
  try:
    configured.applyRuntimeConfig(%*{"security": false, "toolSecurity": invalid})
    doAssert false
  except ValueError as e:
    doAssert "configuration.toolSecurity." in e.msg and "correct" in e.msg
    echo "DIAGNOSTIC ", e.msg
  doAssert configured.security
  doAssert configured.getToolSecurity("configProbe") == secAlways
