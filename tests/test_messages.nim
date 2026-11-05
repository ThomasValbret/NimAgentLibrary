## Tests for the messages module

import std/[unittest, os, strutils]
import nimagent/messages

suite "Messages":
  test "Creating a user message":
    let msg = Message(role: Role.User, content: "Hello")
    check msg.role == Role.User
    check msg.content == "Hello"
    check msg.toolCalls.len == 0

  test "Message helper constructors":
    let s = systemMsg("System rules")
    let u = userMsg("Hi", @["https://example.com/a.png"])
    let a = assistantMsg("Calling tool", @[ToolCall(id: "tc1", name: "calc", arguments: "{}")])
    let t = toolMsg("42", "tc1", "calc")
    check s.role == Role.System
    check u.role == Role.User
    check u.images.len == 1
    check a.role == Role.Assistant
    check a.toolCalls.len == 1
    check t.role == Role.Tool
    check t.toolCallId == "tc1"
    check t.toolName == "calc"

  test "TokenUsage accumulation":
    var total = TokenUsage(promptTokens: 10, completionTokens: 5, totalTokens: 15)
    total += TokenUsage(promptTokens: 20, completionTokens: 8, totalTokens: 28)
    check total.promptTokens == 30
    check total.completionTokens == 13
    check total.totalTokens == 43

  test "encodeImageFile encodes PNG to data URI":
    let tmpImg = getTempDir() / "nimagent_test_pixel.png"
    writeFile(tmpImg, "\x89PNG\r\n\x1a\n")
    defer: removeFile(tmpImg)
    let encoded = encodeImageFile(tmpImg)
    check encoded.startsWith("data:image/png;base64,")

  test "Checking Role enum stringification":
    check $Role.System == "System"
    check $Role.User == "User"
    check $Role.Assistant == "Assistant"
    check $Role.Tool == "Tool"
