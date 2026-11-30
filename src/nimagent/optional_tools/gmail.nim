## Gmail ops — separate list/read/send/draft tools with a host-injected bridge.
## The origine Python Google API bridge (`gmail_bridge.py`) is a reference only:
## Google API credentials remain suspended-deps. Without a bridge, tools fail clearly.
import std/[strutils]
import ../utils/async_compat
import ../utils/json_compat
import ../tools/registry
import ../tools/permissions
import ./external_runner
import ./gaps

type
  GmailOp* = enum
    gmailList = "list"
    gmailRead = "read"
    gmailSend = "send"
    gmailDraft = "draft"

  GmailBridge* = proc(op: GmailOp, args: JsonNode): string {.closure.}

proc missingGmailBridge*(op: GmailOp, args: JsonNode): string =
  discard args
  outcomeJson(
    eokMissingEngine,
    "Gmail bridge not configured. " & SuspendedGmailPythonBridge &
    " Host must inject GmailBridge for op=" & $op
  )

proc gmailListTool*(bridge: GmailBridge = missingGmailBridge): Tool =
  let br = bridge
  let schema = %*{
    "type": "object",
    "properties": {
      "query": {"type": "string"},
      "count": {"type": "integer"}
    },
    "required": [],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    return br(gmailList, args)
  Tool(
    name: "gmailReadInbox",
    description: "Search Gmail inbox (host bridge). Separate from read/send/draft.",
    schema: schema,
    securityLevel: secStandard,
    permissions: {tpDangerous, tpRequiresConfirmation, tpNetwork, tpReadOnly},
    action: action
  )

proc gmailReadTool*(bridge: GmailBridge = missingGmailBridge): Tool =
  let br = bridge
  let schema = %*{
    "type": "object",
    "properties": {
      "id": {"type": "string"}
    },
    "required": ["id"],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    if args{"id"}.getStr("").len == 0:
      return outcomeJson(eokFailure, "id is required; use gmailReadInbox first")
    return br(gmailRead, args)
  Tool(
    name: "gmailReadMessage",
    description: "Read one Gmail message by id (host bridge).",
    schema: schema,
    securityLevel: secStandard,
    permissions: {tpDangerous, tpRequiresConfirmation, tpNetwork, tpReadOnly},
    action: action
  )

proc gmailSendTool*(bridge: GmailBridge = missingGmailBridge): Tool =
  let br = bridge
  let schema = %*{
    "type": "object",
    "properties": {
      "to": {"type": "string"},
      "subject": {"type": "string"},
      "body": {"type": "string"}
    },
    "required": ["to", "body"],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    if args{"to"}.getStr("").len == 0 or args{"body"}.getStr("").len == 0:
      return outcomeJson(eokFailure, "to and body are required")
    return br(gmailSend, args)
  Tool(
    name: "gmailSend",
    description: "Send an email via Gmail (host bridge). Separate from draft.",
    schema: schema,
    securityLevel: secStandard,
    permissions: {tpDangerous, tpRequiresConfirmation, tpNetwork, tpWriteOnly},
    action: action
  )

proc gmailDraftTool*(bridge: GmailBridge = missingGmailBridge): Tool =
  let br = bridge
  let schema = %*{
    "type": "object",
    "properties": {
      "to": {"type": "string"},
      "subject": {"type": "string"},
      "body": {"type": "string"}
    },
    "required": ["to", "body"],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    if args{"to"}.getStr("").len == 0 or args{"body"}.getStr("").len == 0:
      return outcomeJson(eokFailure, "to and body are required")
    return br(gmailDraft, args)
  Tool(
    name: "gmailCreateDraft",
    description: "Create a Gmail draft (host bridge). Separate from send.",
    schema: schema,
    securityLevel: secStandard,
    permissions: {tpDangerous, tpRequiresConfirmation, tpNetwork, tpWriteOnly},
    action: action
  )

proc gmailTools*(bridge: GmailBridge = missingGmailBridge): seq[Tool] =
  @[gmailListTool(bridge), gmailReadTool(bridge), gmailSendTool(bridge), gmailDraftTool(bridge)]
