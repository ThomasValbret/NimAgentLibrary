## nimagent - Runtime Hooks
## Extension points for instrumenting the agent cycle.
## Re-exports `Agent`, `RuntimeHooks`, and `defaultHooks` from `nimagent/core/runtime`.

import ../core/runtime
export Agent, RuntimeHooks, defaultHooks

import std/json
import ../tools/[composition_contract, registry]
export composition_contract

proc attachTool*(agent: Agent, phase: HookPhase, owner, tool: string,
                 arguments: proc(input: HookInput): JsonNode,
                 accepts: proc(output: string): bool = nil,
                 enabled: proc(input: HookInput): bool = nil) =
  ## Bind a governed tool to a particular native tool's before/after event.
  if not agent.tools.hasTool(owner) or not agent.tools.hasTool(tool) or
      owner == tool or arguments == nil:
    raise newException(ValueError, "Expected two distinct registered tools and an argument binding")
  agent.hooks.calls.add HookCall(owner: owner, tool: tool, phase: phase,
    arguments: arguments, accepts: accepts, enabled: enabled)

proc attachUtility*(agent: Agent, phase: HookPhase, owner: string,
                    utility: proc(input: HookInput),
                    enabled: proc(input: HookInput): bool = nil) =
  ## Trusted, local bookkeeping (e.g. mark an index dirty). Use attachTool for operations.
  if not agent.tools.hasTool(owner) or utility == nil:
    raise newException(ValueError, "Expected a registered owner and local utility")
  agent.hooks.calls.add HookCall(owner: owner, phase: phase, utility: utility, enabled: enabled)

proc attachTool*(agent: Agent, phase: HookPhase, owner, tool: string,
                 arguments: JsonNode, accepts: proc(output: string): bool = nil,
                 enabled: proc(input: HookInput): bool = nil) =
  if arguments == nil or arguments.kind != JObject:
    raise newException(ValueError, "Expected fixed tool arguments")
  let fixed = arguments.copy()
  agent.attachTool(phase, owner, tool, proc(input: HookInput): JsonNode = fixed.copy(), accepts, enabled)
