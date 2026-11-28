import std/[options, os]
import nimagent
import nimagent/controls/declarations
import nimagent/roles/profiles
import nimagent/cli/agentcli

llmTool "Convert minutes to seconds", secStandard, {tpReadOnly, tpNoNetwork}:
  proc seconds(minutes: int): int = minutes * 60

let channels = {cmArguments, cmInteractive}
let depth = hostSetting("depth", "Maximum report depth", 2, channels, channels,
  persistent = true, accepts = proc(n: int): bool = n in 1..5)
let config = AgentConfig(enableTracing: false,
  control: some(ControlPolicy(modes: channels, commands: depth.declarations())))
let provider = newOpenAIProvider(model = "clock", baseUrl = getEnv("CLOCK_ENDPOINT"),
  apiKey = getEnv("CLOCK_API_KEY"), lockModel = true, lockProvider = true)
let host = CliSessionHost(directory: getEnv("CLOCK_STATE"), build: proc(s: Session): Agent =
  result = buildAgent("Metronome", AgentOptions(provider: provider, session: s,
    config: config, tools: @[secondsTool()], requireExplicitPermissions: true))
  result.attachRoles([RoleProfile(id: "timer", instructions: "Report durations.")], "timer"))
quit(waitFor runCliMain("Metronome", provider, config, host))
