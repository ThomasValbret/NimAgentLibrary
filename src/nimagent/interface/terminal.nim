## Public local interface module. Explicit import, no -d:withCli required.
## Runtime control policy determines allowed channels; importing never starts a UI.
import ../cli/[agentcli, tui]
export agentcli, tui
