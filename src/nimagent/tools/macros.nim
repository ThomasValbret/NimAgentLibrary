## Alternative expression-returning tool macro (`agentTool`)
## Delegates schema & parameter handling cleanly to `Tool` / `ToolPermissions`.

import ../utils/async_compat
import std/[macros, json]
import ./registry

macro agentTool*(desc: static string, procDefNode: untyped): untyped =
  ## Defines a procedure and immediately evaluates to a `Tool` instance (`secNone` by default).
  var procDef = procDefNode
  if procDef.kind == nnkStmtList and procDef.len > 0:
    procDef = procDef[0]
  procDef.expectKind(nnkProcDef)

  let rawName = procDef.name
  let procName = if rawName.kind == nnkPostfix: rawName[1] else: rawName
  let toolCtor = ident(procName.strVal & "Tool")

  result = quote do:
    llmTool(`desc`):
      `procDef`
    `toolCtor`()

macro agentTool*(desc: static string, metaExpr: untyped, procDefNode: untyped): untyped =
  ## Defines a procedure with explicit `SecurityLevel` (or `ToolPermissions`) and returns its `Tool`.
  var procDef = procDefNode
  if procDef.kind == nnkStmtList and procDef.len > 0:
    procDef = procDef[0]
  procDef.expectKind(nnkProcDef)

  let rawName = procDef.name
  let procName = if rawName.kind == nnkPostfix: rawName[1] else: rawName
  let toolCtor = ident(procName.strVal & "Tool")

  result = quote do:
    llmTool(`desc`, `metaExpr`):
      `procDef`
    `toolCtor`()
