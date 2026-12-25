## nimagent - Tool Registry & `llmTool` Macro
## Registers tools, exports OpenAI-compatible function schemas, validates arguments
## against JSON Schema prior to execution, and provides the `llmTool` macro.

import ../utils/async_compat
import ../utils/json_compat
import ../validation/json_schema
import ../core/security
import std/[tables, macros, strutils, sequtils]
import ./permissions

export permissions, security, async_compat, json_compat

when defined(useChronos):
  type
    ToolAction* = proc(args: JsonNode): Future[string] {.closure, raises: [], gcsafe.}
else:
  type
    ToolAction* = proc(args: JsonNode): Future[string] {.closure.}

type
  ToolInvocationContext* = object
    ## SDK-owned identity, never supplied by model arguments.
    traceId*, actionId*, idempotencyKey*: string
    intentSeq*: int64
    attempt*: int
    preparedWitness*: JsonNode ## Host precondition and expected postcondition.
  ToolEffectClass* = enum
    teReadOnly, teVerified, teOpaque
  EffectPreparation* = object
    witness*: JsonNode
    skip*: bool ## No native invocation is needed; local validation refused or no-op.
    output*: string
  EffectPrepare* = proc(args: JsonNode, guardedPatch: bool): EffectPreparation {.closure.}
  EffectProbeState* = enum
    epsUnknown, epsAbsent, epsPresent
  EffectProbeResult* = object
    state*: EffectProbeState
    evidence*: string ## Independent destination evidence; empty never confirms.
  EffectProbe* = proc(invocation: ToolInvocationContext, args: JsonNode): EffectProbeResult {.closure.}
  ContextualToolAction* = proc(args: JsonNode, invocation: ToolInvocationContext): Future[string] {.closure.}
  ToolPathInputs* = object
    ## Named string arguments identifying resources for optional project guidance.
    ## Descriptive metadata only. It grants no access and changes no model schema.
    fields*: seq[string]
    absolutePaths*, beforeEffect*: bool

  Tool* = object
    pathInputs*: ToolPathInputs
    delegationBound*: bool ## SDK subagent endpoint declaration, not a running child.
    delegationParentProvider*: bool ## Child inherits parent's provider at assignment.
    owner*: string ## Optional module for host exposure and description controls.
    guardedPatchAction*: ToolAction ## Same dispatch, with an additional preimage check for LF repairs.
    name*: string
    description*: string
    schema*: JsonNode
    integerStringFields*: seq[string] ## Opt-in exact decimal representation for explicit read-only tools.
    securityLevel*: SecurityLevel
    permissionsInferred*: bool ## Legacy llmTool default, not an assertion by the host.
    permissions*: ToolPermissions
    readArgumentContract*: proc(args: JsonNode): string {.closure.} ## Optional fixed no-effect locator hint; read-only dispatch only.
    authorizeArgs*: proc(args: JsonNode): string {.closure.} ## Empty permits; checked before any confirmation.
    mandatoryConfirmation*: bool ## Refuse dispatch if the host-required confirmation path is disabled.
    requiresResolvedActions*: bool ## Refuse new effects while a prior session action is indeterminate.
    revisionCheckedWrite*: bool ## Host contract: writes require an exact preimage and attest the postimage.
    action*: ToolAction
    contextualAction*: ContextualToolAction
    effectContractId*: string ## Versioned host contract; must match on reopen.
    effectProbe*: EffectProbe ## Read-only, bounded host callback; not model-visible.
    effectPrepare*: EffectPrepare ## Read-only preparation of a native invocation.
    preparedAction*: ContextualToolAction ## Native effect consumes the durable prepared witness.

  ToolRegistry* = ref object
    requireExplicitPermissions: bool
    tools*: Table[string, Tool]
    security*: bool
    toolSecurity*: Table[string, SecurityLevel]

proc compactCatalogueLocator*(value: string): bool =
  ## Recognize the wire shape only. Never resolve a reference or grant access.
  if value.len notin 30..34 or not value.startsWith("cat:") or value[28] != ':':
    return false
  for c in value[4..<28]:
    if c notin {'0'..'9','a'..'f'}: return false
  if value[29] notin {'1'..'9'}: return false
  for c in value[29..^1]:
    if c notin {'0'..'9'}: return false
  true

