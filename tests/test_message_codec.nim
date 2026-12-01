## Canonical Message codec vectors (protocol / parts / reportedCounters).
## Consumers may pin these fixtures instead of duplicating local fidelity cases.

import std/[json, options, os, sequtils, unittest]
import nimagent/messages
import nimagent/memory/session

const fixtureDir = currentSourcePath.parentDir / "fixtures" / "message_codec"

proc loadJson(name: string): JsonNode =
  parseJson(readFile(fixtureDir / name))

suite "Message codec vectors":
  test "manifest lists the published vectors":
    let manifest = loadJson("manifest.json")
    check manifest["schema"].getStr == "nimagent.message-codec-vectors/0.1"
    check manifest["counterPresenceWireKey"].getStr == "reportedCounters"
    check manifest["vectors"].len == 4

  test "v1 protocol, ordered parts and sparse counterPresence round-trip":
    let wire = loadJson("v1_protocol_parts_counterPresence.json")
    let msg = messageFromJson(wire)
    check msg.protocol == "anthropic.messages"
    check msg.parts.len == 3
    check msg.parts[0] == MessagePart(kind: pkText, offset: 0, length: 1)
    check msg.parts[1] == MessagePart(kind: pkTool, offset: 0, length: 0)
    check msg.parts[2] == MessagePart(kind: pkText, offset: 1, length: 1)
    check msg.usage.counterPresence == some({ucInput})
    check msg.usage.isReported
    let again = messageToJson(msg)
    check again["protocol"].getStr == "anthropic.messages"
    check again["parts"].len == 3
    check again["usage"]["reportedCounters"].mapIt(it.getStr) == @["ucInput"]
    let restored = messageFromJson(again)
    check restored.protocol == msg.protocol
    check restored.parts == msg.parts
    check restored.usage.counterPresence == msg.usage.counterPresence
    check restored.content == msg.content
    check restored.toolCalls.len == 1

  test "v2 legacy record without extensions keeps defaults":
    let msg = messageFromJson(loadJson("v2_legacy_without_extensions.json"))
    check msg.protocol.len == 0
    check msg.parts.len == 0
    check msg.usage.counterPresence.isNone
    check msg.usage.isReported
    check msg.finishReason == "stop"
    check "protocol" notin messageToJson(msg)
    check "parts" notin messageToJson(msg)
    check "reportedCounters" notin messageToJson(msg)["usage"]

  test "v3 multi-counter presence preserves cache and reasoning fields":
    let msg = messageFromJson(loadJson("v3_multi_counters.json"))
    check msg.protocol == "openai.chat_completions"
    check msg.usage.counterPresence == some({ucInput, ucOutput, ucCache, ucReasoning})
    check msg.usage.cacheTokens == 2
    check msg.usage.reasoningTokens == 1
    let wire = messageToJson(msg)
    check wire["usage"]["reportedCounters"].mapIt(it.getStr) ==
      @["ucInput", "ucOutput", "ucCache", "ucReasoning"]
    check messageFromJson(wire).usage.counterPresence == msg.usage.counterPresence

  test "v4 minimal user omits additive keys on the wire":
    let msg = messageFromJson(loadJson("v4_minimal_user.json"))
    check msg.role == Role.User
    check msg.content == "hi"
    let wire = messageToJson(msg)
    check "protocol" notin wire
    check "parts" notin wire
    check "reportedCounters" notin wire["usage"]
    check "isReported" notin wire["usage"]
