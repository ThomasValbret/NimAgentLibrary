## Non-interactive compiled consumer. The SDK handles arguments, resume and history.
import std/[os, options]
import nimagent
import nimagent/cli/agentcli
import nimagent/roles/profiles
import nimagent/controls/[declarations, session_controls]
import nimagent/context/[project_guidance, contributors, selection, store_contract]
import nimagent/workspace/project_files
import nimagent/workspace/project_policy

let provider = newOpenAIProvider(apiKey="fixture", baseUrl=getEnv("RESEARCH_ENDPOINT"),
  model="desk", lockProvider=true, lockModel=true)
let modes = if getEnv("RESEARCH_EMBEDDED_ONLY") == "1": {cmEmbedded}
            elif getEnv("RESEARCH_TERMINAL") == "1": {cmArguments,cmInteractive}
            else: {cmArguments}
let recordLines = hostSetting[int]("record-lines","Maximum lines to present from the corpus record",12,
  modes,modes,persistent=true,accepts=proc(n:int):bool = n in 1..40)
let cfg = AgentConfig(control:some(ControlPolicy(modes:modes, commands:sessionControls(modes) & recordLines.declarations(), roles:RoleControls(
    inspect:true, selectable: @["research","review"], editableFields: @["style"], persist:true))),
  enableTracing:false, maxContextTokens:8192, maxProviderPosts:2)
let host = CliSessionHost(directory:getEnv("RESEARCH_SESSIONS"),
  build:proc(session:Session):Agent =
    result = newAgent("researcher", provider, session=session, storage=session.storage,
      config=cfg, executionMode=emDirect, systemPrompt="Summarize the discussion.")
    result.attachRoles([
      RoleProfile(id:"research", instructions:"Locate material with revisioned citations."),
      RoleProfile(id:"review", instructions:"Verify each citation against the corpus.",
                  fields: @[RoleField(name:"style")])], "research")
    let root = getEnv("RESEARCH_CORPUS")
    let policy = defaultProjectFilePolicy()
    proc collect(active: Agent): FragmentContribution =
      let store = newAutonomousContextStore()
      result = FragmentContribution(store:store, allowedScopes: @["catalog"])
      let path = "local/record"
      if policy.projectAllows(root,path,paRead):
        let meta = store.putContextSource(path,projectText(root,path,4096),scope="catalog")
        result.pins.add(PinnedFragmentRequest(fragmentId:meta.fragmentId,revision:meta.revision,startLine:1,maxLines:recordLines.value(active),exactRange:true))
    result.attachContributor(ContextContributor(id:"catalog-record", collect:collect))
    result.attachProjectGuidance(getEnv("RESEARCH_CORPUS"),defaultProjectFilePolicy(),
      ProjectGuidance(names: @["CATALOG.md"], initialPaths: @["local/record"],
                      nearestFirst:true, maxContextTokens:4096)))
quit(waitFor runCliMain("researcher",provider,cfg,host))
