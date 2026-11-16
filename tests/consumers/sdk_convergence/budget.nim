## Also compiles on the baseline: reproduces provider contamination and cross-process reset.
import std/[os, strutils]
import nimagent
let p = newOpenAIProvider(apiKey = "fixture", model = "fixture", baseUrl = getEnv("NIMAGENT_FIXTURE_URL"))
p.options.maxRetries = 0
let cfg = AgentConfig(maxProviderPosts: 1, enableTracing: false)
if paramStr(1) == "isolation":
  let a = newAgent(p, config = cfg, executionMode = emDirect)
  let b = newAgent(p, config = cfg, executionMode = emDirect)
  echo "A=", a.runSync("plain").status
  echo "B=", b.runSync("plain").status
elif paramStr(1) == "explicit-options":
  let a = newAgent(p, config = cfg, executionMode = emDirect)
  let first = waitFor a.executeResult("plain", emDirect, requestOptions = defaultGenerationOptions(), hasRequestOptions = true)
  let second = waitFor a.executeResult("plain", emDirect, requestOptions = defaultGenerationOptions(), hasRequestOptions = true)
  doAssert first.status == rsCompleted and second.status == rsSuspended
  echo "EXPLICIT options retain session ceiling"
else:
  let store = newFileStorageBackend(paramStr(2), "ceiling")
  let a = newAgent(p, storage = store, config = cfg, executionMode = emDirect)
  echo "resume=", a.runSync("plain").status
  store.close()
