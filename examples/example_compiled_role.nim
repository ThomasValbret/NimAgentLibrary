## Compile with -d:terminalRole to include a fixed role and argument control.
import nimagent

let provider = newOpenAIProvider(model="gpt-4o-mini", lockProvider=true, lockModel=true)
when defined(terminalRole):
  import std/[options, os]
  import nimagent/roles/profiles
  import nimagent/controls/declarations
  import nimagent/cli/agentcli
  const role = RoleProfile(id:"reader", instructions:"Read the user's question and answer concisely.")
  let cfg = AgentConfig(control:some(ControlPolicy(modes:{cmArguments},commands: @[
    declareQuery("identity","Show the fixed agent identity",{cmArguments},proc(a:Agent):string = a.name)])))
  let host = CliSessionHost(directory:getEnv("READER_STATE", getHomeDir() / ".local/state/reader"),
    build:proc(session:Session):Agent =
      result = newAgent("reader",provider,config=cfg,session=session,storage=session.storage)
      result.attachRoles([role], "reader"))
  quit(waitFor runCliMain("reader",provider,cfg,host))
else:
  let embedded = newAgent("assistant",provider)
  echo embedded.name
