import std/options
import nimagent
import nimagent/[controls]
import nimagent/cli/agentcli

let modes = {cmArguments}
let unit = hostSetting("unit", "Unité du rapport", "jours", modes, modes,
                      accepts = proc(s: string): bool = s in ["jours", "heures"])
let a = newOfflineAgent("calendrier", config = AgentConfig(enableTracing: false,
  control: some(ControlPolicy(modes: modes, commands: unit.declarations()))))
doAssert a.storage of MemoryStorageBackend
quit(waitFor a.runCliMain())