proc effectClass*(tool: Tool): ToolEffectClass =
  ## Conservative classification. Inferred permissions are not a read-only proof.
  if tool.effectProbe != nil: return teVerified
  if not tool.permissionsInferred and tpReadOnly in tool.permissions and
      tpWriteOnly notin tool.permissions and tpShell notin tool.permissions and
      tpDangerous notin tool.permissions: return teReadOnly
  teOpaque

proc newToolRegistry*(requireExplicitPermissions = false): ToolRegistry =
  ToolRegistry(
    requireExplicitPermissions: requireExplicitPermissions,
    tools: initTable[string, Tool](),
    security: true,
    toolSecurity: initTable[string, SecurityLevel]()
  )

proc register*(registry: ToolRegistry, tool: Tool) =
  var registered = tool
  if tool.integerStringFields.len > 0:
    if tool.effectClass != teReadOnly or tool.integerStringFields.len > 16:
      raise newException(ValueError, "Integer representation normalization requires an explicit read-only contract")
    for field in tool.integerStringFields:
      if field.len == 0 or tool.schema{"properties",field,"type"}.getStr != "integer":
        raise newException(ValueError, "Integer representation fields must be declared integer properties")
  if (tool.effectProbe != nil) != (tool.effectContractId.strip().len > 0):
    raise newException(ValueError, "Effect probe and versioned contract must be declared together")
  if tool.effectProbe != nil:
    if tool.permissionsInferred or tool.permissions == {} or tpReadOnly in tool.permissions:
      raise newException(ValueError, "Effect protocol needs explicit effect permissions")
    if tool.effectPrepare != nil:
      if (tool.action == nil and tool.preparedAction == nil) or tool.contextualAction != nil or
          (tool.preparedAction != nil and tool.guardedPatchAction != nil):
        raise newException(ValueError, "Prepared contract requires one governed native action")
    elif tool.contextualAction == nil or tool.guardedPatchAction != nil:
      raise newException(ValueError, "Effect protocol needs contextual action or prepared native action")
    registered.requiresResolvedActions = true
  if tool.preparedAction != nil and tool.effectPrepare == nil:
    raise newException(ValueError, "Prepared action requires a witness and a probe")
  if tool.effectPrepare != nil and tool.effectProbe == nil:
    raise newException(ValueError, "Preparation requires a probe")
  if tool.contextualAction != nil and (tool.action != nil or tool.guardedPatchAction != nil):
    raise newException(ValueError, "Choose one native invocation contract")
  if registry.requireExplicitPermissions:
    let p = tool.permissions
    if tool.permissionsInferred or p == {}:
      raise newException(ValueError, "Explicit tool permissions required for " & tool.name)
    if {tpReadOnly, tpWriteOnly} <= p or {tpNetwork, tpNoNetwork} <= p or
        {tpSafe, tpDangerous} <= p:
      raise newException(ValueError, "Conflicting tool permissions for " & tool.name)
    if tool.mandatoryConfirmation or p.requiresConfirmation:
      if tool.securityLevel == secNone:
        raise newException(ValueError, "Confirmation requires an active security level for " & tool.name)
      registered.mandatoryConfirmation = true
  registry.tools[tool.name] = registered
  registry.toolSecurity[tool.name] = tool.securityLevel

proc forkToolRegistry*(registry: ToolRegistry): ToolRegistry =
  ## Isolate registrations/security overrides made by an agent-local module.
  ## Existing host callbacks remain shared; schemas are copied.
  if registry == nil: return newToolRegistry()
  result = newToolRegistry(registry.requireExplicitPermissions)
  result.security = registry.security
  for name, tool in registry.tools:
    var copied = tool
    if tool.schema != nil: copied.schema = tool.schema.copy()
    result.tools[name] = copied
  for name, level in registry.toolSecurity:
    result.toolSecurity[name] = level

proc removeOwnedTool*(registry: ToolRegistry, name, owner: string) =
  if registry != nil and registry.tools.hasKey(name) and registry.tools[name].owner == owner:
    registry.tools.del(name)
    registry.toolSecurity.del(name)

proc registerAll*(registry: ToolRegistry, tools: openArray[Tool]) =
  for t in tools:
    registry.register(t)

