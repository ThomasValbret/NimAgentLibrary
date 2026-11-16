## Built-in tools for nimagent agents
## =================================
## Pre-packaged tools available out of the box.

import ./builtin/echo_tool as builtin_echo
import ./builtin/calculator as builtin_calculator
import ./builtin/time as builtin_time
import ./builtin/workspace_tools as builtin_workspace
import ../core/features
when not NimAgentNoNetwork:
  import ./builtin/web as builtin_web
import ./builtin/computer_control as builtin_computer_control

export builtin_echo
export builtin_calculator
export builtin_time
export builtin_workspace
when not NimAgentNoNetwork:
  export builtin_web
export builtin_computer_control
