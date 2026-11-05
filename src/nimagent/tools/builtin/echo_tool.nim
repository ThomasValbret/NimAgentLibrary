## Echo Tool - Side-Effect-Free Diagnostic Tool
## Useful for testing tool-calling round trips without external I/O.

import ../../utils/async_compat
import ../../utils/json_compat
import ../registry
import ../permissions

proc echoTool*(): Tool =
  ## Returns a deterministic, side-effect-free `echo` tool.
  let schema = %*{
    "type": "object",
    "properties": {
      "message": {
        "type": "string",
        "description": "Text message to echo back verbatim."
      }
    },
    "required": ["message"],
    "additionalProperties": false
  }

  proc action(args: JsonNode): Future[string] {.async.} =
    return args["message"].getStr()

  Tool(
    name: "echo",
    description: "Echoes back the provided message string verbatim without side effects.",
    schema: schema,
    permissions: defaultSafePermissions(),
    action: action
  )