proc newToolRegistry*(tools: openArray[Tool], requireExplicitPermissions = false): ToolRegistry =
  ## One-liner constructor registering an initial array/sequence of tools.
  result = newToolRegistry(requireExplicitPermissions)
  result.registerAll(tools)

proc getToolSecurity*(registry: ToolRegistry, name: string): SecurityLevel =
  ## Returns the effective SecurityLevel registered for `name` (or `secNone` if registry security is disabled).
  if registry == nil or not registry.security:
    return secNone
  if registry.toolSecurity.hasKey(name):
    return registry.toolSecurity[name]
  return secNone

proc setToolSecurity*(registry: ToolRegistry, name: string, level: SecurityLevel) =
  ## Dynamically updates the SecurityLevel of a specific tool in the registry.
  if registry == nil:
    return
  registry.toolSecurity[name] = level
  if registry.tools.hasKey(name):
    var updated = registry.tools[name]
    updated.securityLevel = level
    registry.tools[name] = updated

proc hasTool*(registry: ToolRegistry, name: string): bool =
  registry != nil and registry.tools.hasKey(name)

proc getTool*(registry: ToolRegistry, name: string): Tool =
  registry.tools[name]

proc getToolsSchema*(registry: ToolRegistry): JsonNode =
  ## Returns the JSON array of function definitions expected by LLM APIs.
  if registry == nil or registry.tools.len == 0:
    return nil

  var arr = newJArray()
  for _, tool in registry.tools:
    let params = if tool.schema != nil and tool.schema.kind == JObject and tool.schema.len > 0:
                   tool.schema
                 else:
                   %*{"type": "object", "properties": {}}
    arr.add(%*{
      "type": "function",
      "function": {
        "name": tool.name,
        "description": tool.description,
        "parameters": params
      }
    })
  return arr

proc invokeToolRaw*(registry: ToolRegistry, name: string, argsStr: string): Future[string] {.async.} =
  ## Trusted host primitive. Checks JSON/schema only, then invokes the native action.
  ## For agent policy, approval, budgets and journal use agent.dispatchToolCall.
  if registry == nil or not registry.tools.hasKey(name):
    return "Error: Tool '" & name & "' does not exist."

  let tool = registry.tools[name]
  var argsJson: JsonNode
  try:
    argsJson = if argsStr.strip().len > 0: parseJson(argsStr) else: newJObject()
  except CatchableError as e:
    return "Error parsing JSON arguments for tool '" & name & "': " & e.msg

  if argsJson.kind != JObject:
    return "Error validating tool '" & name & "': arguments must be a JSON object."

  if tool.schema != nil and tool.schema.kind == JObject and tool.schema.len > 0:
    let validationErrors = validateToolArguments(argsJson, tool.schema)
    if validationErrors.len > 0:
      return "Error validating arguments for tool '" & name & "': " & validationErrors.join("; ")

  if tool.contextualAction != nil:
    raise newException(ValueError, "Contextual tools require governed dispatch")
  try:
    return await tool.action(argsJson)
  except CatchableError as e:
    return "Error executing tool '" & name & "': " & e.msg

proc callTool*(registry: ToolRegistry, name, argsStr: string): Future[string]
    {.deprecated: "Raw host invocation: use invokeToolRaw, or agent.dispatchToolCall for a governed action".} =
  registry.invokeToolRaw(name, argsStr)

# =============================================================================
# `llmTool` Macro Implementation
# =============================================================================

type ToolAsyncMode = enum
  tamHistorical, tamSync, tamAsync

proc isFutureType(node: NimNode): bool =
  if node.kind != nnkBracketExpr or node.len != 2:
    return false
  let head = node[0]
  if head.kind in {nnkIdent, nnkSym}:
    return head.eqIdent("Future")
  head.kind == nnkDotExpr and head[^1].eqIdent("Future")

