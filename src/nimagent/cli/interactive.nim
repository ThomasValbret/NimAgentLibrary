## The developer's own executable enters its composed terminal on startup.
## At the entry point of agent.nim call: waitFor agent.runInteractive()
import ./agentcli
import ../core/[runtime, config]
import ../providers/base
import ../utils/async_compat

proc runInteractive*(agent: Agent): Future[void] =
  ## No argument parser. The host and its attached modules supply the controls.
  agent.chatLoop()

export CliSessionHost

proc runInteractive*(name: string, provider: LLMProvider, config: AgentConfig,
                     host: CliSessionHost): Future[int] =
  ## Durable variant with /resume in the terminal. No process arguments are consumed.
  runCliMain(name, provider, config, host, args = @[])
