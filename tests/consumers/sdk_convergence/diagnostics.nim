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