proc buildLlmToolAst(
  description: string,
  secExpr: NimNode,
  permsExpr: NimNode,
  procDefNode: NimNode,
  asyncMode: ToolAsyncMode = tamHistorical, inferredExpr: NimNode = nil
): NimNode =
  let inferred = if inferredExpr == nil: newLit(false) else: inferredExpr
  var procDef = procDefNode
  if procDef.kind == nnkStmtList and procDef.len > 0:
    procDef = procDef[0]

  procDef.expectKind(nnkProcDef)
  procDef = procDef.copyNimTree()

  if asyncMode != tamHistorical:
    let hasFuture = isFutureType(procDef.params[0])
    var hasAsyncPragma = false
    for pragma in procDef.pragma:
      let pragmaName =
        if pragma.kind in {nnkExprColonExpr, nnkCall}: pragma[0]
        else: pragma
      if pragmaName.eqIdent("async") or
         (pragmaName.kind == nnkDotExpr and pragmaName[^1].eqIdent("async")):
        hasAsyncPragma = true
    if asyncMode == tamSync and (hasFuture or hasAsyncPragma):
      error("llmTool async = false contradicts Future[T] or {.async.}; remove the async signature or use async = true", procDef)
    if asyncMode == tamAsync:
      if hasFuture and isFutureType(procDef.params[0][1]):
        error("llmTool async = true does not accept Future[Future[T]]; use the business return type T", procDef)
      if hasFuture != hasAsyncPragma:
        error("llmTool async = true: use a business return type T without {.async.}, or keep both Future[T] and {.async.}", procDef)
    let declaredValueType =
      if hasFuture: procDef.params[0][1].copyNimTree()
      elif procDef.params[0].kind == nnkEmpty: ident("void")
      else: procDef.params[0].copyNimTree()
    # Resolve aliases in the procedure's scope, including the inner type of an
    # already async signature. Never unwrap another Future automatically.
    let aliasMessage =
      if hasFuture: "llmTool async = true does not accept nested Future results (including aliases); use the business return type T"
      elif asyncMode == tamAsync: "llmTool async = true: return a business type T, not an alias of Future[T]"
      else: "llmTool async = false contradicts an alias of Future[T]; return a business type T or omit the metadata"
    let aliasError = newTree(nnkPragma, newTree(nnkExprColonExpr,
      ident("error"), newLit(aliasMessage)))
    aliasError.copyLineInfo(procDef)
    let aliasGuard = newTree(nnkWhenStmt, newTree(nnkElifBranch,
      newTree(nnkInfix, ident("is"), declaredValueType.copyNimTree(), bindSym"Future"),
      newStmtList(aliasError)))
    procDef.body.insert(0, aliasGuard)
    if not hasFuture and asyncMode == tamAsync:
      procDef.params[0] = newTree(nnkBracketExpr, bindSym"Future", declaredValueType)
      procDef.addPragma(bindSym"async")

  let rawNameNode = procDef[0]
  let procNameIdent = procDef.name
  let procNameStr = procNameIdent.strVal

  let formalParams = procDef.params
  let retType = formalParams[0]
  let isAsync = isFutureType(retType)

  var actionBody = newNimNode(nnkStmtList)
  var callNode = newCall(procNameIdent)
  var propsStmtList = newNimNode(nnkStmtList)
  var reqAst = newNimNode(nnkBracket)

  let argsJsonIdent = ident("argsJson")
  let propsIdent = ident("props")

  for i in 1 ..< formalParams.len:
    let identDefs = formalParams[i]
    let paramType = identDefs[^2]

    for j in 0 .. identDefs.len - 3:
      let paramDefNode = identDefs[j]
      let paramName =
        if paramDefNode.kind == nnkPostfix: paramDefNode[1]
        else: paramDefNode
      let paramNameStr = paramName.strVal

      let typeStr =
        if paramType.kind == nnkIdent: paramType.strVal
        elif paramType.kind == nnkBracketExpr: paramType[0].strVal
        else: "string"

      let seqElemType =
        if typeStr == "seq" and paramType.kind == nnkBracketExpr and paramType.len > 1 and paramType[1].kind == nnkIdent:
          paramType[1].strVal
        else:
          "string"

      if typeStr == "seq":
        let itemJsonType = case seqElemType
          of "int": "integer"
          of "float", "float64", "float32": "number"
          of "bool": "boolean"
          of "JsonNode": "object"
          else: "string"
        propsStmtList.add(quote do:
          `propsIdent`[`paramNameStr`] = %*{"type": "array", "items": {"type": `itemJsonType`}}
        )
      else:
        let jsonType = case typeStr
          of "int": "integer"
          of "float", "float64", "float32": "number"
          of "bool": "boolean"
          of "string": "string"
          of "JsonNode": "object"
          else: "string"
        propsStmtList.add(quote do:
          `propsIdent`[`paramNameStr`] = %*{"type": `jsonType`}
        )

      let hasDefault = identDefs[^1].kind != nnkEmpty
      if not hasDefault:
        reqAst.add(newLit(paramNameStr))

      let getMethodIdent = case typeStr
        of "int": ident("getInt")
        of "float", "float64", "float32": ident("getFloat")
        of "bool": ident("getBool")
        of "string": ident("getStr")
        else: ident("getStr")

      let seqElemIdent = ident(seqElemType)
      let seqGetMethodIdent = case seqElemType
        of "int": ident("getInt")
        of "float", "float64", "float32": ident("getFloat")
        of "bool": ident("getBool")
        else: ident("getStr")

      if not hasDefault:
        if typeStr == "seq":
          if seqElemType == "JsonNode":
            actionBody.add(quote do:
              let `paramName` = `argsJsonIdent`[`paramNameStr`].getElems()
            )
          else:
            actionBody.add(quote do:
              var `paramName`: seq[`seqElemIdent`] = @[]
              for itemNode in `argsJsonIdent`[`paramNameStr`].items:
                `paramName`.add(itemNode.`seqGetMethodIdent`())
            )
        elif typeStr == "JsonNode":
          actionBody.add(quote do:
            let `paramName` = `argsJsonIdent`[`paramNameStr`]
          )
        else:
          actionBody.add(quote do:
            let `paramName` = `argsJsonIdent`[`paramNameStr`].`getMethodIdent`()
          )
      else:
        let defaultVal = identDefs[^1]
        if typeStr == "seq":
          if seqElemType == "JsonNode":
            actionBody.add(quote do:
              let `paramName` =
                if `argsJsonIdent`.hasKey(`paramNameStr`): `argsJsonIdent`[`paramNameStr`].getElems()
                else: `defaultVal`
            )
          else:
            actionBody.add(quote do:
              let `paramName` =
                if `argsJsonIdent`.hasKey(`paramNameStr`):
                  block:
                    var tmpSeq: seq[`seqElemIdent`] = @[]
                    for itemNode in `argsJsonIdent`[`paramNameStr`].items:
                      tmpSeq.add(itemNode.`seqGetMethodIdent`())
                    tmpSeq
                else:
                  `defaultVal`
            )
        elif typeStr == "JsonNode":
          actionBody.add(quote do:
            let `paramName` =
              if `argsJsonIdent`.hasKey(`paramNameStr`): `argsJsonIdent`[`paramNameStr`]
              else: `defaultVal`
          )
        else:
          actionBody.add(quote do:
            let `paramName` =
              if `argsJsonIdent`.hasKey(`paramNameStr`): `argsJsonIdent`[`paramNameStr`].`getMethodIdent`()
              else: `defaultVal`
          )

      callNode.add(paramName)

  let valueCall =
    if isAsync: newCall(bindSym"await", callNode)
    else: callNode
  # Let Nim resolve the result type: a spelling check misses aliases of void.
  # Only the selected branch is instantiated, so $ is never applied to void.
  let voidBody = newStmtList(valueCall.copyNimTree(),
    newTree(nnkReturnStmt, newLit("")))
  let valueBody = newStmtList(newTree(nnkReturnStmt,
    newCall(ident("$"), valueCall.copyNimTree())))
  actionBody.add(newTree(nnkWhenStmt,
    newTree(nnkElifBranch, newTree(nnkInfix, ident("is"),
      newCall(bindSym"typeof", valueCall.copyNimTree()), ident("void")), voidBody),
    newTree(nnkElse, valueBody)))

  let isExported = rawNameNode.kind == nnkPostfix
  let toolGenName = ident(procNameStr & "Tool")

  if isExported:
    result = quote do:
      `procDef`

      proc `toolGenName`*(): Tool =
        var `propsIdent` = newJObject()
        `propsStmtList`

        var schema = newJObject()
        schema["type"] = %"object"
        schema["properties"] = `propsIdent`
        schema["required"] = %`reqAst`

        Tool(
          name: `procNameStr`,
          description: `description`,
          schema: schema,
          securityLevel: `secExpr`,
          permissions: `permsExpr`,
          permissionsInferred: `inferred`,
          action: proc(`argsJsonIdent`: JsonNode): Future[string] {.async, closure.} =
            `actionBody`
        )
  else:
    result = quote do:
      `procDef`

      proc `toolGenName`(): Tool =
        var `propsIdent` = newJObject()
        `propsStmtList`

        var schema = newJObject()
        schema["type"] = %"object"
        schema["properties"] = `propsIdent`
        schema["required"] = %`reqAst`

        Tool(
          name: `procNameStr`,
          description: `description`,
          schema: schema,
          securityLevel: `secExpr`,
          permissions: `permsExpr`,
          permissionsInferred: `inferred`,
          action: proc(`argsJsonIdent`: JsonNode): Future[string] {.async, closure.} =
            `actionBody`
        )

