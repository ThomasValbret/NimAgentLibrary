## Metadata for existing core configuration/goal operations. No terminal import.
import ../core/[config,runtime]
import ./declarations

proc coreControlCatalog*(agent:Agent):seq[ControlDescriptor] =
  if not agent.allowsControl(cmInteractive): return
  template add(idValue, descriptionValue, parameterValue:string, options:seq[string]) =
    result.add(ControlDescriptor(id:idValue,name:idValue,
      description:descriptionValue,parameter:parameterValue,choices:options,
      channels:{cmInteractive}))
  if agent.canConfigure(cfgModel, cmInteractive):
    add("model","Select a host-authorized model","model",agent.controlModels())
  if agent.canConfigure(cfgProvider, cmInteractive):
    add("provider","Select a host-authorized adapter and model","provider",agent.controlProviderKinds())
  if agent.canConfigure(cfgSecurity):
    add("security","Inspect or change authorized tool security","setting",@["on","off","standard","always","sudo"])
  if agent.allowsGoalControl():
    add("goal","Inspect or manage goals","operation",@["list","start","show","advance","cancel","inform"])
  if agent.canConfigure(cfgExecution):
    add("plan","Plan then execute subsequent requests","",@[])
    add("auto","Stream ReAct for subsequent requests","",@[])
  var configurable=agent.canConfigureEndpoint()
  for feature in ConfigFeature:
    if agent.canConfigure(feature, cmInteractive): configurable=true
  if configurable: add("config","Apply authorized runtime settings","JSON",@[])
