## Public local interface module. Explicit import, no -d:withCli required.
## Runtime control policy determines allowed channels; importing never starts a UI.
import ../cli/[agentcli, tui]
export agentcli, tui

import ../composition
import ../core/[config, runtime]
import ../utils/async_compat
import std/os

proc tui*(settings = true, level = dlSimple, color = true, stream = true, compact = true): ControlModule =
  ## A terminal-only agent never consumes program arguments.
  localInterface(settings, level, terminal =
    proc(a: Agent, progressive, autoRun: bool): Future[void] =
      a.chatLoop(stream or progressive, autoRun, tui = TuiOptions(enabled: true, color: color, compact: compact)))

proc cli*(settings = true, level = dlSimple): ControlModule =
  ## An empty command line opens the declared TUI or prints CLI help.
  localInterface(settings, level, arguments =
    proc(a: Agent, terminal: LocalTerminal): int =
      var args = commandLineParams()
      if terminal == nil and args.len == 0: args = @["--help"]
      waitFor a.runCliEntry(args, terminal))