template inferredPermissions*(meta: SecurityLevel): bool = true
template inferredPermissions*(meta: ToolPermissions): bool = false

proc resolveSecExpr*(meta: SecurityLevel): SecurityLevel = meta
proc resolveSecExpr*(meta: ToolPermissions): SecurityLevel = secNone
proc resolvePermsExpr*(meta: SecurityLevel): ToolPermissions = defaultSafePermissions()
proc resolvePermsExpr*(meta: ToolPermissions): ToolPermissions = meta

macro llmTool*(description: static[string], procDefNode: untyped): untyped =
  ## Transforms a sync or async Nim procedure into a `Tool` constructor `<name>Tool*()`.
  ## Defaults to `secNone` when no security level is specified, and `defaultSafePermissions()`.
  let defaultSec = ident("secNone")
  let defaultPerms = newCall(ident("defaultSafePermissions"))
  result = buildLlmToolAst(description, defaultSec, defaultPerms, procDefNode, inferredExpr = newLit(true))

macro llmTool*(description: static[string], metaExpr: untyped, procDefNode: untyped): untyped =
  ## Transforms a sync or async Nim procedure into `<name>Tool*()`, accepting either an
  ## explicit `SecurityLevel` (e.g. `secStandard`, `secCognitif`, `secAlways`) OR `ToolPermissions`.
  let secCall = newCall(ident("resolveSecExpr"), metaExpr)
  let permsCall = newCall(ident("resolvePermsExpr"), metaExpr)
  result = buildLlmToolAst(description, secCall, permsCall, procDefNode, inferredExpr = newCall(ident("inferredPermissions"), metaExpr))

