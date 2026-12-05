## Opt-in terminal presentation of the existing governed CLI session.
import ./agentcli
import ../core/[runtime, config]
import ../providers/base
import ../utils/async_compat
export TuiOptions, CliSessionHost

proc runTui*(agent:Agent,color=true,stream=true):Future[void] =
  agent.chatLoop(stream=stream,tui=TuiOptions(enabled:true,color:color))

proc runTui*(name:string,provider:LLMProvider,config:AgentConfig,
    host:CliSessionHost,color=true):Future[int] =
  runCliMain(name,provider,config,host,args= @["--interactive","--stream"],
    tui=TuiOptions(enabled:true,color:color))
