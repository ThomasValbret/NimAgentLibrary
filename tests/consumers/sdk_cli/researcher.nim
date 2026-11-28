## Non-interactive compiled consumer. The SDK handles arguments, resume and history.
import std/[os, options]
import nimagent
import nimagent/cli/agentcli
import nimagent/context/project_guidance
import nimagent/workspace/project_policy

let provider = newOpenAIProvider(apiKey="fixture", baseUrl=getEnv("RESEARCH_ENDPOINT"),
  model="desk", lockProvider=true, lockModel=true)
let modes = if getEnv("RESEARCH_EMBEDDED_ONLY") == "1": {cmEmbedded} else: {cmArguments}
let cfg = AgentConfig(control:some(ControlPolicy(modes:modes)),
  enableTracing:false, maxContextTokens:8192, maxProviderPosts:2)
let host = CliSessionHost(directory:getEnv("RESEARCH_SESSIONS"),
  build:proc(session:Session):Agent =
    result = newAgent("researcher", provider, session=session, storage=session.storage,
      config=cfg, executionMode=emDirect, systemPrompt="Summarize the discussion.")
    result.attachProjectGuidance(getEnv("RESEARCH_CORPUS"),defaultProjectFilePolicy(),
      ProjectGuidance(names: @["CATALOG.md"], initialPaths: @["local/record"],
                      nearestFirst:true, maxContextTokens:4096)))
quit(waitFor runCliMain("researcher",provider,cfg,host))