macro llmTool*(
  description: static[string],
  securityExpr: untyped,
  permissionsExpr: untyped,
  procDefNode: untyped
): untyped =
  ## Transforms a sync or async Nim procedure into `<name>Tool*()` with both
  ## explicit `SecurityLevel` and explicit `ToolPermissions`.
  result = buildLlmToolAst(description, securityExpr, permissionsExpr, procDefNode)

macro llmTool*(description: static[string], async: static[bool],
               procDefNode: untyped): untyped =
  ## With async = true, write the business return type and explicit awaits only.
  ## The Future and async pragma come from the selected async_compat backend.
  result = buildLlmToolAst(description, ident("secNone"),
    newCall(ident("defaultSafePermissions")), procDefNode,
    if async: tamAsync else: tamSync, newLit(true))

macro llmTool*(description: static[string], metaExpr: untyped,
               async: static[bool], procDefNode: untyped): untyped =
  ## Async metadata with either SecurityLevel or ToolPermissions.
  result = buildLlmToolAst(description,
    newCall(ident("resolveSecExpr"), metaExpr),
    newCall(ident("resolvePermsExpr"), metaExpr), procDefNode,
    if async: tamAsync else: tamSync, newCall(ident("inferredPermissions"), metaExpr))

macro llmTool*(description: static[string], securityExpr: untyped,
               permissionsExpr: untyped, async: static[bool],
               procDefNode: untyped): untyped =
  ## Async metadata with both explicit security level and permissions.
  result = buildLlmToolAst(description, securityExpr, permissionsExpr, procDefNode,
    if async: tamAsync else: tamSync)
