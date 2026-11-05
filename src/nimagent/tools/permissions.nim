## Tool Permissions Module
## Defines fine-grained capability and safety flags for tools.

import std/json

type
  ToolPermission* = enum
    tpSafe                  ## Safe to run without confirmation
    tpDangerous             ## Could cause side effects or harm (delete, OS control, etc.)
    tpRequiresConfirmation  ## Explicitly requires human/supervisor confirmation
    tpWorkspaceOnly         ## Restricted to workspace sandbox directory
    tpNoNetwork             ## Makes no external network requests
    tpNetwork               ## Performs network I/O
    tpShell                 ## Spawns OS commands or shell processes
    tpReadOnly              ## Reads state without mutating
    tpWriteOnly             ## Writes/mutates state

  ToolPermissions* = set[ToolPermission]

proc toJson*(perms: ToolPermissions): JsonNode =
  var arr = newJArray()
  if tpSafe in perms:
    arr.add(%"safe")
  if tpDangerous in perms:
    arr.add(%"dangerous")
  if tpRequiresConfirmation in perms:
    arr.add(%"requires_confirmation")
  if tpWorkspaceOnly in perms:
    arr.add(%"workspace_only")
  if tpNoNetwork in perms:
    arr.add(%"no_network")
  if tpNetwork in perms:
    arr.add(%"network")
  if tpShell in perms:
    arr.add(%"shell")
  if tpReadOnly in perms:
    arr.add(%"read_only")
  if tpWriteOnly in perms:
    arr.add(%"write_only")
  return arr

proc defaultSafePermissions*(): ToolPermissions =
  {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly}

proc defaultWritePermissions*(): ToolPermissions =
  {tpWorkspaceOnly, tpNoNetwork, tpRequiresConfirmation, tpWriteOnly}

proc defaultNetworkReadPermissions*(): ToolPermissions =
  {tpSafe, tpNetwork, tpReadOnly}

proc defaultShellPermissions*(): ToolPermissions =
  {tpDangerous, tpRequiresConfirmation, tpNoNetwork, tpShell}

proc isDangerous*(perms: ToolPermissions): bool =
  tpDangerous in perms

proc requiresConfirmation*(perms: ToolPermissions): bool =
  tpRequiresConfirmation in perms or tpDangerous in perms

proc isWorkspaceOnly*(perms: ToolPermissions): bool =
  tpWorkspaceOnly in perms

proc usesShell*(perms: ToolPermissions): bool =
  tpShell in perms
